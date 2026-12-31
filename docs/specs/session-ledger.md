# The session ledger: one source of truth for everything on the timeline (owner, 2026-12-19)

Status: spec written 2026-12-19; **phase 1 built locally** (branch `sibhimanyu/crew-v2-ledger`), **phase 2 built locally** (branch `sibhimanyu/crew-v2-ledger2`, see "Phases"), neither deployed. Phases 3 and 4 are planned, not built. **Sections** (`docs/specs/sections.md`, server built locally on `sibhimanyu/crew-v2-sec-server`) add three more event kinds, `section.start`, `section.edit` and `section.assign`, which the crew page and the Mac read as records of kind `section`.
Replaces the "who owns what" split of `crew-catalyst-sync.md` K1 for everything that happens at a time in a session. K2 to K5 (calls, limits,
roles, "is the Mac there") stay as written; where this spec and K4 disagree about storage, this one wins.

Why: notes and messages lived in `CrewNote`/`CrewMessage` and were copied to the Mac; questions in `Question` AND the Mac's
`<take>.questions.json`; reactions in `QReaction`; clips, Zoom chat and Zoom reactions only in the Mac folder; the web timeline read a one-off
snapshot (`LibSession.timeline`). Several truths, and a page that was behind could not tell.

## L1 One ledger per session, made of events

Every timeline item is an **event**, one row in `SessionEvent`:

| field | column | meaning |
|---|---|---|
| `seq` | the row's **ROWID** (the `seq` column is not used as the cursor; it is written as 0) | the cursor: the Data Store's auto-increment bigint, so it only grows and no process counts. Every version of an item is a new row, so a new `seq` |
| `eid` | `eid` | the item's id (a note is one eid however often it is edited) |
| `kind` | `kind` | `note`, `message`, `question`, `question.shown`, `question.hidden`, `question.answered`, `clip`, `chat`, `zreaction`, `rec.start`, `rec.pause`, `rec.resume`, `rec.stop`, more later |
| `ver` | `ver` | 1, 2, 3 ... of that eid. A change is a new version of the same eid: upsert by eid, the highest `ver` wins |
| `cid` | `cid` | the writer's client id, for idempotency (L2) |
| `by` | `by_id`, `by_name`, `by_role` | who: a crew id, `host`, or `mac`/`system` |
| `to` | `to_id` | a private message's recipient (crew id or `host`) |
| `at` | `at` bigint | the server's wall clock, ms |
| `take_ms` | `take_ms` | recording time in ms (L4); empty when nothing was recording |
| `end_ms` | `end_ms` | a section's end in recording time (a note that comes and goes, a clip's end) |
| `take_no` | `take_no` | which take (1, 2 ...) |
| `data` | `data` text(10000) | small JSON: the kind's own fields (a note: `{text, editedAt, reactions}`; a message: `{text}`) |
| `deleted` | `deleted` | a tombstone; restore is a newer version with `deleted: false` |

`data` is capped at 10,000 characters (the column). The memory copy always keeps the full form. When a note's JSON would not fit (many
reactions with names), the stored copy drops the reactors' names and keeps their ids, then the oldest reactions, never the words (`fitData`).

A page-facing **record** (the shape the crew console already knows from K2) is a view of the latest version of an event
(`ledger-rules.js`: `recordFromEvent`, `eventFromRecord`). Seconds on the page, milliseconds in the ledger.

## L2 Catalyst is the only writer of record

The Mac is a producer like any page: its events go to the server. Offline Mac: an **outbox** file in the session folder (`ledger.outbox.jsonl`),
replayed in order with the same `cid` (a retry never duplicates). A page's own outbox (K4.3) is unchanged. Idempotency: the same `cid` from the
same person returns the first version of that write (`duplicate: true`). There is no counter in memory: `seq` is the ROWID the insert returns. See "Scale" for what that means with several instances.

## L3 The Mac's folder is a mirror

`ledger.jsonl` in the session folder: every event the Mac pulled, one JSON line each, appended in `seq` order (`records?after=<seq>`), so the
editor and exports work offline. Nobody edits it by hand and the Mac does not edit its own ledger: an editor edit goes to the server first
(outbox when offline) and comes back down. Phase 1 keeps the files the Mac already writes (`crew.json`, `notes.jsonl`) so nothing in the editor breaks.

## L4 One clock

Only the Mac knows recording time. It sends `rec.start`, `rec.pause`, `rec.resume`, `rec.stop` (each with `data.macAt`, the Mac's own clock in
ms, and `take_no`). The server:
- stamps `take_ms` on a page-made event from the Mac's latest snapshot (`takeSeconds`, as notes do today, K2.2);
- can recompute exactly from the `rec.*` events: `takeMsAt(events, wallMs)` (pure, `ledger-rules.js`) sums the running stretches between
  `rec.start`/`rec.resume` and `rec.pause`/`rec.stop` on the server's wall clock. It is what phase 2 uses to place questions that were asked
  with no snapshot.

## L5 After the session the web reads the same ledger

