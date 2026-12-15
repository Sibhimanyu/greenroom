# Greenroom audience questions (Zoho Catalyst AppSail)

Stage mode lets the audience send questions from their phones. One Catalyst
AppSail app (Node 20, `node:http`, only `zcatalyst-sdk-node`) named `greenroom`
serves the audience page and the JSON API, and keeps everything in the Data Store.

- Audience page: `https://greenroom-50047860247.development.catalystappsail.in/` (enter the code),
  or straight in with `/<CODE>` or `/#<CODE>` or `/?c=<CODE>`.
- API base: `https://greenroom-50047860247.development.catalystappsail.in/api/questions`
- Health: `/health`. Layout: `catalyst.json`, `appsail/{app.js, core.js, rules.js, store.js, bus.js, public/}`.
  Other Greenroom web features can live under other paths of the same app.

## Endpoints (JSON; host = header `X-Host-Key: <hostKey>`)

| Who | Call | Answer |
|---|---|---|
| anyone | `POST /session {title?}` | `{code, hostKey}` (code: 6 chars of `23456789ABCDEFGHJKMNPQRSTUVWXYZ`; the host key is 32 random bytes, only its SHA-256 is stored; 24 h expiry) |
| audience | `GET /session/:code` | `{title, open}`; 404 if unknown or expired |
| audience | `POST /session/:code/question {text, name?, deviceId}` | `201 {id}`; text 1-280, name 0-40 |
| audience | `GET /session/:code/public` | questions not hidden, with votes (answered last, then votes, then newest) |
| audience | `POST /question/:id/vote {deviceId}` | `{votes, voted}`; one per device |
| host | `GET /session/:code/questions?since=<iso>` | all questions incl. hidden (`since` filters on creation time) |
| host | `POST /question/:id/status {status}` | `new`, `shown`, `answered` or `hidden` |
| host | `POST /session/:code/close` | stops new questions and votes |
| both | `GET /session/:code/stream` | Server-Sent Events: `event: change` whenever the session changed; re-read the list. Needs fetch streaming for the host (EventSource cannot send the key header) |

Pages and the host app keep polling as the fallback (4 s) when the stream drops.
The stream is only a cache of who is listening; the Data Store is the truth, so a
restart loses nothing.

Tables (Development): `QSession` (code, host_key_hash, title, is_open, expires_at),
`Question` (session_code, qbody, qname, votes, status, device_id, created_ms),
`QVote` (question_id, device_id, created_ms). Created in the console/API, not by deploy.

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
  Store). Per IP (last `X-Forwarded-For` hop, the one AppSail's proxy appends; in memory): 10 questions and 120 votes per minute,
  50 new device ids per hour; 1000 questions per session; SSE: 4 audience streams per IP, the
  host stream never counts. The host list is the newest 300 plus everything shown and the top 100 by votes. A device id is a random value in the page's localStorage, so this stops
  accidents and casual spam, not a determined script; anyone can mint new ids.
  Sessions can be created by anyone; add gateway rate limiting if that is abused.
- Text is trimmed, control characters removed, lengths capped, and stored as plain
  text. The page renders with `textContent` only and a strict Content-Security-Policy.
  Values reaching a ZCQL string are validated first (codes, digit ids, device ids).
- No personal data beyond an optional typed name. Sessions stop answering after 24 h;
  rows are not purged automatically yet (delete old `QSession`/`Question`/`QVote` rows
  from the console, or add a cron).
