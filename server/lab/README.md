# Greenroom Lab on the web

Lab's own AppSail app, `greenroom-lab`, in the same Catalyst project as Greenroom: the same Data Store and accounts, its own address, code,
limits and tables (five of recordings, seven of labs, four of live sessions). Greenroom's app has nothing of Lab in it. Spec: `docs/specs/lab-web.md`. It runs in Development only; nothing is in Production.

## What is where

| | |
|---|---|
| `appsail/app.js`, `lab-app.js` | the server: what is mounted |
| `appsail/lab.js`, `lab-lib.js`, `lab-rules.js`, `lab-heat-rules.js`, `lab-who.js` | routes, Lab's view of the tables, what may be read, who may use Lab |
| `appsail/labs.js`, `labs-agent.js`, `labs-store.js`, `labs-rules.js`, `labs-codes.js`, `labs-mail.js`, `labs-care.js`, `labs-care-rules.js` | labs: the pages' routes, the laptops' calls, the seven tables and bookings, the pure rules, join codes, emails, requests to a laptop (LA7) |
| `appsail/live.js`, `live-fold.js`, `live-log.js`, `live-permit.js` | live sessions (`docs/specs/lab-crew.md`): the routes and checks, the pure rules read off a session's log, the four tables and the short memory in front of them, the signed permissions |
| `appsail/static-rules.js` | which file an address means |
| `appsail/upload-permission.js`, `upload-permission-rules.js`, `upload-http.js` | CR40's second WorkDrive consent (create files only) |
| `appsail/upload-grant.js` | the host's lasting permission (`LabUploadPermission`) and the short-lived passes made from it |
| `appsail/recording-upload.js`, `recording-upload-rules.js` | a laptop's upload of a recording ([API-live.md](API-live.md), "Uploading") |
| `appsail/upload-trial.js`, `upload-trial-run.js`, `upload-trial-rules.js`, `web/upload-trial/` | the trial of that permission (below). The run lives in one process |
| `web/live/` | the live session pages, `/live/?place=` (start) and `/live/?id=` (the session). The connection to a laptop is `live-link.js`; the messages on it are `Lab/Agent/PROTOCOL-live.md` |
| `web/` | Lab's pages: `/` (labs, or Today), `/request/`, `/new/` (create a lab, by a create link only), `/admin/`, `/recordings/`, `/session/?id=`, `/deleted/`, sign-in. The labs pages are `docs/specs/lab-admin.md` LA6 over `/api/labs`; their words and sums are `web/lab-rules.js` (tested by `test/pages-rules.test.js`), the frame `frame.js`, shared parts `lab-ui.js`, `lab.css` |
| `build.sh` | copies Greenroom's modules (whatever Lab's files require) and the shared web files into `appsail/`; the copies are not in git |
| `test/` | `npm test` here (runs `build.sh` first). `live-page.test.js` drives a headless Chrome with a throwaway profile and fake media devices (about a minute; skipped where there is no Chrome, `CHROME_PATH` to point at one) |

Change a shared module in `server/questions/appsail`, never its copy, and run both suites. Tests need the packages:
`(cd appsail && npm install --omit=dev)` here and in `server/questions/appsail`.

## Environment values

Put them in `server/lab/dev.env` (gitignored), one `NAME=value` per line.

