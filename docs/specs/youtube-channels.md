# YouTube on the Mac: the account's one connection

Status: built 2026-12-21 (rules and wiring tested with a fake server; not yet tried against the real server and Google). Owner decision 2026-12-21.

The server holds ONE YouTube connection per Greenroom account (`youtube-server.md` YT1 to YT6). The Mac and the web both show and use it. New connections use the server. An existing 1.16 Mac-only connection remains usable with its saved token and desktop client until a server channel exists.

What YouTube allows (unchanged): a Google token is tied to one channel identity. When a Google account has several channels, Google asks which one, and Connect picks it there. Channels where the person was only added in YouTube Studio usually cannot take uploads from apps; Settings says so under Connect.

## Requirements

**M1. The source of truth.** built
- M1.1 The channels come from `GET /api/connections/youtube/channels` (device token, the same `ServiceClient` as every Mac call). The Mac keeps no list of its own.
- M1.2 Refreshed when a YouTube view appears (Settings page, upload sheet, the guide's step), every 30 s while one is on screen, and right before an upload starts.
- M1.3 A new server connection needs Greenroom sign-in. An existing legacy channel continues to work on this Mac while signed out. Without either connection, the page says YouTube is not connected on this Mac or offers Greenroom sign-in where available.

**M2. Connect.** built
- M2.1 Connect (or Add a channel) does `POST .../connect`, opens the returned address in the default browser, then lists every 3 s for up to 3 minutes until a new channel shows (or a channel that needed reconnecting no longer does).
- M2.2 While it waits, Connect is faded with the reason "Waiting for Google in your browser. Finish there first."
- M2.3 A 409 `own_app_broken` or 503 `greenroom_app_broken` shows the server's words under the button; nothing opens.

**M3. Disconnect and default.** built
- M3.1 Disconnect does `POST .../disconnect {channelId}`; the others stay. The server forgets the channel, so the web shows it gone.
- M3.2 Make default (with two or more usable channels) picks where uploads and automatic uploads start. It is kept on this Mac (`youtubeDefaultChannelID`); a default that is gone falls back to the first usable channel.

**M4. Uploading.** built
- M4.1 The resumable upload code is unchanged. Its access token comes from `POST .../token {channelId}` (device token only), cached per channel until 60 s before `expiresAt`.
- M4.2 410 (`reconnect`) means the sign-in ended: the cache forgets it, the channel is listed again, and the upload stops with "The YouTube connection has ended" and a Reconnect YouTube button. 404 says YouTube is not connected.
- M4.4 A named channel that is not connected is "not connected": upload, rename and delete never use the default instead (account-safety AM1). An upload says which channel is missing and offers Connect YouTube, Choose another channel and Upload in YouTube Studio. No channel id (old records) still means the default.
- M4.3 Rename and Delete on a recorded session use the same tokens. Cues' YouTube search uses the default channel's token.
- M4.4 An upload needs a channel that does not need reconnecting and no problem with the Google app (`readyToUpload`).

**M5. The Google app.** built
- M5.1 The server says which app is in use. Own: "Using your own Google app (…tail)" with Remove. Remove calls `DELETE /api/account/connections/youtube/own-app` and clears this Mac's copy of the fields; the channel connections stay but may need reconnecting.
- M5.2 `own_app_broken`: "Your own Google app no longer works (it was deleted or its secret changed)." with Remove; Connect says "Remove your own Google app first."
- M5.3 `greenroom_app_broken`: "Greenroom's YouTube connection isn't working right now. Try again later." No button.
- M5.4 Not own and nothing wrong: "Use your own Google app…" opens the guide's YouTube step. The Client ID and Secret are pasted there only and saved to the account by the existing vault sync.
- M5.5 A channel with `needsReconnect` shows "Needs to be connected again." and Reconnect (the same as Connect) beside Disconnect.

**M6. Moving off the old Mac-only sign-in.** built
- M6.1 The old tokens are in the Keychain under `youtubeRefreshToken` and `youtubeRefreshToken.<channelID>` (ids from the old saved list `youtubeChannels`).
- M6.2 When the legacy token and channel exist, signing in offers once to "Move YouTube to your account". The person may connect through the server or choose Not now; the old connection stays until the server has a channel.
- M6.3 As soon as the server lists a channel, each old token is revoked at Google (best effort) and deleted, and the old saved keys (`youtubeChannels`, `youtubeChannel`, `youtubeUsesOwnApp`, `youtubeTokenApp`) are removed.
- M6.4 No new desktop sign-in is offered. The legacy refresh code and shared desktop client remain available for old tokens; Release embeds the desktop client secret.

**M7. Words.** built
- M7.1 The upload sheet's button reason is "Connect YouTube first."; failures say "Sign in to Greenroom to connect YouTube", "YouTube isn't connected" or "The YouTube connection has ended", each with its button (`YouTubeErrorRules`).

## Where

Pure and tested: `App/YouTube/YouTubeServerRules.swift` (`Tests/YouTubeServerRulesTests.swift`), `YouTubeErrorRules.swift`, `YouTubeGuideFlowRules.swift`.
Network and state: `App/YouTube/YouTubeConnectionStore.swift` (the `YouTubeServerAPI` seam), `CoordinatorController+YouTube.swift`, `App/Account/ConnectionsStore.swift` (`removeOwnApp`).
Views: `UI/YouTubeAccountViews.swift` (`YouTubeConnectionView`), `YouTubeSettingsTab.swift`, `YouTubeUploadSheet.swift`, `YouTubeGuideStep.swift`. Render: `scripts/render/connections.sh`.

Upgrade rule U1 preserves the 1.16 desktop channel for uploads until the account has a channel; see upgrade-from-1-16.md.
