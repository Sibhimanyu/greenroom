# Connections under the Greenroom account

Status: phase 1 built 2026-12-19 (untested live: needs the `ConnectionVault` table and `CONNECTIONS_KEY` on Development). Phase 2 is partly built (youtube-publish.md); phase 3 is planned. Owner decision 2026-12-19.

## Decision
Zoom, YouTube and WorkDrive are **connections of the Greenroom account**. Connected once (web app or Mac app), held by the account on our server, and every Mac signed in to that account uses the same ones. Both apps show the same Connections page. Disconnect anywhere = gone everywhere. The "use your own Zoom app" and "use your own Google app" credentials are account-wide too: stored per account on the server, encrypted, synced to every signed-in Mac.

**Zoom's own sign-in stays "Coming soon"** (Greenroom's Zoom app is not verified by Zoom yet; the Mac's gate is `ZoomSignInAvailability`). Until then **the supported Zoom path is "Use your own Zoom app"**: its fields are the main content of the Zoom card on the web and the Mac, with a link into the Mac's Zoom setup guide ("Set up your own Zoom app") and, on the web, "Set it up in the Greenroom Mac app, or paste the details here". "Sign in with Zoom" is shown disabled: "Coming soon: waiting for Zoom's review".

## Phase 1 (built): the framework, WorkDrive, the credential vault
### What is stored
`ConnectionVault`, one row per account and service (`zoom`, `youtube`): `creds` is a JSON object of the own-app fields, AES-256-GCM encrypted (`v1.<iv>.<tag>.<ct>`; the user id and service are the authenticated data, so a row copied to another account does not decrypt). Key: env `CONNECTIONS_KEY`, 32 random bytes in base64 (HKDF-derived to the cipher key; not derived from any other secret). Without it the list works and writes answer 503 `not_configured`; a row that cannot be read (key changed) shows as `broken` and the next write replaces it.

Fields (what the Mac keeps today, `App/Zoom/ZoomOwnKeys.swift`, `CoordinatorController.youtubeClientID/Secret`):
- Zoom: `sdkClientId`, `sdkClientSecret` (Meeting SDK app), `s2sAccountId`, `s2sClientId`, `s2sClientSecret` (Server-to-Server app). Greenroom's Zoom user sign-in uses Greenroom's own public client, so there is no own user-OAuth client to keep.
- YouTube: `clientId`, `clientSecret`.
Not synced: which of the two YouTube apps this Mac prefers (`youtubeUsesOwnApp`, a per-Mac choice).

### Routes (`appsail/connections.js`, rules in `connections-rules.js`)
| Who | Call | Answer |
|---|---|---|
| signed in (cookie or device token) | `GET /api/account/connections` | `{vaultReady, services:[{id, name, connected, configured, label, since, lastUsed, comingSoon, ownApp}]}`; `ownApp` = `{set, broken, fields, updated, lastUsed}` where `fields[key]` is `{secret, set, value?}`: **a value only for non-secret fields, never a secret** |
| signed in (page: header `X-Greenroom: 1`) | `PUT` or `POST /api/account/connections/<zoom\|youtube>/own-app` `{fields:{key:text}}` | the service's `ownApp`; absent key = keep, `""` = clear that field; unknown key = 400; a write that leaves nothing leaves a tombstone (OA1) |
| signed in (page: header) | `DELETE` or `POST .../own-app/remove` | `{ok}`; leaves a tombstone (OA1) |
| **device token only (the Mac)** | `GET /api/account/connections/own-app` | `{ownApps:{zoom:{fields,updated}, youtube:{...}}}` with the fields in full (`""` for unset); stamps `last_used`; a removed service is `{removed:true, at, fields:{all ""}}` |
`POST` is accepted beside `PUT`/`DELETE` because the gateway is only known to pass GET and POST; both apps use POST.

### How a Mac is told from a browser
`auth.userFor` sets `deviceId` only when the request carries `Authorization: Bearer <device token>` that matches a `DeviceLink` row (the SHA-256 of the token). A cookie session never has one, and a bearer header replaces the cookie (a bad token is not retried as a cookie). The secret route answers 403 `mac_only` to anything without `deviceId`; the token is made by the device link, handed once to the polling Mac and kept in its Keychain, so page scripts never see it; these routes send no CORS headers, so another origin cannot read them even with a cookie. Writes from a page need `X-Greenroom: 1` (cross-site pages cannot send it without a preflight).

### WorkDrive
Its state is in the same list (`connected`, `label` "Zoho WorkDrive · <DC>", `since`). Connect and Disconnect are the existing `/api/workdrive/*` routes (workdrive-sharing.md W70), unchanged.

### Web (`/app/account/`, `account/connections.js`)
One card per service, a neutral icon, a status badge, Connect/Disconnect. Zoom: the disabled sign-in and the own-app form as the main content. YouTube: "Coming soon: connect from the Mac app for now" and a "Use your own app" disclosure. Secrets are write-only: a saved secret shows "Saved" with Replace and Remove; a blank secret field keeps it. Demo data in `app/demo.js`.