| Name | Value |
|---|---|
| `ZOHO_CLIENT_ID`, `ZOHO_CLIENT_SECRET` | the same as Greenroom's: Lab renews WorkDrive access with them. Required |
| `WORKDRIVE_TOKEN_KEY` | **the same as Greenroom's**, or Lab cannot read the stored connections. Required in Production |
| `GREENROOM_ORIGIN` | Greenroom's address in this environment: Connect and Account are sent there. Required |
| `LAB_ORIGIN` | Lab's address, used in invitation mails. Unset: the request's own host. **The laptop agent needs it** (its host is part of what a laptop signs): unset, `/api/labs/agent/*` answers 503 |
| `PURGE_SECRET` | secret for the scheduled purge. Unset: that route is off |
| `CREATE_LINK_SECRET` | secret for making create links (LA11, below): a long random value, e.g. `openssl rand -hex 32`. Its own, not `PURGE_SECRET`, which sits in a console job. Unset: no link can be made, so no lab can be created. Links also need `LAB_PERMIT_KEY` and `LAB_ORIGIN` |
| `MAIL_FROM` | the fixed sender, as Greenroom's, when the person's own Zoho Mail is not allowed |
| `LAB_EMAIL_DOMAINS` | comma separated, e.g. `example.com`: whose members may use Lab: uploading, watching and being shared recordings, and the labs features. Exact domain, no subdomains. Empty: nobody. **Required** |
| `LAB_PERMIT_KEY` | Ed25519 private key, PKCS#8 DER in base64 on one line, that signs live sessions' permissions: `openssl genpkey -algorithm ed25519 -outform DER \| base64`. One per environment, and keep it: joined laptops pin the public half, so a new key means joining them again. Unset: no session can be started (503) |
| `LAB_UPLOAD_TRIAL` | `1`: the upload trial is there. Anything else: its page and routes are 404. Development only |
| `LIVE_CACHE_SEGMENT` | the Catalyst Cache segment: sign-in link state (needed with more than one instance) and laptops’ status (CR42). Unset: every check-in is written to `LabLaptop` |

Do not set `PUBLIC_ORIGIN` here (it would override `LAB_ORIGIN`), nor `ROOMS_FRONT` or `WEB_DARK`.

## Create and deploy (Development)

```sh
cd server/lab
catalyst init --project 53069000044891291 --org 60083782173   # writes .catalystrc (gitignored); keep catalyst.json as it is
(cd appsail && npm install --omit=dev)                         # a real install, not a link
./deploy-dev.sh
```

`catalyst.json` names `appsail` as `greenroom-lab` (`app-config.json`: node20, 512 MB). If the first deploy does not create the service, create it
with `catalyst appsail:add --name greenroom-lab --source "$PWD/appsail" --stack node20 --build ./`. The command prints the address: put it in
`LAB_ORIGIN` and deploy once more, and give it to the Lab Mac app (`Lab/App/LabService.swift`, `labOrigin`, now a placeholder).

Then, in the console: make the tables below, add `<LAB_ORIGIN>/api/labs/upload-permission/callback` to the Zoho client's redirect addresses, and a scheduled job that sends `POST <LAB_ORIGIN>/api/internal/lab-purge` with the header
`x-purge-secret: <PURGE_SECRET>` once a day. It empties Recently deleted after 30 days, settles WorkDrive edit grants and removes chat and notes that are safely with their recording (CR42). (Both also happen
while the app has traffic.) Greenroom's `/api/internal/library-purge` does nothing for Lab.

## Letting somebody create a lab (LA11)

No page offers to create a lab. It is done with a link you make and send yourself:

```
server/lab/create-link.sh ada@example.com
```

It asks the Development server, with `LAB_ORIGIN` and `CREATE_LINK_SECRET` from `dev.env`, and prints only the link. The link is for that
address (of `LAB_EMAIL_DOMAINS`), works once and ends after 7 days. It is not stored anywhere, so it cannot be taken back before it ends
(short of changing `LAB_PERMIT_KEY`, which also means joining every laptop again). The server must be deployed with the same secret.

## The upload trial (CR40)

Tries, with junk files, whether a "create files only" permission lets a laptop upload straight to the host's WorkDrive.

1. In the Zoho API console, the client of `ZOHO_CLIENT_ID`: add the redirect address `<LAB_ORIGIN>/api/labs/upload-permission/callback`.
2. In `dev.env`: `LAB_ORIGIN`, `LAB_UPLOAD_TRIAL=1`, and the settings above. Deploy to Development. One instance only (the trial keeps its permission in memory).
3. Open `<LAB_ORIGIN>/upload-trial/`, signed in, with WorkDrive connected: **Allow uploads**, approve on Zoho's page, then **Run with the
   70-minute wait** (or **Run the trial**, without it), and **Copy results**. Keep the page open until it says Done.

