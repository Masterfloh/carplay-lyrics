# Spotify setup — do this while the app is being built

Checked against Spotify's documentation on 2026-12-27. No Mac, payment, Client Secret, or server is required by this app.

1. Open https://developer.spotify.com/dashboard and sign in with the Spotify Premium account you use in the car.
2. Create an application named **CarPlay Lyrics Personal**. Describe it as a personal display of currently playing track information. Select **Web API** if asked which API it uses. You do not need the App Remote SDK.
3. Register this exact redirect URI, including spelling and slashes:

   `carplay-lyrics-auth://callback`

4. Save the settings. If a website field is required, use `https://github.com` until the repository URL is available; it is informational, not the callback.
5. In user/access management, allow the Spotify account you will log in with if your app's access tier requires an allowlist. Follow the Dashboard's current instructions; account eligibility and creation availability are controlled by Spotify.
6. Copy the **Client ID** into your own notes. Do not copy the Client Secret. You will paste the Client ID into the iPhone app's Settings after installation, then tap **Connect Spotify**.
7. Approve only the playback-reading scopes: `user-read-currently-playing` and `user-read-playback-state`.

You can stop after step 5 while development continues. No credential needs to be sent to the developer or committed to GitHub. Demo mode and automated tests require no Spotify account.

If the Dashboard refuses application creation or rejects the custom URI, record the exact message (without credentials). Do not purchase anything. The app will retain demo mode; real account access remains a device/account test. Avoid substituting an unrelated HTTPS callback: the application must receive the authorization response.

## First real playback check

After installing, open Spotify and start a song. Return to CarPlay Lyrics, enter the Client ID, connect, then start a session. Check Diagnostics for a successful Spotify response. A 403 usually points to account/access eligibility; 401 requires reconnecting; 429 means the app must wait for Spotify's Retry-After interval.

## Sources

- Redirect URI rules: https://developer.spotify.com/personal/documentation/web-api/concepts/redirect_uri
- PKCE: https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow
- Dashboard: https://developer.spotify.com/dashboard

