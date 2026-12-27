# Progress

## Current state — 2026-12-27

- User approved: English throughout, MIT, public `carplay-lyrics`, zero spend.
- Workspace was empty. Portable GitHub CLI installed and checksum checked at `%LOCALAPPDATA%\CarPlayLyrics\tools\gh\bin\gh.exe`.
- Authentication check still reports no GitHub login despite user completing login. No remote repository has been inspected or changed. Remote identity must be obtained using `gh api user --jq .login`; never guess the owner.
- Phase 0 research underway. Spotify setup guide is ready.
- No Swift code, builds, tests, IPA or releases yet.

## Resume instructions

1. Read this file, DECISIONS.md, RESEARCH.md and git status before editing.
2. Recheck GitHub authentication. Inspect remote `carplay-lyrics` before creating/pushing; preserve existing work.
3. Complete primary-source and reference-project research before app code.
4. Follow requested risk-first implementation, core/integration tests, UI/automation, hardening, releases.
5. Keep measured results separate from intended CI checks and physical-device tests.

## Blocking conditions

- GitHub account is not visible to CLI: cloud builds and releases cannot run until authentication is accessible.
- Windows has no Xcode/Swift toolchain currently. iOS compilation must run on GitHub macOS.

