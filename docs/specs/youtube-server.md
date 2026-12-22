# One YouTube connection per account, held by the server

Status: built 2026-12-21 (server and web card; the Mac follows on another branch). Untested against real Google: the probe's answers (`invalid_client` for a deleted client, `invalid_grant` for a good client with a bad token) are Google's documented OAuth errors, not yet seen live. Owner decision 2026-12-21.

Why: the account's saved own Google app was a deleted client, so Connect sent people to Google's "deleted_client" page with no word. The Mac and the web also each kept their own idea of "connected".

Extends `youtube-publish.md` (Y1) and `connections.md`. The Mac calls these routes with its device token (`Authorization: Bearer`), the same way as every other Mac route (`auth.userFor`); the web uses its cookie plus `X-Greenroom: 1` on writes.

**YT1. Status.** `GET /api/connections/youtube/channels` answers `{configured, channels:[{id, name, avatar, since, needsReconnect}], app:{own, clientIdTail}, problem}`.
- YT1.1 `app.own` is true when the client in use is the account's own Google app; `clientIdTail` is `…` plus the last 6 characters of that client id (empty when no client).
- YT1.2 `problem` is `null`, `"own_app_broken"` or `"greenroom_app_broken"`: a health probe of the client in use. The server POSTs Google's token endpoint with `grant_type=refresh_token`, `refresh_token=probe` and that client's id and secret. `invalid_client` (deleted, or wrong id or secret) means broken; `invalid_grant` means the client is fine; anything else, or no answer, reports no problem. Cached in memory per client (id and a hash of the secret) for 10 minutes. No secret is logged or sent to a page.
- YT1.3 The client in use is the account's own app when saved, else Greenroom's (`GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`).

**YT2. Connect.** `POST /api/connections/youtube/connect` answers `{url}` as before (the signed ticket carries the user id, so the browser the Mac opens it in needs no cookie). When `problem` is `own_app_broken` it answers 409 `{error:"own_app_broken", message:"Your own Google app no longer works (it was deleted or its secret changed). Remove it to use Greenroom's, or fix it."}`; `greenroom_app_broken` answers 503 `{error:"greenroom_app_broken", message}`. Opening the connect address anyway shows the same words on a page instead of Google's.
- YT2.1 **Who approved** (2026-12-22, AS2; the same for WorkDrive, `workdrive-sharing.md` W70). The callback stores the channel at once only when this browser is signed in as the ticket's person. Otherwise (another account, or no cookie, which is still fine) nothing is stored and a page asks "Connect this YouTube channel to <name, email>'s Greenroom account?" / "Only continue if this is your account." with Connect and Cancel. They post `POST /api/connections/youtube/confirm {value, cancel?}` (header `X-Greenroom: 1`): `value` is the fresh grant sealed with AES-256-GCM (its own key, bound to the provider and the user), good for 10 minutes and once; the page never holds a token. Answers `{ok, card, kind, next, tab}`; 410 `{error, code:'expired'}`; 503 `{code:'unavailable'}` (the same page may try again). Cancel revokes the grant at Google (best effort).
- YT2.2 **A saved channel is deleted only when Google says the grant is gone** (`invalid_grant`, `invalid_code`). A token that does not open (503 `unavailable`), a client problem or an admin block (409 `reconnect`) keep the row, which works again once the cause is fixed; connecting again replaces it.

**YT3. Remove the own app.** The route that already exists: `DELETE /api/account/connections/youtube/own-app` (or `POST .../youtube/own-app/remove`) answers `{ok:true}` (page: header; Mac: device token). Disconnecting a channel does not remove the own app; removing the own app does not delete channel connections.

**YT4. Token for the Mac.** `POST /api/connections/youtube/token {channelId}` (Mac device token only; a cookie gets 403 `mac_only`, so no token reaches a page) answers 200 `{accessToken, expiresAt}` (`expiresAt` in ms), refreshed server-side from the stored refresh token, `Cache-Control: no-store`, 30 a minute per user (429). 404 when the person has no such channel connection. 410 `{error:"reconnect"}` when Google says `invalid_grant` (revoked: the row is deleted) or when the channel needs reconnecting (YT5: the row is kept).

**YT5. A token belongs to the client that issued it.** `ConnectionToken.app` holds `<own|greenroom>:<first 8 hex of SHA-256(client id)>` (older rows hold just `own` or `greenroom`: compared by kind only). When the client in use differs, the channel is `needsReconnect: true`: shown as such, the row kept, tokens refused (410). Connecting again replaces the row. An `invalid_client` from Google while refreshing keeps the row too (the client is the problem, not the channel); only `invalid_grant` deletes it.

**YT6. Web card** (`site/app/account/connections.js`, words in `rules.js` `youtubeView`). Own app: "Using your own Google app (…tail)" with Remove. A problem is shown in plain words and Connect is off; channels needing reconnect show Reconnect beside Disconnect. The card repaints every 30 seconds while the page is visible, so a Connect or Disconnect done on the Mac appears without a reload.

Tests: `server/questions/test/youtube-server.test.js`.

Upgrade rule U1: the 1.16 desktop token and saved channel continue to work on this Mac until a server channel exists; offer the account connection once after sign-in. See upgrade-from-1-16.md.
