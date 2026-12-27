# Progress

## Current state — 2026-12-27

- User approved: English throughout, MIT, public `carplay-lyrics`, zero spend.
- Workspace was empty. Portable GitHub CLI installed and checksum checked at `%LOCALAPPDATA%\CarPlayLyrics\tools\gh\bin\gh.exe`.
- Authentication completed through a fresh device login. `gh api user` confirmed Masterfloh (75501076). Inspected public `Masterfloh/carplay-lyrics`: empty, no existing work. Initialized and pushed scaffold commit f58cd32.
- Phase 0 research complete; Spotify setup guide delivered. User created a Personal-tier application. No Client Secret is used or stored.
- Swift 6.2.3 installed under WSL Ubuntu at `/opt/carplay-swift/usr/bin/swift`. Five initial core tests pass, including 600 seeded parser inputs. iOS build/snapshots/IPA remain pending CI.
- Risk-first scaffold includes demo mode, timeline, widgets/activity, Shortcuts intents, shared-storage probes, silent audio, self-test and workflow. Real API/session integration follows next.
- First CI run 52138472191 failed iOS compilation because LiveController lacked an explicit Foundation import; fixed. Linux fast tests passed in CI. No IPA yet.
- Core expanded to 21 passing local tests: timing, matching, OAuth callbacks, token rotation, API errors, storage/cache. Duplicate timestamps regression was observed failing (A / B / B), then fixed to deduplicate (A / B).
- Added real Spotify/lyrics session engine, native PKCE login, provider-side fetching with stale-write checks. Awaiting iOS compilation of these additions.

## Resume instructions

1. Read this file, DECISIONS.md, RESEARCH.md and git status before editing.
2. Recheck GitHub authentication. Inspect remote `carplay-lyrics` before creating/pushing; preserve existing work.
3. Complete primary-source and reference-project research before app code.
4. Follow requested risk-first implementation, core/integration tests, UI/automation, hardening, releases.
5. Keep measured results separate from intended CI checks and physical-device tests.

## Blocking conditions

- No current account blocker. iOS compilation must run on GitHub macOS; Windows/WSL can test shared logic only.
