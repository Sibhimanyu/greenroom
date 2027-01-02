# Live sessions: the requests and answers

Spec: `docs/specs/lab-crew.md` (CR11 to CR17, CR21, CR25 to CR27, CR30, CR34, CR35, CR38). The same conventions as [API-labs.md](API-labs.md): all sample
data is made up, times are milliseconds since 1970, ids (`session`, `place`, `laptop`, `conn`, `signal`) are 32 hex characters, a key marked `?` may
be absent. The pages live under `/api/labs/live`, the laptops under `/api/labs/agent/`.

## Tables (make these by hand; four)

`Text` is Catalyst's long text (10 000). **"Unique" means the column's "Is Unique" box must be ticked**: it is what decides races between two
servers. Until a table exists, Development keeps its rows in memory and Production answers 503.

| Table | Columns |
|---|---|
| `LabLive` | `live_id` Varchar 32 **unique**, `place` Varchar 32, `state` Varchar 8 (`open`, `ended`), `host_email` Varchar 254, `started_ms` bigint, `ended_ms` bigint |
| `LabLiveEvent` | `slot` Varchar 48 **unique** (`<live_id>:<seq_no>`), `live_id` Varchar 32, `seq_no` bigint (search index), `at_ms` bigint, `event` Varchar 16, `actor` Varchar 40, `about` Text |
| `LabLiveSlot` | `slot` Varchar 80 **unique** (`l:<laptop>` a laptop held by a session, `p:<live_id>:<who>` who was last seen), `live_id` Varchar 32, `holder` Varchar 40 (a claim: the place; else the person or laptop), `at_ms` bigint |
| `LabLiveSignal` | `signal_id` Varchar 32, `live_id` Varchar 32, `laptop` Varchar 32, `person` Varchar 40, `direction` Varchar 8 (`laptop`, `page`), `conn` Varchar 32, `kind` Varchar 8, `about` Text, `expires_ms` bigint |

A start that cannot write its first log line removes its `LabLive` row and lets the laptop go. An `open` row with no log line five
minutes after it was made (left by an older start) is removed the next time the open sessions are looked through.

`LabLiveEvent` is the session: an append-only log, numbered without gaps. A session's state is that log read in order, so every server works out the
same state. To change something a server reads the log, decides, and writes the next number; if the unique column refuses, somebody else was first
and it decides again.

## Who is who

`role` is `host`, `operator` or `moderator`. **Starter**: who started the session; the laptops are held by their booking (LA9), or by being owner or admin, The host is the starter until an operator takes over (CR30).
**A recording belongs to whoever is the host when it starts** (when Record is pressed), and a later take-over or take-back does not move it. The
server stores that person with the take; a page cannot choose them. Crew are invited by email and need not be members of the lab.

| | host | operator | moderator |
|---|---|---|---|
| watch, chat, notes, hold to talk | yes | yes | yes |
| control, record, stop, next tester, tester label, add and change sections | yes | yes | |
| invite, change role, remove, answer a join request, end | yes | | |
| take over when the host is away | | yes | |

