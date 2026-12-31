# Greenroom audience questions (Zoho Catalyst AppSail)

Stage mode lets the audience send questions from their phones. One Catalyst
AppSail app (Node 20, `node:http`, only `zcatalyst-sdk-node`) named `greenroom`
serves the JSON API AND the web pages (audience, presenter, co-host, chooser), and keeps everything in the Data Store.

- Web pages: the files in `server/short-link/site/` are served from this app (the old Slate address `greenroom.onslate.in` is retired and only redirects to production, keeping path, query and hash: `server/short-link/README.md`), so each environment has its
  own pages talking to its own API: `https://greenroom.catalystappsail.in/` (production) and
  `https://greenroom-50047860247.development.catalystappsail.in/` (development). A page on one of these addresses uses ONLY its own
  API (`site/shared/api.js`); a page on localhost keeps the production-first lookup. The audience page is `/ask/`, straight in
  with `/ask/#<CODE>` or `/ask/?c=<CODE>`; the old links `GET /<CODE>` (and `/<CODE>/`) answer `302` to `/ask/#<CODE>`.
  Code: `appsail/static.js` (GET and HEAD, streams files from `appsail/public/`, ETag and `304`, `404.html` for unknown paths,
  `nosniff` and no-referrer headers) and pure `appsail/static-rules.js` (which file an address means, `301` for a folder without
  its slash, traversal refused); tests in `test/static-rules.test.js`. Everything is sent with `Cache-Control: no-cache`, except as `static-rules.js` `extraHeaders` says (the rooms pages are `no-store`, their scripts and styles `no-cache` with a tag made from their words, their font a month).
- `appsail/public/` is a copy, not in git: `scripts/appsail-site.sh` rsyncs `server/short-link/site/` into it. Run it before every deploy.
- Cross-origin: the Mac app, and a page that asks the other app (production page, development code), call this API from another origin. The gateway answers CORS preflights without CORS headers, so
  the page sends POSTs as `text/plain;charset=UTF-8` with a JSON body and no custom headers; `appsail/body.js` reads the body as
  JSON whatever its type.
