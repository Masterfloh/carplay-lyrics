# Test report

Version 1.0.0, build 14, commit `6138d98`, tested on 2026-12-27.

| Level | State |
| --- | --- |
| It builds for iPhone (arm64, Release) | Yes, warnings count as errors |
| Automated tests pass | Yes, 92 of 92, three complete runs in a row |
| Confirmed on an iPhone or in a car | **No, nothing yet.** See [DEVICE_TESTS.md](DEVICE_TESTS.md) |

All results below come from the [thorough run](https://github.com/Masterfloh/carplay-lyrics/actions/runs/52152302857): Xcode 26.6, iOS SDK 26.5, simulator iPhone Air with iOS 26.5.

## Results

| Check | Result |
| --- | --- |
| Unit and integration tests (75) | Passed 3 of 3 times on the simulator, also on Linux |
| Rendering and storage tests (11) | Passed 3 of 3 times |
| UI tests (6) | Passed 3 of 3 times |
| Address Sanitizer, `LyricsCore` tests | Passed, no findings |
| Thread Sanitizer, `LyricsCore` tests | Passed, no findings |
| Static analysis (`xcodebuild analyze`) | Passed |
| Simulated drives, 303 fixed seeds | Passed |
| Line coverage of `LyricsCore` | 96.0 % on the simulator, 95.0 % on Linux. The workflow fails below 90 % |
| Line coverage of the app | 89 % |
| Both IPAs | Verified by the workflow and again on a PC after downloading |

## What the tests cover

- **Unit tests:** LRC formats, broken and random input, Unicode; clock with delay, drift, seeks, repeats and late answers; exact entry times, merged lines, entry limit; matching of remixes, live versions, features and remasters; settings, cache, tokens; finding renamed App Groups and Keychain groups.
- **Integration tests against fake servers:** login, renewal and rotation of tokens; HTTP 400, 401, 403, 404, 429, 500 and 503; broken data, no network and its return; ads, podcasts, local files, private sessions, nothing playing; the widget fetching for itself and with a pairing code.
- **Simulated drives:** up to 3 hours and 45 songs per seed in one-second steps, with skips, pauses, seeks, tunnels and phone calls. Whenever a step can be judged, both the app's line and the line from the widget's schedule must match the song. For 20 seconds after each disturbance, and in tunnels and calls, nothing is judged. That leaves 1.55 million of 2.85 million steps (54 %). Rate limits, number of reloads and memory are checked too.
- **UI tests:** first launch, demo, settings after a restart, login with a fake server, wrong Client ID, self-test and report.
- **Rendered cards:** all layouts and states, light, dark and on a bright wallpaper, ten kinds of text. All overview images were looked at by eye.
- **IPA:** arm64, exactly one widget extension, matching bundle IDs and versions, iPhone only, intended entitlements, no CarPlay or push entitlements, no test code, no Client ID.

## Review rounds

**Round 1** found, among others: LRCLIB errors slowed down Spotify requests; slow clock drift never reached the widget; fast lines were dropped; the `[offset:]` sign was inverted; a single bad search result spoiled all others; one malformed answer after a tunnel caused two minutes without updates (found by a simulated drive); a session cut off by iOS left its Live Activity behind.

**Looking at the images** showed that title and next line pushed the current line out of low cards, that very long lines lost their end, and that text after a very long word disappeared.

**Round 2** found: phone calls could end the session; a Spotify limit looked like an endless search; ten minutes without an answer from Spotify ended the session although music played; the clock stood still while the phone slept.

**Round 3** found nothing serious, only two small points: a full disk hid lyrics that had just been found, and a session without a valid login was kept alive by any audio. Both are fixed.

Bugs in the logic have a regression test. Three fixes have none, because no simulator can reproduce them or the check is part of packaging: the clock during sleep, cleaning up after iOS ended the app, and the iPhone-only setting (checked in every IPA).

**Two unstable tests:** the self-test check looked for a "Copied" message that vanished after two seconds. The confirmation now stays on screen. And in one run the simulator did not deliver a screenshot in time, on an overloaded machine. The automatic video recording of all UI tests is now off. No test was removed or repeated until it passed.

## What could not be tested

1. **Whether CarPlay moves the lines in time.** Apple promises no updates every few seconds. This is the biggest open question.
2. **Whether the Live Activity appears on the Dashboard** next to Blitzer.de Pro. The app handles both outcomes, and the widget does not depend on it.
3. **Installing with Sideloadly**, and which way of sharing data survives re-signing. The IPA itself has never been started: the simulator runs a separate debug build.
4. **Whether iOS lets the app run** next to Spotify with a locked phone, and recovery after real calls, Siri and navigation prompts.
5. **Starting through Shortcuts** when CarPlay connects.
6. **The real Spotify login and account limits.** Tests use a fake server, and Spotify does not publish the limits.
7. **iOS 27.** The build machines have iOS 26.5.
8. **The widget inside WidgetKit.** Tests render the same view and check the same schedule, but no simulator placed the widget on a Home Screen.
9. **Battery use, and readability in the car** by day and night.

The sanitizers covered the shared logic, not the app's user interface.