Somebody who is not crew gets `404` from every route here, except the two for asking to join (with the session's link).

## Errors

As API-labs.md, plus:

| Status | `code` | When |
|---|---|---|
| 403 | `role` | your role may not do this |
| 404 | `not_found` | no such session, or not yours to see |
| 409 | `ended` | the session is over |
| 409 | `busy` | start: a laptop is in another session (`laptops`: ids) |
| 409 | `no_access` | start: you may not use a laptop now (`laptops`) |
| 409 | `offline`, `old_agent`, `permissions` | start: a laptop is not connected, or its agent cannot run sessions (`laptops`); record: not connected |
| 409 | `gone` | that laptop is not (or no longer) in this session |
| 409 | `host_workdrive` | record: the host has not connected WorkDrive (whoever pressed). Stopping is never refused |
| 409 | `host_upload` | record: the host has not allowed uploads ("Uploading"). Stopping is never refused |
| 409 | `finishing` | the laptop is being freed up, or its time has ran out: nothing new starts on it |
| 409 | `stopping` | record: the last recording is still being saved |
| 409 | `changed` | next tester: somebody else already did it |
| 409 | `not_recording` | section: that laptop (or, with `all`, any) is not recording, or that recording is over |
| 409 | `no_section` | section rename: it was removed |
| 409 | `held` | control: somebody else has it (`by`) |
| 409 | `asked` | control: somebody else is already asking |
| 409 | `talking` | somebody else is talking on that laptop (`by`) |
| 409 | `already`, `full` | crew: there already; too many people, requests, messages, or sections in one recording |
| 409 | `not_away` | take over: the host is connected (or somebody has just taken over) |
| 409 | `declined` | ask to join: the host said no three times, or you were removed |
| 429 | `slow_down` | 240 writes a minute a person (signals: 600) |
| 503 | `not_ready` | tables not there, or no `LAB_PERMIT_KEY` |

## Page routes (`/api/labs/live`)

### `GET /api/labs/live`: my open sessions

`{"sessions": [{"session": "a1…", "place": "0f…", "lab": "Northside Lab", "name": "Checkout test", "host": "Meera", "role": "operator", "started": 1798700000000, "laptops": ["Lab-01"]}]}`

### `GET /api/labs/live/laptops?place=`: what I may start on

```json
{"laptops": [{"laptop": "1a…", "name": "Lab-01", "kind": "MacBook Air", "online": true, "ready": true, "why": "", "until": 1798725600000}], "workdrive": true, "uploads": true}
```
`uploads` false: I have not allowed uploads ("Uploading"), so the same applies.
`workdrive` false: I have not connected WorkDrive, so as host I could start a session but not a recording.
Only laptops I may use now (a booking of mine running now, or I am owner or admin and nobody else's is; `API-labs.md` "Who is a host"). `ready` false, `why`: `busy`, `offline`,
`old_agent`. `until`: when my booking runs out, 0 when it is as owner or admin.

### `POST /api/labs/live`: start

```json
{"place": "0f…", "name": "Checkout test", "website": "https://shop.example.com", "laptops": ["1a…", "2b…"],
 "crew": [{"email": "arun@example.com", "role": "operator"}], "tz": "Europe/London"}
```
→ `{"session": "a1…", "mail"?: "sent"}`. `name` 1 to 80; `website` empty or a web address (`https://` added to one without a scheme; only `http` and `https`, no user name or password, at most 500: docs/specs/lab-words.md, "Web addresses"); 1 to 10
laptops; at most 12 crew; `tz` decides when "overnight" is (3 o'clock there; UTC when absent). All laptops or none. There are no tasks to give
(LW9): a `tasks` from an old page is ignored, as is the one in an old session's log.

### `GET /api/labs/live/:session`

For crew: `{"n": 12, "h": "9f…", "every": 1000, "now": …, "state": Snapshot, "items": [Message]}` (every message so far).
For somebody signed in who is not crew (they hold the link): `{"session": "a1…", "you": "outside"|"asked"|"declined", "name": "Checkout test", "lab": "Northside Lab", "host": "Meera"}`.
When ended: the starter, the last host and whoever owns a recording get `{"ended": Ended}`, other crew `{"ended": {}}`, everybody else 404.

### `GET /api/labs/live/:session/changes?since=<n>&h=<h>&signals=1&got=<id,id>`: poll this

`{"n": 14, "h": "77…", "every": 1000, "now": …, "state"?: Snapshot, "items": [Message], "signals"?: [Signal]}`

- `state` is there only when `h` differs from what you sent. `items`: chat and notes numbered after `since`.
- `every`: how many milliseconds to wait before the next one: 1000 while something records, somebody talks or something changed in the last
  minute, else 3000.
- `signals=1` while a connection is being set up: the laptops' messages for you. Send their ids back in `got` once handled.
- Polling is also how the server knows you are here (a person is away after 40 seconds, a laptop after 30). A hidden tab must still poll at least every 20 seconds.
- Ended or removed: the answers of the route above (`ended`), or 404.

**Snapshot**
```json
{"session": "a1…", "place": "0f…", "lab": "Northside Lab", "name": "Checkout test", "website": "https://shop.example.com",
 "started": 1798700000000,
 "you": {"email": "arun@example.com", "role": "operator", "starter": false, "mayTakeOver": false, "mayTakeBack": false},
 "host": {"email": "meera@example.com", "name": "Meera", "away": false},
 "crew": [{"email": "meera@example.com", "name": "Meera", "role": "host", "here": true, "starter"?: true}],
 "knocks"?: [{"email": "divya@example.com", "name": "Divya", "at": 1798700500000}],
 "laptops": [{"laptop": "1a…", "name": "Lab-01", "kind": "MacBook Air", "key": "MFkwEwYH…", "connected": true, "lostAt": 0, "tester": "Tester 3", "round": 3,
              "rec": {"state": "on", "take": 2, "since": 1798700100000, "problem": ""},
              "sections"?: [{"id": 41, "n": 1, "name": "Find a bread tin", "from": 26.4}],
              "control": {"email": "meera@example.com", "name": "Meera", "until": 1798700900000},
              "ask": null, "talk": {"email": "arun@example.com", "name": "Arun"}, "finishing": ""}],
 "left": [{"laptop": "2b…", "name": "Lab-02", "reason": "freed", "by"?: "Priya", "at": 1798700800000}]}
```
`laptops[].until` is when the booking the laptop is used under ends (left out when there is none); both apps say the last 10 and 2 minutes of it.

`crew[].starter` is there for who started the session only; they cannot be changed or removed. `laptops[].key` is the laptop's enrolled public key (SPKI DER, base64): the page refuses an answer it did not sign.
`knocks` is for the host only, and so is `left[].by`. `rec.state`: `off`, `starting` (the laptop has not said yet), `on`, `stopping`.
`rec.asked` (ms, the server's clock) is there while `starting`: when Record was pressed.
`rec.problem` after a recording that did not start or stopped by itself: `disk`, `camera`, `mic`, `screen`, `permission`, `other`, or
`no_answer` (the server's: see below).

A connected laptop in a snapshot has `missing` (API-labs.md) as the last sweep read it (every 15 seconds; the laptop reports each minute),
and `askable`: those of `accessibility` and `input` the page may send `permission.ask` for, which only an agent from 0.1.15 takes from the
web (told apart by its version).

### A laptop that is not heard from (pages and the Mac app say the same)

- A connected laptop with its screen off, locked or on battery has `screenOff`, `locked`, `onBattery` (as `API-labs.md`, LA15).
- A laptop with 10 GB or less free at its last `here` has `freeBytes`: "Lab-01 has 8 GB left".
- A laptop that went to sleep (API-labs.md, `asleep`) is at once `asleep: true` and `connected: false`: "<name> went to sleep".
- A laptop of a web session is `connected: false` after **30 seconds** without a question from it (`lostAt`: when it was last heard). Words:
  "Lab-01 has not been heard since 12:11" and "Check that it is awake and has internet." Record is not offered on it (`record` answers 409
  `offline`).
- `starting` for 20 seconds (`now - rec.asked`): "Not recording: Lab-01 has not answered" in the place of "Starting…", with **Cancel
  recording**: `/record` with `on: false`. An order that old, or to a laptop that is not connected, is withdrawn at once (`off`, no take).
- The rule that keeps a laptop from starting by surprise: **an order to record lives 60 seconds.** Not confirmed by then, the server withdraws
  it (`off`, `problem: "no_answer"`, no take) and every later answer to the laptop says `record: false`. Press Record again when it is back.
  A laptop that did begin, and could not say so for those 60 seconds, stops and saves when it is heard again; the server has no take for
  that file, so it stays on the laptop.
- Ending: what never began is not a recording ("Nothing was recorded on Lab-01: it has not begun to record."). One that was recording and is
  not connected: "Its recording stops and is saved when it is back."
- Every call from Lab's pages is given 15 seconds. A change with no answer is said as not sent (offline: nothing changed) or not known.
`sections` is there while a recording is being made or saved: the current take's, in order. `n` is its number (not used again when one is
removed), `name` is "Section `n`" when nobody gave one, `from` is seconds from the take's start as far as the server knows it (`rec.since`);
each runs until the next.
`finishing` and `left[].reason`: `freed` (an admin), `time` (booking or access ran out), `removed` (the laptop left the lab).
A laptop or `left` entry also has `access: true` when `freed` is because the starter's access was ended or narrowed (an admin, or their
own cancel), not by Free up. That is heard at once, not at the next sweep: every action on that laptop answers 409 `finishing`, permits
are not given, control and talking are let go, and the laptop's agent gets `crew: []`, so it closes what is open. The recording is saved
first, then the laptop leaves. A booking that simply runs out is `time` and keeps working until the recording is stopped.

**Message**: `{"n": 9, "kind": "note", "text": "Missed the basket icon.", "email": "ravi@example.com", "name": "Ravi", "laptop": "1a…", "laptopName": "Lab-01", "tester": "Tester 3", "take": 2, "t": 374, "at": 1798700474000}`
(`take` 0 and `t` -1 when nothing was recording; `t` is seconds into the recording).

**Ended**
```json
{"session": "a1…", "place": "0f…", "lab": "Northside Lab", "name": "Checkout test", "started": …, "ended": …, "reason": "host",
 "takes": [{"take": 2, "laptop": "1a…", "laptopName": "Lab-01", "tester": "Tester 3", "started": …, "ended": …, "owner": {"email": "meera@example.com", "name": "Meera"}}]}
```
`reason`: `host`, `idle` (nobody connected for 30 minutes), `night`, `laptops` (none left), `lab` (the lab was deleted).

### `GET /api/labs/live/:session/log`

Crew while open; after the end only the starter, the last host and whoever owns a recording. Messages whose words have left the log (CR42, "Uploading") are not among `items`. `{"items": [Message], "talk": [{"email", "name", "laptop", "take", "t", "from", "to"}], "takes": [...]}`.
Each take here also has `tasks`: its sections as a recording stores them (LW8), earlier takes' too.

### Writes

All `POST` unless said, with `x-greenroom: 1`; each answers `{"ok": true}` unless said.

| Route (after `/api/labs/live/:session`) | Who | Body |
|---|---|---|
| `/ask` | not crew, with the link | `{}` → `{"you": "asked"}` |
| `/answer` | host | `{"email", "yes": true, "role": "moderator"}`; `{"email", "yes": false}` |
| `/crew` | host | `{"email", "role", "tz"?}` → `{"ok": true, "mail": "sent"}` |
| `/crew/change` | host | `{"email", "role"}` (not the starter, not yourself) |
| `/crew/remove` | host | `{"email"}` (not the starter, not yourself) |
| `/leave` | crew but the host | `{}` |
| `/host` | operator; the starter | `{"do": "takeover"}` or `{"do": "takeback"}` |
| `/tester` | host, operator | `{"laptop", "label"}` (1 to 40) |
| `/next` | host, operator | `{"laptop", "round", "label"?}`: `round` is the one in your snapshot, so two presses are one |
| `/record` | host, operator | `{"laptops": ["1a…", "2b…"], "on": true, "camera"?: false, "microphone"?: false}`: all together or none. Already so: still 200, and a different `camera` or `microphone` changes nothing. `camera: false`: record without the camera. `microphone: false`: no microphone track in the file; Listen and the crew's voices are as before. 409 `old_agent` with `laptops`: that agent cannot, and nothing starts |
| `/control` | host, operator | `{"laptop", "do": "take"\|"ask"\|"yes"\|"no"\|"release"\|"use"}` |
| `/talk` | crew | `{"laptop", "on": true}`; repeat every 4 seconds while held (it lapses after 10), `false` on release |
| `/section` | host, operator | `{"do": "add", "laptop" \| "all": true, "name"?, "ago"?}` → `{"ok": true, "sections": [{"laptop", "take", "id", "n"}]}`; `{"do": "rename", "sections": [{"laptop", "take", "id"}], "name"}`; `{"do": "remove", "sections": […]}` |
| `/say` | crew | `{"laptop", "kind": "chat"\|"note", "text", "to"?, "tag"?}` (1 to 1000; `to`: "Private messages"). `tag` (a note only): `confused`, `bug`, `quote` or `delight`, the Mac's quick tags; with a tag `text` may be empty. A message read back has `tag`, and `bare: true` when it was a tag alone (its `text` is then the tag's name); `notes.jsonl` has `tag`, `tagName` and the typed words only |
| `/end` | host | `{}` (twice is fine) |
| `/signal` | crew | `{"laptop", "conn", "kind": "offer"\|"answer"\|"address", "data"}` (data at most 8000) |
| `/permit` | crew | `{"laptop", "fingerprint"}` → `{"permit": "…", "expires": …}` (a browser's) |
| `/screen-on` | host | `{"laptop"}`: turns its dark screen on (LA15). 409 `screen_on`: it is on. Starting a session does it by itself |
| `/mac-permit` | crew, from a linked Mac | `{"laptop", "fingerprint"}`: "The Lab Mac app" |

**Control (CR12, CR26).** `take`: the host always; an operator only when nobody has it. `ask`: while somebody else has it; they answer `yes` or `no`
(the request lapses after 2 minutes). It is free again 2 minutes after the last `take` or `use`: the controller's page sends `use` about every 30
seconds while they are really using it. **Talk.** One at a time per laptop; talking on one laptop ends your talk on another.

## The Lab Mac app: one session with the web (CR39 step 2)

A linked Mac (`Authorization: Bearer <device token>`) is one more page of an ordinary session. It calls the page routes above as they are
written, with the same roles, bodies, answers and errors. No `x-greenroom` header is needed. A bad token is 401 (never answered by a cookie).

| It calls | For |
|---|---|
| `GET /api/labs/live`, `GET /api/labs/live/laptops?place=` | open sessions it is crew of; what it may start on |
| `POST /api/labs/live` | start, on one or several laptops |
| `GET /:session`, `GET /:session/changes` (without `signals`), `GET /:session/log` | state, messages, ended. It polls as a page does (`every`; at least every 20 s when hidden): that is how it counts as here |
| `/ask` `/answer` `/crew` `/crew/change` `/crew/remove` `/leave` `/host` | knocks, invites, roles, take-over and take-back |
| `/tester` `/next` `/record` `/section` `/say` `/end` | tester's name, next tester, record and stop, sections, notes and chat, end |
| `/control` `/talk` | who may send input and voice. The laptop obeys these, not the Mac |
| `/mac-permit` (instead of `/permit` and `/signal`) | being let in to each laptop |

In `GET laptops?place=` a linked Mac also gets, on each laptop, `"bonjour"` and `"mac": true|false` (`false`: the laptop's agent is too old to
take a Mac; it still works for browsers). `409 host_upload` and `host_workdrive` are put right on the website (`<LAB_ORIGIN>/live/`), which the
Mac opens in the browser. Recordings and their upload are the website's (`GET /api/lab/sessions`, `ended.takes`, `recordings`).

### `POST /api/labs/live/:session/mac-permit`

`{"laptop": "1a…", "fingerprint": "<SHA-256 of this Mac's TLS certificate, 64 hex; colons and capitals allowed>"}` →

```json
{"permit": "<signed>", "expires": 1798700120000, "person": "17000000001", "role": "operator",
 "laptop": {"laptop": "1a…", "name": "Lab-01", "fingerprint": "<the laptop's TLS certificate, 64 hex>", "bonjour": "<id in its TXT record>"}}
```

- **Who:** anybody in the crew, any role. The permit carries the role they have at that moment.
- **Errors:** `404` (no such session, or not crew), `409` `ended`, `gone`, `finishing`, `old_agent`; `400`; `503 not_ready`.
- **Renewal:** the same call about every minute per laptop (`exp - iat` is 120000); send the new one on the control stream as
  `{"type":"permit","permit":"…"}`. A changed `role` in the answer: the laptop has closed the connection; connect again with this permit.
- **Taken back:** the call stops answering 200 (`404`, `ended`, `gone`, `finishing`): close that connection. The laptop closes it by itself too.

**Connecting** (`Lab/Agent/PROTOCOL.md` 18): find the laptop by its Bonjour id, pin `laptop.fingerprint`, and send `permit` in every `open`.
Not found: "not on this network", never another laptop. The laptop learns the crew with its poll, so a first `not_paired` is tried again every
second for 20 seconds.

### What the laptop does with it

- `here` says `"mac": 2`. Without it the server answers `/mac-permit` with `old_agent`.
- **Nothing is added to the order, and no `macorder` is used.** The ordinary `session` in the `live` answer is all it needs: its signed `order`
  (kind `order`, naming the session) and its `crew`. While a good, current order for session S is held, whoever started S and from where, a
  connection whose certificate never paired is served only if its `open` carries a `mac` permit with: a good signature by the pinned key,
  `kind` `"mac"`, `laptop` itself, `session` S, `exp` not passed (server time, 30 s allowance), `fp` the certificate of this connection, and
  `person` in `crew` with exactly `role` (`host`, `operator`, `moderator`).
  The payload: `{"kind": "mac", "kid", "laptop", "session", "person", "role", "fp", "iat", "exp"}`.
- Browsers and Macs are members alike, in any number and mix; one person may be in from both.
- **Who may do what** is as for browsers (`PROTOCOL-live.md` 4): input only from the connection whose `person` is `control`; voice only from
  `talk`; drawing, pointing, laptop controls and commands, identify, calibrate and asking for a permission only from `host` and `operator`;
  a moderator watches, listens, talks, asks for the live heatmap and renews. Recording is started and stopped only by the order; the Mac's own
  recording and control requests outside it are refused (`not_allowed`).
- **Closed** (`error` `access_ended`): at once when the answer has `"session": null`, the person is gone from `crew` or has another role, or the
  laptop is being handed back (`crew: []`); and 30 s after the last permit of that connection ran out.
- A Mac paired by code is answered `busy` while a session is on, as now. Outside a lab nothing changes.

## Private messages (CR49)

`/say` with `"to": "<email of somebody else in the crew>"` and `"kind": "chat"` is private. `laptop` is accepted and ignored. Errors beside
those of `/say`: `400` (a note, or to yourself), `409 not_crew` ("They are not in the session.").

- Its Message has `"private": true` and `"to": {"email", "name"}`, with `n`, `email`, `name`, `text`, `at`; `laptop`, `laptopName` and `tester`
  are `""`, `take` 0 and `t` -1. It is in `items` (the first answer and `changes`) **for its sender and its recipient only**. A reply is a
  private message back to `email`.
- Never in `GET /:session/log`, the ended view, `notes.jsonl`, `chat.jsonl`, `lab-web.json` or a server's log, and never sent to a laptop.
- The words are deleted when the session ends, however it ends, for both; a purge finishes that if a server stopped in between.

## Old: the Mac's own sessions (`/api/labs/live/mac`, CR39 step 1), to be removed

**Kept only until the Mac app has moved to "The Lab Mac app" above. Build nothing new on these.**

A Mac session is one person, one laptop, in the same log and with the same claim as a web session, so bookings, admin rights, removal, freeing up, CR14 and
"one use at a time" are the same code. No page takes part: every web route answers 404 for it and it is not in `GET /api/labs/live`. It writes no rows of
its own in the lab's history (web sessions write none either). Nothing records on the laptop. **Only a linked Mac** (device token) may call these; a web
sign-in is 403 `forbidden`.

| Route | Body → answer |
|---|---|
| `GET mac/laptops` | → `{"laptops": [{"place", "lab", "laptop", "name", "kind", "online", "ready", "why", "until", "bonjour", "missing"?}]}`: what you may use now, over all your labs. `why`: `""`, `offline`, `old_agent`, `permissions` (`missing` names them, API-labs.md), `busy`. `until`: your booking's end, else 0 |
| `POST mac` | `{"place", "laptop", "fingerprint", "tz"?}` → `{"session", "permit", "expires", "laptop": {"laptop", "name", "fingerprint", "bonjour"}}`. 409 `no_access`, `offline`, `old_agent`, `permissions` (with `missing`), `busy`. Your own earlier Mac session on that laptop ends first |
| `GET mac/:session` | → `{"state": "on", "ready", "connected"}` (`ready`: the laptop has the order, connect now) or `{"state": "ended", "reason"}` |
| `POST mac/:session/renew` | `{"fingerprint"}` → `{"permit", "expires"}`, about every minute. 409 `ended` with `reason`; `other_mac` |
| `POST mac/:session/end` | `{}` (twice is fine) |

`fingerprint` is SHA-256 of the Mac's TLS certificate (hex, colons and capitals allowed). `reason`: `time` (booking over), `freed`, `removed`,
`lab` (taken away), `host` (ended), `idle`, `night`.

**To the laptop**, the `live` answer is `{"state": "linked", "time", "every": 1000, "session": null, "mac": {"id", "order"}}` (an older agent sees no
session). The poll may carry `"mac_ready": "<id>"` once the order is held. Signed (same key and format as below): `mac` permit
`{"kind": "mac", "laptop", "session", "person", "role": "host", "fp", "iat", "exp"}`, and `macorder`, the same fields under `"kind": "macorder"`,
`fp` naming the one certificate this session may come from. Both live 2 minutes.

## Sections (CR38, LW9)

A section belongs to one laptop's one take. It is added only while that laptop says it is recording (`rec.state` `on`); `all` takes every laptop
that is, leaving out one being freed up. **Its time is the server's time when the request came**, less `ago`: how many milliseconds earlier the
press was, which a page sends when it had to try again. More than 10 000 counts as 10 000, and never before the take began. A name is at most 200
characters; control characters and runs of spaces become one space; empty means "Section `n`".

**Two presses are one.** A section of that take within 2 seconds of the new one is answered instead (a double press, or two people at once), so
both pages name the same section and the last name kept wins. A take holds 100 sections, and numbers stop at 999.

Rename and remove take the sections by laptop, take and id (several after "add to all"), and work until the take is saved (`stopping` too, so a
name still being typed at Stop is kept). Ones whose recording is over are left out; with none left the answer is `not_recording`. Removing one
that is gone is fine.

In the log: `secAdd` `{"on": [{"laptop", "take", "at"}], "name"?}` (the section's `id` is this event's number), `secName` `{"on": [{"laptop",
"take", "id"}], "name"}`, `secDel` `{"on": […]}`. `sectionTasks(sections, start, end)` in `appsail/live-fold.js` turns a take's folded sections into
LW8's `tasks` (`[{name, n, from, to}]`, seconds, in order, not overlapping, none empty), for the upload. The laptop is never sent any of it.

## The laptop agent

Signed exactly as in API-labs.md. Agent 0.1.13 calls neither route and is answered as before.

**What changes in the old routes, only for a request with `"live": 1`:** the answers to `confirm` (yes) and `here` also carry
`"permit_key": "<base64 SPKI DER, Ed25519>"` when the server has a key. `here` with `"live": 1` and `"care": 1` is also how the server learns the
agent can run sessions: without it a laptop cannot be put in one.

### `POST /api/labs/agent/live`: poll (every 5 seconds; every second while in a session)

```json
{"laptop": "1a…", "live": 1, "rec": {"session": "a1…", "take": 2, "state": "on"}, "got": ["5c…"]}
```
`rec` is what the laptop is doing, when it has anything to say: `state` `on`, `off` or `failed`, with `problem` for the last two when it was not
asked for. `got`: signal ids handled. Body at most 8192 bytes. **The answer can be up to 64 KB** (the 8 KB cap of the other routes is too small).

```json
{"state": "linked", "time": …, "every": 1000,
 "session": {"id": "a1…", "order": "<signed>", "record": true, "take": 2, "tester": "Tester 3",
             "crew": [{"person": "17000000001", "role": "host"}], "control": "17000000001", "talk": "",
             "signals": [{"id": "5c…", "person": "17000000002", "conn": "7d…", "kind": "offer", "data": "…"}]}}
```
`"camera": false` is in `session` and in the order only while a take that was asked for without the camera is wanted; otherwise neither has `camera`.
`"microphone": false` likewise. A laptop says it can do that with `"microphone": 1` in `here`.
`record` and `take` say the same as the order, unsigned: a laptop may obey `record: false` without one, and starts only on an order. Asked to
stop a take it never started, it reports `off` for that take.

`"session": null`: no session wants this laptop. **Stop and save any recording of a session, and close every connection.** `"state": "removed"`:
forget the lab. An error (503, a timeout) changes nothing: go on as before. A laptop is never sent a name, an email, chat or notes (CR16).

`control` and `talk` are person ids or `""`. Accept input only from `control`, sound only from `talk`, and drop at once a connection whose person
is no longer in `crew`, or has a new role.

## Signed permissions (CR34)

`LAB_PERMIT_KEY`: the Ed25519 private key, PKCS#8 DER in base64 (`openssl genpkey -algorithm ed25519 -outform DER | base64`). Missing or not such a
key: no session starts, no permit or order is signed, no `permit_key` is sent.

A signed thing is `<payload>.<signature>`, both base64url without padding. The signature is Ed25519 over the UTF-8 text
`greenroom-lab-permit-v1\n<payload as sent>`. The payload is JSON:

- **permit** (from a page's `/permit`, presented by the browser to the laptop):
  `{"kind": "permit", "kid", "laptop", "session", "person", "role", "fp", "iat", "exp"}`. `fp`: SHA-256 of the browser's DTLS certificate, 64 lower-case
  hex (the page may send it with colons or capitals). `exp - iat` is 120000; the page renews it about every minute.
- **order** (in every `live` answer): `{"kind": "order", "kid", "laptop", "session", "person", "role": "host", "record": true, "take": 2, "round": 3, "site": "https://…", "iat", "exp"}`:
  what the server wants of this laptop now. `record` starts or stops take `take`; with `"camera": false` it records without the camera, with `"microphone": false` without the microphone. A `round` higher than the last one seen: clear the test browser
  and calibrate again (never delete a recording). `site`: the page to open.

**The agent must check** the signature against its pinned key, `laptop` = itself, `session` = the one it is in, `exp` not passed (by the server's
`time`, allowing 30 seconds), and for a permit that `fp` is the certificate the browser actually connected with. It starts a recording, opens a
site or clears a browser **only** on a good order. It may stop and save without one.

**How the laptop learns the key.** `kid` is the first 16 hex characters of SHA-256 of the SPKI DER.
1. A laptop joining: `permit_key` in the answer to its `confirm`, sent with `"live": 1`, over TLS to the server address built into the agent,
   right after the person at the laptop said yes. The agent writes it to its state folder (as `lab.json`) and never replaces it.
2. A laptop joined before this: after updating it has no key; it takes the one in the next `here` answer (trust on first use, over the same
   TLS address its membership already rests on), and never replaces it either.
3. A different `permit_key` later is ignored and logged; `grlab status` shows the pinned `kid`. **Changing the server's key means each laptop must
   `grlab leave` and join again.** `leave` and removal forget the key.

## Introductions for WebRTC (CR18)

Small opaque messages, kept 60 seconds, at most 8000 characters each and 40 waiting for one person and laptop in one direction. Only between a
current crew member and a laptop of that session. The page picks `conn` (a new one for each attempt, one per browser tab) and offers.

### `POST /api/labs/agent/signal`

`{"laptop", "session", "person", "conn", "kind", "data"}` (body at most 16384 bytes) → `{"state": "linked", "time": …}`. 404 `not_found` when the
session does not have this laptop or that person.

Page side: `/signal` to send, `changes?signals=1` to receive. **Signal** to a page: `{"id", "laptop", "conn", "kind", "data"}`.

## Ending, and time (CR14, CR25)

There are no timers: these are settled when somebody (a page or a laptop) next looks.

- The host ends it: at once. Laptops get `"session": null`, stop and save. Crew lose access; the starter keeps the `ended` view and the log.
- Nobody connected (no crew page seen) for 30 minutes, or 3 o'clock in the starter's time zone: ends, but **never while a recording runs**. A laptop
  not heard from for 30 minutes no longer holds it open.
- A booking runs out, or somebody else's begins on a laptop an admin holds without one: that laptop finishes its recording (nobody new may start one), then leaves.
- An admin frees a laptop up: nobody may control it from that moment; its recording is stopped and saved, then it leaves. The host sees who, and
  is mailed.
- The laptop leaves the lab, or the lab is deleted: at once.
- With no laptop left the session ends.
- Removed from the session or the lab: out at the next request (at most 1 second on another server).

## What polling costs

Reads of the Data Store, per server process, however many people poll: the log once a second, signals once a second (only while somebody asks for
them or a laptop is in the session), who is here every 5 seconds, a check of the laptops and bookings every 15 seconds. That is **about 150 reads a
minute for a live session** (172 counted in the tests with 3 pages and 2 laptops), about 50 when the pages slow to every 3 seconds, and nothing when nobody polls. Writes: each thing that happens (one
row and one read-back), and one "seen" update per person or laptop every 10 seconds. An idle live-capable laptop costs about 2 reads a minute
(its own row and its lab), plus up to 20 a minute per lab (who is wanted), shared by its laptops. Each page request also costs Catalyst's sign-in lookup, which is not a Data Store read.

## Whose recording it is

Recordings are made on the laptop. Each take keeps its `owner` (the host when Record was pressed) in the session's log, and the recording goes to
that person's WorkDrive (CR15). The upload goes by the take's stored owner, never by the `person` of an order (that is whoever hosts now) and never
by anything a page or laptop sends. "Connected" is the account's `WorkDriveLink` row, as on the status page.

## Uploading (CR40)

### The host's second permission

A "create files only" WorkDrive permission beside the main connection, asked for once on the live pages ("Allow uploads"). Its scopes are
`SCOPES` in `appsail/upload-permission-rules.js`. Same Zoho client and redirect address as the trial
(`<LAB_ORIGIN>/api/labs/upload-permission/callback`, to be registered in the Zoho API console).

| Route (`/api/labs/upload-permission`) | What |
|---|---|
| `POST /start` `{"lasting": true, "next": "/live/?…"}` | `{"url"}`: Zoho's consent page, and a cookie tying the answer to this browser. `next` is a live page, else `/live/` |
| `GET /callback` | Zoho's. 302 to `next` with `allow=finish`, `declined`, `blocked`, `failed`, `expired` or `other` |
| `POST /finish` | `{"ok": true}`: checks it is the connected WorkDrive account, and stores it. 409 `other_account`, 410 `expired`, 502 `refused` |

The refresh token is stored encrypted (`LabUploadPermission`, README). The permission is removed when next looked at (and by the daily purge) once
that person's WorkDrive is disconnected, reconnected or another account. Zoho is not asked to revoke it. A consent under way is kept by the browser,
encrypted (`WORKDRIVE_TOKEN_KEY`): the `state` Zoho gives back, a cookie that ties it to this browser, and a second cookie with Zoho's
code between the callback and `finish`. Any server instance takes any step; Zoho takes a code once.

### The laptop: `POST /api/labs/agent/upload`

Signed as the other laptop calls. Body `{"laptop", "session", "take", "do", …}`; every answer also has `"state": "linked"` (or is only
`{"state": "removed"}`). Every call may be repeated.

| `do` | Body | Answer |
|---|---|---|
| `start` | `bytes` (of all files) | `{"folder"}`: the recording's own new folder in the owner's `Greenroom Lab`. Or `{"done": true}` |
| `file` | `path`, `size` | `{"have": true}`, or `{"folder", "name", "pass", "expires_in", "dc", "api", "upload_host"}` with `"whole": true` (under 64 MiB) or `"upload", "chunk"` (an upload session) |
| `pass` | `fresh`? | `{"pass", "expires_in", "dc", "api", "upload_host"}` |
| `commit` | `path`, `size`, `upload` | `{}`: the session is committed with the main connection and the file is in its place |
| `progress` | `done`, `total` (bytes) | `{}` |
| `fail` | | `{}` |
| `finish` | `entry` (the take's entry of `lab-web.json`), `files` `[{path, size, hash}]` | `{"done": true}`: every file checked by name and size, `notes.jsonl` and `chat.jsonl` (when the take has any, see below), `lab-web.json` (with the take's sections as `tasks`) and `greenroom-share.json` written, the package committed |

A whole file is `POST <api>/workdrive/api/v1/upload` (multipart, `override-name-exist=false`); a chunk is
`POST <upload_host>/workdrive-api/v1/stream/upload`. Both carry the pass and nothing else of the account. Files are sent under `name` into
`folder`; the server moves each into `web/`, `web/cameras/` or `Take N voices/` and gives it its name. The pass can replace or copy a file, make
folders and share links if an id is known: **the only WorkDrive ids a laptop is ever told are that folder and its own uploads**.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | |
| 404 | `no_take` | not this laptop's recording in this session, or none (one answer for both) |
| 409 | `host_workdrive`, `host_upload` | the owner has disconnected, or not allowed uploads. The recording waits on the laptop |
| 409 | `deleted` | the recording is in Recently deleted |
| 409 | `deleted_for_good` | it was deleted for good: the laptop removes its copy (agents after 0.1.14; an older one keeps it and asks again) |
| 409 | `not_started` | send `start` first |
| 409 | `incomplete`, `expired` | at `commit`: chunks are missing; or the upload session is over (7 days), ask `file` again |
| 409 | `size`, `missing`, `verify` | a file arrived with another size (trashed), is not there, or the package check failed: send again |
| 503 | `unavailable` | Zoho or the Data Store. Try later |

The package is Greenroom's (`packages.js`), key `w-<session>-<laptop>-<take>`, mode `record`.

**The crew's voices (CR48, PROTOCOL.md 6.29).** The entry's `voices` `[{person, name, path, offset}]` are kept in `lab-web.json` (those
whose `path` is among the files, 17 at most) as `[{name, path, offset}]`: `name` is what that person was called in the session ("Crew"
for one not known), `person` is dropped. An entry without `person` keeps its own `name` ("Control room"). The recording page is given
each with a signed address, like `mic`, and turns each on or off under Sound.

**The crew's notes.** At `finish` the server writes the recording's notes into the package as `notes.jsonl` and names it in `lab-web.json`
(`"notes": "notes.jsonl"`). The laptop is never sent them (CR16) and may not upload a file of that name. Only notes written while that laptop
was recording that take, oldest first; no chat. One line each:
`{"v": 2, "id", "atMs", "text", "markedAt", "timedFrom": "Take N", "author", "laptop", "tester"}`. `atMs` is from the take's start, never past its
length; `author` is the name shown in the session, never the email; `id` stays the same when `finish` is sent again, and the file is replaced,
so nothing doubles. A take without notes has no file and no `notes` key. **A note written in the session after the recording stopped belongs to no
recording and is not added** (notes added to the finished recording on its page are "Notes in a finished recording", below).

**The chat (CR42).** `chat.jsonl` is written beside it: every chat message written while that recording ran, whichever laptop it was written
about, so recordings made at once each have the messages of their own span. The same lines without `laptop` and `tester`. `lab-web.json` and
`greenroom-share.json` do not name it, the file route answers 404 for it and `package/access` never lists or links it, for anyone. It goes when
the recording's folder does. People given Can edit on the recording have the folder in WorkDrive, and see it there.

**Words leaving the log (CR42).** When the session has ended, the text of a chat message or note is emptied in its `LabLiveEvent` row (the row
and its number stay) once every recording it is part of is committed with that file in it (the log's `filed` event). Chat in no recording goes
24 hours after the end; a note in none is kept. A recording deleted for good before it was uploaded counts as none. While an upload waits, or
for a recording uploaded before this, the words stay. Run at the end of an upload, at the end of a session, and by the hourly and scheduled
purge (a capped number each run). A message so emptied is left out of every answer. If the server stopped between committing and writing
`filed`, the laptop's next `upload` call looks in the folder and writes it then.

### What the pages are told

Both this and the list's `upload` are one answer (`appsail/recording-where.js`): waiting, uploading (with `percent`), uploaded or failed.
Today, Recordings, the recording page and the ended page say it in the same words (`web/upload-words.js`).

In `ended.takes` and in the snapshot's `recordings` (there once a take has ended), each take has
`"upload": {"state": "waiting" | "uploading" | "done" | "problem", "percent"?, "why"?: "workdrive" | "permission" | "stalled" | "failed",
"offline"?: true, "seen"?: ms, "removed"?: true, "recording"?}`. `recording` (the id for `/session/?id=`) is only for the take's owner. Read from
the package and laptop rows, kept 5 seconds.

| Key | Means |
|---|---|
| `percent` | only once the laptop has reported a finished piece. A small recording is one piece: then there is never a number. A page shows no bar and no number without it |
| `offline`, `seen` | the laptop has not checked in for 3 minutes (LA5's "online"); `seen` is its last check-in, 0 if never. Not with `done` |
| `removed` | the laptop is no longer in the lab: nothing more will arrive until it is added again |
| `why` | `workdrive`, `permission`: the take's owner has something to do (this comes before `offline` on the page). `stalled`: nothing for 10 minutes. `failed`: the laptop gave up and tries again |

The laptop's name is the take's `laptopName`. No time left is said: the server has no honest rate. Who sees it: whoever gets `ended.takes` or the
snapshot (above); the words for somebody who is not the owner name the owner.

## The list of recordings

`GET /api/lab/sessions` says, beside what it always said. Everything here is added: a page or an app that does not know it loses nothing.

| In each of `sessions`, and in `GET /api/lab/sessions/<id>`'s `session` | |
|---|---|
| `length`? | seconds: the package's, else `ended - started` |
| `device`?, `sections`? | the laptop's name and how many sections, for a laptop's recording (package key `w-…`), read from the session's log |
| `parts`? | only while there is no copy to play: the sections themselves, `[{n, name, from, to}]`, seconds from the start |
| `upload`? | only while there is no copy to play: `{"state": "waiting" \| "uploading" \| "stalled" \| "failed", "percent"?, "need"?: "workdrive" \| "permission", "offline"?: true, "seen"?: ms, "removed"?: true}`. `percent`, `offline`, `seen`, `removed` as in "What the pages are told"; `need` is what the owner has to do. `need`, `offline` and `removed` only for a laptop's recording. For everybody who sees the row (the owner and those it is shared with) |

| Beside `sessions` | |
|---|---|
| `waiting` | `[{id, title, started, ended, length, device, sections, parts, upload}]` (`upload.state` is `waiting`, with `need`, `offline`, `seen`, `removed` as above): the asker's own finished recordings of the last 30 days that have nothing in the cloud yet (they are on the laptop). `id` is the package key they will have. Nothing can be opened, renamed or deleted through it |

A recording deleted for good (`DELETE`, or the purge after 30 days) writes `gone {take, laptop}` to its session's log: it is not listed in
`waiting` again, and the laptop's `upload` calls for it answer 409 `deleted_for_good`. No table has a new column.

**Only what is on its way.** `GET /api/lab/sessions?onway=<id>,<id>` (at most 30 ids; may be empty) answers `{sessions, waiting}` in the same shape,
with only those of the named recordings the asker may still see (ready or not) and all of `waiting`. The page polls this every 3 to 5 seconds
while it is looked at and something is on its way, and reads the whole list again only when a row appears or goes.

## Notes in a finished recording (LW12)

The recording's `notes.jsonl` in the owner's WorkDrive, the format above. Notes are read as before (`view`'s `notes`, then the `file` route).
`view` also answers `you`: the asker's own marker for this recording. A line added here has it as `addedBy` (a hash: no email, no account id).

| Route (`/api/lab/sessions/<id>`) | Body | Answer |
|---|---|---|
| `POST /notes` | `take` (number in `lab-web.json`), `atMs`, `text` (1 to 1000 characters, one line), `id` (a UUID the page makes) | `{"note"}`: the line as written |
| `DELETE /notes/<id>` | | `{"ok": true}`, also when it is already gone |

Who: the owner and Can edit add. A Can edit person deletes the lines with their own `addedBy`; the owner any (notes taken during the session have no
`addedBy`, so only the owner). Can view reads only. A page write needs `x-greenroom: 1`.

The server writes with the **owner's** WorkDrive connection. A repeat of `POST` with the same `id` adds nothing and puts the file list right, so
"Try again" is safe. The other lines are kept byte for byte, also a broken one. Each file is replaced in one upload as a new version
(`override-name-exist=true`), so a write that is cut off leaves the old file. Order: `notes.jsonl`, then `lab-web.json` (only to name the notes the
first time), then `greenroom-share.json` (size and hash). Cut off between them, the manifest is behind until the next write or retry.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request`, `too_long` | not a note; more than 1000 characters |
| 403 | `view_only`, `not_yours` | Can view; somebody else's note |
| 404 | `no_package`, none | nothing uploaded yet; not a recording you may see |
| 409 | `trashed`, `no_view`, `full`, `host_workdrive` | in Recently deleted; not a Lab recording with takes; 2000 notes; the owner has to reconnect WorkDrive |
| 503 | `unavailable` | WorkDrive did not answer, or the note was not there when read back |

One write at a time for a recording **in one server**. Across two servers there is no lock: after writing, the server reads the file back and
writes again if its change is missing (3 tries). Two servers writing in the same second can still lose one note; WorkDrive keeps the earlier
version of the file. A recording uploaded again from a Mac replaces `notes.jsonl` with that Mac's own.
