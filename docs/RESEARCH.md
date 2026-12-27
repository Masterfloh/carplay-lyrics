# Platform research

Checked **2026-12-27**. Status labels: **Documented** = primary documentation/source; **Reported** = a project author's implementation or experience, not independently verified; **Assumption** = engineering choice requiring measurement. Sources can change. No physical iPhone or CarPlay testing has occurred.

## 1. CarPlay widgets

**Documented:** CarPlay exposes `systemSmall` in full-color rendering, scales it, and removes its container background. Use `containerBackground(for: .widget)` and allow removal; do not paint an opaque rectangle behind the contents. Handle accented and vibrant modes for other widget contexts. Buttons work on touchscreen vehicles; tapping the whole widget cannot launch a non-CarPlay app. No CarPlay entitlement is needed for widgets or Live Activities. [Apple StandBy/CarPlay support](https://developer.apple.com/documentation/widgetkit/adding-standby-and-carplay-support-to-your-widget), [WWDC25 widgets](https://developer.apple.com/videos/play/wwdc2025/278/).

**Documented:** WWDC26 describes iOS 27 changes to video, voice, media templates and navigation panels, while continuing widgets/Live Activities from any app. It does not establish a new guarantee for lyric-rate timelines. Keep deployment at 26.0; do not use CarPlay templates. [WWDC26 CarPlay](https://developer.apple.com/videos/play/wwdc2026/212/).

## 2. Timeline cadence and budgets

**Documented:** Common reload budgets are 40–70 per day; the window is adaptive, not necessarily midnight-to-midnight. Foreground, active audio/navigation, current Now Playing and user-intent cases can be exempt. An exemption is not an exact rendering guarantee. Apple recommends entries about five minutes apart and can coalesce reloads. [Keeping a widget up to date](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date).

**Reported:** A developer testing one-second entries saw the widget change every two seconds at best, and no updates at all with more than about 400 entries. [Forum thread 733081](https://developer.apple.com/forums/thread/733081). The car-lyrics project independently states "about 2 s apart at best" and that CarPlay switches entries late, so it runs its CarPlay widget early. [Source](https://github.com/ispa21/car-lyrics/blob/main/docs/DEVELOPMENT.md). Other threads report much slower updates, so results vary by iOS version and situation.

**Assumption:** A two-second default minimum line interval and a bounded 200-entry timeline are experimental limits based on these reports, not documented safe limits. The user can adjust the interval. Lines that follow more quickly are merged into one entry instead of being dropped. Cap by scheduling another provider request before the omitted boundary. End-of-track clears old lyrics and requests a new timeline. The system can delay that request. Per-line widget refresh calls would worsen budget pressure and are not used.

## 3. Live Activities and Dashboard

**Documented:** `.supplementalActivityFamilies([.small, .medium])` and `activityFamily` supply a custom CarPlay/Watch layout. Otherwise compact Dynamic Island views are reused. The system chooses presentation; there is no public API to pin a tile beside a particular navigation app. [Custom activity views](https://developer.apple.com/documentation/activitykit/creating-custom-views-for-live-activities), [CarPlay overview](https://developer.apple.com/carplay/).

**Documented:** Maximum activity life is eight hours, with up to four additional Lock Screen hours. State plus attributes must stay below 4 KB. Activities cannot network themselves; local updates require app execution. Frequent-update configuration does not keep a process alive. [ActivityKit guide](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities).

**Reported:** A reviewer could not get any Live Activity to appear in CarPlay after the release of iOS 26. [MacStories](https://www.macstories.net/stories/carplay-in-ios-26-the-macstories-review/). Buttons in Live Activities do nothing in CarPlay.

**Assumption:** Blitzer.de Pro coexisting with this tile is unverified. Missing tile, denied authorization, dismissal and expiry must leave the widget untouched. Do not silently recreate a user-dismissed activity; explicit Start can try again.

## 4. Starting from background

**Documented:** `LiveActivityIntent` permits requesting an activity in its `perform()` method while launching the app process without foreground UI. `AudioPlaybackIntent` identifies an intent that changes audio playback and avoids interfering system dialogue. [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent), [AudioPlaybackIntent](https://developer.apple.com/documentation/appintents/audioplaybackintent).

**Assumption:** Start adopts both protocols; actual locked-phone Shortcuts execution and audio activation need device testing. CarPlay connect/disconnect automations are the reliable user-configurable trigger. Audio-route notifications are an additional stop hint, not proof of wireless CarPlay connectivity. No location permission or fake navigation session is introduced.

## 5. Background survival

**Documented:** `.playback` plus `UIBackgroundModes=audio` supports audio while locked; `.mixWithOthers` avoids interrupting other sessions. Interruption and route callbacks still apply. [Playback category](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback), [Mixing](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/mixwithothers).

**Reported:** Comparable apps use silent players/engines and recovery loops. This is not a supported unlimited-execution guarantee for silence. Apple DTS explains that ordinary timers stop on suspension and testing under a debugger is misleading. [DTS discussion](https://developer.apple.com/forums/thread/132078).

**Assumption:** Use genuinely zero PCM, not an audible or infrasonic signal, only during a user-started session. Never set Now Playing or remote-control handlers, never duck, and wait at least 30 seconds before retrying activation during an interruption (iOS does not always announce its end). Stop after ten minutes without confirmed playback, on Stop intent, or observed CarPlay route removal. Alternatives (foreground operation and precomputed widget timelines) remain available. BG refresh is opportunistic, not a second-scale replacement. Force quit, resource pressure, calls, Siri and OS policy can stop execution.

## 6. Sideloadly, signing and sharing

**Documented:** Sideloadly supports extensions, bundle-ID changes and free-account signing; free profiles expire after seven days. Its public page does not specify a stable algorithm for every App Group/Keychain entitlement rewrite. [Sideloadly](https://sideloadly.io/), [Apple personal teams](https://developer.apple.com/help/account/basics/about-your-developer-account).

**Documented:** App Groups require registered groups and matching membership. A non-nil UserDefaults suite alone does not establish cross-process access. [Apple App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups).

**Documented:** Free accounts are limited to three sideloaded apps and ten App IDs per seven days; this app needs two App IDs. [Sideloadly FAQ](https://sideloadly.io/faq.html). The FAQ says nothing about App Groups or Keychain groups.

**Reported:** The signing profile of a free Apple ID allows any Keychain group of the team (`TEAMID.*`), but not App Groups in every tool. [car-lyrics developer notes](https://github.com/ispa21/car-lyrics/blob/main/docs/DEVELOPMENT.md). That project signs with Xcode, so Sideloadly's behavior remains to be measured.

**Reported:** `ispa21/car-lyrics` uses a shared Keychain fallback because free signing cannot be assumed to provide App Groups. `hayds-lyrics` inspects ALTAppGroups, which is not a guarantee of Sideloadly behavior.

**Assumption:** Try group candidates from metadata/provisioning information and verify file read/write. Use a shared Keychain item as fallback, with runtime team-prefix discovery and explicit probe failures. Tokens always remain in Keychain. The extension independently fetches current playback when a valid shared access token is available; the app owns token refresh to avoid cross-process rotation races, and the extension renews only if the app has been silent for 90 seconds. If all sharing is stripped, show an actionable error and an independently configurable widget demo, and let the user paste a pairing code with a separate login; never claim that independent networking magically supplies missing credentials.

**Assumption:** Preserve intended entitlements through target-specific ad-hoc signatures before packaging. Ad-hoc signing does not grant capabilities or make an IPA installable without Sideloadly provisioning. Verify the input IPA and require post-signing device self-test. Produce a free-signing variant without App Groups as well as an App Group variant so unsupported groups cannot be the only installation path.

## 7. Spotify

**Documented:** Native custom redirect schemes are currently accepted; use exact `carplay-lyrics-auth://callback`, independently of bundle IDs. PKCE requires no Client Secret. Tokens expire typically after 3600 seconds; use `expires_in`, retain the old refresh token when omitted, replace it when returned, and retry a 401 only once after refresh. [Redirects](https://developer.spotify.com/personal/documentation/web-api/concepts/redirect_uri), [PKCE](https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow), [Tokens](https://developer.spotify.com/personal/documentation/web-api/concepts/access-token), [Refresh](https://developer.spotify.com/personal/documentation/web-api/concepts/refresh-tokens).

**Documented:** December 2026 renamed Development Mode to Personal, included with Premium and supporting up to five users. Actual account eligibility must be checked in the Dashboard. [December update](https://developer.spotify.com/personal/blog/2026-12-08-updates-to-spotify-for-developers).

**Documented:** Current Personal quota bucket sizes are unpublished. Both rate and quota limits use 429/Retry-After; `QUOTA_EXCEEDED` must not trigger immediate automatic retries. [Rate/quota documentation](https://developer.spotify.com/personal/documentation/web-api/concepts/rate-limits-personal).

**Documented:** App Remote needs Spotify installed and a physical device; its lifecycle guidance disconnects while inactive and uses app switching. Web API is simpler, read-only, supports another playback device, and needs connectivity. It cannot observe offline seeks/skips. [iOS SDK lifecycle](https://developer.spotify.com/personal/documentation/ios/concepts/application-lifecycle), [iOS SDK](https://developer.spotify.com/personal/documentation/ios).

**Documented:** Episodes are only reported if the request contains `additional_types=episode`; otherwise `item` is null while `currently_playing_type` says "episode". [Reference](https://developer.spotify.com/personal/documentation/web-api/reference/get-the-users-currently-playing-track).

**Assumption:** Poll every 2.5 seconds while playing, 6 seconds paused and right after a song's predicted end, with growing delays on failures, honoring server deadlines across all requests. A quota error remains visible. Retained playback in a tunnel is explicitly estimated and expires at predicted track end.

## 8. LRCLIB

**Documented:** Anonymous `/api/get` accepts track/artist and recommended album/duration, with ±2 seconds for precise duration matching. `/api/search` supports structured metadata or `q`; `/api/get/{id}` fetches a selected result. Current docs limit get-duration to 1–3600 seconds. A descriptive User-Agent is required; identified anonymous clients currently get approximately 90 requests/minute/IP, subject to change. Honor 429 and 503 Retry-After; error bodies can be plain text. [LRCLIB API](https://lrclib.net/docs), [plain-text reference](https://lrclib.net/docs.txt).

**Measured 2026-12-27:** A search for the brief's example song returned releases of 204, 227 and 264 seconds with different timings, so the duration decides which record fits. Titles vary in spacing ("U & I" and "U&I").

**Assumption:** Search fallback accepts a small duration tolerance and rejects mismatched live/remix versions. Community records can have missing sync, malformed timestamps, offsets, duplicate timestamps, wrong versions or instrumental flags. Parse defensively, never invent timing from plain lyrics, and cache negative results for six hours rather than forever. Keep a bounded positive cache; no lyrics/audio fixtures from real songs enter git.

## 9. Cloud build

**Documented:** Standard public GitHub-hosted runners are free; larger runners are billed. The `macos-26` image lists Xcode 26 releases with iOS 26 SDKs. Installed versions change. [Runner image](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md), [billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions).

**Assumption:** Inspect `/Applications/Xcode*.app`, query SDKs, choose a stable installed Xcode with iOS SDK >=26 and available matching simulator. Record actual versions in artifacts. A 26 SDK build can run on a newer OS without using 27-only APIs. Do not claim iOS 27 simulator testing unless actually available and run. Build `iphoneos` arm64 without identity, ad-hoc sign embedded targets, package, then verify. Keep artifact retention short and use only standard public runners.

## Reference source and issue comparison

All checked 2026-12-27 using GitHub API trees, selected source files and the first 15 all-state issues. No code copied. Issue absence is not evidence of reliability; this is a bounded issue survey.

| Project / license | Observed approach (Reported) | Caveats / issue evidence |
| --- | --- | --- |
| [CarLyrics](https://github.com/eli-manning/CarLyrics), no license detected | Mixed audio engine, per-line timeline, provider-side Spotify fetch | No issues returned; no reuse without license. Silent engine restart is a hypothesis, not proof. |
| [hayds-lyrics](https://github.com/hayzen1027/hayds-lyrics), MIT | Sub-audible AVQueuePlayer loop, per-line entries, ALTAppGroups or fixed group | No issues returned. Defaults fallback can hide lack of sharing; avoid copying that assumption. |
| [lyrics-drive](https://github.com/1160848717ch-netizen/lyrics-drive), MIT | README describes location keepalive, shared Keychain, cached precomputed lyrics and provider race protections | Tree exposed README/license but no Swift source in surveyed revision. README reports inactive Spotify/empty results still need physical retesting. No issues returned. Location approach is outside this app's design. |
| [car-lyrics](https://github.com/ispa21/car-lyrics), MIT | Silent AVAudioPlayer, shared Keychain, CarPlay line timelines with `.never`; home-widget clock-hand rendering | No issues returned. Avoid clock-hand tricks and permanent `.never` end-of-track behavior. Source's free-signing claim needs device proof. |
| [lyricar](https://github.com/noluyorAbi/lyricar), Apache-2.0 | Background keepalive, bounded timelines and shared snapshot bridge; also includes entitled CarPlay templates | Do not reuse entitled paths. [Issue 2](https://github.com/noluyorAbi/lyricar/issues/2) reports German SpringBoard selectors breaking English simulator tours; use app accessibility IDs. Other returned issues request documentation/Apple Music, not evidence that car behavior passed. |

Key source paths: `CarLyrics/BackgroundKeepAlive.swift`, `CarLyricsWidget/LyricsWidget.swift`; `ios/Shared/SharedStore.swift`, `ios/CarPlayLyricsWidget/CarPlayLyricsWidget.swift`; `App/SilentAudio.swift`, `Shared/WidgetSnapshot.swift`, `Widget/LyricsWidget.swift`; `Lyricar/Services/WidgetBridge.swift`, `LyricarWidgets/LyricWidgets.swift`. Repository links above resolve these paths. Background and signing remain device risks even where implementations agree.
