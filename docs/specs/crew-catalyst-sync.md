# Crew data lives in Catalyst during a session (owner, 2026-12-18)

Status: plan; built locally only (server, Mac and page), NOT deployed. The Data Store tables below must be created by hand in
the Catalyst console before any deploy. Related: `stage-cohost.md` (C7 protocol, C8 notes, C9 messages, C10 roles).

Owner's ask: "during a session everything should go through Catalyst for no data loss, and as it goes the Mac pulls notes,
questions and everything from the server, so at the end everything is on the host Mac." And: "the notes said the Mac did not
answer ... even when recording started that did not update live for co-hosts. We should think about how we keep things immediate."

What went wrong (Mac log, 2026-12-18 07:32:36): the Mac logged "listening for co-hosts" and then nothing for two hours: no
reconnect, no action, while the presenter stream on the same server cycled every 45 s. Every crew action timed out after 20 s.
Also: actions run one at a time on the Mac (a slow one blocks notes behind it), and each snapshot waits for thumbnail uploads.

## K1 Who owns what

| Data | Owner during the session | The Mac |
|---|---|---|
| Notes (C8) and their reactions, private messages (C9), questions and their moderation (K8), the crew and their roles (C10) | **Catalyst**: written there first; the writer's request returns once it is stored | Pulls every record as it is written and saves it into the session folder |
| Record, pause, stop, layouts, slides, presenter, projector, cameras, sound, clip | **The Mac** (it is the one doing them) | Receives the action, says "received" at once, then "done" or why not |
| The console state the crew sees (snapshot, preview, levels) | The Mac publishes; Catalyst relays | |

- K1.1 A note or a message never waits on the Mac. The page's write is answered by the server (stored, with its `seq`), in about
  the time of one request, even when the Mac is asleep, offline or slow.
- K1.2 At End session the Mac pulls until it has everything, then tells the server; only then may the server forget it (K4).

## K2 Records

- K2.1 Every crew record in a session gets a `seq`: a number that only grows, one counter per session, given by the server.
- K2.2 Kinds: `note`, `message`. A record carries the record's full latest form, so the reader only upserts by `id`:
  - note `{kind:"note", seq, id, by:{id,name,role}, text, at, take, editedAt, deleted}` (`deleted: true` is a tombstone;
    restore is another record with `deleted: false`). `take` is the take time in seconds the server got from the Mac's
    latest snapshot (`state.takeClock`), or null when not recording.
  - A note also carries `reactions: {"<reaction>": [{id, name}]}` (C8): reactions are `+1`, `done`, `on-it`, `important`; each change is a new version of the note.
  - message `{kind:"message", seq, id, from:{id,name,role}, to, text, at}` (`to` = a crew id or `"host"`).
- K2.3 Every write from a page carries a client id (`cid`, made on the page). The same `cid` twice returns the first record:
  a retry never makes a second note.
- K2.4 Limits: note 1..2000 chars, message 1..1000 chars, 600 notes and 2000 messages per session; writes 60/min per person.

## K3 Calls (added to the C7 co-host API; same tokens and host key)

Crew (`?t=<cohostToken>`):
| Call | Body | Answer |
|---|---|---|
| `POST /<code>/note` | `{cid, text}` | `{record}` (201) |
| `POST /<code>/note/<id>` | `{cid, text}` edit, or `{cid, deleted: true\|false}` | `{record}`; 403 "Only the author or the host can change this note." |
| `POST /<code>/note/<id>/react` | `{cid, reaction, on: true\|false}` | `{record}` (a new version; `unchanged: true` when nothing changes); 400 bad reaction; 404 "That note is gone." (deleted or unknown) |
| `POST /<code>/message` | `{cid, to, text}` | `{record}`; 404 "That person is not in the session." |
| `GET /<code>/records?after=<seq>` | | `{records, last}`: notes (all) and only the messages this person sent or received |

Host (`X-Host-Key`):
| Call | Body | Answer |
|---|---|---|
| `GET /<code>/records?after=<seq>` | | `{records, last}`: every note and every message (the Mac stores all, owner: saved with the session) |
| `POST /<code>/note`, `/note/<id>`, `/message` | same, `by` is the host | same; the host may edit or delete any note |
| `POST /<code>/records/done` | `{seq}` | `{ok}`: the Mac has everything up to `seq` |