**Allow uploads** asks for `ZohoFiles.files.CREATE` alone; **Allow the wider permission** adds `WorkDrive.files.CREATE`, which the first run (2027-01-01) showed can
also replace files, copy them, make folders and make share links, given their ids. WorkDrive refuses chunked uploads of small files (33 MiB refused, 200 MiB taken).

The trial's refresh token stays in memory and is dropped after the run, not revoked. Zoho keeps at most 20 per person and client and
drops the oldest, so approving very many times could end the main connection.

## Tables

The same columns and types as the Greenroom table each mirrors. Text is Varchar unless it says otherwise. Until a table exists, Development
keeps its rows in memory (a restart loses them) and Production answers 503.

**`LabSession`**
- bigint: `started`, `ended`, `rev`, `updated`, `cancelled`, `host_seen_at`, `planned_at`
- Long Text: `crew`, `timeline`
- Varchar: `code`, `owner_id` (40), `owner_name` (80), `owner_email` (254), `title` (120), `youtube_id`, `trashed` (40), `play` (40), `mode`,
  `session_key` (90), `ended_by`, `host_email` (254), `host_name`, `planner_id` (40), `planner_name`, `planner_email` (254), `legacy_plan`,
  `zoom_meeting_id`, `room_rec`

**`LabPackage`**
- bigint: `size`, `length_s`, `updated`, `created`, `committed`, `up_done`, `up_total`, `up_at`
- Varchar: `session` (24), `owner_id` (40), `pkg_key` (80), `title` (120), `folder_id` (64), `dc` (8), `state` (12), `poster_id` (64),
  `versions_id`, `media_id`, `renders_id`, `sections_folder` (all 40)

**`LabAccess`**
- Long Text: `section_ids`
- Varchar: `session` (24), `email` (254), `role` (12), `invited_by` (40), `scope` (12), `video_mode` (12)

