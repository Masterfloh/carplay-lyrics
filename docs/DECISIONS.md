# Decisions

## 2026-12-27

- English UI and documentation, MIT license, public repository; confirmed by user.
- Use `carplay-lyrics-auth://callback` for PKCE; Spotify's current personal API docs explicitly support custom schemes for native apps. The scheme is independent of rewritten bundle identifiers.
- Second-scale WidgetKit timelines are an experiment. Apple's guidance recommends entries about five minutes apart and does not promise precise display times. Report requested versus observable behavior honestly; a five-second threshold is a tunable experiment, not an Apple guarantee.
- Never treat simulator snapshots as proof that a CarPlay widget or Dashboard tile works in this car.
- Continue locally when GitHub authentication is unavailable. Do not guess the account or create a release in another repository.
