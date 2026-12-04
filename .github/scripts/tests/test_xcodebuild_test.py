#!/usr/bin/env python3
from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[3]
SCRIPT = REPO / "scripts" / "xcodebuild-test.sh"
ALLOWANCE_FLAG = "-default-test-execution-time-allowance"
CI_RELAUNCH_SECONDS = 30
STEP_TIMEOUT = "timeout-minutes: ${{ fromJSON(steps.test-step-timeout.outputs.minutes) }}"


def ci_step(ci: str, name: str) -> str:
    start = ci.index(f"      - name: {name}\n")
    end = ci.find("      - name: ", start + 1)
    return ci[start:end if end != -1 else len(ci)]


class XcodebuildTestScriptTests(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.args_file = self.dir / "args"
        for name, body in {
            "xcodebuild": 'printf "%s\\n" "$@" > "$XCODEBUILD_TEST_ARGS"\nexit 65\n',
            "uname": "echo arm64\n",
        }.items():
            tool = self.dir / name
            tool.write_text(f"#!/bin/bash\n{body}")
            tool.chmod(0o755)

    def run_script(self, *args: str) -> subprocess.CompletedProcess[str]:
        env = dict(os.environ)
        env["PATH"] = f"{self.dir}:{env['PATH']}"
        env["XCODEBUILD_TEST_ARGS"] = str(self.args_file)
        return subprocess.run(
            [str(SCRIPT), *args], capture_output=True, text=True, env=env, timeout=30,
        )

    def allowance_seconds(self) -> int:
        self.run_script()
        args = self.args_file.read_text().splitlines()
        return int(args[args.index(ALLOWANCE_FLAG) + 1])

    def test_runs_xcodebuild_test_with_the_time_limit_flags_then_the_callers_flags(self) -> None:
        result = self.run_script("-scheme", "T3IsleCore", "CODE_SIGNING_ALLOWED=NO")
        self.assertEqual(result.returncode, 65)
        self.assertEqual(self.args_file.read_text().splitlines(), [
            "test",
            "-destination", "platform=macOS,arch=arm64",
            "-test-timeouts-enabled", "YES",
            ALLOWANCE_FLAG, "60",
            "-parallel-testing-enabled", "NO",
            "-scheme", "T3IsleCore",
            "CODE_SIGNING_ALLOWED=NO",
        ])

    def test_step_timeout_leaves_room_for_fifteen_hung_tests_to_fail_by_name(self) -> None:
        result = self.run_script("--step-timeout-minutes")
        self.assertEqual(result.returncode, 0)
        self.assertFalse(self.args_file.exists())
        self.assertEqual(int(result.stdout), 28)
        self.assertGreaterEqual(
            int(result.stdout) * 60, 15 * (self.allowance_seconds() + CI_RELAUNCH_SECONDS),
        )

    def test_ci_and_check_changed_run_tests_only_through_the_script(self) -> None:
        ci = (REPO / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        check_changed = (REPO / "scripts" / "check-changed.sh").read_text(encoding="utf-8")
        for text in (ci, check_changed):
            self.assertIn("xcodebuild-test.sh -scheme", text)
            self.assertNotRegex(text, r"xcodebuild test\b")
            self.assertNotIn(ALLOWANCE_FLAG, text)
        self.assertIn(
            "scripts/xcodebuild-test.sh --step-timeout-minutes", ci_step(ci, "Size test step timeouts"),
        )
        for name in ("Test Xcode schemes", "Test Swift packages"):
            self.assertIn(STEP_TIMEOUT, ci_step(ci, name))
            self.assertLess(ci.index("Size test step timeouts"), ci.index(f"- name: {name}\n"))

    def test_a_hung_test_step_times_out_before_the_job_does(self) -> None:
        ci = (REPO / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        job = ci[ci.index("  build-and-test:\n"):]
        job_minutes = int(re.search(r"^    timeout-minutes: (\d+)$", job, re.MULTILINE).group(1))
        step_minutes = int(self.run_script("--step-timeout-minutes").stdout)
        self.assertLess(step_minutes, job_minutes)


if __name__ == "__main__":
    unittest.main()