Stream events: crew stream gets `record` `{record}` (notes to all, a message only to its two people) and `mac`
`{online, seenAt}` (K5); host stream gets every `record`. The SSE `id` of a `record` event is its `seq`, so a reconnect with
`after` replays what was missed.

Every record answer carries `stored: "memory"` while the Data Store table or a column is missing (K4.5); absent when stored.

Roles: the server refuses operator-only actions (`/action` types in C10's table) from a moderator: 403 "That needs an operator."

## K4 Keeping it (no data loss)

- K4.1 Records are written to the Catalyst Data Store (tables `CrewNote`, `CrewMessage`; columns as K2.2 plus `code`,
  `session_key_hash`, `cid`) AND kept in memory for the streams. A server restart reloads the session's records from the
  Data Store on the next call. Tests use the in-memory fake store.
- K4.2 Records are kept until the Mac's `records/done` covers them, and at least until the session expires (SESSION_TTL);
  then deleted from the Data Store.
- K4.3 The page keeps every note or message it has not seen stored in an outbox (`localStorage`, by `cid`) and sends it again
  on reconnect, so a write made with no signal is not lost.
- K4.4 The Mac keeps its `lastSeq` in the session folder (`crew.json`: `{lastSeq, notes:[...], messages:[...]}`), written
  after each pull, so a Mac restart resumes from where it was.

- K4.5 Tables not made yet (Development): if `CrewNote`, `CrewMessage` or one of their columns does not exist, the server logs once per table and keeps the records in memory only (they still stream and pull as usual); each write answer says `stored: "memory"`. The page may show "Saved for this visit only" then. Create the tables listed in `server/questions/README.md`.
- K4.6 The nightly cleanup (`functions/cleanup`) deletes the `CrewNote` and `CrewMessage` rows of the sessions it removes.

## K5 Is the Mac there?

- K5.1 The server counts the Mac as online while its host stream is open or it made a host call in the last 8 s. It sends
  `mac {online, seenAt}` to the crew when that changes, and in the first frames of every crew stream.
- K5.2 The page shows one calm banner while the Mac is offline: "The Mac is not connected. Notes and messages still save.
  Recording controls wait for it." Recording controls are faded with that reason (DESIGN.md: a faded button says what is
  missing). No per-button 20 s timeout while the Mac is known to be offline.

## K6 Controls feel immediate

- K6.1 The Mac answers `ack {id, received: true}` the moment an action arrives, before running it; then the usual ack with
  `ok`/`error`/`message`. The page shows the control busy until `received` (normally under half a second), then waits for
  the result for up to 20 s without blocking anything else. No `received` in 5 s: "The Mac did not get that. Try again."
- K6.2 On the Mac, slow commands (add/edit/reply question, everyone-sees, clip, add slide) run beside the queue; console
  commands (record, pause, stop, layout, slide, presenter, cameras, sound, projector) stay in arrival order (C2.6).
- K6.3 A snapshot is published first and thumbnails after it (a missing thumbnail is already hidden on the page); recording,
  pause and layout changes are never held behind uploads.
- K6.4 Watchdog on the Mac's co-host loop: if the host stream has had no event and no keep-alive for 45 s (keep-alives come
  every 20 s), the loop is cancelled and started again, and the log says so. Every phase change of the loop is logged
  (opening room, room ready, stream open, stream closed, polling, restarted by watchdog) so a silent loop cannot happen again.

## K7 On the Mac at the end

- K7.1 `SessionNotes` keeps the author as a field (`by: {id, name, role}`), not glued into the text. Crew notes no longer need a
  recording: without one they carry no take time.
- K7.2 Private messages are saved in the session folder (`crew.json`) and shown read-only on the session page later
  (not in this build).
- K7.3 At End session: pull `records?after=lastSeq` until empty (up to 10 s), then `records/done`. Questions already come
  down through `QuestionsService`; End also pulls them once more.

## K8 Questions go straight to the server (owner, 2026-12-18)

Today a crew question action was `/action` -> Mac -> `QuestionsService` -> server, so a sleeping Mac stopped moderation. Now the crew
page calls the server and the server applies it with the same code as the host's own calls (`core.js`, `trusted`), after checking
the role (C10). The Mac follows: every change notifies the questions stream the Mac already listens to, it re-reads the list and
republishes its console snapshot and the room screen's cards.