- API base: `https://greenroom.catalystappsail.in/api/questions` (Production, used by the release app; Development is the same with `.development` before `.catalystappsail.in`, used by Debug builds). Production needs the three tables below and no env vars (only the platform's `X_ZOHO_CATALYST_LISTEN_PORT`); CORS is `*` (set in `app.js`; do not also turn on Catalyst Authorized Domains for this app, the header would be sent twice and browsers refuse it), nothing in the app names an environment.
- Health: `/health`. Layout: `catalyst.json`, `appsail/{app.js, core.js, cohost.js, cohost-rules.js, rules.js, store.js, tables.js, bus.js, viewcache.js, body.js, static.js, static-rules.js, stage.js, stage-rules.js, connected-page.js}`, `appsail/public/` (copy of the site, git-ignored), `functions/cleanup/` (the nightly Job function).
  Other Greenroom web features can live under other paths of the same app.

## Endpoints (JSON; host = header `X-Host-Key: <hostKey>`)

| Who | Call | Answer |
|---|---|---|
| anyone | `POST /session {title?}` | `{code, hostKey}` (code: 6 digits `0-9` as a string, owner 2026-12-15, no letters; unique among existing sessions (8 tries, else 503); typed with or without spaces/dashes, shown "483 920"; the host key is 32 random bytes, only its SHA-256 is stored; 90 day expiry, extended by every `open`). The code and key are the Mac's room: kept by the Mac and reused every Stage visit (S12.6) |
| audience | `GET /session/:code` | `{title, open}`; 404 if unknown or expired |
| audience | `POST /session/:code/question {text, name?, deviceId}` | `201 {id}`; text 1-280, name 0-40 |
| audience | `GET /session/:code/public` | `{open, everyoneSees, v, questions}` (`v` = the session's view version, see "One instance and the view cache"): this visit's questions not hidden, with votes (answered last, then votes, then newest). While the room is closed the list is empty and the page waits (checks every 15 s) |
| audience | `POST /question/:id/vote {deviceId}` | `{votes, voted}`; one per device |
| any | `GET /code/:code` | `{kind: 'audience'\|'team'}` or 404: what a typed code is for (home page). Misses count against the IP like every code lookup |
| audience | `POST /question/:id/unvote {deviceId}` | takes the device's vote back: `{votes, voted:false}` |
| audience | `GET /session/:code/public?deviceId=` | private by default (S9.11): only this device's questions (with `mine` and its private `reply`) unless the session's `everyoneSees` is on; vote is 403 while off |
| host | `POST /session/:code/team-code` | New code: `{teamCode, previous}`; the stage and co-host rooms keep who is in (old code = alias for tokens only) |
| host | `POST /session/:code/settings {everyoneSees}` | the one value for "Everyone sees all questions" (also in `GET .../questions`) |
| host | `POST /question/:id/reply {text}` | private reply to the asker (500 chars; empty takes it back) |
| host | `POST /question/:id/edit {text}` | new words for the question (cleaned like asking, same max; empty refused); updates the row and the cache, then notifies like a status change. No `edited` flag is stored (no schema change); the Mac's question log keeps the original |
| host | `GET /session/:code/questions?since=<iso>` | this visit's questions incl. hidden (`since` filters on creation time) |
| host | `POST /question/:id/status {status}` | `new`, `shown`, `answered` or `hidden` |
| host | `POST /session/:code/open` | `{open: true, openedAt}`: opens the room for a new, empty visit (`opened_ms = now`), extends expiry. 403 bad key, 404 unknown or expired (the Mac then makes a new room) |
| host | `POST /session/:code/close` | stops new questions and votes; also ends the stage presenter and every knock for that code |
| both | `GET /session/:code/stream` | Server-Sent Events: `event: change` with `data: {"v": <version>}` whenever the session changed; re-read the list unless you already hold that version. Needs fetch streaming for the host (EventSource cannot send the key header) |

Pages and the host app keep polling as the fallback (4 s) when the stream drops. While its stream is up the audience page polls only every 120 s (a safety net) and skips the read when an event carries the version it already has.
The stream is only a cache of who is listening; the Data Store is the truth, so a
restart loses nothing.

Visit filter (S12.8): every question list, count and vote uses only questions with `created_ms >= QSession.opened_ms` (rows without it count as 0); a vote or status change on an older question is 404.

Tables (Development): `QSession` (code, team_code text: added for S9.14, create the column in the console; presenters and co-hosts use it, `getSessionByTeamCode`, host_key_hash, title, is_open, expires_at, opened_ms, everyone_sees boolean: added for S9.11, create the column in the console),
`Question` (session_code, qbody, qname, votes, status, device_id, created_ms, reply text: added for S9.11),
`QVote` (question_id, device_id, created_ms),
Rooms (Greenroom Rooms) can take questions before anything records. Two more columns, both Var Char, both made in the console, no default: `QSession.anytime` ('on' or 'off', empty for every other session) and `Question.kept` ('no' for a question nothing has recorded, 'yes' once a take has had it, empty for every other). `POST .../open {anytime: true, questions}` answers `anytime: true` only when both are there; without them the service behaves as before. Questions that are `kept: 'no'` never reach the session history or a library, and are deleted with their votes when the room ends, by a 10-minute sweep of expired sessions, and by the nightly job.
`QReaction` (code, bucket_ms bigint, take_s bigint (-1 = none), counts text JSON: one row per closed 10-second bucket of audience reactions). `QSession` also takes `reaction_set` (Long Text, JSON array of 5 emoji) and `reactions_on` (boolean); all optional, a missing one keeps the value in memory (stage-mode.md S9 "Audience reactions"). Created in the console/API, not by deploy.

Crew tables (Development; `docs/specs/crew-catalyst-sync.md` K4): one row per VERSION of a note or message (an edit, delete, restore or reaction is another row with the same `rid` and a higher `seq`). All columns are text unless noted; create them in the console, then restart nothing (the server reads them on the next call):
`CrewNote` (code, seq bigint, rid, cid, cid_by, session_key_hash, by_id, by_name, by_role, body text (up to 2000 chars: use a Long Text column), at_ms bigint, take_s bigint (-1 = none), edited_ms bigint (0 = never), deleted boolean, reactions text (JSON, e.g. `{"+1":[{"id":"..","name":".."}]}`: use Long Text)),
`CrewMessage` (code, seq bigint, rid, cid, cid_by, session_key_hash, from_id, from_name, from_role, to_id, body text (up to 1000 chars), at_ms bigint).
Until a table (or one of its columns) exists the server keeps those records in memory only, logs `crew records: Data Store table ... is missing` once per table, and answers each write with `stored: "memory"`; a restart then loses them. The nightly cleanup deletes both tables' rows of a session together with the session.

Ledger tables (docs/specs/session-ledger.md, created on Development; the crew tables above are only READ now, for sessions that began before the ledger). `code` in all three holds the
SESSION KEY (the `QSession` ROWID in base 36, at most 13 characters), never the room code:
`SessionEvent` (code varchar16, seq bigint (unused: the row's ROWID is the cursor), eid varchar64, kind varchar24, ver int, cid varchar64, by_id varchar64, by_name varchar120, by_role varchar16, to_id varchar64, at bigint, take_ms bigint, end_ms bigint, take_no int, data text(10000), deleted boolean),
`SessionState` (code varchar16, skey varchar40, value text(10000), seq bigint, updated bigint),
`ReactionCount` (code varchar16, sec bigint, take_ms bigint, reaction varchar32, source varchar16, n int; phase 3, not written yet).
A missing table or column keeps the value in memory and logs once. When `LIVE_CACHE_SEGMENT` is set, AppSail instances tell each other what changed through one Cache hint per session (`fanout.js` `makePollFanout`: `rv:<key>`, polled every 250 ms for the Mac's stream, 500 ms for crew, 1 s for audience only, a full refresh every 5 s, the 2 s Data Store refresh while the Cache breaker is open). The Data Streams relay is gone (`DATASTREAMS_*` are no longer read).

## Accounts and the session library (`/api/account`, `/api/library`)

Spec: `docs/specs/accounts.md` A1 to A8. Same origin as the pages (no CORS): the web uses the Catalyst session cookie plus the header `X-Greenroom: 1` on every change; the Mac uses `Authorization: Bearer <device token>`. Code: `appsail/auth.js` (who is signed in, the device link, devices), `appsail/library.js` (saved sessions, sharing), `appsail/session-access.js` (who may do what with a saved session), `appsail/cloud-copies.js` (a session's cloud copy as the lists show it), `appsail/libstore.js` (tables with the memory fallback), `store.js` `lib` (the Data Store side).

| Who | Call | Answer |
|---|---|---|
| anyone | `GET /api/account/me` | `{signedIn, userId?, email?, name?, device?}` (a device token reads as signed in as its account) |
| the Mac | `POST /api/account/link {name?}` | `{deviceCode, userCode, url: "/app/link?d=<deviceCode>", expiresIn: 600, interval: 3}`; 10 a minute per IP |
| the Mac | `GET /api/account/link/<deviceCode>` | `{state:"pending", name, userCode}`, or `{state:"approved", token}` ONCE, or `404 {state:"expired"}`; one poll a second, 120 a minute per IP. `?peek=1` (the page) never hands out the token |
| web (signed in) | `POST /api/account/link/<deviceCode>/approve` | `{ok, name}`: makes the token (32 random bytes), stores only its SHA-256 in `DeviceLink`; at most 20 devices per account |
| web or Mac | `GET /api/account/devices`, `POST /api/account/devices/<id or current>/revoke` | the list; remove one (the Mac signs itself out with `current`) |
| Mac | `POST /api/library/sessions {code, title, started, ended, youtubeId?, crew?}` with `X-Host-Key` of that room | `{id}`: saves the session to the signed-in account; the crew's emails come from the service's own crew list, never from the Mac |
| web or Mac | `GET /api/library/sessions` | `{sessions}`: mine and shared with my email |
| web or Mac | `GET /api/library/sessions/<id>` | the session with `notes`, `questions` (no hidden ones, no private replies), `reactions`, `messages` (only the chats the reader was in), `canShare`, `people` (owner and operators) |
| owner, operators | `POST /api/library/sessions/<id>/share {email}`, `POST .../unshare {email}` or `DELETE .../share/<email>` | the host and operators invite by email; only the host removes |
| owner | `POST /api/library/sessions/<id>/video {youtube}` | an id or a YouTube link |

**Before anyone uses Production** (accounts.md A12): set `OPS_TOKEN` and `WORKDRIVE_TOKEN_KEY` there, then call the Production address with `curl -H "Authorization: Bearer $OPS_TOKEN" https://<production>/api/internal/schema` and create what it lists until it answers `"ok": true`. In Production a missing table or column of the account and library tables answers 503 `not_ready`; nothing is kept in memory. A new column goes into `appsail/schema.js` first (the tests refuse it otherwise). The crew and ledger tables above still keep their memory fallback in every environment.

Tables (create them in the console; Development only: until a table exists its rows are kept in memory, answered with `stored: "memory"`, and lost on a restart). All columns text unless noted:
- `DeviceLink`: `user_id`, `email`, `user_name`, `token_hash`, `name`, `created` (bigint), `last_seen` (bigint).
- `LibSession`: `code`, `owner_id`, `owner_name`, `owner_email`, `title`, `started` (bigint), `ended` (bigint), `youtube_id`, `crew` (Long Text, JSON `[{id, name, role, email?, userId?}]`), `timeline` (Long Text, OPTIONAL until made: the Mac's clips and question spans, `timeline-rules.js`; session-timeline.md T3).
- `CrewNote` gains an OPTIONAL `end_s` (Big Int, nullable): where a note-section ends, seconds into the take; only written for a note that has an end.
- `LibAccess`: `session` (the LibSession row id, as text), `email` (lower case), `role` (`owner`, `crew`, `invited` = can view, or `editor` = can edit), `invited_by` (user id).

The nightly cleanup skips any `QSession` whose code has a `LibSession` row, so a saved session keeps its questions, notes and reactions (a missing `LibSession` table counts as none saved).

## Greenroom Lab

Lab's web side is a second AppSail app, [`server/lab`](../lab/README.md), on the same Data Store and accounts. None of it is mounted here. It runs
copies of this folder's `packages.js`, `session-access.js`, `grants.js`, `share-mail.js` and others (their optional parameters default to
Greenroom's behaviour), so a change to one of them must pass both suites. The one thing this app does for Lab: a request with
`X-Greenroom-Lab: <version>` skips the minimum Mac version on `/api/account/` and `/api/workdrive/` (`mac-version.js`).

## WorkDrive carrier (`/api/workdrive`, packages under `/api/library`)

Spec: `docs/specs/workdrive-sharing.md`. WorkDrive is the hidden carrier for a FULL, editable session (recordings, voices, slides, notes, edits) from Mac to Mac; people only see Greenroom's own sharing. Big files go straight Mac <-> WorkDrive; this server only holds the sharer's connection, mints short-lived download links, keeps small saved versions, and remembers where each package lives. Code: `appsail/workdrive.js` + `workdrive-rules.js` (connection), `appsail/packages.js` + `packages-rules.js` (packages, called from `library.js`).

**Set up (the owner):**
- AppSail environment variables: `ZOHO_CLIENT_ID` and `ZOHO_CLIENT_SECRET` of the server-based "Greenroom Web" client. Without them every WorkDrive route answers "WorkDrive isn't set up on the server yet." (`code: not_configured`).
- `WORKDRIVE_TOKEN_KEY` (any long random text; REQUIRED in Production, where its absence answers 503 `not_configured`; optional in Development): the key that encrypts the stored refresh tokens and signs the connect links. In Development, if it is not set the key is derived from `ZOHO_CLIENT_SECRET` (with a warning in the log). A Production link stored under a secret-derived key must be connected again once. Changing the key makes stored tokens unreadable (people press Connect WorkDrive again).
- Optional `PUBLIC_ORIGIN` (e.g. `https://greenroom.catalystappsail.in`): otherwise the origin comes from the request's host headers.
- Register the redirect URI `<origin>/api/workdrive/callback` on the Zoho client (Development: `https://greenroom-50047860247.development.catalystappsail.in/api/workdrive/callback`). The Zoho org admin must also allow the client.
- Connections (docs/specs/connections.md): `CONNECTIONS_KEY` (required to save own-app credentials; 32 random bytes, base64, `openssl rand -base64 32`; AES-256-GCM, never derived from another secret). Without it the list works and writes answer 503 `not_configured`. Add it to `scripts/appsail-dev.env` (the deploy script merges it like `WORKDRIVE_TOKEN_KEY`).
- Connections table `ConnectionVault` (until it exists rows live in memory): `user_id` (Varchar 40), `service` (Varchar 20: `zoom` | `youtube`), `creds` (Text / Long Text; AES-256-GCM blob `v1.<iv>.<tag>.<ct>` of the JSON fields, or `removed.<ms>` for a removed own app (tombstone, spec OA1), about 700 characters at most), `created` (BigInt), `updated` (BigInt), `last_used` (BigInt). One row per user and service.
- YouTube upload from the web (docs/specs/youtube-publish.md): env `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` (a Web-application OAuth client; redirect URI `<origin>/api/connections/youtube/callback`), tables `ConnectionToken` and `YouTubeJob` (exact columns in that spec's "What the owner sets"). Routes: `/api/connections/youtube/{channels,connect,callback,disconnect,token}` (docs/specs/youtube-server.md), `GET|POST|DELETE /api/library/sessions/<id>/youtube`. Without the client: 503 `youtube_not_configured`; without `YouTubeJob`: 503 `not_ready`.
- Create three Data Store tables (until then rows are kept in memory and answered with `stored: "memory"` where the call says so; a restart loses them):
  - `WorkDriveLink`: `user_id`, `dc`, `refresh_token` (Long Text; it is AES-256-GCM encrypted, `v1.<iv>.<tag>.<ct>`), `scopes` (Long Text), `created` (bigint), `updated` (bigint); edit grants add `email` (Varchar 254, the Greenroom email), `zuid` (Varchar 40), `zoho_email` (Varchar 254), filled from WorkDrive `users/me` at connect (or the first status call of an older link).
  - `LibGrant` (edit grants, W160 to W167; one row per session and Can edit person): `session` (Varchar 24), `email` (Varchar 254), `user_id` (Varchar 40), `zoho_email` (Varchar 254), `perm_id` (Varchar 120; the WorkDrive permission Greenroom made; empty = none or one that was already there, never removed), `state` (Varchar 20: needs_connect|needs_copy|applying|active|refused|owner_offline|removing), `code` (Varchar 20, Zoho's refusal id), `tries` (bigint), `next_at` (bigint, ms), `checked` (bigint, ms), `updated` (bigint). Without it grants answer in memory only (a restart forgets them; the sweep rebuilds them).
  - Branch 2 (renders, `docs/specs/workdrive-sharing.md` W168 to W171): new table `LibRender` (`session` Varchar 24, `file_id` Varchar 64, `name` Varchar 120, `size` bigint, `length_s` bigint, `by_id` Varchar 40, `by_name` Varchar 80, `by_email` Varchar 254, `made` bigint, `state` Varchar 12 uploading|ready|failed|canceled, `up_done` bigint, `up_at` bigint); `LibSession` + `play` (Varchar 40); `LibVersion` + `media` (Long Text, JSON); `YouTubeJob` + `source` and `src_user` (Varchar 40). Missing ones answer 503 `not_ready` (a missing `LibRender` does not keep renders in memory). Routes: `POST .../package/versions/register`, `POST|GET .../renders[/<id>/progress|commit|cancel]`, `POST .../play`, `GET .../preview?source=`, `POST .../youtube {source}`.
  - The shared video follows the saved edit (W-spec SV8, SV9): `LibRender` + `auto_edit` (Varchar 8), `take_file` (Varchar 120), `take_no` (bigint). Written in an update of their own: without them the videos are still sent and play, but none is cleaned up and a session with several recordings does not play them per take.
  - `LibPackage` also gets `versions_id`, `media_id`, `renders_id` (Varchar 40: the package's working folders, made with the owner's token); `LibVersion`/others for branch 2 are not needed yet. Without the columns the folders are looked up again each time.
  - `LibPackage`: `session` (LibSession row id), `owner_id`, `pkg_key` (the Mac's stable id for the local session), `title`, `folder_id` (the WorkDrive folder; set at begin, NOT a sign of ready), `dc`, `size` (bigint), `length_s` (bigint), `updated` (bigint), `created` (bigint); the upload's life (package-state.js): `state` (varchar: pending|uploading|ready|canceled|failed), `committed` (bigint, ms of the last commit, 0 = never), `up_done`, `up_total`, `up_at` (bigint: progress bytes and when the Mac last spoke), `poster_id` (varchar, WorkDrive id of poster.jpg).
  - `LibVersion`: `session`, `name`, `by_name`, `by_email`, `by_id`, `saved` (bigint), `file_id`, `size` (bigint).

| Who | Call | Answer |
|---|---|---|
| signed in | `GET /api/workdrive/status` | `{configured, connected, dc?, since?, mail?, mailState? (on|off|blocked), needsReconnect?, mailFrom?}`; `needsReconnect` when the link predates the sharing scopes |
| signed in (page: header `X-Greenroom: 1`) | `POST /api/workdrive/connect` | `{url}`: `<origin>/api/workdrive/connect?t=<10-minute signed ticket>`; the Mac opens it in the browser |
| browser | `GET /api/workdrive/connect?t=` (or a web sign-in, else 302 to `/app/signin/`) | 302 to Zoho's consent page (`access_type=offline`, `prompt=consent`, the WorkDrive scopes, now including `WorkDrive.files.sharing.CREATE/READ/DELETE`) |
| Zoho | `GET /api/workdrive/callback` | a small page; exchanges the code at the callback's own accounts host (only known Zoho hosts), stores the refresh token encrypted |
| Mac (device token ONLY; a web cookie gets 403) | `GET /api/workdrive/token` | `{accessToken, expiresIn, dc}`; cached until 2 minutes before expiry, one refresh at a time. 409 `not_connected`, 409 `reconnect` (Zoho refused; the link is deleted only for `invalid_grant` or `invalid_code`), 503 `not_configured` or `unavailable` (the link cannot be opened), 502 |
| signed in | `POST /api/workdrive/disconnect` | `{ok}`; revokes at Zoho (best effort), deletes the row |
| Mac | `POST /api/library/packages {key, title, lengthSeconds?}` | `{id, existing}`: the session record (a `LibSession` with an empty `code`, owner access) and its `LibPackage`; the same owner and key give the same id |
| owner (Mac) | `POST .../package/begin {folderId?, totalBytes}`, `.../progress {doneBytes, totalBytes}`, `.../commit {folderId, size, lengthSeconds, title?, fileCount, files:[{path,id,size,poster?}]}`, `.../cancel`, `.../fail` | the upload's life, one state machine (package-state.js); `commit` is the only way to ready and checks WorkDrive; `cancel` of a first upload answers `{removed: true}`; a move the machine does not allow answers 409 `illegal_transition` |
| signed address | `GET /api/library/sessions/<id>/thumb?t=` | the list picture (the poster), small, cacheable |
| anyone with access | `GET .../package` | `{package: null or {title, ownerName, updated, size, lengthSeconds, canEdit, ready}, versions}`; never the folder id |
| anyone with access | `POST .../package/access {paths?}` | `{files:[{path,size,url}], expiresAt, all?, truncated?}`: external download links made with the OWNER's token (kept on the server); at most 200 files per call; without `paths` it also lists `all` (path, size) so the Mac can ask in batches |
| owner, can edit | `POST .../package/versions {name, text}` | `{id}`: uploads `<UTC stamp>-<first name>-<name>` into the package's `versions` folder; text up to 2,000,000 characters; 30 an hour per person |
| anyone with access | `GET .../package/versions`, `GET .../package/versions/<id>` | the list `{id, name, by, at, size}`; one version `{name, by, at, text}` |
| owner | `POST .../package/remove {deleteCopy}` | `{ok}`; `deleteCopy: true` trashes the WorkDrive folder first |
| owner, operators | `POST .../share {email, role?: "view"\|"edit"}` | as before; `edit` stores `LibAccess.role = editor`, sharing again with the other role changes it; the list rows and the session say `hasPackage` and `canEdit` |
| owner, Can edit | `GET .../package/direct` | `{folderId, dc, grant:{state,message}, folders:{versions,media,renders}, files:[{path,id,size}]}`; re-checks the caller's WorkDrive grant first; folders and files only for the owner or an ACTIVE editor (else empty values); viewers 403 |

**Edit grants (`grants.js`, `grant-rules.js`, spec W160 to W167, W172).** Greenroom's list (`LibAccess`) decides; WorkDrive follows. A Can edit person who has WorkDrive connected, once the copy is ready, gets the package folder shared to them as Editor with the OWNER's token (`POST workdrive/api/v1/permissions`); unsharing or a role change to view deletes that permission (retried until done, even while the owner is disconnected). A grant that is not active acts as Can view and says why (`edit:{state,message}` on library rows, the session, `people`). Triggers: share/unshare/role change/`seedCrew` (hooks in `session-access.js`), the package commit, a WorkDrive connect (the person's or the owner's), `package/direct`, and a sweep from `app.js` (at most once a minute per instance). There is no compare-and-swap: every check reads the folder's permission list before adding, and a permission that was already there is adopted without being ours to remove, so two instances at once cannot duplicate or delete anything of someone else's.

**Owners must reconnect WorkDrive once** after this ships (the sharing scopes are new): until then their editors show "<Owner> needs to reconnect WorkDrive in Greenroom before you can edit." and the status call says `needsReconnect`.

A person whose access is removed gets 404 on every package route. WorkDrive trouble answers 502 "Zoho WorkDrive did not answer. Try again."; an owner who has lost their connection answers 409 `owner_not_connected` ("<name> needs to reconnect WorkDrive in Greenroom.").

**UNVERIFIED against live Zoho** (each in one function): the permission calls in `grants.js` (folder Editor `role_id` 5, `GET files/<folder>/permissions` list shape, the DELETE answer, the users/me answer in `workdrive.js` `identify`, whether `WorkDrive.files.sharing.*` are all the scopes needed); the external-link call `POST workdrive/api/v1/links` (body shape, `role_id` 34 for view, `expiration_date` as `YYYY-MM-DD`, the answer's `download_url`/`link`) in `packages.js` `createDownloadLink` and `packages-rules.js` `linkExpiry`; that an external link's `download_url` downloads the file without sign-in; the shapes of the upload answer (`data[0].id`) and the children list; `PATCH files/<id>` status 51 for trash on a folder (as the Mac's own client does); empty strings in Data Store text columns. The consent flow, the token exchange and the refresh were never run against Zoho (the org admin blocks the client until approved).

## One instance and the view cache

**Assumption: AppSail runs ONE instance (set max instances to 1 in the console).** The SSE bus, the Stage and co-host rooms, the
rate limits and the view cache all live in that process's memory; with two instances each would have its own copy and miss the other's
changes. (The Stage and co-host rooms already needed this.)

`appsail/viewcache.js` keeps each open session's row and its in-visit questions in memory. A cache, never the truth: the Data Store
stays the record, and dropping the cache loses nothing (a restart, a change to the session row, or a list past 600 questions rebuilds
it on the next read).

- `GET /public` reads the Data Store only to build the entry: once on the first request after a start or a drop, and shared by
  readers that arrive meanwhile. After that every reader is answered from memory, each device's own view (its questions, replies,
  private mode) made from the cached list.
- New questions, votes, unvotes, status changes and replies update the entry in place. Open, close, end, settings, New code and the
  30-minute expiry touch change the session row, so they drop the entry.
- Every change bumps the session's version `v` (starts at the process start time, so a restart never repeats a number). The SSE
  event carries it, `/public` returns it, and the audience page skips the read when it already has it.
- The per-device vote limit (60/min) is counted in memory with the cache on (the question limit still uses the Data Store).
- Reads per audience change, before and after (estimates from the code): `/public` used to cost 4 ZCQL SELECTs (session, newest 300,
  shown, top voted) for EVERY listening page on EVERY change; now 0 for a new question, vote, status or reply, and 4 once (not per page)
  after a session-row change. A vote used to cost 5 SELECTs + INSERT + UPDATE (question, session, has-voted, recent votes, count);
  now 2 SELECTs (has-voted, count) + INSERT + UPDATE.

## Cleanup job (`functions/cleanup`)

A Catalyst **Job function** (node20) that deletes every `QSession` whose `expires_at` is more than 7 days in the past, together with
its `Question`, `QVote`, `QReaction`, `CrewNote` and `CrewMessage` rows (a crew table that does not exist yet is skipped). It selects 300 rows at a time (the ZCQL limit), deletes votes, then questions, then the session
(100 ids per delete call), and stops with a minute left so the job can close; the next day's run carries on. Sessions with no
`expires_at` are never touched. The deciding parts are `functions/cleanup/rules.js` and `sweep.js`, tested in `test/cleanup.test.js`.

Deploy and schedule (a person does this in the console; nothing here deploys it):

```sh
cd server/questions
(cd functions/cleanup && npm install --omit=dev)
catalyst deploy --only functions:cleanup -ni
```

1. Console, Job Scheduling, Job Pools: make a pool of type Function, memory 512 MB (the job function's memory must not be higher
   than the pool's), if there is none.
2. Job Scheduling, Cron, Create: type **Calendar**, repeat **Daily**, an off-hours time (e.g. 03:00, your timezone), target = Function
   `cleanup`, the pool above, 1 retry with a 60 s interval.
3. Run it once by hand and read the log line `cleanup {"sessions":...}`.
4. The same job also starts the 30-day library purge (docs/specs/session-ledger.md L17): it POSTs `PURGE_URL + /api/internal/library-purge` with the header `x-purge-secret`.
   Set the same random `PURGE_SECRET` as an environment variable on the AppSail service and on the `cleanup` function, and `PURGE_URL` (the AppSail origin, no trailing slash) on the function.
   Either missing: the call is skipped (function) or answers 404 (AppSail), and the hourly request-driven sweep still works.

## Stage presenter path (`/api/stage`)

Spec: `docs/specs/stage-webrtc.md`. The presenter's browser (`/present/` on this app) and the Mac meet here;
video, slides, uploads and cards then go over the local Wi-Fi by WebRTC. In memory only (a restart means both sides rejoin;
the Mac calls `POST /api/stage/session` again when a stream answers 404). Code: `appsail/stage.js`, pure rules
`appsail/stage-rules.js`. Presenting links (pasted sites shown in a frame, the old `/m/` mirror) were removed on 2026-12-16: `/m/` is gone and `POST /api/stage/link` answers `410 {"error":"gone"}`. Mirrored sites used to run on this origin; that is why they had to go once the pages moved here.

| Who | Call | Answer |
|---|---|---|
| host (`X-Host-Key` of the questions session) | `POST /api/stage/session {code}` | `{presenterCode}`: the presenter code IS the questions code (S12.10). Calling again resets the stage state for that code: a live presenter gets `bye` with `data.reason: "rotated"`, knocks are cleared. Expires with the questions session. |
| presenter | `POST /api/stage/join {presenterCode, name?}` | `{knockId, presenterToken}`: the token is **pending** and opens nothing. The host hears `knock` `{id, label}` (`label` = the name cleaned to 40 characters, else "Chrome on Windows" from the User-Agent). Never drops an allowed presenter. At most 5 pending per code (the 6th: 429 "The host already has people waiting. Try again in a minute."); a knock unanswered for 2 minutes expires (host hears `knock-gone` `{id}`). |
| presenter | `POST /api/stage/join {presenterCode, presenterToken}` | with a still-valid **allowed** token: `{presenterToken}` (same token, no knock, host hears `joined`), so a reload resumes. Any other token knocks as above. |
| presenter | `GET /api/stage/<pc>/knock?t=<token>` | `{state: "pending"\|"allowed"\|"declined"\|"expired"}`; the page polls it every 2 s (limited as `signal`). 403 for an unknown token. A pending token is refused by signals, streams and polling. |
| host | `POST /api/stage/<pc>/admit {id, allow}` (`X-Host-Key`) | `{ok: true}`. Allow: the knock's token becomes THE presenter token (an existing presenter hears `bye` `replaced`), the host hears `joined`, other knocks stay pending. Decline: state `declined`. Unknown, answered or expired id: 404. |
| either | `POST /api/stage/<pc>/signal {to, type, data}` | `{seq}`. `to`: the other side; `type`: `offer`, `answer`, `ice`, `bye`, `joined` (`knock` and `knock-gone` are made by the server only; a client may not send them); `data` an object up to 32 KB. Host sends `X-Host-Key`, presenter `X-Presenter-Token`. |
| either | `GET /api/stage/<pc>/stream?role=host\|presenter[&t=<token>][&after=<seq>]` | SSE: `retry: 3000`, then `id: <seq>` + `event: signal` + `data: {seq,to,type,data}` for what is addressed to that role (backlog first; `Last-Event-ID` or `after` skips seen ones), `: keep-alive` every 20 s. The browser uses `?t=`. |
| either | `GET /api/stage/<pc>/signals?role=...&after=<seq>` | `{signals: [...], last}`, the polling fallback. |
| presenter | `POST /api/stage/link {url}` | `410 {error: "gone"}` (presenting links were removed). |

Limits: per IP joins 10/min, signals and polls 600/min, `session` calls 20/min; at most 2000 presenter sessions, 200 signals and 512 KB
queued per session, signals expire after 5 min, 2 SSE streams per role per session (a newer one drops the oldest), 8 per IP, 1000 in all.

## Co-host path (`/api/cohost`)

Spec: `docs/specs/stage-cohost.md` C7 (the full wire protocol). A browser at `/cohost/` runs the Stage console through this server;
the Mac stays the truth. In memory only. Code: `appsail/cohost.js`, pure rules `appsail/cohost-rules.js`. Browsers send the co-host
token as `?t=` and POST `text/plain` (no preflight); the Mac uses headers.

| Who | Call | Answer |
|---|---|---|
| host | `POST /<code>/open` | `{ok}`: makes the co-host room for the session code (idempotent; again after a restart). No invite tokens: co-hosts join with the session code. Closing the session with `{"reason":"rotated"}` (New code) sends every co-host `bye rotated` |
| host | `GET /<code>/cohosts`, `POST /<code>/admit {id, allow}`, `POST /<code>/remove {id}` | list, knock answer (at most 3 admitted), removal |
| host | `POST /<code>/state {rev, state}` | full snapshot, `rev` must rise (409 `stale` otherwise), at most 64 KB |
| host | `POST /<code>/levels {levels}`, `POST /<code>/preview` (raw JPEG <= 150 KB), `POST /<code>/thumb/<key>` (raw JPEG <= 20 KB) | levels at most 4/s and only while someone watches; latest preview only |
| host | `GET /<code>/host/stream?after=` (SSE `host` events: knock, knock-gone, joined, watching, action), `GET /<code>/host/actions?after=` | actions in arrival order |
| host | `POST /<code>/ack {id, ok, error?, message?}`, `GET /<code>/upload/<id>`, `POST /<code>/upload/<id>/delete` | ack goes to the sender; fetch then delete the uploaded file |
| browser | `POST /join {code, name, device?, cohostToken?}` | `{code, id, knockId?, cohostToken}`; `code` is the session code (digits); pending until allowed; an allowed token rejoins without knocking |
| browser | `GET /<code>/knock`, `GET /<code>/stream` (SSE: state, preview, cohosts, levels, ack, bye), `GET /<code>/poll?rev=&ack=` | the polling fallback |
| browser | `GET /<code>/preview`, `GET /<code>/thumb/<key>` | JPEGs |
| browser | `POST /<code>/action {id, rev, type, ...args}` | `{ok, seq}`; 120/min per token |
| browser | `POST /<code>/upload {name, size, type}`, `POST /<code>/upload/<id>/chunk?n=` (raw 256 KB chunks), `POST /<code>/upload/<id>/finish` | image or PDF up to 25 MB; finish queues an `addSlide` action for the Mac |

Limits: 5 pending knocks, a knock expires after 2 minutes, 3 co-hosts, 2 streams per co-host, 50 per IP (a classroom behind one Wi-Fi), 600 in all, 80 MB of uploads in memory per room and 160 MB across all rooms (a new upload over either cap gets 503 "The server is busy with other uploads. Try again in a minute."; AppSail memory is 512 MB, `app-config.json`).

## Deploy

```sh
cd server/questions
catalyst init --project 53069000044891291 --org 60083782173   # writes .catalystrc (gitignored)
(cd appsail && npm install --omit=dev)
catalyst deploy --only appsail:greenroom -ni
```

It prints the AppSail URL. AppSail needs no Security Rules; `catalyst_auth` stays off
(the audience is anonymous). Never run a bare `catalyst deploy` from another folder
that would touch `sdk_signature`.

## Test

```sh
npm test    # node --test, no dependencies
```

## Threat note

- The host key is the only secret. It is shown once to the app that created the
  session, never stored (only SHA-256, compared in constant time), and needed for
  the full list, status changes and closing.
- Limits per `deviceId`: 5 questions and 60 votes per minute (counted in the Data
  Store). Per IP (last `X-Forwarded-For` hop, the one AppSail's proxy appends; in memory): 60 questions and 120 votes per minute,
  50 new device ids per hour; 1000 questions per session; SSE: 4 audience streams per IP, the
  host stream never counts. The host list is the newest 300 plus everything shown and the top 100 by votes. A device id is a random value in the page's localStorage, so this stops
  accidents and casual spam, not a determined script; anyone can mint new ids.
  Sessions can be created by anyone; add gateway rate limiting if that is abused.
- Text is trimmed, control characters removed, lengths capped, and stored as plain
  text. The page renders with `textContent` only and a strict Content-Security-Policy.
  Values reaching a ZCQL string are validated first (codes, digit ids, device ids).
- No personal data beyond an optional typed name. Rooms stop answering when they expire; the cleanup job
  (above) deletes sessions a week after that, with their questions and votes. Until it is scheduled, nothing is purged.

## Deploying

**Environment variables and deploys:** for a linked app the CLI treats `appsail/app-config.json` as the only source of truth, so a deploy REPLACES variables set in the console. `scripts/appsail-deploy-dev.sh` therefore reads `scripts/appsail-dev.env` (gitignored; `NAME=value` lines: `ZOHO_CLIENT_ID`, `ZOHO_CLIENT_SECRET`, `WORKDRIVE_TOKEN_KEY`, optional `PUBLIC_ORIGIN`), merges them into `app-config.json` for the deploy only and restores the committed file afterwards; it refuses to deploy without that file. `scripts/appsail-env-check.sh` lists the variable names the file lacks. While the tree has `appsail/guests.js`, it also refuses on any branch but `main` (the rooms branch borrows Development with `scripts/rooms-dev-swap.sh`, which keeps the way back). A production promote is a console step: set the same variables there.

`scripts/appsail-deploy-dev.sh` copies the site into `appsail/public/`, runs `npm test`, then `catalyst deploy --only appsail:greenroom -ni`
from `server/questions`. The CLI deploys to the Development environment only; production is a step in the Catalyst console.
Check `https://greenroom-50047860247.development.catalystappsail.in/` after the deploy.

## Live bytes in Stratus (resilient-cloud-design.md Phase 3)

Upload chunks, presenter thumbnails and the live preview go to a private Stratus bucket (`greenroom-live`) so any AppSail instance can serve them. Set env `LIVE_BUCKET=greenroom-live` on AppSail and on the `cleanup` function; unset, an in-memory twin is used (single instance). Keys live under `live/<sessionKey>/`, deleted when the room ends and by the nightly cleanup after 24 h.
