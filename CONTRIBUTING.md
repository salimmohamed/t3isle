# Contributing

Thank you for taking the time to contribute! ❤️

These guidelines help streamline the contribution process for everyone involved. By following them, you'll make it easier for maintainers to review your work and collaborate with you effectively.

You can contribute in many ways: writing code, improving documentation, reporting bugs, requesting features, or creating tutorials and blog posts. Every contribution, large or small, helps make Boring Notch better.

## Table of Contents

- [Working on T3 Isle](#working-on-t3-isle)
  - [Tests](#tests)
  - [Debug builds](#debug-builds)
  - [Debug commands](#debug-commands)
  - [How it talks to T3 Code](#how-it-talks-to-t3-code)
  - [Syncing from boring.notch](#syncing-from-boringnotch)
- [Localizations](#localizations)
- [Contributing Code](#contributing-code)
  - [Before You Start](#before-you-start)
  - [Setting Up Your Environment](#setting-up-your-environment)
  - [Making Changes](#making-changes)
  - [Pull Requests](#pull-requests)
<!-- - [Code Style Guidelines](#code-style-guidelines) -->
- [Reporting Bugs](#reporting-bugs)
- [Feature Requests](#feature-requests)
- [Getting Help](#getting-help)
- [Cutting a release](#cutting-a-release)

## Working on T3 Isle

The T3 Code integration lives in two places. `T3IsleCore/` is a Swift package with the models, the T3 server client and the derived state, and it never imports SwiftUI or AppKit. The views are in `boringNotch/T3Isle/`.

Run the package tests with:

```sh
scripts/check-changed.sh
```

It lints the Swift files you changed and runs the test classes they map to, with the same per-test time limit as CI. `swift test --package-path T3IsleCore` runs the whole package without that limit.

To work on the views without live agents, launch the app with `--demo`. Demo mode plays the recorded `showcase` scenario (see [Replay a scenario](#replay-a-scenario)) and never contacts T3.

### Tests

Tests wait on events, not time. When code in `T3IsleCore` needs the time or a delay, give it a `T3Clock` and have it sleep until a deadline it computed up front. The app gets `LiveClock` by default. Tests pass a `TestClock`, which stands still until the test calls `advance(by:)`. To wait for a result, await the change itself. `until(model) { ... }` checks again each time the model publishes a change, and an `AsyncStream` hands you the next event. A test whose event never comes fails under its own name in CI and in `scripts/check-changed.sh`. Both run tests through `scripts/xcodebuild-test.sh`, which holds the per-test limit and sizes the timeout of both CI test steps. Plain `swift test` has no per-test limit, so there it hangs.

Replays use the clock too. `ReplaySource(scenario:clock:)` and `DebugSource(base:clock:)` move a scenario's recorded dates so it starts at the clock's `now`, and each `afterMs` step waits until the test advances the clock past it.

SwiftLint fails any test that calls `Task.sleep` or `sleep`, reads `Date()`, `Date.now` or `timeIntervalSinceNow`, uses a `timeout:` label anywhere, or calls `Task.yield`. The rules are `no_real_time_wait_in_tests`, `no_wall_clock_in_tests`, `no_timeout_wait_in_tests` and `no_yield_polling_in_tests` in `.swiftlint.yml`. Fixed dates such as `Date(timeIntervalSince1970:)` are fine.

### Debug builds

The Debug configuration is its own app: bundle id `dev.t3isle.app.debug`, shown as "T3 Isle Debug". It keeps its own settings (`defaults read dev.t3isle.app.debug`), its own T3 session (`~/Library/Application Support/T3 Isle Debug/session.json`, issued under the label "T3 Isle Debug") and its own shelf (`~/Library/Application Support/T3 Isle Debug/Shelf`), so a dev build never touches the installed app. Debug builds never launch at login. Release builds keep `dev.t3isle.app`.

A fresh Debug identity starts with onboarding. To skip it:

```sh
defaults write dev.t3isle.app.debug firstLaunch -bool false
```

On a Mac without a notch whose menu bar hides itself, the closed notch has no height, so closed-notch activities (headphones, T3) are invisible. Give it one:

```sh
defaults write dev.t3isle.app.debug nonNotchHeightMode -string "Custom height"
```

### Debug commands

Debug builds accept commands from the shell, so you can drive the app without clicking. They are compiled out of Release builds. Send one through the `t3isle-debug://` URL scheme. Naming the app with `-a` targets that exact build and launches it if needed:

```sh
APP="$HOME/Library/Developer/Xcode/DerivedData/<your build>/Build/Products/Debug/T3 Isle.app"
open -g -a "$APP" "t3isle-debug://open-settings/t3"
```

Or pass commands at launch, each after `--debug`:

```sh
open -a "$APP" --args --debug open-settings appearance --debug replay question
```

| Command | What it does | Reverse | Example |
| --- | --- | --- | --- |
| `open-settings [pane]` | Opens Settings, on a pane if given (`general`, `t3`, `appearance`, `media`, `calendar`, `hud`, `battery`, `shelf`, `shortcuts`, `advanced`, `about`) | `close-settings` | `open -g -a "$APP" "t3isle-debug://open-settings/t3"` |
| `close-settings` | Closes Settings | `open-settings` | `open -g -a "$APP" "t3isle-debug://close-settings"` |
| `open-notch` | Opens the notch | `close-notch` | `open -g -a "$APP" "t3isle-debug://open-notch"` |
| `close-notch` | Closes the notch | `open-notch` | `open -g -a "$APP" "t3isle-debug://close-notch"` |
| `tab home\|t3\|shelf\|prompter` | Opens the notch on a tab. It fails and leaves the tab as it is when the tab bar can't show that tab, the same way the open notch falls back to Home: `t3`, `shelf` and `prompter` while `tabBarShown` is `false`, `t3` while T3 is off, and `prompter` while "Show a prompter" is off. `home` always works | `close-notch` | `open -g -a "$APP" "t3isle-debug://tab/t3"` |
| `demo on\|off` | Relaunches with or without demo data | `demo off`, `demo on` | `open -g -a "$APP" "t3isle-debug://demo/on"` |
| `replay <scenario>\|off` | Replays a recorded T3 scenario in place of the real T3 data, or goes back to it with `off` | `replay off` | `open -g -a "$APP" "t3isle-debug://replay/question"` |
| `replay-machine reachable\|unreachable\|off` | Serves the replayed threads from a linked machine named "Replay machine" instead of the local server, so a linked machine dropping out can be shown without one. `reachable` hands them over on the next linked read, every 10 seconds, `unreachable` lists the machine with no threads, the way a machine that drops out looks, and `off` hands them back to the local server. Scenario steps keep playing while the machine is unreachable and show once it is reachable again. A new `replay` starts on the local server. Between `reachable` and that read the threads are on neither, so open an answer draft only once `t3.prompts` shows the question again. `state` doesn't wait for the read, so send it until `t3.prompts` changes. It fails while no scenario is replaying | `replay-machine off` | `open -g -a "$APP" "t3isle-debug://replay-machine/unreachable"` |
| `replay-sends deliver\|fail` | Makes every answer, approval and thread action sent to the replayed T3 Code fail with "The replay is set to fail sends", the way a send fails while T3 Code is down, or deliver again with `deliver`. A new `replay` delivers again. It fails while no scenario is replaying | `replay-sends deliver` | `open -g -a "$APP" "t3isle-debug://replay-sends/fail"` |
| `state` | Writes what the app shows as JSON to the state file | None, it changes nothing | `open -g -a "$APP" "t3isle-debug://state"` |
| `airpods-connect [name] [battery] [headphones\|speaker\|car]` | Shows the headphones activity as if a device just connected (default `AirPods Pro`, battery 0 to 100). The last argument sets the Bluetooth class of device, so `speaker` shows the speaker glyph and `car` the car kit glyph. Without it, or with `headphones`, the glyph comes from the name | `airpods-disconnect` | `open -g -a "$APP" "t3isle-debug://airpods-connect/Kitchen%20Speaker/speaker"` |
| `airpods-disconnect` | Hides the headphones activity | `airpods-connect` | `open -g -a "$APP" "t3isle-debug://airpods-disconnect"` |
| `bluetooth-access not-determined\|restricted\|denied\|allowed\|system` | Feeds the headphones monitor a Bluetooth access change through the same path as a real change in System Settings, so `denied` then `allowed` shows the monitor start without clicking. `system` goes back to the real access. `allowed` fails unless the app really has Bluetooth access, so it never calls Bluetooth without it. A real access change, or turning Bluetooth on or off, replaces the access you fed. It never raises the system prompt unless the real access is not determined | `bluetooth-access system` | `open -g -a "$APP" "t3isle-debug://bluetooth-access/allowed"` |
| `accessibility-trust trusted\|denied\|unreachable\|system` | Overrides the Accessibility trust that every part of the app reads, then re-checks it the way the app does when you come back to it from System Settings. `denied` answers as if macOS said the app is not trusted, `unreachable` answers as if the XPC helper failed, and `system` goes back to the real trust. The copy saves the override in its settings, so it holds from the first trust read after a relaunch until you send `accessibility-trust system`, and `state.json` shows it as `accessibilityOverride`. While an override is set, the trust checks and Request Accessibility never raise the system prompt, so the HUD settings can show `denied`, `unreachable` and `trusted` on a Mac where nobody can answer the prompt. Don't turn on Replace system HUD under a `trusted` override, or relaunch with the switch saved on under one: the event tap then runs without real trust and may raise the prompt itself | `accessibility-trust system` | `open -g -a "$APP" "t3isle-debug://accessibility-trust/denied"` |
| `pomodoro start\|pause\|reset` | Starts, pauses or resets the Pomodoro timer the same way its buttons in the open notch do. It fails while "Show a Pomodoro timer" is off in General settings | `pomodoro reset` | `open -g -a "$APP" "t3isle-debug://pomodoro/start"` |
| `composer text <words>\|send\|cancel` | Opens the answer composer for the first pending question that takes a typed answer, the same composer as Other… or Type an answer… under a question, and types the words that follow `text` into it, joined by single spaces. `send` sends the open answer draft as its Send button does, and fails while no answer draft is open or its Send button is disabled. `cancel` closes an open answer draft as its Cancel button does and leaves the prompter editor alone. It fails while no pending question takes a typed answer or T3 is off in Settings | `composer cancel`, `composer text` | `open -g -a "$APP" "t3isle-debug://composer/text/Use%20the%20blue%20one"` |
| `prompter play\|pause\|slower\|faster\|top\|text <words>` | Plays, pauses, slows down, speeds up or rewinds the prompter the same way its buttons in the open notch do, or replaces its text with the words that follow `text`, joined by single spaces. `top` goes back to the top and pauses. New text starts paused at the top. It fails while "Show a prompter" is off in General settings, and `play` fails unless the notch is open on the Prompter tab, since that is the only place its play button shows | `prompter text` | `open -g -a "$APP" "t3isle-debug://prompter/text/Good%20morning"` |

In a URL, arguments are path segments, so encode spaces as `%20`. The command ignores a query or fragment, so a script can add `?n=4` to tell its commands apart. The event log keeps the full URL. From a script, send commands with [`scripts/debug.sh`](#scripts), which does the encoding and waits for the result.

To tear down, run the reverse of each command you ran, last first. A reverse with nothing to undo does nothing and still succeeds: `replay off` without a replay, or `demo off` outside demo mode. Each `command.ran` event names its reverse.

#### Replay a scenario

`replay <scenario>` swaps the T3 data for a recording, which the app reads through the same decoders as the live connection. Answering a replayed question or approving a replayed request works like the real thing. `replay` needs the T3 integration turned on in Settings, but not T3 Code itself. `replay off` goes back to the real T3 data, or to `showcase` in demo mode.

| Scenario | What it shows |
| --- | --- |
| `showcase` | Six threads in three projects: two approvals, a two-question request, a snoozed thread, a failed thread and two providers. Over 12 seconds a plan finishes. Demo mode plays it too. |
| `busy-session` | Four threads working in two projects, with no questions or approvals |
| `idle` | Connected with only a hidden subagent thread, so the closed notch shows the idle face and both providers' usage |
| `linked-rows` | Threads from three linked machines, two whose names share a prefix and a suffix, one with a long title, next to a local one |
| `question` | One thread asks one question, which shows the attention border |
| `question-answered` | The `question` thread, whose question is answered in T3 Code after 20 seconds. An answer draft open for it closes and drops its text |
| `plan-done` | One thread finishes its three-step plan after 1.5 seconds, which shows the "Plan complete" banner |
| `quota-low` | Two threads, with both providers at 95 and 92 percent of their session window |

Recordings live in `T3IsleCore/Sources/T3IsleCore/Scenarios/<name>.ndjson`. Line 1 names the scenario: `{"scenario":"question","summary":"One thread asks one question"}`. Every other line is one step: `afterMs`, the delay since the previous step (default 0), and exactly one payload in T3's own wire JSON:

- `shell`: one `orchestration.subscribeShell` item, such as `{"kind":"thread.updated","thread":{...}}`.
- `detail`: a `/api/orchestration/threads/<id>/bounded` response body, `{"projection":{...}}`.
- `provider`: `{"id":"claudeAgent","file":{...}}`, where `file` is the content of `~/.t3/caches/claudeAgent.json`.

```json
{"afterMs":1500,"shell":{"kind":"thread.updated","thread":{"id":"plan-thread","title":"Finish the three-step plan","status":"completed","updatedAt":"2026-01-01T00:00:01.500Z"}}}
```

Dates count from `2026-01-01T00:00:00.000Z`, which stands for the moment the replay starts, so "running for 5m" labels come out the same every run. The app fetches a thread's details when the thread changes, so put a `detail` step before the `shell` step that announces or updates its thread. `swift test --package-path T3IsleCore` fails on any recording line that does not decode, and names the file and line.

#### Read the state

`state` writes `state.json` in the log folder: `~/Library/Logs/T3 Isle Debug/`, or `logs/` in the [state folder](#a-state-folder-per-copy) of a copy launched with `--state-dir`. It writes a temporary file and renames it, so a reader never sees half a file. The file has no timestamps, so the same scenario gives the same bytes every run. Every key is always present, with `null` for nothing. After `replay question`, it reads (arrays folded onto one line here):

```json
{
  "accessibilityOverride" : null,
  "clipboardHistory" : { "enabled" : false, "items" : 0, "watching" : false },
  "closedActivity" : "t3",
  "headphones" : null,
  "headphonesMonitor" : { "bluetooth" : "allowed", "status" : "watching" },
  "hudAccessibility" : "unchecked",
  "hudReplacement" : false,
  "notch" : "open",
  "notchViewModels" : 1,
  "pomodoro" : { "breakMinutes" : 5, "enabled" : false, "focusMinutes" : 25, "phase" : "idle", "running" : false },
  "prompter" : { "characters" : 0, "enabled" : false, "length" : 0, "offset" : 0, "playing" : false, "speed" : 20 },
  "settingsOpen" : false,
  "t3" : {
    "agents" : [ { "id" : "question-thread", "state" : "needsYou" } ],
    "banner" : null,
    "connection" : "live",
    "enabled" : true,
    "presence" : "alert",
    "prompts" : [ { "id" : "question-request#border", "kind" : "question", "threadId" : "question-thread", "title" : "Border" } ],
    "providers" : [ ],
    "replay" : { "finished" : true, "scenario" : "question" },
    "source" : "replay",
    "threads" : [ { "id" : "question-thread", "mood" : "needsYou", "project" : "web", "snoozed" : false, "title" : "Check the attention border" } ]
  },
  "tab" : "t3",
  "tabBarShown" : true,
  "textEntry" : null
}
```

`notch` is `open` or `closed`. `tab` is `home`, `shelf`, `t3` or `prompter`. `tabBarShown` is whether the open notch shows its tab bar: always with T3 or the prompter on, and otherwise with the shelf on and either Always show tabs on, items on the shelf, or clipboard history on and holding a copy. `notchViewModels` counts the notch view models still in memory: one, plus one per display while "Show on all displays" is on. A number that still grows a few seconds after a screen lock or a display change means a dropped view model leaked. `closedActivity` is `none`, `t3`, `nowPlaying`, `headphones` or `pomodoro`. `pomodoro.enabled` is the "Show a Pomodoro timer" setting, `pomodoro.phase` is `idle`, `focus` or `break`, and `pomodoro.running` is `false` while idle or paused. `pomodoro.focusMinutes` and `pomodoro.breakMinutes` are the lengths the timer uses for its next focus block and break, from the `pomodoroFocusMinutes` and `pomodoroBreakMinutes` settings, 25 and 5 by default. The timer clamps them to 1 to 90 minutes for focus and 1 to 30 for the break, and `state.json` shows the clamped values. A change keeps the end of the block or break already running or paused and applies from the next phase start or a reset. No debug command writes them; set them with `defaults write "$PWD/.build/debug-state/defaults" pomodoroFocusMinutes -int 1`, which a running copy picks up. The closed notch shows `pomodoro` only while a block runs. `clipboardHistory.enabled` is the "Show clipboard history" setting, `clipboardHistory.watching` is whether the app is polling the pasteboard, which it does only while that setting and the shelf are both on, and `clipboardHistory.items` counts the copies it holds in memory. `prompter.enabled` is the "Show a prompter" setting, `prompter.characters` counts the text it holds in memory, `prompter.playing` is whether it scrolls, `prompter.speed` is its speed in points per second, `prompter.offset` is how far it has scrolled in points, and `prompter.length` is how far it can scroll, which the Prompter tab measures from the text, so it is `0` until the tab has shown that text once. Closing the notch or leaving the Prompter tab pauses it. With Show on all displays on, every open notch shows the same tab, so only closing the notch it was played on pauses it. A screen lock or display change that removes that notch pauses it too. `textEntry` is the panel under the notch that takes typing, `null` while it is closed. Its `kind` is `answer` for a T3 answer draft or `prompter` for the prompter editor, and `characters` counts the text in it. `sending` is `true` while an answer draft's Send waits for T3 Code, and `failure` is why its last send failed, or `null`. A draft stays open with its text until its send succeeds. When the send fails, the draft keeps its text, the composer shows the failure and Send works again. The failure shows only in the composer, not also as a notice in the notch. Cancelling the draft clears its failure, so a reopened composer starts without one. A send that fails after its draft closed, or while its question is out of reach, shows the notice instead. The prompter editor doesn't open over an answer draft: its edit button brings the draft forward instead, so the draft keeps its text. When the draft's question is answered or cancelled, in T3 Code or here, the draft closes and its text is dropped, so `textEntry` goes back to `null`. It also closes when its thread is deleted, its machine is unlinked or a replay starts. While the question's linked machine is unreachable or can't list its threads, the question leaves `t3.prompts` but the draft stays open with its text. Its Send button waits until the machine is back, and while `t3.connection` is `offline`. Turning T3 off in Settings keeps the draft open, and Send still works. `headphonesMonitor.bluetooth` is `not-determined`, `restricted`, `denied` or `allowed`, and `headphonesMonitor.status` is `off` (the setting is off), `listening` (waiting for Bluetooth access) or `watching` (connect notifications are registered). `hudAccessibility` is what the HUD settings show: `trusted`, `denied` whenever macOS says the app is not trusted, which shows the remove-and-add hint, `unreachable` when the XPC helper failed to answer, which shows a notice that the helper didn't answer and no Request Accessibility button, or `unchecked` before the first read. `hudReplacement` is the saved Replace system HUD switch. When the switch turns on, or at launch with it saved on, the first read decides: `denied` turns it off and `unreachable` leaves it as saved. After an `unreachable` read the app reads trust again on its own after 1 second, then 2, 4 and so on up to every 30 seconds, until the helper answers, with no need to come back to the app. It retries only while the switch is on or the HUD settings are open, and stops once the switch is off and the HUD settings are closed. A `trusted` read then starts the HUD. Turning the switch on while `denied` requests access and turns it off again. Any other `denied` read while the switch is on, from the retry or from a grant revoked while the app runs, turns it off without requesting access. When the switch turns on, the newest read that has answered by the time the read it started answers decides, not a slower one that answers after it, and while that read is out no other read turns the switch off or starts the HUD. Turning the switch on, off and on again during one slow read decides once, on the read the last switch-on started. The switch is never greyed out, so it can always be turned off. A trust read that answers after a newer one has already answered is dropped. `accessibilityOverride` is `trusted`, `denied` or `unreachable` while an `accessibility-trust` override answers every trust read, and `null` when the app reads the real trust. Every trust read the HUD settings, the Replace system HUD switch or the retry make logs `Accessibility trust read trusted|denied` under the `accessibility` category of the app's subsystem, or `Accessibility trust read failed because the XPC helper didn't answer` at error level when the helper failed. A shell item from T3 that T3 Isle can't decode logs `Couldn't read <item> update: <decoding error>` under the `shell` category, and an unreadable snapshot also ends the subscription, so `t3.connection` goes `offline` and the app reconnects. `t3.source` is `live`, `demo` or `replay`, and `t3.connection` is `off` (the T3 integration is stopped, as it is whenever T3 is turned off in Settings), `connecting`, `live` or `offline`. Each entry in `t3.threads` from a linked machine has `environment`, the machine's full name, and `machine`, the label its row shows, such as `1 WSL` for `Server-PC 1 WSL`. A thread on this machine has neither key. `t3.presence` is `none` (T3 is off or not connected, even with threads left from before a disconnect), `idle` (connected with no thread to show), `threads` or `alert`. Each entry in `t3.providers` reads `{"id":"claudeAgent","windows":[{"kind":"session","usedPercent":95}]}`. `state` waits until a headphones monitor that is starting to watch has registered for connect notifications, any Accessibility trust check has answered, any replay has finished, the app has taken in every update the replay sent, and it has fetched the thread details it was waiting for, up to 30 seconds, then writes the file, so `replay plan-done` followed by `state` gives the same file every run. Its `state.written` event says `settled` `true`, or `false` when it gave up waiting.

Things outside the replay carry over between scenarios: whether the notch is open, the tab, Settings, and the headphones activity. Start from a known place by sending `close-notch` (and the reverse of anything else you ran) before `replay`. A question or a finished plan may open the notch on its own, the same way live T3 does.

To read the state from a script, run `scripts/debug.sh state`. It waits for the first `state.written` event after its own request and prints the file:

```sh
scripts/debug.sh state | jq .t3.prompts
```

#### Read the event log

Debug builds append one JSON object per line to `events.ndjson` in the log folder:

```json
{"time":"2026-11-16T10:00:00.123Z","event":"command.ran","attributes":{"command":"replay question","input":"t3isle-debug://replay/question?n=4","reverse":"replay off"}}
```

| Event | Attributes |
| --- | --- |
| `app.launched` | `pid`, `version`, `source` (`live` or `demo`) |
| `command.ran` | `input`, `command`, `reverse` (missing for `state`) |
| `command.failed` | `input`, `message` |
| `replay.started` | `scenario`, `steps` |
| `replay.finished` | `scenario` |
| `connection.changed` | `state` |
| `notch.opened`, `notch.closed` | None |
| `tab.changed` | `tab` |
| `activity.changed` | `closedActivity` |
| `prompts.changed` | `count` |
| `banner.shown` | `threadId` |
| `state.written` | `path`, `settled` |
| `state.failed` | `message` |

When the log is over 5 MB at launch, the app moves it to `events.1.ndjson` and starts a new one. To summarize the last 10 minutes (counts per event, failed commands, and the last 20 events), run:

```sh
scripts/debug-log.sh
```

It takes the number of minutes and the log file as optional arguments, needs only `jq`, and exits with 2 when the log file is missing. For a copy with a state folder, pass its log:

```sh
scripts/debug-log.sh 10 .build/debug-state/logs/events.ndjson
```

#### Add a command

The commands and their parsing live in `T3IsleCore/Sources/T3IsleCore/DebugCommand.swift`. To add one:

1. Add a case to `DebugCommand`, with its `tokens` and its `reverse`. Only a command that changes nothing has no reverse.
2. Add an entry to `DebugCommand.specs`.
3. Handle the case in `boringNotch/T3Isle/T3DebugCommands.swift`.
4. Add a row to the table in this section.

The compiler flags a case with no tokens, reverse or handler, and `swift test` flags a spec with no row here.

#### A state folder per copy

Launch a Debug build with `--state-dir <path>` and it keeps all of its state in that folder, so two copies running side by side share nothing:

| In the state folder | Holds | Without `--state-dir` |
| --- | --- | --- |
| `defaults.plist` | Settings | `defaults read dev.t3isle.app.debug` |
| `session.json` | T3 session (file `0600`, folder `0700`) | `~/Library/Application Support/T3 Isle Debug/session.json` |
| `Shelf/` | Shelf items | `~/Library/Application Support/T3 Isle Debug/Shelf` |
| `logs/` | `events.ndjson` and `state.json` | `~/Library/Logs/T3 Isle Debug/` |

```sh
open -n -a "$APP" --args --state-dir "$PWD/.build/debug-state" --demo
defaults read "$PWD/.build/debug-state/defaults"
defaults write "$PWD/.build/debug-state/defaults" nonNotchHeightMode -string "Custom height"
```

Pass an absolute path, since `open` starts the app from `/`. `demo on|off` and Restart T3 Isle in the menu keep the folder when they relaunch, and the relaunched copy writes its own PID to `run.json`. Restart also keeps `--demo`. Release builds ignore the flag. The folders are resolved in `T3IsleCore/Sources/T3IsleCore/StateFolders.swift`.

#### Scripts

These scripts build, launch, drive, screenshot and stop a Debug copy with its own state folder. They print results on stdout and progress on stderr. Each one takes `--state-dir <path>` and defaults to `.build/debug-state`, so pass the same folder to all of them.

The whole loop, from build to teardown:

```sh
pid=$(scripts/run-debug.sh | jq -r .pid)
scripts/debug.sh close-notch
scripts/debug.sh replay question
scripts/debug.sh state | jq .t3.prompts
scripts/capture.sh question
scripts/debug.sh replay off
scripts/stop-debug.sh "$pid"
```

`scripts/run-debug.sh` builds the Debug app into `.build/DerivedData` with the CI flags (log in `.build/run-debug-build.log`), launches it with `--state-dir .build/debug-state` plus any arguments you pass, waits for its first window, records the launch in `run.json` in the state folder, and prints the same JSON line:

```sh
scripts/run-debug.sh --demo
scripts/run-debug.sh --no-build --state-dir "$PWD/.build/debug-b" --debug tab t3
```

```json
{"app":"…/.build/DerivedData/Build/Products/Debug/T3 Isle.app","pid":4242,"log":"…/.build/debug-state/logs/events.ndjson","state":"…/.build/debug-state/logs/state.json","stateDir":"…/.build/debug-state"}
```

Each build first removes the old app, because Xcode's incremental build can fail in CopySwiftLibs on an app the script already re-signed. So the script refuses to build while any copy from this checkout runs, whatever its state folder, and a failed build leaves no app for `--no-build`. `--build-only` stops after the build and signing without launching. On failure the line also has an `error` field, and the script exits with 2 when the build or signing failed and 3 when the app did not launch. A new state folder starts past onboarding. The script refuses to start a second copy on a state folder that is already in use.

To keep macOS permissions across builds, set a signing identity (a certificate's SHA-1 or name) in your shell, never in the repo. Without one, the app keeps its build signature.

```sh
export T3ISLE_SIGN_IDENTITY=<certificate SHA-1 or name>
export T3ISLE_SIGN_KEYCHAIN=<path to the keychain that holds it>
```

`scripts/debug.sh <command> [args...]` sends one [debug command](#debug-commands) to the copy in `run.json` and waits up to 40 seconds for its result. It adds a unique `?n=` to the URL and reads only the log lines written after it sent, so it never mistakes an older line for its answer. It percent-encodes each argument.

```sh
scripts/debug.sh open-notch
scripts/debug.sh airpods-connect "AirPods Max" 64
scripts/debug.sh --state-dir "$PWD/.build/debug-b" replay plan-done
```

After `command.ran`, `replay <scenario>` also waits for that scenario's `replay.finished`, `state` waits for its `state.written` and prints the state file, and `demo on|off` waits for the relaunched copy to log `app.launched`. Every other command prints its `command.ran` event. The exit code is:

| Code | Meaning |
| --- | --- |
| 0 | The command ran |
| 1 | The command failed, with the app's message on stderr |
| 2 | No `run.json`, no app or log where it points, its PID is not running, or two copies of that build are running |
| 3 | No answer within 40 seconds, or `state` wrote the file before the app settled (the file is still printed) |

`scripts/capture.sh <label>` saves the windows of the last launched copy to `captures/<NN>-<label>.png` in the state folder, counting `NN` up from `01`, and prints the path. `--pid` and `--out` pick another copy or folder. A copy with one window is captured on its own, so other apps don't show up in the image.

```sh
scripts/debug.sh open-notch
scripts/capture.sh notch-open
```

`scripts/stop-debug.sh [pid]` quits the last launched copy, or the PID you give, with SIGTERM, waits for it to exit, and refuses any process that isn't a T3 Isle build outside `/Applications`.

```sh
scripts/stop-debug.sh
scripts/stop-debug.sh --state-dir "$PWD/.build/debug-b"
```

`scripts/check-changed.sh [base-ref]` lints the Swift files changed since the merge base with `origin/main` (or the ref you give), untracked files included, and runs the `T3IsleCore` test classes for them: `Foo.swift` runs the test file that declares `FooTests`, a changed test file runs itself, a changed fixture runs the tests that name it, and a `Package.swift` change runs the whole suite. It ends with a pass/FAIL summary and exits non-zero on a failure. CI still runs everything.

```sh
scripts/check-changed.sh
```

#### Prove a fix

`scripts/prove.sh <proof>` shows that a change fixes what it says it fixes. It checks out a base commit and a head commit into separate worktrees under `.build/`, builds and launches each with its own [state folder](#a-state-folder-per-copy), plays the proof on both, and passes only when the base fails the proof's checks and the head passes them. It removes the worktrees and state folders when it exits.

```sh
scripts/prove.sh --base 8cc6480~1 --head 8cc6480 hidden-tab-bar-opens-home
scripts/prove.sh --base origin/main --head HEAD path/to/my.proof
```

`--base` defaults to `origin/main`, `--head` to `HEAD`, and `--out` to `.build/prove-out`. The argument is a proof file, or the name of one in `scripts/proofs/`. The harness (the proof parser, `run-debug.sh`, `debug.sh`, `capture.sh` and `stop-debug.sh`) always comes from the checkout that runs `prove.sh`, so a base that predates those scripts still runs. The proof itself must work on both commits: a replay scenario the fix adds is not on the base.

A proof is a text file with one directive per line. Blank lines and lines starting with `#` are ignored.

| Directive | What it does |
| --- | --- |
| `set <key> <string\|bool\|int\|float> <value>` | Writes a setting to the state folder's defaults before launch |
| `launch <args...>` | Adds arguments to the app launch, such as `--demo` |
| `run <command> [args...]` | Sends a [debug command](#debug-commands) with `scripts/debug.sh`, split on spaces |
| `shot <label>` | Captures the window with `scripts/capture.sh`. A label is used once per proof |
| `check <jq filter>` | Reads the [state](#read-the-state) and passes when the filter's last output is neither `false` nor `null` |

```
set t3Enabled bool false
set alwaysShowTabs bool false
set openingTab string shelf
run close-notch
run open-notch
shot notch-open
check .tab == "home"
```

A check is a `jq -e` assertion on `scripts/debug.sh state`, so it is as stable as the state file. A side passes when every check passes. The script runs every step even after a check fails, so the screenshots are complete. A filter that errors on the state, or that prints nothing, breaks the proof instead of failing it. Each side starts a fresh state folder, so a live proof leaves one 30-day "T3 Isle Debug" T3 session per side per run. Start the proof with `launch --demo` or `set t3Enabled bool false` to avoid that.

The script pairs the screenshots by label: `base/captures/<NN>-<label>.png` and `head/captures/<NN>-<label>.png` under the output folder. On exit 0 or 1 it writes `report.json` there and prints the same JSON on stdout, and says on stderr which side is wrong when the proof fails. A label that only one side captured is listed with `null` for the other. The exit code is:

| Code | Meaning |
| --- | --- |
| 0 | Proven: the base fails a check and the head passes them all |
| 1 | Not proven: the base passes every check, or the head fails one |
| 2 | A build failed, or the app did not start |
| 3 | The proof broke: a step failed, the state could not be read, a filter errored, or the screenshot failed |
| 64 | Bad arguments, an unknown ref, or an invalid proof file |

Two environment variables put a prefix in front of each build (`T3ISLE_PROVE_BUILD_WRAP`) and each app session (`T3ISLE_PROVE_SCREEN_WRAP`), for a machine where builders share one build slot and one screen. Both are empty by default. `.github/scripts/tests/test_prove.py` runs in the "Script tests" CI job and covers the arguments, exit codes and pairing with stand-ins for the app scripts.

#### Hazards

- Quit only the PID you launched. `run-debug.sh` and `app.launched` name it. Other checkouts may be running their own copies, and `killall "T3 Isle"` also quits the installed app.
- Never touch the installed app's settings (`dev.t3isle.app`) or session (`~/Library/Application Support/T3 Isle/session.json`).
- Never reinstall the T3 service (`t3 service install` or `uninstall`).
- A `t3isle-debug://` URL reaches only one of two running copies of the same app bundle, so run one copy per checkout. `debug.sh` refuses to send while two copies of its build run.
- Each new state folder that runs live signs in to T3 again and leaves a 30-day "T3 Isle Debug" session on the T3 server. Reuse one folder per checkout, or launch throwaway folders with `--demo`.
- `open -a "$APP" "t3isle-debug://…"` launches the app when no copy of it runs, without `--state-dir`, so it writes to the standard Debug settings and log folder. `debug.sh` sends only while the copy in `run.json` runs.

### How it talks to T3 Code

T3 Isle uses T3 Code's local server on this Mac. It finds the server in `~/.t3/userdata/server-runtime.json` (falling back to `http://127.0.0.1:3773`) and signs in with T3's own command-line tool (`t3 auth session issue`), asking only for the `orchestration:read` and `orchestration:operate` scopes. The session token is stored in `T3 Isle/session.json` (`T3 Isle Debug/session.json` for Debug builds) in the app's Application Support folder, readable only by your account (file `0600`, folder `0700`).

- Threads, questions and approvals stream live over T3's WebSocket API (`orchestration.subscribeShell`). Thread details (plan, activity, question text) come from `/api/orchestration/threads/<id>/bounded`.
- Answers, approvals, interrupts, snooze and settle are sent as T3 orchestration commands (`runtime-request.respond`, `thread.stop`, `thread.snooze`, `thread.settle`, …).
- Threads on machines linked to this T3 server (Settings, Connections) come through the local server too. A second session, issued with `--subject mcp-client` and stored next to the first as `link-session.json`, reads the links and their unsettled threads from the local `/mcp` endpoint (`t3_environment_links`, `t3_thread_list` with an `environmentId`) about every 10 seconds. Unreachable and expired links are skipped until the next read. A linked thread's details come from `peerLinks.subscribeThread` on the same WebSocket. Its answers, interrupts, snooze and settle go through `t3_pending_request`, `t3_thread_interrupt` and `t3_thread_organize` with its `environmentId`. T3 refuses these for threads that run with more access than that session's `approval-required` limit, and it has no way to approve a linked thread's permission request, so those are done in T3 Code.
- Usage limits come from `~/.t3/caches/<provider>.json`.
- Clicking a thread opens `t3code://threads/<environment-id>/<thread-id>`, with the linked machine's environment id for its threads.

Set `T3CODE_HOME` to use a different T3 data directory.

### Syncing from boring.notch

The upstream `cicd.yml`, `base_ref_check.yml` and `base_ref_check_comment.yml` workflows were removed on purpose. If an upstream merge hits a modify/delete conflict on them, resolve it with `git rm`.

## Localizations

Please submit all translations to [Crowdin](https://crowdin.com/project/boring-notch). New strings added to the `dev` branch from code changes will sync automatically to Crowdin, and Crowdin will automatically open a new PR with translations to allow us to integrate them.

## Contributing Code

### Before You Start

- **Check existing issues**: Before creating a new issue or starting work, search existing issues to avoid duplicates.
- **Discuss major changes**: For significant features or major changes, please open an issue first to discuss your approach with maintainers and the community.
<!-- - **Review the code style**: Familiarize yourself with our code style guidelines below to ensure consistency. -->

> [!IMPORTANT]
> All code contributions must be based on the `dev` branch, not `main`. Documentation changes should be based on `main` instead.

### Setting Up Your Environment

1. **Fork the repository**: Click the "Fork" button at the top of the repository page to create your own copy.

2. **Clone your fork**:
   ```bash
   git clone https://github.com/{your-username}/boring.notch.git
   cd boring.notch
   ```
   Replace `{your-username}` with your GitHub username.

3. **Switch to the `dev` branch**:
   ```bash
   git checkout dev
   ```
   All code contributions must be based on the `dev` branch, not `main`. Documentation changes should be based on `main` instead.

5. **Create a new feature branch**:
   ```bash
   git checkout -b feature/{your-feature-name}
   ```
   Replace `{your-feature-name}` with a descriptive name. Use lowercase letters, numbers, and hyphens only (e.g., `feature/add-dark-mode` or `fix/notification-crash`).

### Making Changes

1. **Make your changes**: Implement your feature or bug fix. Write clean, well-documented code <!-- following the project's style guidelines. -->

2. **Test your changes**: Ensure your changes work as expected and don't break existing functionality.

3. **Commit your changes**:
   ```bash
   git add .
   git commit -m "Add descriptive commit message"
   ```
   Write clear, concise commit messages that explain what your changes do and why.

4. **Keep your branch up to date**:
   Regularly sync your branch with the latest changes from the `dev` branch to avoid conflicts.

5. **Push to your fork**:
   ```bash
   git push origin feature/{your-feature-name}
   ```

### Pull Requests

1. **Create a pull request**: Go to the original repository and click "New Pull Request." Select your feature branch and set the base branch to `dev`.

2. **Write a detailed description**: Your PR should include:
   - A clear title summarizing the changes
   - A detailed description of what was changed and why
   - Reference to any related issues (e.g., "Fixes #123" or "Relates to #456")
   - Screenshots or screen recordings for UI changes

3. **Respond to feedback**: Maintainers may request changes.

4. **Be patient**: Reviews take time. Maintainers will get to your PR as soon as they can.

<!-- ## Code Style Guidelines

- Follow the existing code style and conventions used in the project
- Write clear, self-documenting code with meaningful variable and function names
- Add comments for complex logic or non-obvious implementations
- Ensure your code is properly formatted before committing
- Remove any debugging code, console logs, or commented-out code before submitting -->

## Reporting Bugs

When reporting bugs, please include:

- A clear, descriptive title
- Steps to reproduce the issue
- Expected behavior vs. actual behavior
- Screenshots or error messages if applicable
- Your environment details (OS version, app version, etc.)

## Feature Requests

Feature requests are welcome! Please:

- Check if the feature has already been requested
- Clearly describe the feature and its use case
- Explain why this feature would be valuable to users
- Be open to discussion and alternative approaches

## Getting Help

If you need help or have questions:

- Check the project documentation
- Search existing issues for similar questions
- Open a new issue with the "question" label
- Join our [community Discord server](https://discord.com/servers/boring-notch-1269588937320566815)

## Cutting a release

T3 Isle ships through GitHub Releases only. There is no nightly channel and no in-app updater.

1. Make sure `main` has what you want to ship and its checks are green.
2. Tag that commit and push the tag:
   ```bash
   git fetch origin
   git tag v0.2.0 origin/main
   git push origin v0.2.0
   ```
3. The **T3 Isle release** workflow builds the app with the tag's version (`0.2.0`), packages `T3-Isle.dmg`, and publishes a GitHub Release with the DMG and generated notes.

Tags must look like `vX.Y.Z`. Any other `v*` tag fails the build, and no release is created.

To build a test DMG without releasing, open the workflow in the Actions tab, click **Run workflow**, and download `T3-Isle.dmg` from the run's artifacts. Pull requests that change the workflow or `Configuration/dmg/` build one the same way.

Release builds are signed with a stable self-signed certificate but not notarized, so macOS blocks the first launch until the user clicks **Open Anyway** in System Settings → Privacy & Security. Developer ID signing and notarization need a paid Apple Developer account and are not set up yet.

---

Thank you for contributing to Boring Notch! Your efforts help make this project better for everyone. 🎉