**What is on the room screen** is not Mac-only state. It is the one question whose server status is `shown`: the Mac derives its
card (`QuestionsService.shown`, then `PresentationFeed.setCards`) from the list it reads back, and refreshes it on every stream
change. So show and hide are direct too, with no Swift change. `show` puts every other shown question back to `new` first, as the
Mac's own button does, so exactly one is on screen. (The question's order is each viewer's own view choice, not stored on the
server, so it is not a call.)

`POST /api/cohost/<code>/question?t=<cohostToken>` body `{cid?, action, questionId?, text?, on?}`, answered `{ok:true, ...}` or `{error}`:

| action | needs | extra fields | answer |
|---|---|---|---|
| `add` | `cid` (a retry never makes two), `text` (1..280) | | 201 `{ok, id, status:"new"}`; 409 session closed. Stored with an empty name and device id `crew-<crewId>` |
| `edit` | `questionId`, `text` | | `{ok, id, text}` |
| `reply` | `questionId`, `text` (empty takes it back, max 500) | | `{ok, id, reply}` |
| `show` | `questionId` | | `{ok, id, status:"shown", cleared?:[ids put back to new]}` |
| `hide` `answered` `remove` `reopen` `restore` | `questionId` | | `{ok, id, status}`; `unchanged:true` when it was already so (hide only from shown, reopen only from answered, restore only from hidden) |
| `clear` | | | `{ok, cleared:[ids]}` (nothing on the room screen) |
| `everyoneSees` | `on` boolean | | `{ok, everyoneSees}` |
| `startFresh` | operator only (403 "That needs an operator.") | | `{ok}`: a new empty visit, same codes |

Errors: 400 bad action/ids/text, 403 no token or role, 404 "That question is gone." (also for another session's question), 429, 409.
Every success also sends the crew stream a `question` event `{action, by:{id,name}, at, id?, text?, reply?, status?, cleared?, on?}` so the
page can update its list at once, before the Mac's next snapshot. A crew-added question shows on the Mac as an audience question
(the Mac keeps authors only for questions it added itself).

**Who added it (built 2026-12-18).** The server remembers the crew author of a question in memory, per store (the Data Store has no column; the device id `crew-<id>` is what persists): a trusted add carries `author {id, name, role}`, the host's question list rows then carry `author` (never set from an audience request), and the crew `question` event for `add` carries it too. The Mac reads `author` into `AudienceQuestion.addedBy` ("Meera S · Moderator"), keeps it for the session when the server forgets it (restart), and lists the question as "Added by Meera S · Moderator" instead of the audience name; the card on the screen still draws no name.

## K9 Audience reactions (owner, 2026-12-18)

The audience sends reactions from the ask page (stage-mode.md S9 "Audience reactions"). They are not notes. The server counts them;
the crew page shows them live; the Mac saves them into the session. Built locally (`appsail/reactions.js`, `cohost.js`), not deployed.

**K9.1 Crew stream** (operators and moderators alike, both streams): SSE event `reactions`, at most once a second and only while taps
came in: `{t, recent: {emoji: n}, total: {emoji: n}}`. `t` is server ms; `recent` is the taps of the last 10 s before `t`; `total` is
all taps since the server began counting this session (resets if the server restarts). When taps stop no event follows, so the page
treats `recent` as valid for 10 s from `t` and fades to zero by itself. Emoji are any single emoji (the five defaults and whatever came
in through `+`); show the session's five by name and the rest as "other" or a top-few list.

**K9.2 Choosing the five and the switch.** `POST /api/cohost/<code>/reaction-set` (header `X-Cohost-Token` or `?t=`, or the host key).
Body `{enabled?: bool, emoji?: [5]}`, at least one field. `emoji` is exactly 5 DISTINCT single emoji (flags, skin tones and joined
sequences count as one; a text-style heart is normalised to the emoji heart `❤️`). Allowed for every crew member (operators and
moderators) and the host. Answers `{ok, enabled, emoji}` (plus `stored: "memory"` when the columns are missing); 400 `{error}` for a bad
body; 403 for no token; 429 past 30 a minute. `GET` on the same path answers `{ok, enabled, emoji}`.
The change is pushed to: the ask pages (their change event, so the row appears, changes or hides with no reload), every crew stream
as event `reactionSet` `{enabled, emoji, by?: {id, name}}`, and the Mac's host stream as a nudge (K9.4). A crew stream also gets one
`reactionSet` when it connects, so a page always starts with the right five. Off keeps the five; on again brings them back.
The crew page UI: a picker of five slots (tap a slot, pick an emoji, no duplicates) and an on/off switch, in the console for both roles.

**K9.3 The Mac saves them.** `GET /api/cohost/<code>/reactions?after=<bucket_ms>` (host key only) answers
`{buckets: [{t, take, counts}], last, more, open}`: the CLOSED 10-second buckets with `t > after`, oldest first, at most 500 (`more`
true when there are more; call again with `after = last`). `take` is seconds into the take at the bucket's start (null when no take was
running). `open` is the bucket still filling (`{t, take, counts}` or null): read it once at End session and save it too. Buckets are
read from the Data Store as well as memory, so a server restart loses at most the open bucket. Save them into the session folder as
`reactions.json` (`{buckets: [...], lastT, set?: {enabled, emoji}}`, keyed by `t`, merge by `t`; `lastT` is the newest closed bucket, the open one saved at End never moves it; `set` is the chosen five, from `reaction-set` on connect and the `reactionSet` nudge), for the editor's timeline and the report. Call it when a
`{type:"reactions"}` nudge arrives, on connect, and at End session.

