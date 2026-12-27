# CarPlay Lyrics

Time-synced lyrics for Spotify on the CarPlay widget page. Personal project: sideloaded with a free Apple ID, built in the cloud, no Mac needed.

- **CarPlay widget (main feature):** title, current line and next line, on a transparent background.
- **Live Activity (bonus):** the same card on the CarPlay Dashboard, Lock Screen and Dynamic Island. Whether your car shows it next to a third-party navigation app is up to iOS. The widget does not depend on it.
- Lyrics come from [LRCLIB](https://lrclib.net). No backend, no push, no CarPlay entitlement, no Client Secret.

> **What is proven:** it builds, and the automated tests pass. **What is not:** how fast CarPlay moves the lines in a real car. Apple does not promise updates every few seconds. See [docs/DEVICE_TESTS.md](docs/DEVICE_TESTS.md).

## 1. Install from Windows

1. Install [Sideloadly](https://sideloadly.io). It needs the iTunes and iCloud versions from Apple's website, not from the Microsoft Store.
2. Download `CarPlayLyrics-FreeSigning.ipa` from the [latest release](https://github.com/Masterfloh/carplay-lyrics/releases/latest).
3. Connect the iPhone by USB, drop the IPA into Sideloadly, enter your Apple ID and press **Start**. Keep the advanced options at their defaults. In particular, do **not** remove app extensions: the widget is one.
4. On the iPhone, turn on **Settings › Privacy & Security › Developer Mode** (it restarts), then trust your Apple ID under **Settings › General › VPN & Device Management**.
5. Open the app, go to **Diagnostics** and tap **Run Self-Test**.

`CarPlayLyrics-AppGroups.ipa` is the same app with one more way to share data between app and widget. Try it only if the self-test reports a problem with sharing.

A free Apple ID allows three sideloaded apps at a time and ten new App IDs per week. This app uses two App IDs.

### Every 7 days

Apps signed with a free Apple ID stop opening after seven days. Install the same IPA again with the same Apple ID, without deleting the app first: login and settings stay. Sideloadly can also refresh it automatically over Wi-Fi while your PC is running.

## 2. Connect Spotify

Follow [docs/SPOTIFY_SETUP.md](docs/SPOTIFY_SETUP.md) once. In short: create an app in the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard), add the redirect URI `carplay-lyrics-auth://callback`, then paste the **Client ID** into the app's Settings and tap **Connect Spotify**. The Client Secret is never needed. Do not enter it anywhere.

## 3. Add the widget in CarPlay

1. Add the **Lyrics** widget to your iPhone's Home Screen once. This makes sure iOS knows it, and lets you check it at home.
2. Connect to CarPlay once, then open **Settings › General › CarPlay › your car › Widgets** on the iPhone and add **Lyrics**. The wording can differ slightly between iOS versions.
3. In the car, swipe to the leftmost CarPlay page.

The arrow in the widget's corner fetches the current song. It also works when the app is not running.

## 4. Start and stop automatically

In the **Shortcuts** app, open **Automation** and create two automations. Choose **Run Immediately** for both.

| When | Action |
| --- | --- |
| CarPlay **connects** | Start Lyrics (CarPlay Lyrics) |
| CarPlay **disconnects** | Stop Lyrics (CarPlay Lyrics) |

Without them, opening the app also starts a session. A session ends 20 seconds after CarPlay audio disconnects, or after 10 minutes without music. Do not swipe the app away in the app switcher: iOS then stops it completely.

## If something is off

| You see | Do this |
| --- | --- |
| Lyrics too early or too late everywhere | Settings › **Lyrics offset**. Negative values show lyrics later. |
| Only the widget is late | Diagnostics › **Widget runs early by** |
| The widget skips lines or stands still | Diagnostics › raise **Minimum line duration** to 3, then 5 seconds |
| "Open Diagnostics on iPhone" on the widget | Run the self-test. If sharing fails, use **Create Pairing Code** in Diagnostics. |
| "Connect Spotify on iPhone" | The login expired or was revoked. Connect again in Settings. |
| "No synced lyrics" | LRCLIB has only plain text for this song. The app does not invent timings. |
| "Spotify limit reached" | Spotify asked the app to wait. Diagnostics shows until when. It continues by itself. |
| "Offline" | No connection. The lines keep running on the phone's clock until the song ends. |

**Copy Report** in Diagnostics collects everything needed to analyse a problem. It contains no login data.

## Development

Everything runs on GitHub Actions; see [`.github/workflows/ios.yml`](.github/workflows/ios.yml). The shared logic also builds on Linux and in WSL:

```sh
swift test                                    # logic tests and three simulated drives
EXTRA_DRIVES=300 swift test --filter Drive    # many more drives, all with fixed seeds
```

| Folder | Content |
| --- | --- |
| `Sources/LyricsCore` | All logic without UI: parser, clock, timelines, Spotify, LRCLIB, session engine |
| `Sources/LyricsApp` | iPhone app, Shortcuts actions, silent audio, self-test |
| `Sources/LyricsWidgets` | Widget and Live Activity |
| `Sources/SharedUI`, `Sources/SharedPlatform` | The lyrics card; storage shared by app and widget |

More: [research](docs/RESEARCH.md) · [decisions](docs/DECISIONS.md) · [test report](docs/TEST_REPORT.md) · [device tests](docs/DEVICE_TESTS.md) · [progress](docs/PROGRESS.md)

MIT license. Not affiliated with Spotify, Apple or LRCLIB.