### Mac (Settings > Connections since 2026-12-19, see connections-ux.md; `ConnectionsTab.swift`, `ConnectionsStore.swift`, pure `ConnectionsRules.swift`)
Lists the three with the account's state and this Mac's. Own-app sync, hooked on the coordinator's own fields (no change to the YouTube files):
- On sign-in (and at launch while signed in) the Mac pulls the account's own apps and decides per service: equal = nothing; this Mac empty = fill its fields (Keychain through the coordinator, so every local flow works unchanged); the account empty = save this Mac's; both present and different = **ask once** ("Use the ones saved in your Greenroom account" / "Keep this Mac's and save them to the account"). Nothing is overwritten before the answer, and nothing is saved while a question is open.
- A field edited while signed in is saved 1.5 s after the last keystroke (only when it differs from the account's copy; a field cleared here is cleared there).
- Signing out forgets the sync state; the Mac keeps its local fields.

### Removal sticks (OA1-OA5, owner rule 2026-12-21: the account is the single truth)
- **OA1** Removing an own app (web, Mac, or the last field cleared) keeps the `ConnectionVault` row as a **tombstone**: `creds` = `removed.<ms>` (no extra column). The server reads it as "removed", never "broken". A later save writes real fields and clears it.
- **OA2** The Mac sends own-app fields only after a person edited them on this Mac (`connections.ownAppEditedAt.<service>`, ms, in UserDefaults), never because the account is empty.
- **OA3** On pull, a tombstone newer than the Mac's last edit clears the Mac's fields (Keychain, via the coordinator) and sends nothing. An edit made after the removal is sent again.
- **OA4** Migration: before any own-app keys are sent, ask per service whether to save them to the account or keep them on this Mac. Remember the choice; Settings can change it. Mac-only never pushes keys or replaces the local keys from the account.
- **OA5** When the problem `own_app_broken` shows (Mac and web), Remove is the primary button; after it the card says "Using Greenroom's Google app" and Connect YouTube is enabled. The web shows "Using your own Google app (…tail) · Remove" without opening the details.

- **OA6** (2026-12-21, connect-when-needed.md CM30 to CM32) Zoom's own keys can be `own_app_broken` too: the Mac reports it (`POST .../zoom/presence`, row `zoom-mac` in `ConnectionVault`), both apps say so in plain words with Remove first, and the same tombstone remove route clears it. The Mac also reports whether Zoom works on it, shown on the web Account page.

## Phase 2 (partly built 2026-12-19): YouTube held by the server
Built for the web upload (youtube-publish.md): web OAuth through `/api/connections/youtube/*`, a refresh token per channel encrypted in `ConnectionToken` (bound to user, service and channel), channels list, disconnect, and the server uploading a cloud session to the uploader's channel. **Not built:** handing the Mac short-lived access tokens, and the Mac's Settings and the web Account card using these connections (the card still says "Coming soon"). The rest of this section is the original plan.

Another branch is changing `App/YouTube` for several channels; do not start before it lands. The account holds the YouTube sign-in: the person connects once (web or Mac) through a server callback, the server keeps the refresh token encrypted (same vault pattern, a `ConnectionToken` table) and hands the signed-in Mac **short-lived access tokens** (like `GET /api/workdrive/token`), so uploads still go straight from the Mac to YouTube. Disconnect revokes at Google and deletes the row. An own Google app then has to be a **Web application** OAuth client with our server's callback URL (`<origin>/api/connections/youtube/callback`) registered as a redirect URI, instead of the desktop client the Mac uses today; the YouTube setup guide changes with it. Multiple channels (the other branch) become several connections under the one account.

## Phase 3 (planned, blocked on Zoom's verification): Zoom user sign-in held by the server
Blocked until Zoom approves Greenroom's Zoom app. Then: Zoom user OAuth through the server (callback and refresh token kept encrypted, like WorkDrive), and the **server signs Meeting SDK JWTs** for signed-in Macs, so a Mac needs no Zoom secret at all. Until then own-app credentials are the supported Zoom path. Someone using their own Zoom app must add our server's redirect URL (`<origin>/api/connections/zoom/callback`) to that app, and the Zoom setup guide changes in that phase. When the gate `ZoomSignInAvailability.comingSoon` is flipped, the web card's disabled button becomes the Connect button.

## Data to create (Catalyst Data Store)
`ConnectionVault`: `user_id` Varchar 40, `service` Varchar 20, `creds` Text (Long Text, about 700 characters at most), `created` BigInt, `updated` BigInt, `last_used` BigInt. Until it exists rows live in memory (`stored: memory`) and a restart loses them.

## Not done / untested
Nothing was run against a live Catalyst, a real sign-in or the Mac UI; the conflict question and the 1.5 s save were not clicked through. PUT and DELETE through the gateway are untested (hence POST).