**`LabUploadPermission`** (the host's permission for laptops to upload; Production answers 503 until it exists)
- bigint: `created`
- Long Text: `refresh_token` (encrypted with `WORKDRIVE_TOKEN_KEY`)
- Varchar: `user_id` (40), `dc` (8), `zuid` (40), `scopes` (255)

**`LabGrant`**
- bigint: `tries`, `next_at`, `checked`, `updated`
- Varchar: `session` (24), `email` (254), `zoho_email` (254), `user_id` (40), `perm_id` (120), `state` (20), `code` (20)

Lab uses fewer columns than these (no rooms, crew, renders or sections), but the shared modules read and write rows in this shape.
It also reads and writes the account's shared tables: `DeviceLink`, `WorkDriveLink`, `ConnectionVault`, `ConnectionToken`, `OwnerNudge`
(Lab's rows there have `session` = `lab:<id>`).

## Tables of labs

`docs/specs/lab-admin.md` LA1. Every id is the server's own random text (32 hex), never a ROWID; times are milliseconds. `Text` is Catalyst's
long text column (10 000), needed wherever more than 255 characters can go in. Until a table exists, Development keeps its rows in memory and
Production answers 503, for reads too (an unread table must not look like "nobody" or "free").

| Table | Columns |
|---|---|
| `LabPlace` | `place` Varchar 32 (unique: it keeps a create link to one lab also across two servers), `name` Varchar 80, `owner_id` Varchar 40, `owner_email` Varchar 254, `created` bigint, `state` Varchar 12 |
| `LabMember` | `place` Varchar 32, `email` Varchar 254, `user_id` Varchar 40, `name` Varchar 80, `role` Varchar 12, `offered` Varchar 12 (`none`, `admin`, `owner`), `laptops` Text, `until_ms` bigint, `added_by` Varchar 254, `updated` bigint |
| `LabLaptop` | `laptop` Varchar 32, `place` Varchar 32, `name` Varchar 80, `kind` Varchar 80, `os_name` Varchar 80, `version` Varchar 40, `fingerprint` Varchar 64, `public_key` Text, `seen` bigint, `state` Varchar 12, `created` bigint, `health` Text, `health_ms` bigint, `tls_fp` Varchar 64, `bonjour_id` Varchar 64 (CR39; make both **before** deploying), `asleep_ms` bigint, `stay_off` bigint, `wake_mac` Varchar 17, `net` Varchar 32 (these four optional, LA15) |
| `LabBooking` | `booking`, `request_id`, `place`, `laptop` Varchar 32, `email` Varchar 254, `user_id` Varchar 40 and `name` Varchar 80 (both **not mandatory**: empty until the person signs in), `scheduled_by` Varchar 254 (optional, LA8), `starts_ms` bigint, `ends_ms` bigint, `state` Varchar 12, `about` Text, `decided_by` Varchar 254, `updated` bigint |
| `LabHistory` | `place` Varchar 32, `at_ms` bigint, `who_email` Varchar 254, `action` Varchar 32, `about` Text |
| `LabJoin` | `code_hash` Varchar 64, `fingerprint` Varchar 64, `public_key` Text, `name` Varchar 80, `kind` Varchar 80, `os_name` Varchar 80, `version` Varchar 40, `expires` bigint, `place` Varchar 32, `state` Varchar 12, `tries` bigint |
| `LabCare` | `care_id` Varchar 32, `place` Varchar 32, `laptop` Varchar 32, `verb` Varchar 16, `state` Varchar 12, `by_email` Varchar 254, `asked_ms` bigint, `expires_ms` bigint, `started_ms` bigint, `done_ms` bigint, `reason` Varchar 24, `target` Varchar 32 (optional, LA15: which laptop a wake is for) |

No new setting. A laptop's code is stored as an HMAC under `WORKDRIVE_TOKEN_KEY` (else `ZOHO_CLIENT_SECRET`); with neither, `join` answers
503. Invitations and request mails go the way share mails do, and link to `LAB_ORIGIN`.

## Tables of live sessions

[API-live.md](API-live.md) has the columns, types and why. **Make all four before deploying**: the labs pages now ask who holds each laptop, so
without them Production answers 503 on `GET /api/labs` too. Three columns must be ticked **Is Unique** (two people pressing at once are told apart
by them): `LabLive.live_id`, `LabLiveEvent.slot`, `LabLiveSlot.slot`.

`LabLiveSlot` also keeps what server instances must agree on (`lab-shared.js`, no new column): a laptop's used signatures
(`live_id` `nonce`, one row for every signed call but the polls, about one a minute for each laptop, cleared after 10 minutes) and the
lock on a recording's notes (`live_id` `lock`, gone when the note is written). So it is needed for joining a laptop too.

| Table | Columns |
|---|---|
| `LabLive` | `live_id` Varchar 32 unique, `place` Varchar 32, `state` Varchar 8, `host_email` Varchar 254, `started_ms` bigint, `ended_ms` bigint |
| `LabLiveEvent` | `slot` Varchar 48 unique, `live_id` Varchar 32, `seq_no` bigint (search index), `at_ms` bigint, `event` Varchar 16, `actor` Varchar 40, `about` Text |
| `LabLiveSlot` | `slot` Varchar 80 unique, `live_id` Varchar 32, `holder` Varchar 40, `at_ms` bigint |
| `LabLiveSignal` | `signal_id` Varchar 32, `live_id` Varchar 32, `laptop` Varchar 32, `person` Varchar 40, `direction` Varchar 8, `conn` Varchar 32, `kind` Varchar 8, `about` Text, `expires_ms` bigint |

## Routes

`/api/labs/live...` (live sessions: [API-live.md](API-live.md)); `/api/labs/...` (labs: the pages, and `/api/labs/agent/*` for the laptop agent, by signature only; every request and answer is in
[API-labs.md](API-labs.md)); `/health`; `/api/lab/...` (the twins of `/api/library/`, plus `view`, `file` and `heat?take=&device=`: spec LW5, LW8); `GET /api/account/me`; `GET /api/workdrive/status`;
`GET|POST /api/workdrive/connect` (both lead to Greenroom); `GET /api/directory/search|recent|people`; `POST /api/internal/lab-purge`;
`POST /api/internal/lab-create-link`.
The Lab Mac app signs in here, on Lab's own page: `POST /api/account/link`, `GET /api/account/link/<code>`, `POST …/approve` (Lab's page `/app/link/`;
only an account of `LAB_EMAIL_DOMAINS`, else 403 `labs_domain`) and `POST /api/account/devices/current/revoke`. The answers, limits and `DeviceLink` rows are
`auth.js`'s, as on Greenroom's address; with more than one instance `LIVE_CACHE_SEGMENT` must be set or a sign-in can miss its link.
The device list, `/api/account/connections`, `/api/workdrive/token` and `disconnect` stay on Greenroom's address.

A signed address is made with a key of Lab's own, so it works only here. Streams: 12 per person and 24 in all for video and sound, 8 and 16 for
data files, 2 logs being cleaned at once.

## What must be tested live

1. **Web sign-in on a second address.** Catalyst's cookie belongs to one host, so a Greenroom sign-in is not expected to carry over: the
   person signs in once on Lab's address. Check that the sign-in form loads there, returns to `/app/`, and that the console's authorized
   domains need Lab's address.
2. A device token issued by Greenroom is accepted here (same `DeviceLink` rows).
3. Zoho: Lab never is an OAuth redirect address (connect happens on Greenroom's), so no new approval is expected. Check that renewing a
   WorkDrive access token from this app works with the same client and `WORKDRIVE_TOKEN_KEY`.
4. "Connect" and "Allow Zoho Mail" from a Lab page: the new tab is Greenroom's (which may ask to sign in there); it closes, and the Lab page
   sees the change when you return to it.
5. Data Store permissions for the four new tables from this app; Catalyst Mail from `MAIL_FROM`; the people picker.
6. Every WorkDrive call (folder listing, download links, streaming with a range, trash, permissions) has only run against a fake.
7. The video actually playing: the tests and renders use stand-in bytes.

Labs, live only:

8. The seven tables: that the console accepts these column names, and that ZCQL answers `at_ms < n ORDER BY at_ms DESC` on `LabHistory`.
9. Bookings rest on a row being readable as soon as its insert has answered. Try two people booking one time at once on the deployed app.
10. The agent's calls through Catalyst's gateway: `POST` with no account, the three `x-lab-*` headers arriving unchanged, and the path the app
    sees being the one the agent signed (`did` too). Security rules must let `/api/labs/agent/*` through unauthenticated.
11. A real agent's key and DER signature (the tests sign with Node), and that the per-address limits see the client's address.

Looking after a laptop (LA7). **Make `LabCare` and the `health`, `health_ms` columns before deploying**, or Production answers 503 on the
Laptops tab and to every `here`.

12. A real agent: each of the six requests carried out and answered, on a Mac and on a PC, and `health` as that agent sends it.
13. That AppSail can read the newest agent version from the published `lab/latest` file within 5 seconds.
14. Two running servers: one request handed out once. The names of apps left open are held by one server only.


Live sessions, live only:

15. That ticking Is Unique makes a second insert of the same value fail, and that the error says "duplicate" or "unique" (`live-log.js` looks for
    those words; with the column not unique it falls back to reading back, which is weaker).
16. ZCQL `seq_no > n ORDER BY seq_no` on `LabLiveEvent`, and a row being readable as soon as its insert has answered.
17. The agent's `live` and `signal` calls through the gateway, unauthenticated, once a second from several laptops.
18. A real agent verifying a signed permission and order, and a real page and laptop connecting through the introductions.
19. Reads a minute against the estimate (API-live.md, "What polling costs"), and two running servers.

Uploading (CR40), with the real WorkDrive:

20. The consent from the live page (the redirect address registered, `LabUploadPermission` made).
21. A laptop's whole files and chunks with the pass; the server committing an upload session with the main connection; moving a file between
    folders (`PATCH parent_id`) and renaming it; a recording with a video over 64 MiB playing on the recording page.
