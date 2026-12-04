#!/bin/bash
set -euo pipefail

allowance_seconds=60
relaunch_seconds=30
hung_tests_named_before_step_timeout=15
passing_step_minutes=5

if [ "${1:-}" = --step-timeout-minutes ]; then
  hung_seconds=$(( hung_tests_named_before_step_timeout * (allowance_seconds + relaunch_seconds) ))
  echo $(( passing_step_minutes + (hung_seconds + 59) / 60 ))
  exit 0
fi

exec xcodebuild test \
  -destination "platform=macOS,arch=$(uname -m)" \
  -test-timeouts-enabled YES \
  -default-test-execution-time-allowance "$allowance_seconds" \
  -parallel-testing-enabled NO \
  "$@"
