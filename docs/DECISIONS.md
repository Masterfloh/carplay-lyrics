# Decisions

## 2026-12-27: setup

- English UI and documentation, MIT license, public repository. Confirmed by the user.
- Redirect URI `carplay-lyrics-auth://callback`. Spotify documents custom schemes for native apps, and the scheme does not depend on the bundle ID, which Sideloadly may rewrite.
- Simulator results are never presented as proof for CarPlay.

## 2026-12-27: widget

- **Minimum line duration defaults to 2 seconds, not 5.** Apple recommends minutes between entries and promises nothing below. Two independent reports (developer forum thread 733081 and the car-lyrics project) both observed about 2 seconds as the practical floor. With 5 seconds, most songs would show merged cards all the time. It is adjustable from 1 to 10 seconds in Diagnostics.
- **Lines closer together are merged ("A / B"), never dropped.** The first change after a reload is exempt, so a seek is not shown late.
- **At most 200 entries per timeline.** One forum report saw updates stop above about 400.
- **"Widget runs early by"** is a separate setting, because the car-lyrics project reports that CarPlay switches entries late. It defaults to 0 until the car test shows a delay.
- **The Medium layout also shows a small title.** The brief lists "current and next line" for Medium, but its main goal and its drawing include the title. Big shows the current line only.
- **White text with a soft shadow when the background is removed.** The system's primary color can turn black in light mode, which is unreadable on many wallpapers.
- **Text is measured word by word** (`TextFitter`): two rows while large, more rows at smaller sizes, never below 14 points, and "…" only after a whole word.
- **The current line outranks everything else on the card.** On a low Dashboard tile the title and the next line left only a few words of it. Now they give way until it is complete. Details in [DESIGN.md](../DESIGN.md).

## 2026-12-27: session

- **Playback and lyrics are fetched independently.** A slow or failing LRCLIB must not delay noticing a pause, and its rate limit must not slow Spotify requests.
- **One lost request changes nothing on screen.** "Offline" appears after three failures in a row. Every visible change costs a widget reload.
- **The widget is reloaded when its schedule is off by more than 0.7 s**, measured against what the widget was given. Comparing only with the previous poll let slow drift add up unnoticed.
- **Reported positions are smoothed.** Differences below 0.5 s are applied gradually, because network jitter otherwise makes lines flicker back and forth.
- **CarPlay counts as disconnected after 20 seconds without its audio route.** Wireless CarPlay drops the route briefly.
- **Calls never end a session.** During an interruption, and while iOS has suspended the app, neither the 20 seconds nor the 10 idle minutes count. The car's route is also checked regularly, because iOS does not announce every change after a call.
- **A long Spotify limit is named on the card** once the known lyrics are over. Before, it looked like an endless search.
- **Silent audio instead of location.** Some comparable apps also use location to stay alive. That costs battery and a permission, and it is only worth adding if device test 2 shows gaps.
- **Web API instead of App Remote.** App Remote reacts faster, but it needs the Spotify app connected in the foreground first and disconnects in the background. The Web API works unattended with a locked phone.
- Positive `[offset:]` tags in LRC files show lyrics sooner. That is the common convention, although the format has no formal standard.

## 2026-12-27: sharing between app and widget

Three levels, tried in this order. The self-test reports which one works:

1. App Group folder, if re-signing kept it.
2. Shared Keychain group. Profiles of free Apple IDs allow any group of the own team.
3. **Pairing code:** the user pastes a code into the widget's options, and the widget fetches everything itself. The code contains a *second* Spotify login, because Spotify replaces refresh tokens on use, so app and widget would lock each other out with a common one. The app can still tell the widget to reload.

The widget renews the shared login only if the app has been silent for 90 seconds, for the same reason.

The release contains two IPAs. `FreeSigning` asks for no App Group, so an account that cannot register one can still install it. `AppGroups` adds it.