`LibSession.timeline` (a one-off snapshot made at End session, session-timeline.md T3) is retired in phase 4: the web timeline reads
`GET /api/library/sessions/<id>/ledger?after=`. Until then the old column is still written and read.

## L6 Audience reactions are counted, not stored per tap

`ReactionCount` (`code, sec, take_ms, reaction, source, n`): one row per second per reaction per source (`audience`, `zoom`), `n` upserted. The
stream sends coalesced counts (the K9 `reactions` event). Replaces `QReaction`'s 10-second buckets in phase 3. Not built.

## L7 Live state versus history

- **History** = ledger events. Each is pushed WITH its full record, so a client never fetches to learn what a normal update said.
- **Live state** = what is true now, one latest value per key, in `SessionState` (`code, skey, value text(10000), seq, updated`). Keys, phase 1:
  `joinCard` (`{on, by, at}`: the QR/join card is on the room screen), `question` (`{id, text, by, at}` or `{id: null}`: the one on the screen),
  `recording` (`{state: off|on|paused, takeStartedAt, pausedAt, pausedTotalMs, macNow, at}`: the take clock), `title` (`{title, by}`: the session's name).
- A state change is pushed **at once with its value**; saving it runs in parallel and never delays the push. If saving fails, the value stays in
  memory and the next change writes it; the push already happened. A state change takes a `seq` from the same counter, so `?after=<seq>` brings back
  the states changed since too.
- The crew console shows who did it (`by`); the audience pages get the value without `by`.

## L8 Delivery

We keep our own SSE (`bus.js` for the audience, `cohost.js` for the crew). Every event carries its payload and its `seq` as the SSE `id`:
- crew stream: `record` `{record}` (history), `live` `{key, value, seq, at}` (state), plus the events that already existed (`state`, `slot`, `title`, ...).
- audience stream: `change` (unchanged) now also carries `live: {question, joinCard, title, recording}` and `seq`; a `live` event is sent at once (not
  coalesced) when a state changes.
- Catch-up: `GET records?after=<seq>` (crew and host) answers `{records, last, state}`; `state` is `{key: {value, seq}}` for the states changed after
  `seq`. The SSE `Last-Event-ID` / `?after=` works the same way on connect. The first frames of a stream always include every live value.
- **Dead streams.** Browsers never see an SSE comment, so a quiet stream looked alive (2026-12-18: a question did not show until a reload).
  Every stream a page opens sends a named `ping` every 20 s; a page that has seen nothing for 45 s closes the stream, shows "Reconnecting…", opens
  it again with backoff (1 s to 15 s) and catches up by `seq`. The ask page now does this too (it used to rely on a comment).
- **Between instances: Catalyst Data Streams, as a server-to-server relay** (owner decision 2026-12-19; see "Scale"). Built behind the notify
  interface (`fanout.js`); it switches on only when `DATASTREAMS_CHANNEL_ID` and `DATASTREAMS_USER_ID` are set, otherwise the in-process fan-out is used,
  which is right while AppSail runs one instance. AppSail autoscales 1 to 5 instances (the coordinator's note; `appsail/app-config.json` records only
  `memory: 512`, no instance count, so confirm the setting in the console).

## L9 Migration

Old tables are read during the changeover; new writes go to the ledger. `ledger.load` reads `SessionEvent`, `SessionState` and, for a session that
began before, `CrewNote` and `CrewMessage` (as version 1, 2 ... of each note in `seq` order); the counter continues above all of them. Nothing is
copied or rewritten. `store.listCrewRecords` (used by the library, `library.js`) now answers legacy rows AND ledger notes/messages, in the old shape,
so the library list and End-session save see both. The nightly cleanup deletes the new tables' rows too.

## L10 Every session is in the library (phase 2, built locally; see the notes at the end of this section)

Today a `LibSession` row is only made at End session when the host is signed in AND the session had a room code (`LibraryClient.saveEnded` via
`QuestionsService`), or when Save to cloud runs. New rule:
- Any session started on a **signed-in** Mac, even a plain recording with no crew or questions room, creates its `LibSession` and its ledger at **start**.
  A crash then still leaves it listed, marked "ended unexpectedly" when no `rec.stop` ever arrives. End session only finalizes it.
- Sessions recorded **signed out** are offered to the account once the person signs in: a list of the local sessions, opt-in. In a session's menu, one with a recording has **Save to cloud** (which lists it too); one with no recording has **Show on the web** instead, with no Save to cloud or Share, and its button says Open. A session deleted from the cloud comes back from Recently deleted when it is still there, else it gets a new row in its own mode, and its "Deleted from the cloud" tag goes.
- Built: the record has no `ended` while the session runs (the row has `ended` 0 and the list says `open: true`; older than 12 h it says `endedUnexpectedly: true`); End session sends the same `code` + `started` and finishes the SAME row (a visit is a room code and a start time: a room's session key is shared by all its visits, so the key is stored but not used to match). A session with no room comes as `{key, title, started, ended?}` with no code and no host key (the signed-in person only; their own row); its `session_key` is `l:<key>` and the Mac's key is the folder name (`CarrierRules.packageKey`). The Sessions menu offers "Add to your account" for a local session no row of mine covers (`AccountRules.sessionsToAdd`: a row carries its key or cloud key, or the session started inside a row's span, 10 minutes of slack). Not built: the web's tag for open and unexpected sessions (the list answer carries them), a ledger for a roomless session (there is no QSession to key it; it has the row only), a "Save to cloud" line for sessions with no copy (that is the existing Save to cloud action).
- The web shows the full timeline, notes, questions and chat for every listed session. The video plays only if the session has a cloud copy or a YouTube
  link; otherwise it says "Video is on the Mac that recorded it" with **Save to cloud** as the action.

## Data Store changes the owner makes by hand (phase 2)

Phase A (L12) needs, beyond what is listed here: `LibSession.mode` (Varchar, nullable; the code degrades without it). **`SessionEvent.code` must hold the ledger key**: `x<base36 id>` for a roomless session (at most 14 characters on today's ids). Nothing else new.

Nothing below is created by the code. Without it the feature degrades as `tables.js`/`libstore.js` describe (a log line, memory only, nothing fails):
- `LibSession`: add **`session_key`**, Varchar(90), nullable. Without it a session still saves and is found again by room code + start time (or, with no room, by start time); `sessionKey` is missing from the list.
- (Phase 1, still needed) `SessionEvent` and `SessionState`, and `LibSession.timeline` (Long Text). Phase 2 adds no column to `SessionEvent`: question events use the existing ones (`data` holds `{qid, text, name?, from?, to?, removed?}`). The `cid` column must hold 64 characters (the Mac's cids may be 64; question cids are at most 60).

## Scale (owner, 2026-12-19: AppSail autoscales 1 to 5 instances, so nothing in one process's memory is the truth)

S1 **Key by the session, never the room code.** Room codes are reused over time. Every `SessionEvent`, `SessionState` and `ReactionCount` row's `code` column holds the
**session key**: the `QSession` ROWID written in base 36 (`ledger-rules.js sessionKey`, at most 13 characters, so it fits `varchar16` even for a 64-bit id). The room
code is only the lookup that finds the current session (`team.js`). Old `CrewNote`/`CrewMessage` rows are keyed by the room code and are read under it (L9).
`LibSession` rows will carry the same key in phase 2.

S2 **The cursor is the row's ROWID, not a counter.** No process allocates numbers. `seq` (on the wire and on the page) is the ROWID the insert returns, as a decimal string. Catch-up is
`WHERE code = ? AND ROWID > ? ORDER BY ROWID` in pages of 300 (ZCQL's limit). Concurrent inserts can commit out of ROWID order (a row can appear *below* a cursor a reader
already holds), so every catch-up also returns the **newest 50 rows again** (the overlap) and readers dedupe by id and `seq`/`ver`. A page's loop ends when an answer has nothing
past its cursor (`Rules.newRecords`), so the overlap never makes it spin. The Mac does the same (`LedgerRules.newCount`). The stream's replay (`?records=`) has no overlap; every
connect also runs the catch-up.

**The cursor is a decimal STRING end to end (decided 2026-12-19).** Development ROWIDs look like `53069000530566407` (about 5.3e16), above 2^53 (about 9.0e15), so a JS
number would collapse neighbours (`Number("53069000530566407") === Number("53069000530566408")`). So: `seq` is a digit string in every JSON body (`record.seq`, `last`,
`records/done {seq}`), in the SSE `id:` line, in `?after=` / `?records=` and `Last-Event-ID`. Server: `ledger-rules.js` `toSeq` (digits only; a Number past 2^53 is refused, never
guessed), `seqCmp` / `seqGt` / `seqMax` (length first, then lexicographic: no BigInt in the hot path), `cursorOf` (a client's cursor, `'0'` when it is not digits, which is also what
keeps it safe inside the ZCQL `ROWID > <digits>`). Page (`cohost/rules.js`): `seqCmp`, `seqGt`, `seqMax`, `isSeq`; the store's `last` starts as `"0"`; nothing calls `Number()` on a
seq. Mac: `CrewRules.whole` / `LedgerRules.whole` parse a string straight to Int64 (no Double); `crew.json` `lastSeq` is an Int64 that encodes exactly; `doneBody` sends a string.
The action and ack numbers of the stage stream are small counters and stay numbers (`parseAfter` ignores anything that big, so a `Last-Event-ID` taken from a record frame never
skips an action). The unused `SessionEvent.seq` column is still written as 0. Tests use real-size ids (`53069000530566407` vs `...408`) on the server, the page and the Mac.

S3 **Versions are insert-only rows.** Nothing is updated in place. The latest version of an item is the row with the highest `ver`, ties to the higher ROWID. Before a new
version of an existing item the ledger reads that item's versions from the store (one small query) so `ver` keeps climbing across instances. Idempotency by `cid` is checked in
memory and before the insert; two instances can still both insert the same write (no transactions), so **readers dedupe by (person, cid)**: the earlier row stays, the later one
is hidden (`dups`). The rare duplicate is accepted.

S4 **Reactions (phase 3, not built).** No read-modify-write upsert. Each instance buffers taps in memory and flushes every ~2 s as INSERT-only rows into `ReactionCount`
(`code`, `sec`, `take_ms`, `reaction`, `source`, `n`); readers SUM by (`sec`, `reaction`). A crash loses at most 2 s of taps on that instance.

S5 **Live state is last write wins** by `updated` (ms). A write older than what is held is ignored; two instances racing can leave two rows for a key and readers take the newest.
The row is updated in place (it is one row per key), which is safe because only the newest wins. Catch-up carries every live value, small enough to send whole.

S6 **Fan-out behind an interface** (`fanout.js`): `publish(key, message)` and `subscribe(handler)`.
- (a) `makeLocalFanout`: this process only. Right while AppSail runs one instance.
- (b) `makeRelayFanout` over Catalyst Data Streams (**owner decision**), built and tested with a fake channel; never the real service in tests. Data Streams channels are made
  in the console, one for the whole app, so **browsers never subscribe to the channel** (every subscriber would receive every session, private messages included). It is a
  server-to-server relay: every instance runs ONE subscriber (`datastreams-channel.js`), any instance that writes publishes `{s: session key, i: instance id, m: message}` once,
  every instance receives it, skips its own (`i`), puts a record or live value into its ledger memory and hands it to ITS OWN streams. Browsers keep their SSE to our server,
  payload-carrying, catch-up by cursor. A message over 8,000 characters is sent as a poke (the other instances read the row from the store). Data Streams delivers one message per
  ~300 ms per subscriber (it waits for each ack), so a burst crosses slowly; a browser on the instance that made the change is never behind it.
- Subscriber rules followed: token keys are hyphenated (`token['wss-id']`), subscribe only after `open`, `sendAck()` after every message, `subscribe('0')` (never `'-2'`), and a
  reconnect = unsubscribe the old socket, fresh token, `subscribe('0')`, then **reload every room's ledger from the Data Store** (`cohost.refreshAll`). `unsubscribe()` then the expected error 1000 is
  ignored. Channel access: **User Roles** with a dedicated Catalyst app user for the server (token via `getTokenPair(channelId, {userId})`).
- **Console steps for the owner (Development first, then Production):**
  1. Catalyst console, Cloud Scale, Data Streams: create ONE channel (any name, e.g. `greenroom-relay`) and copy its **channel id**.
  2. Choose access control **User Roles** and tick the role the server's user will have (e.g. App User).
  3. Authentication: create an app user for the server (a dedicated address, e.g. `relay@...`), give it that role, and copy its **user id** (an app user's id, not a console admin's).
  4. AppSail environment variables: set `DATASTREAMS_CHANNEL_ID` and `DATASTREAMS_USER_ID`. Leave them unset on a single-instance environment: the relay stays off.
  5. Deploy (not done here): `npm install` in `server/questions/appsail` adds `@zcatalyst/auth` and `@zcatalyst/datastreams`, which `package.json` now lists.
  6. Verify with the skill's end-to-end check: `getLiveCount()` shows one subscriber per instance, then change a session on one instance and watch a page connected to another.
  Not tried against the real service.

S7 **Retention (phase 4, planned, not built).** Decision: the **ended-session archive goes to Catalyst Stratus**. When a session ends and the Mac has confirmed it has everything
(`records/done`), compact the session's ledger into ONE JSON archive object (`sessions/<session key>/ledger.json`, versions folded, tombstones kept), then delete the hot rows after N days
(the nightly cleanup, N set there). The web reads the archive for ended sessions and the table for live ones. Phase 1 deletes nothing at session end: the rows stay until the
cleanup removes them with the session.

S8 **Limits respected in code.** ZCQL: 300 rows per query (every list is paged), no explicit column list (`SELECT *`, so the 20-column limit is not hit; `SessionEvent` has 16 columns). Text: 10,000
characters per value (`fitData`: reactors' names go first, then reactions, and cut text sets `truncated: true`; a note is at most 2,000 characters so the words normally fit whole). Booleans
come back as strings (`'true'`). No transactions (insert-only versions, last-write-wins state). A 429 is retried with growing pauses (`store.js withRetry`, 4 tries).

## L11 Live sessions in the web app, and the owner's remote control (owner-approved; built locally on branch `sibhimanyu/crew-v2-livenow`, not deployed, not tried against the real service)

**Status: built locally.** Decided by the owner (2026-12-19):
- **Live now.** "Live" is L10's open row: the `LibSession` has no `ended` and is not `endedUnexpectedly` (the list answer says `open: true`). A signed-in owner sees their live sessions at the top of the web app's session list under **Live now**, each with a pulsing **Live** tag and an **Open console** button. People on a session's crew list (their `LibAccess` role is `crew`) see the live sessions they were invited to, with **Join as crew**, which goes the normal way (the crew page asks for the code and the host admits them). A person who only has view or edit access gets no Live card. Live rows also carry the tag in the table. A session with no room (a plain recording) is live but has no console: the card says "Recording on your Mac" and has no button.
- **The owner's remote console.** `POST /api/library/sessions/<id>/console` (the web page's header; a signed-in Catalyst user) checks that the signed-in account is the row's `owner_id`, that the row is open and has a room key, then `cohost.ownerJoin` finds the live room by the row's `session_key` and lets the owner in as an **operator with no code and no knock**: `{code, id, cohostToken, role: 'operator', owner: true}`. The web app's button opens `/cohost/#console=<id>`; the crew page makes that call itself (no token in a URL), keeps the place in the tab (a reload resumes it), and shows the normal operator console.
- **Outside the cap.** The owner's seat is not counted against the 2 operators (`cohost-rules.js seatFree` ignores owner seats; the cap counts invited operators only). All of the owner's tabs and browsers are ONE seat: one crew id, one token per browser.
- **The Mac.** The crew list shows "<Name>" with "Owner \u00B7 on the web" and Disconnect (`Person.isOwner`, `CoHostRules.personLabel`). Remove closes that console (`bye removed`); the owner can open it again from the web. **Allow owner remote control** (default on, remembered on the Mac, in the Co-hosts card of the Stage console) is sent as `POST /api/cohost/<code>/owner-control {allow}` (host key): off removes every web console of the owner and refuses new ones (403 "The Mac turned off control from the web for this session."); the Mac sends it again after the room is made new when it is off (a new room starts on).
- **Names.** The web console is the same person as the Mac host. On the owner's own page it is "You (from the web)"; on the crew's pages and in the Mac's list it is "<Name> (owner, from the web)". The owner's notes and actions carry their real account name (that is what the ledger and the Mac's action log say). The owner is not in the crew saved into the library, is not a message peer, and is not counted in "people here".
- **Conflicts.** No new rules. The owner's console acts through the same `POST /action` and `POST /question` doors as any operator, so the existing two-people rules apply: set (never toggle) switches, compare-and-set for the on-screen question (a 409 naming who got there first, `force` to override), the strict action order, replays by id. Test: `owner-console.test.js` "L11 conflicts".
- **Data Store:** no new column or table. It reads `LibSession.session_key` (L10, Varchar(90)), which must exist, or there is no way to match the live room.
- **Not done / not tried:** only the instance that holds the room can open the console (rooms live in one AppSail instance's memory, as for every crew call; with several instances the relay carries the ledger but not the room, the same limit the crew page already has); nothing here was tried against the real service or a real Mac; "Allow owner remote control" is a per-Mac setting, not stored per session.

## Zoom meeting chat and reactions (decided by the owner, 2026-12-19; phase 3, not built)

- **Public** Zoom meeting chat (sent to everyone) and Zoom reactions DO go to the ledger in Catalyst during the meeting: kinds `chat` and
  `zreaction`, with the Mac as producer (outbox when offline). Zoom reactions are counted per second like audience reactions (L6, `source: zoom`).
- **Private** Zoom chats (to the host, or to one person) stay only on the Mac and are never sent.

## L12 Every mode is in the account; roomless sessions have a ledger (one-truth Phase A, built locally on `sibhimanyu/crew-v2-phaseA`, not deployed, not tried against the real service)

- **Mode.** `LibSession.mode` is `meeting | stage | record`. A room is Stage unless told otherwise; a roomless row is Record unless the Mac says Meeting. The list and the detail answer carry `mode` (a row with no stored mode reads by its shape). A save that names no mode never takes a stored one back. The write is separate, so a Data Store without the column still saves.
- **Roomless start and end.** `POST /api/library/sessions {key, title, started, ended?, mode?}` with no `code` makes the owner's row at the START of a Meeting or Record session (key `l:<folder key>`), idempotent by key, and answers `{id, open}`. The same call with `ended` finishes the same row. A Mac with no account queues it (see accounts.md A11). `POST /api/library/sessions/<id>/discard` takes back the row of an EMPTY roomless session (owner, no room, no YouTube, no cloud copy, nobody shared with, no events); anything else is 409.
- **The ledger key of a roomless session** is `x` + the row id in base 36 (the SC22 key; fits varchar16). A room's is its QSession's, as before.
- **New kinds from the Mac**, through `POST /api/library/sessions/<id>/event` (owner only, device token or the page; also accepted by the room door `POST /api/cohost/<code>/event`): `{cid, kind, at?, take_no?, take_ms?, end_ms?, data}`. `at` is the Mac's own clock (an outbox replay keeps it); it is used when it is not in the future and less than two days old, else the server's now. Idempotent by `cid`.
  - `chat`: `data {from, text}`, PUBLIC Zoom chat only (the Mac never makes an item of a private chat). `take_no`/`take_ms` while recording, none outside a recording.
  - `zreaction`: counted per second per emoji like L6 with source zoom: eid `z<sec>.<emoji code points>`, `data {emoji, n, sec, source:'zoom'}`. Each send is a NEWER VERSION of that one item carrying the count so far (the highest version wins), so there is no row per tap. `at` is the second. The session page sums them into the same 10-second buckets and totals as the audience's (`reactions`). (There is no `ReactionCount` table in this phase; L6's table is still not built.)
  - `clip`: eid `c<id>`, `take_no`, `take_ms` (start) and `end_ms`, `data {id, at?}`, one for every take. Question timings were already events for every take (a room's server writes them with the take from the `rec.*` events).
  - Caps per session: 5000 chat, 20000 zoom-reaction items, 500 clips (429 past that).
- **The web reads the ledger for every take.** The session answer gains `chat` (`[{id, from, text, at, takeNo, take}]`, `take` in whole seconds or null outside a recording), `takes` (`[{no, clips, questions}]`), and its `recording.clips` and `recording.questions` come from the ledger's first take when the ledger has any, else from `LibSession.timeline`. The snapshot is still written for one release, then retired (L5).
- **Mac.** The session folder is made at session start for Meeting, Stage and Record (not at the first recording). `session.json` keeps `library: {id, key, rev}` once the row is made. Things outside any recording go to the session folder's own `chat.jsonl` and `reactions.jsonl` (public only). Events wait in `library.outbox.jsonl` in the folder and are replayed at launch and sign-in. An empty session (nothing at all) is still removed, with its row.

## L25 Library sync on the Mac: rename, delete everywhere, Recently deleted, auto upload (one-truth Phase C; built locally on `sibhimanyu/crew-v2-pc-mac`, not deployed, not tried against the real service)

Server contract (built by the server agent): `rev` on every row; `PATCH /api/library/sessions/<id> {title, baseRev, cid}` (409 carries the newer title and rev); `POST .../trash`, `POST .../restore`, `DELETE` (only a trashed row); `GET ?trashed=1` (own rows, with `trashed` and `purgeAt`); `POST /api/library/merge-duplicates`; `cid` dedupe.

Mac:
- **Rename** writes `session.json` and sends PATCH with the folder's `library.rev` as `baseRev` through `library-outbox.jsonl`. A refresh rewrites the title when the row's rev is newer (unless a rename of ours still waits). A 409 takes the server's title and says "Renamed elsewhere to ...".
- **Delete from cloud**: confirm "Delete this session from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there." -> trash the cloud row through the outbox; retain and unlink the local folder. If there is no row, the cloud-delete action refuses. Separate local deletion and "Remove from this Mac" are unchanged.
- **Recently deleted**: a sidebar item under Sessions (signed in and N > 0), Restore / Delete now, data from `?trashed=1`, cached.
- **Another Mac**: acts only on a row it has SEEN in the trashed list (never a merely missing one), never on a live row or the running session. A cloud delete unlinks every local folder and marks it “Deleted from the cloud · still on this Mac”; it never moves local files to the Trash.
- **Outbox**: rename, trash, restore, each with a cid; replays at launch, at sign-in, when the network returns; an item is dropped after a 4xx other than 409/429.
- **Auto upload**: on by default (switch in Settings > Account > WorkDrive); never while recording; waits for Wi-Fi/cable and, on battery, for power at 20% charge or less (owner, 2026-12-22); what waits is kept in `Sharing/auto-uploads.json` and goes on after a quit; every wait, start, cancel, failure and finish is in the session log ("Cloud upload, <folder>: ..."); checks free WorkDrive space; stops with "WorkDrive is full".
- **Migration** once per install when signed in: a folder without `library.id` takes it from `shares.json` sessionID, then the cloud key, then `rowCovering`; then `merge-duplicates` once and a refresh.
- `CarrierRules.createBody` sends `sessionId` (the folder's library id) and `started`.
- Not done: the "Remove the cloud video" wording on the Mac, a live read of WorkDrive free space.

## L26 to L31 Live truth on the Mac (plan `.context/plans/live-truth.md` A to E; built locally on `sibhimanyu/crew-v2-lt-mac`, not deployed, not tried against the real service; the server half is built on its own branch against this contract)

- **L26 Heartbeat.** `POST /api/cohost/<code>/ping` (host key) every 5 s while the room runs (`CoHostService.pingLoop`, `LiveTruthRules.pingInterval`). The service calls the host lost after 20 s without a call.
- **L27 Recording events are instant.** `CoHostService.noteRecStateNow` runs on every console change, before the 150 ms publish debounce: each transition is its own ledger event (`rec.start`, `rec.pause`, `rec.resume`, `rec.stop`), sent at once, never collapsed (a stop then a start inside one window are two events). The snapshot carries `paused` and a real `pausedTotalMs` (`LiveTruthRules.PauseClock`; `takeStartedAt` is the real start, the page clock is `(pausedAt ?? now) - takeStartedAt - pausedTotalMs`).
- **L28 Take numbers.** The service answers `rec.start` with `take_no`. The Mac keeps it per take file in `session.json` `takes: [{file, takeNo}]` (the outbox item carries the file name) and the editor's `openTakeNo` uses it, falling back to date order. `notes.jsonl` lines carry `takeNo` (the host's from `CoHostService.currentTakeNo`, a crew note's from the service's `take_no`); a crew note's `take_ms` is its time, in ms.
- **L29 Items only while a take runs.** The service refuses questions, notes, reactions and chat outside an open take with 409 `{error: "not_recording"}`. Mac: the console and notes bar say "Notes open when the recording starts." (between takes "Notes open when recording restarts."; `NotesRules.block(_:tookBefore:)`); Zoom chat and Zoom reactions outside a take stay in the local chat log and are not sent (`SessionLibrary`, `LiveTruthRules.cloudAccepts`).
- **L30 The end.** End session and app quit run the same order: the take is finished first (as before), then the final snapshot, `rec.stop`, the outbox flushed, then `close {end: true}` (`CoHostService.finishForEnd`, then `QuestionsService`). Quit waits at most 3 s for all of it (`LiveTruthRules.quitWait`), then goes on. After a crash, `LedgerRecovery` (called by `CrashRecovery.recover`) sends the crashed folder's `ledger.outbox.jsonl` to the room kept in `ledger.room.json` (written while the outbox has items), adds a `rec.stop` for a take left open at its recovered length, and closes the running section at that end in `sections.edits.json`. 404 and 410 (the session already ended) drop what is left (a 404 for one section drops only that item); only the folder's own room's items are sent (live-truth.md LS1, LS2). A folder written in the last minute is left alone.
- **L31 Sections only while recording (changed by sections.md SC26: before recording the button queues one that opens the first take).** Every `rec.start` sends an auto section (on-air presenter, else "Part N"); section state resets at `rec.stop`.

## Phases

1. **Built (this branch).** Ledger module (`ledger.js`, `ledger-rules.js`), the three tables, notes and crew messages on the ledger (same calls and shapes
   as K3), live state with the value in the push (`joinCard`, `question`, `recording`, `title`), the `live` event, `?after` catch-up with `state`,
   the crew page and the ask page applying payloads, the ping watchdog on both, the Mac pulling the ledger into `ledger.jsonl` and sending `rec.*`
   through an outbox. `POST /api/cohost/<code>/event` (host key) is the Mac's producer door.
2. **Built locally (branch `sibhimanyu/crew-v2-ledger2`).** Questions are events: `question` (asked), `question.shown`, `question.hidden`, `question.answered`, written by the server where the action happens (`core.js` hook `onQuestion` -> `cohost.recordQuestionEvent`: the audience's POST, the Mac's `/question/<id>/status`, the crew's door), idempotent (cid; a status that already holds writes nothing), on any instance, take time from the `rec.*` events (`takeAt`) else a fresh Mac snapshot; the `Question` table behaves as before. The web session page reads question spans from the ledger when it has any (`withLedgerQuestions`), else the old snapshot. L10 as above. **Not done in phase 2:** the Mac's `<take>.questions.json` is still the Mac's own log (not yet a mirror of the ledger), clips are not events, the crew page still reads its question list from the question stream (it ignores non-note records), and L11 (live sessions, the owner's console) is built locally on `sibhimanyu/crew-v2-livenow` (see L11).
3. Zoom chat and reactions (public only), audience reaction counts (`ReactionCount`), retire `QReaction`.
4. The web timeline reads the ledger; ended sessions are archived to Stratus (S7); `LibSession.timeline` is retired; the old `CrewNote`/`CrewMessage` reads are dropped once no live session predates the ledger.

## L13 Library sync: rename, delete everywhere, Recently deleted (one-truth Phase C, built locally on `sibhimanyu/crew-v2-pc-server`; not deployed)

Server and web half. The Mac half (outbox, grid, Finder Trash) is built against the same contract. Pure decisions are in `appsail/library-sync-rules.js` (tests `library-sync-rules.test.js`, API tests `library-sync.test.js`).

- **L13 Trash.** `POST /api/library/sessions/<id>/trash {cid?}` (owner only, else 403) sets `LibSession.trashed` (ISO text; a Data Store date-time is read too) and `rev` + 1, and answers `{id, trashed, purgeAt, rev}` (purgeAt = trashed + 30 days). Idempotent. From then on `session-access.js grantFor` answers null for everyone but the owner, so the detail, preview, thumb, package, ledger reads and share links all read 404 for others. The owner can still GET it (the row carries `trashed`, `purgeAt`). The list never shows trashed rows, mine or shared. `POST .../restore {cid?}` (owner) clears it, rev + 1, `{id, rev}`.
- **L14 Recently deleted list.** `GET /api/library/sessions?trashed=1` gives the caller's own trashed rows, newest trashed first, each with `trashed` and `purgeAt`. Every row now carries `rev` (0 when the column is missing).
- **L15 Rename.** `PATCH /api/library/sessions/<id> {title, baseRev, cid?}` (owner or can edit; title cleaned to 80 characters). `baseRev` equal to the row's rev: 200 `{id, title, rev}` (rev + 1, `updated` = now). Otherwise 409 `{error: "conflict", title, rev}`. A trashed row is 404. End session (`save`) and a package commit never overwrite the title of a row whose rev is above 0.
- **L16 One row per session.** `packages.create` takes `sessionId` (the caller's own row, not trashed; else 404) and `started`, and attaches the cloud copy to that row; without `sessionId` it matches the caller's row by `session_key` (`l:<key>`) before inserting. A row has one copy: a second create answers `{id, existing: true}`. Removing the cloud video deletes only a row with no room and no `session_key` (a package-only row); a Record row stays.
- **L17 Purge.** `DELETE /api/library/sessions/<id>` (owner only; the row must be trashed, else 409 `{error: "not_trashed"}`) and the same work for rows trashed over 30 days ago (the owner's `?trashed=1` call, an hourly sweep from any API request, `library.sweep`, and the nightly cleanup Job knocking on `POST /api/internal/library-purge` with `x-purge-secret`, `library.sweepNow`, so it runs even when nobody opens the site). Order: each section clip's own WorkDrive file (`LibSectionClip.file_id`, status 51; 404 counts as gone), the WorkDrive folder (status 51; 404 counts as gone), then LibSectionClip, LibPackage, LibVersion, LibRender, LibAccess, LibGrant, the ledger, crew notes, audience questions, their votes and the reaction buckets of the room (`store.deleteQuestions`: Question by `session_code`, QVote by `question_id`, QReaction by `code`; only when no other session row shares the room code, because a room's key is shared by every visit), then the LibSession row. If WorkDrive cannot be reached nothing else is touched (503) and the sweep tries again later.
- **L18 Merge duplicates.** `POST /api/library/merge-duplicates {}` (own rows only) merges a package-only row (no code, no `session_key`, with a copy) into the room or roomless row of the same owner whose span overlaps within 10 minutes and that has no copy yet (the closest start wins, one duplicate per target). The copy, versions, renders, access and grants move across (no email doubled), then the duplicate row is removed. `{merged: [{from, into}]}`; a second call merges nothing.
- **L19 Repeats.** A `cid` (at most 40 plain characters) on rename, trash and restore: the server keeps the last 500 answers per process, per person and session, and replays them. 5xx and 429 answers are not kept.
- **L20 Web.** The session page has Rename (owner and can-edit people, inline: Enter saves with `baseRev`; a conflict takes the newer title and says "Renamed elsewhere to ...") and Delete (owner; confirm in the L13 words, then back to the list with a toast with Undo that restores). The Sessions list has a row menu with Rename and Delete.
- **L21 Recently deleted page.** `/app/deleted/` (linked from the bottom of Sessions as "Recently deleted (N)", lit under Sessions in the nav): rows with "Deletes on <date>", Restore, and Delete now (confirm, then `DELETE`).
- **L22 Words.** Delete from the cloud: "Delete this session from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there." The old "Delete the cloud copy" is now "Remove the cloud video" (keeps the session, drops the WorkDrive copy).
- **L23 Degrades.** A missing `rev` or `updated` column never stops a rename (rev stays 0, so nothing conflicts); a missing `trashed` column makes trash answer 503 `{code: "not_ready"}` and the session stays live (the write is read back, like the section scope). Each column write is made on its own so one missing column never drops another.
- **L24 Columns.** `LibSession.trashed`, `rev`, `updated`, `origin_mac` (made by hand on Development). Locally untested against the real Data Store: whether `trashed` accepts the ISO text (the code falls back to the Data Store date-time form if the first write throws).

## Where it is in the code

Phase A (L12): server `library.js` (`mode`, `macEvent`, `discard`), `ledger-rules.js` (`MAC_KINDS`, `validateMacEvent`, `macAt`), `timeline-rules.js` (`clipsFromEvents`, `takesFromEvents`, `chatFromEvents`, `zoomReactionsFromEvents`); Mac `App/Account/SessionLibrary.swift` + `SessionLibraryRules.swift`; tests `server/questions/test/library-phase-a.test.js`, `Tests/SessionLibraryRulesTests.swift`.

Server: `appsail/ledger-rules.js` (pure), `appsail/ledger.js`, `appsail/store.js` (`insertSessionEvent`, `listSessionEvents`, `listSessionEventVersions`, `upsertSessionState`,
`listSessionState`, `deleteSessionLedger`, `withRetry`), `appsail/fanout.js`, `appsail/datastreams-channel.js`, `appsail/cohost.js` (notes/messages, `live`, `event`), `appsail/bus.js` (`push`, named `ping`), `functions/cleanup`.
Pages: `site/cohost/cohost.js` + `rules.js`, `site/ask/page.js` + `qrparse.js` (pure: `streamStale`, `backoff`, `liveShown`). Mac: `App/CoHost/LedgerRules.swift`, `LedgerStore.swift`, `CoHostService.swift` (`crew.json` is still written by `CrewRules`/`CrewStore`).
Tests: `server/questions/test/ledger.test.js`.

## L26 Live truth (2026-12-20; see `docs/specs/live-truth.md`)
Stamps come only from the ledger's rec events: `take_no` (the server's count of `rec.start`, returned to the Mac) and `take_ms` in milliseconds (no whole-second floor). A synthetic `rec.stop {synth:true}` is written at the last host call when the host is lost; a real stop for that take replaces it as a newer version of the same event. Questions, notes, reactions (per bucket) and chat are accepted only while a take is open (409 `not_recording`). The snapshot-time fallback of L4 and phase 2 is removed.
