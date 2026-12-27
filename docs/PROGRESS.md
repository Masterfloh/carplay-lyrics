# Progress

For whoever continues this work. Results are in [TEST_REPORT.md](TEST_REPORT.md), reasons in [DECISIONS.md](DECISIONS.md).

## State on 2026-12-27

- All phases of the brief are implemented: research, core logic, Spotify and LRCLIB, widget, Live Activity, automations, self-test, diagnostics, documentation.
- Two complete review rounds changed the code; the findings are listed in the test report.
- Nothing has been confirmed on the iPhone or in the car. The next input is the user's report from [DEVICE_TESTS.md](DEVICE_TESTS.md).

## How to work on it

- Logic tests run on Linux or in WSL with `swift test`. Everything else needs the workflow `.github/workflows/ios.yml`, which starts with every push to `main` except for documentation.
- Before a release, start the workflow by hand with `thorough` on: three complete runs, Address and Thread Sanitizer, 300 more simulated drives.
- The simulator job uploads all rendered cards. Look at them after every change to `Sources/SharedUI`.
- A release is made from the `ipa` artifact of a green run. Set `MARKETING_VERSION` in `project.yml` first.

## If a device test fails

| Result | Next step |
| --- | --- |
| The widget skips lines | Try 3 and 5 s as minimum. If that helps, change `Settings.defaultLineDuration`. |
| The widget only changes with the song | CarPlay does not advance timelines fast enough. Then the Live Activity is the better display. |
| Gaps in the background log | Compare with location updates, which other projects use to stay alive (see RESEARCH.md). |
| Sharing fails with both IPAs | Use the pairing code and look at the groups in the report. |
| Many rate limits | Raise `PollPolicy.playingInterval`. |
