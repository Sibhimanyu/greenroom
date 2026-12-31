# Stage co-host: run the console from a browser (owner, 2026-12-15)

Status: plan; step 1 (server and wire protocol, C7) built; steps 3 and 4 (the page, desktop and phone) built, untested against a live Mac; the Mac side (step 2) built, untested live. Owner's ask: "a co-host type of web portal. Anyone, from desktop or mobile
(separate specialised UI), should be able to do all the controls remotely: everything from the recording
console."

> Naming (2026-12-19, docs/specs/feedback.md): what this spec calls Notes is Feedback in every word a person reads (the crew page's nav item, composer and lists, the console card, the Mac panel). Code names, routes and files keep "note".

## C1 What a co-host is

- C1.1 A helper who runs a Stage session from a browser: laptop (desktop layout) or phone (its own layout),
  at `greenroom.catalystappsail.in/cohost/` (Development: `greenroom-50047860247.development.catalystappsail.in/cohost/`; the old `greenroom.onslate.in` only redirects there). No app to install, no account.
- C1.2 Works from anywhere. Controls do not need the same Wi-Fi (C3).
- C1.3 The Mac stays the one source of truth. A co-host sends requests; the Mac applies them through the
  same entry point as the console's own buttons (`StageConsoleActions`) and sends the new state back. The
  console and every co-host always show the same thing.
- C1.4 Up to 3 co-hosts at once, alongside the presenter. A co-host never replaces the presenter.

## C2 Joining and safety

- C2.1 (owner, 2026-12-20, replaces 2026-12-15's code and knock; plan `crew-signin-only`) The crew (operator, moderator) joins by SIGN-IN and INVITE only. There is no
  crew code and no knock: `POST /api/cohost/join` with a code and no token that was already allowed answers 410 `{code: 'invite_only', error: 'The crew joins by invite now. Ask
  the host to add your email.'}` (whatever the code, so it tells nothing about codes). The only ways in are an invite (crew-invites.md: the link, or Join on the crew page, both
  `joinInvited`) and the owner's own console (L11). The former team code is now the PRESENTER code (stage-mode S9.14): it opens `/present/` and nothing else.
- C2.2 `/cohost/` takes no code and no name. Signed out: "Sign in to join the crew". Signed in: the account's live crew invites (Join), then the ones still to come with a countdown;
  none: "Ask the host to add <email>" with a Copy email button. A `#CODE` or `?code=` on an old link or QR changes nothing. A token that was ALLOWED before this change keeps
  rejoining by code (`POST /join {code, cohostToken}`) until its session ends, so a live session survives the deploy; `/admit` for an old pending knock still works, but nothing new
  can create one. Server option `legacyKnock` (default off) turns the old knock back on for the tests of the admit side only.
- C2.3 The console shows who is co-hosting ("Ravi · phone") with Remove. "New code" (rotating the session code) ends every co-host: they hear `bye` `rotated`, their tokens die, and the old code opens nothing.
- C2.4 Every co-host action is written to the session log with the co-host's name.
- C2.5 Stop recording and End session ask "Are you sure?" on the co-host's screen too.
- C2.6 Two people pressing at once: the Mac applies requests in arrival order; everyone sees the result.

## C3 How it travels

- C3.1 Controls and state go through our own server (the `greenroom` AppSail app, like the questions and
  presenter knock): the Mac pushes a state snapshot on every change, co-hosts receive it live (SSE) and send
  actions back. Small JSON messages, so it works on mobile data and across any network.
- C3.2 State is sent on change, not on a clock. The record timer is computed on the page from the take's
  start time. Sound levels go at 4 per second at most, only while a co-host is watching.
- C3.3 Preview: a still of the program picture about three times a second (small JPEG up to 80 KB, through the server; 2026-12-16, was once a second), plus the
  slide and layout thumbnails. Smooth live video is a later step (C6), needed only if stills feel too slow.

## C4 What a co-host can do (everything in the console)

| Console area | Co-host |
|---|---|
| Record, Pause/Resume, Stop (with the same keep/confirm asks) | yes |
| End session | no (owner, 2026-12-16): only the host ends it. The page has no button; the Mac refuses `end` ("Only the host can end the session."); while the host is ending, co-hosts see "The host is ending the session." |
| Layouts row, own slides (pick, camera on/off, remove) | yes |
| Add slide | yes: upload an image or PDF from the phone or laptop (size cap) |
| Presenter: allow/decline knock, next/previous slide, stop, put slides in the recording, **Remove presenter** (asks "Remove the presenter?") | yes |
| Questions (the same piles and flow as the console, stage-questions Q1/Q4): show, hide, answered, remove, reopen, restore (Undo), reply, add, start fresh; join card on/off; clear | yes |
| Projector on/off | yes (it opens on the Mac's second screen) |
| Cameras on/off, microphone pick, Mac sound | yes |
| Notes: one shared thread, write, edit or delete your own (C8) | yes (a moderator too; saved with the author as a real field) |
| Private messages with the host and each crew member (C9) | yes |
| Clip: save the last 1, 2 or 5 minutes (C4.1) | yes (the Mac's own clip; it never changes the room) |
| Add camera (pair a phone) | no: it needs the Mac's screen; the page says so |
| Copy questions link | shown as text on the page instead |

## C5 Layouts (redesign 2026-12-18, status: page built in the localhost demo; server and Mac not built)

Two separate interfaces, chosen by role (`Rules.navItems`, `tabItems`, `homePage`). Each page of the console is a full-height app shell: the body never scrolls, each column scrolls alone. The shell folds by size (`Rules.shellFor`): desktop from 1200 px, tablet (an icon rail) from 761 to 1200 px, phone up to 760 px wide, and any landscape phone (height 500 px or less, width 950 px or less).

**Operator** (opens on Stage). Sidebar: Stage, Questions, Notes, Messages, Crew, then Direct messages. The session name sits at the top of the sidebar and is editable (pencil, Enter saves, 1 to 80 characters). The top bar carries the Mac status and the Record split-button (Record, Pause, Stop; Stop asks first). Stage is three parts: the Program picture with the audience reaction strip, the Layout list, the On-screen slides (Add slide), and a Room settings column (Presenter, Room screens, Audience reactions, Cameras, Sound). On non-Stage pages a floating live preview shows the picture (minimise, hide). Tablet: the rail replaces the sidebar, and Stage has a Show / Room settings switch. Phone: bottom tabs Stage, Questions, Notes, More (Messages, Crew, settings).

**Moderator** (opens on its own Overview). No picture, no recording controls, no `/preview` or thumbnail requests. Sidebar and phone tabs: Overview (Home), Questions, Notes, Messages, Crew. Overview is a grid of equal cards: Live (read-only status), Questions, Notes (with the top reaction count), Messages, Crew, Audience (live reaction strip and the on/off switch and five slots).

Shared: question actions go through one function (`questionAct`) to `POST /question`, so they work with the Mac offline; only recording and stage controls fade, with the reason. Notes carry reactions (+1, done, on-it, important). Layout and moderator caps live in `rules.js`.

(The older two-layout text follows, for what it still says about the flow.)

## C5.0 Earlier: Two layouts

- C5.1 Desktop: the console's own layout (sidebar, program preview, layouts row, questions, notes, the bottom
  bar), in the same look (DESIGN.md).
- C5.2 Phone: one column, thumb-sized controls, four tabs: Live (preview, Record bar, layouts and slides),
  Questions, Sources (presenter, cameras, sound, projector), Notes. The Record bar stays pinned at the bottom
  on every tab.

Built (steps 3 to 4): `server/short-link/site/cohost/` (`index.html` stable bootstrap, `shell.html`, `cohost.css`, `rules.js`, `cohost.js`; pure
parts tested in `server/questions/test/cohost-page.test.js`). Not deployed.
- Flow: the first screen asks the session code (one numeric field: `inputmode="numeric"`, `pattern="[0-9 ]*"`, `autocomplete="one-time-code"`, shown grouped "483 920") and a name; the co-host token and code are kept in `sessionStorage` for reloads (no `#fragment`),
  device auto-detected (also sent as `device`), device auto-detected (only changes the words; the server labels the kind from the user agent), knock screen (Cancel only
  stops waiting: there is no cancel call in C7, the knock lapses after 2 minutes), declined / expired screens with Try again, then the
  console. `bye` (rotated, removed, closed), 404 and 403 stop all retries and say why. Stream reopens with backoff 1 s to 15 s; while
  it is down the page polls every 1 s.
- Layout is chosen by width (C5): phone under 640, tablet 640 to 1099, desktop from 1100 (the code's thresholds, `Rules.layoutFor`); resizing across one rebuilds the layout.
- Questions card (both layouts, stage-questions Q4): header with Add (opens a box, Return adds and keeps it open, Esc closes) and a menu (Everyone sees all questions, Copy link, Start fresh); an Open / Answered switch with counts; the On screen row pinned on top of Open (Answered, Hide); Open rows Show, Reply (inline field), and a menu with Mark answered, Delete; Answered rows quiet with "Answered 12:48" and a menu with Reopen, Show again, Delete. Delete has no confirm: an Undo shows for 5 s (`restore`). The snapshot's question carries `answeredAt` (ms), `answeredTake` (seconds into the take) and, for the one on screen, `shownAt` (ms). The server's action list must include `reopen` and `restore` (`cohost-rules.js`), so the AppSail app needs deploying with the site.
- Desktop: sidebar (Presenter, Cameras, Sound with meters, On the screen), centre (program still with "Updated Ns ago", a Layout card, then a Screen card: the presenter's screen, own slides, Add slide; two rows, two separate choices, stage-mode S15.8), right (Questions Top/New, Notes), bottom bar (Record group, Projector, End session).
- Phone: tabs Live / Questions / Sources / Notes, Record bar and tab bar pinned at the bottom, End session and Projector in Sources.
- Every press is an action with an id; the control shows busy until the Mac's `ack`, an `ack` with an error shows its text, no ack in
  20 s shows "The Mac did not answer". No optimistic UI. Stop, End, Remove slide, Start fresh, Remove question and Stop presenting ask
  "Sure?" on the second tap (page-side); Stop recording and End session also show the Mac's own `endAsk` with its countdown.
- What the Mac must send beyond C7: a `thumb/<key>` for every `layoutCards[].thumb` and `slideCards[].thumb` before the snapshot (a
  missing one just hides the image); `projector.help` explains a disabled Projector; `presenter.connected` (a presenter is connected in any phase) shows Remove presenter; `cameras[].detail` is the row's second line; `presenter.inRecording` true hides "Put slides in
  the recording".

## C6 Later (not in the first build)

- C6.1 Smooth live preview video (direct link on the same Wi-Fi; a paid relay for elsewhere).
- C6.2 Co-host roles (e.g. questions-only helper).

## C7 Wire protocol (built in `server/questions/appsail/cohost.js`, tested in `test/cohost.test.js`)

Base: `<api>/api/cohost` on the same AppSail app (`<api>` = `https://greenroom-...catalystappsail.in`). `<code>` is the questions
code (six digits). In memory only: after a server restart the Mac calls `open` again and co-hosts rejoin with their saved tokens
(a page that gets 404 shows "The session ended").

### C7.1 Auth and transport

- Host (Mac): header `X-Host-Key` (the questions session key), on every host call. Wrong or missing: 403.
- Co-host (browser): the co-host token in the query `?t=<token>` (a header would force a CORS preflight, which the gateway answers
  without CORS headers). `X-Cohost-Token` is accepted too (native clients). A pending, declined, removed or rotated token: 403.
- Browser POSTs send `Content-Type: text/plain;charset=UTF-8` with a JSON body, as the questions and presenter pages do. Binary
  POSTs (JPEG, upload chunks) are raw bytes in a `Blob` sent as `text/plain`: the server reads them whatever the type.
- Errors: `{error: "<words a person can read>"}` with 400 bad input, 403 auth, 404 unknown, 409 conflict, 413 too big, 415 wrong type,
  429 slow down.
- Page: `https://greenroom.catalystappsail.in/cohost/` (onslate redirects there), no token in the address: the person types the session code. Wrong guesses are limited per IP (15 misses a minute, 100 an hour; then 429 before any lookup), because six digits are only a million codes.

### C7.2 Host calls

| Call | Body | Answer |
|---|---|---|
| `POST /<code>/open` | `{}` | `{ok}`. Makes the co-host room for the session code (idempotent: again changes nothing; call it after a server restart too). There are no invite tokens and no invite/rotate calls. When the host rotates the code (New code) the Mac closes the old session with `POST /api/questions/session/<old>/close` body `{"reason":"rotated"}`: every co-host stream gets `bye` `rotated`, every token and knock dies (without the reason it is `bye` `closed`). |
| `GET /<code>/cohosts` | | `{cohosts:[{id,name,kind,label,joinedAt,connected}], knocks:[{id,label,name,kind,at}], watching}` (`kind`: `phone`\|`desktop`, `label` "Ravi · phone") |
| `POST /<code>/admit` | `{id, allow, role?}` | `{ok, role}`. Allow: the knock's token becomes a crew token. `role` is `operator` or `moderator` (default **moderator**; anything else 400). At most **2 operators** (409 "Two operators are already in.") and **moderators up to a safety ceiling of 200** (not a product limit; 409 "This session is full."); the knock stays pending after a 409. Unknown, answered or expired id: 404. *(role: built locally, not deployed; C10)* |
| `POST /<code>/owner-control` | `{allow: boolean}` | `{ok, allow}`. Host key. "Allow owner remote control" (default on; session-ledger.md L11): off removes the owner's web consoles (they hear `bye removed`) and refuses new ones (403). The owner's console is made by `POST /api/library/sessions/<id>/console`, not by a knock; it is an operator that the 2-operator cap does not count, listed with `owner: true`. *(built locally, not deployed)* |
| `POST /<code>/role` | `{id, role}` | `{ok, role}`. Promote or demote an admitted person (same seat limits, 409 with the same words; same role again changes nothing; unknown id 404). Their `cohosts` entry changes and the Mac mailbox gets `role` `{id, role}`. *(built locally, not deployed)* |
| `POST /<code>/records/done` | `{seq}` | `{ok, done}`. The Mac has every crew record up to `seq` (never goes back). Records are forgotten from the Data Store only when this covers them and the session expired. *(built locally, not deployed; crew-catalyst-sync K4.2)* |
| `GET /<code>/records?after=`, `POST /<code>/note`, `/note/<id>`, `/message` | as the crew calls below | The same calls with `X-Host-Key`: the host reads every note and message, and writes as `by`/`from` `{id:"host", role:"host"}`. *(built locally, not deployed)* |
| `POST /<code>/remove` | `{id}` | `{ok}`; that co-host's streams get `bye` `removed`, its token dies, its unfinished uploads are dropped |
| `POST /<code>/state` | `{rev, state}` | `{ok, watching}`. `rev` integer >= 1 and strictly greater than the last: else 409 `{error:"stale", rev:<last>}`. JSON of `state` <= 64 KB (413). At most one per 50 ms (429 `{retryMs}`): coalesce, send the latest. |
| `POST /<code>/levels` | `{levels:{microphone?:0..1, macSound?:0..1}}` | `{ok, watching}`; nothing is sent when `watching` is 0 (send nothing then); at most 4 a second (extra ones answer `dropped:true`) |
| `POST /<code>/preview` | raw JPEG | `{n, watching}`; <= 150 KB (413), must start `FF D8 FF` (415), at most 4/s (429). Only the latest is kept. |
| `POST /<code>/thumb/<key>` | raw JPEG | `{ok, rev}`; <= 20 KB, `<key>` = `A-Za-z0-9_-` up to 64 chars, at most 48 keys. Layout cards use key `layout-<id>`, slides `slide-<id>`. |
| `GET /<code>/host/stream?after=<seq>` | | SSE (below) |
| `GET /<code>/host/actions?after=<seq>` | | `{events:[{seq,type,data,at}], last}`, the polling fallback (poll every 1 s when the stream is down) |
| `POST /<code>/ack` | `{id, ok, error?, message?}` | `{ok}`; `id` is an action id; 404 for an unknown one. Delivered to the sender only. |
| `GET /<code>/upload/<uploadId>` | | the file bytes (`Content-Type` = the real type, `X-File-Name` = percent-encoded name); 404 until finished |
| `POST /<code>/upload/<uploadId>/delete` | | `{ok}`; the Mac fetches, imports, then deletes. The server drops unfetched files 10 minutes after finish. |

Host SSE: `retry: 3000`, then `id: <seq>` `event: host` `data: {"seq","type","data","at"}` (`at` = server ms), backlog after `after`
first, `: keep-alive` every 20 s, 2 streams per room (a newer one drops the oldest). Events kept 5 minutes, 200 at most. `type`:

- `knock` `{id,label,name,kind}`, `knock-gone` `{id}` (expired after 2 min), `joined` `{id,name,kind,label,role}` (allowed, or reloaded with its token), `role` `{id,role}` (built locally, not deployed)
- `watching` `{count}`: how many co-hosts have a stream open. Send levels and previews only while it is above 0.
- `action`: `data` = `{id, rev, type, ...args, from:{id,name}, at}` (below).

### C7.3 Co-host calls

| Call | Body | Answer |
|---|---|---|
| `POST /join` | `{code, name, device?, cohostToken?}` | `code` is the session code (digits; spaces and dashes forgiven). New: `{code, id, knockId, cohostToken}` (the token is **pending**; `name` required, cleaned to 40 chars; `device` `phone`\|`desktop`, else from the User-Agent). With an allowed `cohostToken`: `{code, id, cohostToken}` and no knock (reload, from `sessionStorage`). Unknown, expired, rotated or letters code: 404. 6th pending knock: 429. 10 joins/min/IP, and a code-miss limit (15 a minute, 100 an hour per IP, 429). |
| `GET /<code>/knock?t=` | | `{state: pending\|allowed\|declined\|expired, id}`; poll every 2 s |
| `GET /<code>/stream?t=&after=<ackSeq>` | | SSE (below) |
| `GET /<code>/poll?t=&rev=<lastRev>&ack=<lastAckSeq>` | | `{rev, state?, previewN, acks:[{seq,id,ok,error?,message?}], lastAck, cohosts}`; `state` only when newer than `rev`. Every 1 s when the stream is down. 120/min per token. |
| `GET /<code>/preview?t=` | | latest JPEG, header `X-Preview-N`; 404 before the first |
| `GET /<code>/thumb/<key>?t=&v=<rev>` | | JPEG, header `X-Thumb-Rev` |
| `POST /<code>/action?t=` | `{id, rev, type, ...args}` | `{ok, seq}` (or `{ok, duplicate:true}` for an id already sent). 120/min per token. |
| `POST /<code>/upload?t=` | `{name, size, type}` | `{uploadId, chunkBytes: 262144, chunks}` |
| `POST /<code>/upload/<id>/chunk?t=&n=<0-based>` | raw bytes | `{received}` |
| `POST /<code>/upload/<id>/finish?t=` | `{}` | `{ok, actionId}` |
| `POST /<code>/note?t=` | `{cid, text}` | 201 `{record}`; same `cid` again: 200 `{record, duplicate:true}`. 1..2000 chars, 600 notes a session, 60 writes a minute per person. *(built locally, not deployed; crew-catalyst-sync K2/K3)* |
| `POST /<code>/note/<id>?t=` | `{cid, text}` or `{cid, deleted: true\|false}` | `{record}` (a new version, higher `seq`); 403 "Only the author or the host can change this note."; 404 "That note is gone." *(built locally, not deployed)* |
| `POST /<code>/message?t=` | `{cid, to, text}` | 201 `{record}`; `to` = a crew id or `"host"`; 404 "That person is not in the session."; 1..1000 chars, 2000 a session. Private to the two people (and the host's Mac). *(built locally, not deployed)* |
| `GET /<code>/records?t=&after=<seq>` | | `{records, last}`: the latest form of every note, and only this person's messages, with `seq > after` in seq order (500 at most; `last` is then the last one returned). *(built locally, not deployed)* |

Co-host SSE: `retry: 3000`, then, in order, the latest `state`, the latest `preview`, `cohosts`, and any `ack` after `after`.
Added, built locally, not deployed: `record` `{record}` with `id: <seq>` (every record carries the writer's `cid` (also in the POST answer and `GET /records`); a note to everyone, a message only to its two people; the host stream gets all of them), replayed after `?records=<seq>` on the stream (absent: none; the page pulls `GET /records`); `mac` `{online, seenAt}` (online while the Mac's host stream is open or it called in the last 8 s; sent when it changes and first on every stream; `poll` carries `mac` too); the `cohosts` list entries carry `role`; moderators never get the live feed: no `preview` or `levels` events, 403 "Only operators see the live picture." on `GET /preview` and `GET /thumb/<key>`, `previewN` 0 in `poll`; `watching` (and so the Mac's previews and levels) counts operators only. `POST /action` and `POST /upload` from a moderator for an operator-only type: 403 "That needs an operator." (table in `cohost-rules.js`, C10). Join and `knock` answers carry `role` once admitted.
Events: `state` `{rev, state}`; `preview` `{n}` (then GET `/preview`); `cohosts` `{cohosts:[{id,name,kind,label,joinedAt,connected,role}]}`
(also when someone connects or leaves); `levels` `{levels, t}`; `ack` `{seq,id,ok,error?,message?}` with `id: <seq>`; `bye` `{reason}` with
`reason` = `rotated` \| `removed` \| `closed` (the questions room closed or expired), after which the server ends the stream and the page
shows why and stops retrying. `: keep-alive` every 20 s. 2 streams per co-host (newer drops oldest), 50 per IP (a classroom behind one Wi-Fi), 600 in all.

### C7.4 Actions

Shape `{id, rev, type, ...args}`: `id` = a client-made unique string (`A-Za-z0-9_.:-`, up to 64; resend the same id to retry, the server
queues it once); `rev` = the snapshot rev the co-host was looking at (for the session log; the Mac still applies it). Argument names
never collide with those three. The server checks the type and arguments, adds `from` and `at`, and queues in arrival order, one
`seq` order shared by all co-hosts (C2.6). The Mac:

1. applies actions in `seq` order, each through the same `StageConsoleActions` entry as the console's buttons;
2. refuses an action whose `at` is older than 30 s (it queued while the Mac was away): `ack {ok:false, error:"Too old"}`;
3. logs `name` + type (C2.4); replies `POST /ack {id, ok, error?}` (a person-readable `error`) for **every** action; the page shows the error.

| `type` | Arguments | Console entry |
|---|---|---|
| `record`, `togglePause`, `stopRecording`, `keepRecording` | none | `record`, `togglePause`, `stopRecording`, `keepRecording`. `end` is refused by the server (400 "Only the host can end the session."). The two-step asks (C2.5) are the Mac's: the first `stopRecording` arms `endAsk` in the snapshot, a second one confirms, `keepRecording` cancels. The page shows its own "Are you sure?" from `endAsk`. |
| `pickLayout` | `preset` (a `layoutCards[].id`) | `pickLayout` |
| `toggleCamera` | `cameraId` | `toggleCamera` |
| `usePresentation`, `stopPresenting` | none | same names |
| `removePresenter` | optional `slot` (1 to 4; none = the one on air, else slot 1) | `removePresenter`: the Mac closes the peer and calls the stage `kick` (stage-webrtc S12.15); refused "There is no presenter to remove." unless `presenter.connected`. The page asks "Remove the presenter?" first. |
| `goToSlide` | `to` (integer, the `presenter.prevTarget` / `nextTarget` of the snapshot) | `goToSlide` |
| `setJoinCard` | `on` bool | `setJoinCard` |
| `clearQuestion`, `startFresh` | none | same names |
| `question` | `action` = `show`\|`hide`\|`answered`\|`remove`\|`reopen`\|`restore`, `questionId` | `perform(action, id)` |
| `allowKnock`, `declineKnock` | `knockId` (the **presenter** knock in the snapshot) | same names |
| `pickMic` | `micId` (`""` = system default) | `pickMic` |
| `setMacSound` | `on` | `setMacSound` |
| `toggleProjector` | none | same name (old pages); new pages send `setProjector {on}`. Pause and camera likewise: `setPaused`, `setCamera` (see "Two people at once") |
| `clip` | `minutes` = `1`\|`2`\|`5` (anything else: 400 "bad arguments"; the Mac refuses it too) | `CoordinatorController.clip(minutes:)`; the ack's `message` is the outcome sentence (C4.1) |
| `pickSlide`, `removeSlide` | `slideId` (`pickSlide` with `presenter` = the presenter's screen; it cannot be removed) | same names. `toggleSlideCamera` and `setSlideCamera` are retired (S15.8): the server answers 400 "unknown action" |
| `note` | `text` (1 to 2000 chars) | saved as a note at the current time with the co-host's name (replaces `commitNote`) |
| `addSlide` | `uploadId, name, size, mime` | **server-made only**, queued when an upload finishes (a co-host sending it gets 400). The Mac fetches `GET /upload/<uploadId>` (X-Host-Key), imports it like a dropped file (`dropSlides`), deletes it, then acks `id` `up-<uploadId>`. |

Not available to co-hosts (the server answers 400 "unknown action"): `copyQuestionsLink` (the page shows the link as text
from `questionsLink`), `addCamera`, `commitNote`, `dropSlides`.

### C4.1 Clip (owner, 2026-12-17)

"Add marker" / "Mark this moment" is gone everywhere (the console, the co-host page, the `markMoment` action and
`SessionNotes.markMoment`); **Clip** replaces it. Clip is the Mac's own clipping (the clip shortcuts, `CoordinatorController.clip(minutes:)`,
which returns a `ClipOutcome`): recording, it bookmarks the last N minutes of the master (cut later, losslessly, in Recordings);
not recording, it cuts from the rolling clip buffer; with no session it says so. The words of every outcome are `ClipRules.sentence`
(`App/Recording/ClipRules.swift`, `ClipRulesTests`): the console's toast, the ack and so the co-host page's toast are one sentence.

- Action `clip {minutes: 1|2|5}`. The ack is `{ok:true, message:"Clipped the last 2 min. It's in Recordings after the session."}`, or
  `{ok:false, error:"<the reason>"}` (no buffer, no session, the recording has no picture yet, a failure). The page shows `message`
  (else "Clipped. It's in Recordings after the session.") or the error as its toast.
- State field `clip {available, reason}` (`ClipRules.availability`: a clip works while recording or while the clip buffer is armed; the
  buffer is on for every session, there is no Settings switch). The Clip tile is greyed with the reason when `available` is false.
- Console: the Notes card's header says "Clip last 1 · 2 · 5 min", three one-click links; faded with the reason as help when unavailable.
- Page: the Clip tile ("Save the last few minutes") opens the sheet (bottom sheet on a phone, a centred card on wider screens) with
  Last 1 min, Last 2 min, Last 5 min; one tap sends `clip` and closes the sheet.

## C8 Notes thread (owner, 2026-12-18)

Status: page built in the localhost demo; server and Mac not built.

One shared thread: the host and the whole crew write into it, everyone sees every note, newest at the bottom, the composer pinned under the thread. Enter sends, Shift+Enter breaks the line (on a phone Return is a new line and the Send button sends). It replaces the old note box and its "N saved" counter. Notes do not need a take: with none rolling a note carries no take time.

Each note shows its author (avatar initial and name; a "Host" badge for the host; "You" for yourself), the wall-clock time ("12:31") and, if a take was rolling, a mono chip "at 04:12 in the take". Edited notes show "edited". **Who may edit or delete:** an author their own notes, the host any. The page offers Edit and Delete only where it may. Delete shows an Undo for 5 s (the same as questions).

Snapshot (`state.notes`, the full thread every time; the old `notesSaved` and `noteStamp` go away):
```
"hostName": "Meera S",                      // shown on the host's rows and in the crew list
"notes": [{ "id", "by": {"id","name","role": "host"|"operator"|"moderator"}, "text",
            "at": ms, "take": seconds into the take | null, "editedAt": ms | null, "deleted"?: true }]
```
A deleted note stays in the list with `deleted: true` until the Mac has saved the session, so `noteRestore` works; the page hides it. Actions: `note {text}`, `noteEdit {noteId, text}`, `noteDelete {noteId}`, `noteRestore {noteId}`. The Mac refuses an edit or delete of someone else's note from anyone but the host ("Only the author or the host can edit a note."). The Mac saves each note in the session with the author as a real field (not "Ravi (co-host): text"). "Clip last 1 · 2 · 5 min" links sit in the Notes header (operators only) and the Clip tile stays on the Stage.

**Reactions (owner, 2026-12-18: "if I have the same opinion, a plus or thumbs up").** Anyone (host, operator, moderator) may react to any note that is not deleted, from a fixed set: `+1` (shown as 👍), `done` (✅), `on-it` (👀), `important` (❗). A person has at most one entry per reaction; reacting again takes it back (toggle). The note record carries `reactions: { "<reaction>": [{id, name}, ...] }` (people in the order they reacted; a reaction with nobody is absent; older notes read as `{}`). Server call `POST /api/cohost/<code>/note/<id>/react {cid, reaction, on: true|false}` (crew token or host key) answers `{record}`: every real change stores and publishes a NEW version of the note (new `seq`), so it travels the same way as an edit (`GET /records`, the `record` stream event, the host nudge, the Data Store) and an edit or delete keeps the reactions. The same `cid` again, or asking for the state a person is already in, changes nothing (`duplicate: true` / `unchanged: true`, the current record, no new `seq`). 400 unknown reaction, 404 a deleted or unknown note, 429 with the other writes.

## C9 Private messages (owner, 2026-12-18)

Status: page built in the localhost demo; server and Mac not built.

One-to-one conversations between any two of: the host and each crew member. The host can join in. Saved in the session by the Mac. The empty thread says once, quietly: "Private between the two of you. Saved with the session."

- **Not in the shared snapshot** (it is private). A stream event `dm {id, from, to, text, at}` goes only to the two people and the Mac; `from` and `to` are a crew id or `"host"`. The sender's own message comes back as the same event, so both sides draw it the same way; the page ignores a repeat `id`. Action: `dm {to, text}` (up to 1000 characters; `to` is a crew id or `"host"`).
- Page state: threads by person, unread by person, cleared while that thread is open and the page is in front.
- UI: a Messages tab. The list shows the host first, then the other crew, never yourself, each with role badge, last line and unread count; a person who has left but has a thread stays, marked "Left". Open one for the thread: bubbles (mine right on a lime tint with ink text, theirs left on a raised surface), the composer at the bottom, Back to the list. For someone who left the composer is faded with the reason ("Zoya left the session. You can read the thread, not add to it.").
- Unread count on the Messages tab and on the person's message button; a toast "Meera: first words" when a message arrives while that thread is not showing.

## Two people at once (owner, 2026-12-18)

Several operators and moderators plus the host act together. The rules, in one place. Built locally, not deployed.

- **Moderators may show and hide the join card** (`joinCard` moved into the moderator capabilities). The moderator page has the Join card switch in the Overview's Questions card and in the Questions menu; the Mac's Questions card keeps its own.
- **Set, never toggle.** Every on/off action carries its target: `setJoinCard {on}`, `setPaused {on}` (on = paused), `setProjector {on}`, `setCamera {cameraId, on}`, `setMacSound {on}`, `setEveryoneSees {on}`. Two people pressing the same thing send the same target: both succeed, one effect. The old toggles (`togglePause`, `toggleProjector`, `toggleCamera`) still validate so a page that is already open keeps working. A control already where the action wants it is a quiet success on the Mac.
- **The one on-screen question is compare-and-set.** `POST /question {action:"show", questionId, expect}` where `expect` is the id the person saw on screen, or `"none"`. If the screen differs (and the question is not already the one on screen) the server answers `409 {conflict:true, kind:"slot", current:{id, by:{id,name,role}, at}}` and changes nothing. `force:true` ("Show yours anyway", the second press) skips the check. No `expect` (an older page) is last writer wins. Hiding a question that is no longer on screen is `200 {unchanged:true, status}`, never an error. Show, hide and clear are decided one at a time per room. The Mac's own Show and Hide go through the same door (`POST /<code>/question` with the host key) when the room is up, and a clash shows as a calm note in the Questions card and panel in its own words; pressing Show again forces it.
- **Editing.** A question edit sends `base` (the words it started from); a different current text is `409 {kind:"edit", current:{text}}`. A note edit sends `base` (the note's `editedAt`, `null` when never edited; a reaction does not change it); a clash is `409 {kind:"note", current:<record>}`. Both take `force:true`. The page offers Keep theirs / Use mine (for a note the outbox item waits in state `conflict`). A delete never clashes.
- **Presence.** `POST /question {action:"editing", questionId, on}` while an edit box is open (every 8 s). The crew hears `presence {questionId, editors:[{id,name}]}` when the list changes, shows "Arjun is editing", and drops it 20 s after the last word (server sweep and page clock). No hard locks.
- **Who did it.** The server keeps `{value, by, at}` for the on-screen question and the join card and the last 20 things anyone did (`question.show|hide|clear`, `joinCard.on|off`); the crew gets `slot {question, joinCard, activity (last 5)}` on the stream, in `poll`, and when a stream opens; the Mac gets it as a nudge (seq 0). A change the crew did not make (seen in the Mac's snapshot, more than 6 s after the last crew change) is attributed to the host. Shown as "Shown by Meera S · 4:12" under the on-screen question and the join card (page: Questions banner, Overview, Stage's Room screen block; Mac: Questions card and panel) and as a small activity list on the operator Stage page and the moderator Overview. The host's own presses are not labelled on the Mac.
- **Recording controls.** Record, Pause, Resume and Stop are state targets checked on the Mac against what is recording now: Pause when paused answers "Already paused by Meera"; Stop when stopped, "Already stopped by Ravi" (a success, with the words as the ack message; the page shows them as a toast); Pause or Resume with no take is "Not recording." Stop keeps its confirm. The Mac applies actions in the service's seq order; an action that reaches it after a newer one on the same control (record, projector, join card, a camera, Mac sound, layout, mic, screen) is answered "Someone changed that a moment ago, so this was skipped." (the page shows it as a toast).
- **Instant feel.** The page applies a set action or a question change at once and puts it back, with the reason, if the Mac or server says no; a newer Mac snapshot always wins. The same press of the same control within 0.5 s is one press.
- **Not covered:** the Mac's own join-card switch and its non-Show question buttons do not go through the server, so a clash with them is last writer wins; there is no lock on notes.

## C10 Roles: Operator and Moderator (owner, 2026-12-18)

Status: page built in the localhost demo (`/cohost/?role=moderator#demo`, operator by default); server and Mac not built.

"Crew" is the word for everyone helping (tentative); the path stays `/cohost/`. Each person in the `cohosts` list gets `role: "operator" | "moderator"` (none, or one we do not know, means moderator: the least privileged role, same on the server and the page); the host is `"host"`. The page learns its own role from the join answer and, live, from the list. A role change rebuilds the layout.

| | Host | Operator (at most 2 at once) | Moderator (no product cap; a safety ceiling of 200) |
|---|---|---|---|
| Questions: show on the room screen, hide, answered, edit, reply, delete and undo, order, add | yes | yes | yes |
| Notes thread, private messages | yes | yes | yes |
| Record, pause, stop | yes | yes | no |
| Layouts, Screen and slides, Add slide | yes | yes | no |
| Presenter controls, Add a presenter | yes | yes | no |
| Projector, Join card, Clip | yes | yes | no |
| Cameras, Sound | yes | yes | no |
| Start fresh (clears every question) | yes | yes | no |
| Picture | full | full | small and slow (1 per second), no sound levels |

The page asks `Rules.can(role, capability)` (table in `rules.js`, tested), counts seats with `Rules.seatsLeft(list, role)` (2 operators; moderators have no cap) and shows "Operators 2 of 2 · Moderators 1" under the crew list.

- **The host chooses on Allow:** "Allow as moderator" is the default; "Make operator" appears while an operator seat is free (once 2 operators are in, only moderator). The host can promote or demote someone live.
- **The server must refuse** an operator-only action from a moderator with 403 and the error "That needs an operator." (the page shows it as a toast and stays in the session; any other 403 still means "removed"). Moderators get the preview at 1 per second and no `levels`.
- **Moderator desktop**: two columns. Questions are the main column (wide, comfortable); the right panel has a small picture (badge "Live" or "Recording 12:04") over the tabs Notes, Messages, Crew. No stage controls anywhere, not even faded ones. The top bar reads the recording as words ("Not recording", "Recording 12:04"), never a button. **Moderator phone**: tabs Questions, Notes, Messages, Crew; the small picture sits at the top of Crew.
- **Crew list** (both roles): avatar, name, role badge (Host, Operator, Moderator), "You", a message button. The top bar shows "You · Moderator" once in.
- The knock screen still says "Waiting for the host to let you in…"; the join title is "Join the crew".

### C7.5 State snapshot (`state`)

One JSON object, the full state every time (never a diff), published on every change that a co-host can see, coalesced. Times are ms
since 1970 on the Mac's clock. The Mac sends only fields that changed what the page shows. Strings are final words, never ids to look up.

```
{
  "macNow": 1767225600000,                 // Mac clock when published; page offset = macNow - its own Date.now() at receipt
  "sessionName": "Maths class",
  "recording": true, "paused": false, "countingDown": false, "saving": false, "takeBusy": false,
  "takeStartedAt": 1767225000000,          // null when no take; page clock = (pausedAt ?? now) - takeStartedAt - pausedTotalMs
  "pausedAt": null, "pausedTotalMs": 0,
  "recordHelp": "...", "pauseHelp": "Pause recording", "endHelp": "...",
  "endAsk": null | {"kind":"stopRecording"|"endSession","title","keep","confirm","detail","startedAt":ms|null,"timeoutSec":8},
  "presenter": {
    "phase": "waiting"|"slides"|"streaming"|"stopped"|"disconnected",
    "text": "Presenter connected", "tone": "live"|"quiet",
    "code": "K7P2QM"|null, "slide": {"current":3,"count":12}|null, "prevTarget": 1|null, "nextTarget": 3|null,
    "knock": {"id","label"}|null, "inRecording": true, "tile": "...", "connected": true, "stats": "1920×1080 · 30 fps"|null
  },
  "layoutCards": [{"id","title","selected","thumb":"layout-<id>","thumbRev":2}],
  "cameraShape": "rounded",
  "slideCards": [{"id","title","onAir":false,"isPresenter":false,"thumb":"slide-<id>","thumbRev":1}],
  "showJoinCard": false,
  "shownQuestion": {"id","text","name"}|null,
  "questions": [{"id","text","name","votes","status":"new"|"shown"|"answered"|"hidden","created":"<ISO>"}],   // newest 100
  "questionsNote": null, "questionsProblem": null, "questionsLink": "https://greenroom.catalystappsail.in/ask/#K7P2QM"|null,
  "cameras": [{"id","name","symbol","on"}], "cameraNote": null,
  "microphones": [{"id","name"}], "micSelection": "", "micName": "System default",
  "macSound": false, "recordsMacSound": false,
  "projector": {"title","compactTitle","lit","enabled","help"},
  "hostName": "Meera S", "notes": [ ... ],   // C8; replaces notesSaved and noteStamp
  "clip": {"available": true, "reason": null}   // reason: why Clip is off ("The clip buffer isn't running. Start recording to clip."); a Mac without Clip sends no field and the page says to update it
}
```

- Thumbnails are not in the snapshot: the Mac `POST`s a small JPEG to `/thumb/<key>` (<= 20 KB, about 320 px wide) **before** it
  publishes a snapshot that names it, and bumps `thumbRev` when the picture changes. The page loads `/thumb/<key>?t=..&v=<thumbRev>`.
  (A data URL in every snapshot would be re-sent with each change.)
- The list of co-hosts is **not** in `state`: the server owns it and sends the `cohosts` event (and `poll.cohosts`).
- Levels are separate (C7.2 `levels`): `{microphone: 0..1, macSound: 0..1}`, at most 4/s, only while `watching` > 0. The preview still
  likewise: about 3/s, <= 80 KB, only while `watching` > 0 (and recording or the console is open).
- A page that sees `rev` go backwards or sees a gap just takes the newest snapshot: each one is complete.

### C7.6 Limits and lifetimes

- Crew: 2 operators and up to 200 moderators (a ceiling, C10; was 3 co-hosts), 5 pending knocks, a knock expires after 2 minutes (answers kept 10 minutes). Rooms end with the questions
  room (`close`) or its 90-day expiry; `rotate` and `remove` end tokens at once.
- Rates: 120 actions/min and 120 polls/min per token, 400 chunks/min per token, 12 uploads/hour per token, 10 joins/min per IP.
- Upload: image (JPEG, PNG, GIF, WebP, HEIC) or PDF, **25 MB**, one at a time per co-host, sent as 256 KB raw chunks (every chunk but
  the last exactly 256 KB; the body limit of this app is not documented for larger raw bodies, and the gateway's is unknown, so chunks are
  small and retryable: resend a chunk number to replace it). `finish` checks the bytes (magic numbers), not the name. 80 MB of
  uploads in memory per room (503 over that). Memory only: a restart loses unfetched uploads and the page shows the failure.
- Preview <= 150 KB (JPEG only, latest only), thumbnails <= 20 KB (48 at most), snapshot <= 64 KB.

## Mac side (step 2, built): decisions

- `App/CoHost/CoHostRules.swift` (pure, tested `CoHostRulesTests`): the snapshot (`Snapshot`, built by `snapshot(Input, ...)` from the
  same values as `StageConsoleModel`; every C7.5 field is always present, a missing value is JSON `null`), the take clock
  (`takeClock`: `takeStartedAt`/`pausedAt` stay steady so an unchanged take is an unchanged snapshot, `pausedTotalMs` is always 0),
  action decoding (`decode`, wire names), `check` against the snapshot, staleness (`ClockSkew`: age is measured against the
  fastest event seen, so a Mac with a wrong clock still applies fresh actions), the log line and the note's words, URLs, levels,
  upload file rules, the Co-hosts section's words.
- `App/CoHost/CoHostService.swift`: runs while a Stage session is up and its questions room is open (no invite: co-hosts join with
  the session code, C2.1). It calls `POST /<code>/open` (the only call that depends on how co-hosts get in), reads the host stream
  (polling when down), publishes a snapshot 150 ms after the console's inputs change (`StageConsoleFeed.changes`), uploads
  thumbnails first (layout cards drawn with `SceneSchematic`, slides from the own-slide thumbnails; a card names a thumb only once it
  is up), and while `watching` > 0 sends levels (4/s, only when changed) and a JPEG still (about 3/s, program viewer `.cohost`,
  640 px). Every action goes through `StageConsoleFeed.actions`, the closures the console's buttons call, is logged
  ("Co-host Ravi: record") and acked ok or with words. `stopRecording`/`end` arm `endAsk` like the console (first press asks, second confirms).
- Mac-only (refused "That needs the Mac."): `addCamera`, `copyQuestionsLink`, `commitNote`, `dropSlides`.
  `note` is saved at the current moment as "Ravi (co-host): text". `addSlide` fetches the upload, imports it through
  `OwnSlides.add` (GIF/WebP are refused: the Mac imports JPEG, PNG, HEIC and PDF), deletes it at the service, acks `up-<uploadId>`.
- Preview and levels need no "recording or console open" condition: the session being up is enough.
- Console: a "Co-hosts" section under Presenter: the code and where to type it, knocks with Allow/Decline, "Name · phone" with Remove.
  "New code" (rotating the code) closes the old room with `{"reason":"rotated"}`, so every co-host hears `bye rotated`.

## Build order

1. Server: co-host role, join with the session code, knock/allow, state relay (SSE), action inbox, still upload.
2. Mac: one console state snapshot (Codable) used by both the console and co-hosts; co-host service; action
   inbox → `StageConsoleActions`; the session code shown for co-hosting and the co-host list in the console.
3. Desktop page. 4. Phone page. 5. Slide upload, notes, sound levels.
Each step checked with `scripts/check.sh` and the server's `npm test`; publishing the website asks first.

## Note 2026-12-17: Add slide opens our dialog; the presenter's screen is live

- **Add slide.** The Screen row's dashed card and the one "Add slide" tile (it replaces the Add image and Paste image tiles) open the
  "Add to Screen" dialog empty, never the system picker. It is a drop zone (a drop anywhere on it works, clicking it opens the picker) with
  three choices: Photo library (`image/*`, no capture), Paste (one tap reads the clipboard; the touch-and-hold target only when reading is
  missing or refused; Cmd/Ctrl+V also works) and Files (images and PDFs). Files move it to the review step as before.
- **Presenter thumbnail.** The presenter's card carries a live picture like a host image does. The Mac makes a 320 px-wide JPEG (the existing
  thumb budget: 20 KB, server cap `MAX_THUMB_BYTES`) from `PresentationFeed.presenterPicture()` (the presenter's own picture, never the host's
  slide on air or the cards over it) and uploads it under the key `slide-presenter`; the server needed no change (one key, replaced each time,
  `rev` bumps). Cadence: looked at once a second, made at most every 3 s and only when the picture moved, only while a co-host is in (and, for
  the console's own copy, while the console is open); never on the main thread for scaling or JPEG. When the presenter or the picture goes,
  the thumb is dropped from the snapshot and the page shows the icon with "No presenter yet" / "Waiting for the picture". The Stage console's
  presenter card shows the same image locally, with no network.
- **Change the screen?** On the page the dialog's "Audience screen will show" is the large current presenter picture with a Live tag, and it
  swaps as each new `thumbRev` arrives while the dialog is open. "Now:" is what is on air.
