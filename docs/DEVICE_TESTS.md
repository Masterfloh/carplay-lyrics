# Device tests

These need your iPhone or your car, so nobody has run them yet. They are ordered by importance. After each session, tap **Diagnostics › Copy Report** and send the report with your notes.

Never change settings while driving. All car tests are for a parked car.

## At home (about 30 minutes)

### 1. Install and self-test

1. Install `CarPlayLyrics-FreeSigning.ipa` with Sideloadly (see the README). Add the **Lyrics** widget to the Home Screen.
2. Open the app › **Diagnostics** › **Run Self-Test**.

**Expected:** Keychain, Background audio, Live Activity, Network and LRCLIB, and Widget show a green check. App Group may say "not available": that is fine as long as Widget passes. Spotify says "Not connected yet".

**If not:**
- *Installation fails:* note Sideloadly's exact message.
- *Widget fails twice:* re-signing broke the sharing. Install `CarPlayLyrics-AppGroups.ipa` over it and repeat. If it still fails, connect Spotify and use **Create Pairing Code**.
- *Keychain fails:* the login cannot be saved. Send the report.

### 2. Demo with a locked phone

1. Play music in Spotify, then tap **Start Demo** in the app. Lock the phone for 10 minutes.
2. Look at the Lock Screen now and then. Afterwards, open **Diagnostics › Background**.

**Expected:** Spotify never pauses or gets quieter, and the Lock Screen still controls Spotify. The demo line changes every 6 seconds. Background shows 0 gaps.

**If not:** Gaps mean that iOS suspends the app. The widget should still move, because its schedule is made in advance; only pauses and skips are then noticed late. If Spotify is disturbed, turn off **Keep running in the background** and report it.

### 3. Real songs

1. Connect Spotify in Settings. Play three songs with lyrics.
2. Compare the app with the music. Then skip, pause for 20 seconds, resume, and jump within a song.

**Expected:** Lines match within about half a second. A skip or jump is followed within about 4 seconds, a resume within about 7.

**If not:** A constant shift is what **Lyrics offset** is for. A 403 message means your account is not allowed in the Spotify Dashboard. "Rate limited" with a long wait means Spotify's personal quota is too small for checking every 2.5 seconds: send the report.

## In the car, parked (about 20 minutes)

### 4. Widget in the car

1. Add the Lyrics widget under **Settings › General › CarPlay › your car › Widgets**.
2. Start the demo, open the widget page and watch for 2 minutes. Count: the demo has a new line every 6 seconds.
3. Then play a real song.

**Expected:** Each numbered demo line appears, at most 1–2 seconds late.

**If not:**
- *Lines are skipped or it stands still:* iOS drops timeline entries. Set **Minimum line duration** to 3, then 5 seconds and try again.
- *All lines appear, but late:* raise **Widget runs early by** by the delay you see.
- *It only changes with the song:* CarPlay does not advance timelines fast enough in this car. No setting fixes that; the Live Activity is then the better display.
- Also check that the text is easy to read on your wallpaper, in day and night mode, and that the refresh arrow reacts to touch.

### 5. Dashboard tile

Open the CarPlay Dashboard with Blitzer.de Pro while a session runs. **This has never been tested, and both results are fine.**

**Expected:** either a lyrics tile next to the map, or no tile. In both cases the widget from test 4 must keep working. If a tile appears, note whether its lines move and whether it covers anything you need. You can turn it off with **Settings › Live Activity**.

### 6. Automations

1. Create both automations from the README. Lock the phone.
2. Switch the car off and on again, or disconnect and reconnect CarPlay. Play a song without touching the phone.

**Expected:** Lyrics start within about 10 seconds of the music, and the session ends after disconnecting.

**If not:** If nothing starts, check that the automation is set to **Run Immediately**, then open the app once after connecting: it starts by itself. If the widget works but no Live Activity appears, iOS refused to start it in the background; that affects only the bonus tile.

## On a normal drive

### 7. Endurance

Do nothing special for a drive of 30 minutes or more. Afterwards, copy the report.

**Expected:** 0 gaps, lyrics return by themselves after tunnels, calls and navigation prompts, and the phone's battery use looks normal (**Settings › Battery**).