**K9.4 Host stream nudges.** The host stream (`event: host`) carries frames with `seq: 0` and NO SSE id, so they never move the Mac's
action position (the same as `record`):
`{type: "reactions", data: {}}` (at most every 5 s, after a bucket closed: pull K9.3),
`{type: "reactionSet", data: {enabled, emoji}}` (the crew changed the five or the switch: mirror it in the Mac's console),
`{type: "title", data: {title, by}}` (K10).
Ignore unknown types. Built on the Mac 2026-12-18 (`ReactionsRules`, `ReactionStore`, `CoHostService`); the session page shows the totals read-only ("AUDIENCE REACTIONS"). Not tried against a deployed server.

## K10 The session's name (owner, 2026-12-18)

Operators and the host name the session. The ask page shows the name as its big title, live; the Mac saves it as the session's name.

`POST /api/cohost/<code>/title` (crew token or host key) body `{title}`; answers `{ok, title}` with the cleaned title (control
characters out, spaces collapsed). 1 to 80 characters (400 `{error}` otherwise). A moderator gets 403 `That needs an operator.`; no
token 403; 429 past 10 a minute. It writes `QSession.title` (the existing column), so a reload of the ask page shows it too.
The host can also set it with its own key: `POST /api/questions/session/<audience code>/title {title}`.
Pushed to: the ask pages (change event `title`, and `title` in the polling answers), every crew stream as event
`title` `{title, by: {id, name}}`, and the Mac's host stream as the nudge `{type:"title", data:{title, by}}`: the Mac sets the
session's name from it (`by.id` is `host` when the Mac's own host key did it, and the Mac ignores that echo).
The other way round (built 2026-12-18): when the host renames the session on the Mac (`className`), `CoHostService.sendTitleIfRenamed` posts `/api/cohost/<code>/title` with the host key (a name the service already has, or one that arrived from it, is not sent; a failed call is tried again at the next change), so the ask page and the crew page follow. Nudges have seq 0 and are now handled before the action-position check; before, the Mac dropped every `title` nudge. The crew page shows the current title as an editable
field for operators (read-only for moderators); its current value comes from the `state` snapshot's title if the Mac sends one, else the
last `title` event.

## K11 Two people at once (owner, 2026-12-18)

Full rules in `docs/specs/stage-cohost.md`, "Two people at once". What changes here: `POST /<code>/question` also takes the **host key** (the Mac's Show and Hide use the crew's door), `show` carries `expect`/`force`, `edit` carries `base`/`force`, and `editing {on}` is the presence heartbeat; a clash is `409 {conflict, kind: slot|edit, current}`. `POST /<code>/note/<id>` edits carry `base` (the note's `editedAt`) and `force`; a clash is `409 {conflict, kind:"note", current}`. New crew stream events `slot` and `presence` (also in `poll` as `slot` and `presence`), and a `slot` nudge to the Mac (seq 0, no SSE id). Slot, join card, activity and presence live in the room's memory only (a restart forgets them; the on-screen question itself is in the store). Moderators gain `setJoinCard`.
