# Sections

Status: spec written 2026-12-19. **Server built locally** (branch `sibhimanyu/crew-v2-sec-server`, tests pass, not deployed, not run against the live Data Store). Web (`sibhimanyu/crew-v2-sec-web`) and Mac (`sibhimanyu/crew-v2-sec-mac`) read this file. The Data Store columns and the table `LibSectionClip` already exist on Development.

A **section** is a named stretch of one take. The host, an operator or the Mac starts them while recording (usually one per presenter). Afterwards the owner and people who can edit adjust them. The owner can share a person only some sections: the server then gives that person only those parts of the session, and, if the owner chooses "Only their part", only a clip of that stretch of video.

Words come from `GLOSSARY.md` (Section, Take, Session). No em dashes in anything a person reads.

## Requirements

### What a section is

- **SC1 Section.** A named stretch of one take: `{id, name, takeNo, startMs, endMs, assignee?, source: auto|manual, slot?}`. `startMs` and `endMs` are milliseconds on the take's own clock (pauses removed, the same clock as `take_ms`).
- **SC2 Events.** `section.start` (version 1), `section.edit` (rename, move an edge, remove) and `section.assign` (set or clear the email).
  - Each is a version of one `eid` (`s` plus 8 hex characters). The highest version wins. Every version carries the full state.
  - Columns: `take_ms` = start, `end_ms` = an end set by hand (null means implicit), `take_no`.
  - `data` = `{name, source, slot?, assignee?:{email,name}, held?}`. A removal is `deleted:true`.
  - A section started while nothing was recording has `take_ms` null and `data.held: true` (SC8).
- **SC3 End.** A section ends where the next section of the same take starts, else at the take's end (the next `rec.stop` of that take, or the recording length). A manual `end_ms` wins when it is earlier. Sections never overlap: a later start cuts the earlier one. Two sections with the same start: the manual one wins over the auto one, else the later version (`seq`) wins; the other is dropped. A section that ends up with no length is dropped. `resolveSections` (pure, `section-rules.js`) does all of this. When the end of the last take is not known, `endMs` is `null` ("until the end").
- **SC4** The stretch before the first section has no section and can't be shared on its own; the owner can make it a section.

### Starting a section

- **SC5 Auto start.** When the on-air presenter changes (S28 `putOnAir`, or the first presenter going on air by itself), the Mac starts a section named after the presenter.
  - Default on. Settings switch (Stage): "New section when the presenter changes".
  - Nothing starts when nobody is on air, or when nothing is recording.
  - Switching within 8 s of an auto start renames that section instead of starting a new one. `SectionRules.autoAction` (Swift) mirrors `autoAction` in `section-rules.js`; both pass `server/questions/test/section-fixtures.json`.
- **SC6 Opening.** At `rec.start`, with auto on, the Mac starts a section named after the on-air presenter, or "Opening" when nobody is on air.
- **SC7 Manual.** "New section":
  - Host: Stage console button, key N while the console has focus, and the global ⌃⌥⌘N shortcut (`newSection`).
  - Operator: crew page button, key S. Moderators can't (403).
  - Name: typed, picked from the room's presenters, or the default "Section N".
- **SC8 Held (brought back by SC26; live truth had removed it for a while).** A section started while not recording is held and starts at the next `rec.start` (take 1 or the next take, start 0). The server stores it as an event with `take_ms` null and `held: true`; `resolveSections` places it at the start of the first take that began after it was made. The crew page says "Starts when recording starts."

### What belongs to a section, and editing

- **SC9 Membership.** Feedback, a question, a reaction bucket, a clip or a chat line belongs to the section whose `[start,end)` holds its take time in its take.
  - Items with no take time belong to no section.
  - A missing take number comes from the `rec.*` events (`takeOf`): the take running at the item's wall-clock time; failing that, an item that has a take time belongs to the latest take that began before it.
  - A question's time: its `question` ledger event, else the `LibSession.timeline` span (`asked`), else `created` through the `rec.*` events.
  - Timeline clips and question spans in `LibSession.timeline` carry no take number: they count as the first take.
- **SC10 Edits after the session.** Owner and Can edit can rename, move either edge, assign or clear an email, add at the playhead and remove, on the Mac editor and the web page.
  - Moving a shared edge edits the later section's start (the client sends `startMs` for the later one).
  - Every change is a new version.
- **SC11** Assigning gives no access. "Share with <email>" pre-fills the share dialog.

### Sharing a section

- **SC12 Share scope.** For each Can view person: "Whole session" (default; every old row means this) or "Sections" (one or more ticked, at most 24).
  - A section scope needs at least one section that exists. Edit and crew rows are always whole. A sections scope with role edit gets 400 "Section sharing is for Can view."
  - Stored on `LibAccess`: `scope` (`''` or `sections`), `section_ids` (comma list), `video_mode` (`part` or `whole`). A removed section drops out of the person's scope; a scope whose sections are all gone shows nothing (it never turns into a whole share).
- **SC13 Video mode, per share.**
  - `part` ("Only their part"): the player and the API are limited to the section clips; the timeline and lists are clipped.
  - `whole` ("Whole video, their feedback"): the whole video plays, but feedback, questions, reactions, clips and chat are only their sections'.
- **SC14** The owner sets any scope. Can edit people set a scope only when inviting someone new (W150); changing an existing person's scope is the owner's (403 "Only the host can change what someone sees.").
- **SC15 Server enforcement.** A section-scoped reader never receives:
  - feedback, questions, reactions, chat, clips or timeline items outside their sections;
  - other sections' names or assignees (they get their own sections, without assignees);
  - private crew messages;
  - the versions list or a version body;
  - renders and which video plays (part mode);
  - the YouTube id (part mode);
  - the recording's pauses.
  - Every read path applies the scope on the server. If the sections cannot be read for a scoped reader the answer is 503, never the whole session.
- **SC16** A section-scoped reader can't download the package. `package/access` and `package/versions/<vid>` answer 403 `section_only` "This session was shared with you in part. Watch it on the web." The versions list is empty. The Mac's Shared view shows that line and "Open on the web".
- **SC17 Part mode playback.**
  - The preview answers only `source=section:<sid>` for a section in the person's scope, using a ready, fresh clip; anything else is 403 `section_only`.
  - The stream proxy rechecks the person's scope and the clip's freshness on every range request. A ticket made before the share was narrowed (or before the section moved) stops working.
  - With no clip yet the preview answers 404 `clip_pending`, and the page says "<Name>'s part is being prepared" and still shows their feedback.
  - There is no poster and no thumbnail in part mode.
- **SC18 Section clips.** The owner's Mac, or an active editor's, cuts a passthrough clip from the keyframe at or before the start to the end, then uploads it to the package's `sections/` folder as `<sid>-<n>.mp4` with its own token, through the clip routes (create, progress, commit, cancel, as W169).
  - The server stores `clip_start_ms` (where the clip really begins on the take's clock; at most the start, and not more than 20 s before it).
  - A clip is stale when its section's take, start or end has changed. Stale clips are never served; the Mac makes a new one.
- **SC19** A clip is wanted when any `part` share includes the section. The Mac polls `GET .../sections/clips?wanted=1` on every library refresh and after sharing from its Share modal, and queues "Preparing <name>'s part" in the Activity centre.
- **SC20 Live sync.** Section events go to crew pages and the host stream as `record` frames (`PAGE_KINDS`, record kind `section`). The web session page re-reads `GET .../sections` every 20 s while visible.
- **SC21** The scope applies to Can view only.
- **SC22 Old sessions.** No section events means no lane. An empty `scope` means whole. A session without a ledger key uses `x` + the LibSession id in base 36.
- **SC23 Fail closed.** If the `LibAccess` scope columns are missing, `share` with a scope answers 503 `not_ready` and writes nothing. After any write that touches the scope the server reads the row back; a mismatch undoes the write and answers 503 `not_ready`. It never silently falls back to a whole share. A missing `LibSectionClip` table answers 503 `not_ready` and keeps nothing in memory.
- **SC24 Words.** "Section", "New section", "Only their part", "Whole video, their feedback", "Shared: <names>", the badge "Part of this session". No em dashes. "Section" is in GLOSSARY.md.

## API contract (server, built)

All library routes need sign-in (cookie or the Mac's device token) and, for writes, the web page header or a device token, as before. Errors are `{error: "<words>"}` with an optional `code`.

### The section view `S`

```json
{"id":"s1a2b3c4d","name":"Asha's talk","takeNo":1,"startMs":125000,"endMs":410000,
 "source":"auto","slot":2,"assignee":{"email":"asha@x.org","name":"Asha"},
 "clip":{"state":"ready"}}
```

- `endMs` is `null` when open. `slot` is left out when not set.
- `assignee` only for the owner and people who can edit. Never for scoped readers.
- `clip.state`: `none` | `uploading` | `ready`. The owner and Can edit also get `clip.percent` (0 to 100) and `clip.stale: true` when an older clip exists for other bounds.

### The scope `scope`

`{"mode":"whole"}` or `{"mode":"sections","video":"part"|"whole","sections":["s1a2b3c4d"]}`.

### Reading

- `GET /api/library/sessions/<id>` gains:
  - `sections: [S]` (the reader's: everything for owner, crew, Can edit and whole viewers; only their own for a scoped reader);
  - `scope`;
  - `session.scoped: true` for a scoped reader.
  - For a scoped reader: `notes`, `questions`, `reactions` (`total`, `byEmoji`, `buckets`) and `recording.clips` and `recording.questions` hold only their sections' items; `messages` is `[]`; `recording.pauses` is dropped. In part mode also: `session.youtubeId` is `""`, there is no `renders` or `play`, `recording.length` is the total length of their sections in seconds, and `session.cloud.thumb` is left out. `people` is for owner and Can edit only and each row gains `scope`.
- `GET /api/library/sessions` rows of a scoped reader gain `scoped: true` and `scopeVideo: "part"|"whole"`; counts (`noteCount`, `questionCount`) are within scope; part mode blanks `youtubeId` and `cloud.thumb`.
- `GET /api/library/sessions/<id>/sections` → `{"sections":[S], "scope":{...}, "canEdit":true}`. A section whose take has not begun (held) is not in the list.

### Editing: `POST /api/library/sessions/<id>/sections` (owner or Can edit)

Body: `{action, cid, ...}`, `cid` is the client's idempotency id (`[A-Za-z0-9_.:-]{1,64}`).

| action | fields | notes |
|---|---|---|
| `add` | `takeNo`, `startMs`, `name?` | source `manual`; default name "Section N" |
| `rename` | `id`, `name` | |
| `move` | `id`, `startMs?`, `endMs?` | `endMs: null` clears the manual end |
| `assign` | `id`, `email` (or `""`/`null` to clear), `name?` | |
| `remove` | `id` | |

Answer 200 (201 for `add`): `{"section": S | {"id","removed":true}, "sections":[S], "duplicate"?: true}`. Errors: 400 (bad body, `startMs` past the take), 403, 404 `section not found`, 413 "This session has reached 100 sections.", 503 `not_ready` (the ledger could not store it).

### Sharing

`POST /api/library/sessions/<id>/share {email, role?, scope?}`:

- `scope` absent: a new person gets the whole session; an existing person is unchanged.
- `scope: {"mode":"whole"}` (or `null`): whole session.
- `scope: {"mode":"sections","sections":["s…"],"video":"part"|"whole"}` (`mode` may be left out when `sections` is present; `video` defaults to `part`).
- Answer 200 `{"ok":true,"scope":{...}}`.
- 400 "Pick at least one section." / "That section is not in this session." / "Section sharing is for Can view."; 403 "Only the host can change what someone sees."; 503 `not_ready`.
- Changing an existing scoped person to `role: "edit"` drops the scope.

### Playback

`GET /api/library/sessions/<id>/preview?source=section:<sid>` →

```json
{"kind":"section","source":"section:s1a2b3c4d","name":"s1a2b3c4d-1.mp4","type":"video/mp4","size":1234567,
 "url":"/api/library/sessions/5/preview/stream?t=<ticket>","expiresAt":1700000000000,"maybeUnplayable":false,
 "clipStartMs":123000,"startMs":125000,"endMs":410000,"section":{"id":"s1a2b3c4d","name":"Asha's talk"}}
```

The clip's time zero is `clipStartMs` on the take's clock: the picture at take time `t` is at `t - clipStartMs` in the clip. Errors: 403 `section_only`, 404 `clip_pending`, 404 `no_source`.

Other scoped answers: `GET .../renders` in part mode `{renders:[],play:""}`; `POST .../package/access` and `GET .../package/versions/<vid>` 403 `section_only`; `GET .../package` and `.../package/versions` give `versions: []`.

### Clips (owner, or Can edit whose edit state is active)

- `GET .../sections/clips[?wanted=1]` → `{"clips":[C], "wanted":[W]}` (`wanted` only with `?wanted=1`).
  - `C`: `{id, section, name, size, lengthMs, startMs, endMs, clipStartMs, takeNo, by, at, state: uploading|ready|failed, percent, fresh}`.
  - `W`: `{section, name, takeNo, startMs, endMs, fileName}`; `fileName` is the name to upload as (`<sid>-<n>.mp4`).
- `POST .../sections/clips {section, startMs, endMs, name, size, lengthMs?}` → `{id, existing, state:"uploading", folderId, fileId, upDone}`. `startMs`/`endMs` must equal the section's now (409 `stale_section`; 409 `open_section` when the section has no end). `name` must be `<sid>-<n>.mp4` (or `.m4v`, `.mov`).
- `POST .../sections/clips/<cid>/progress {doneBytes, fileId?}` → `{ok, state, id, percent}`
- `POST .../sections/clips/<cid>/commit {fileId, size?, clipStartMs, lengthMs?}` → `{ok, state:"ready", id, source:"section:<sid>"}` only after WorkDrive holds that file in `sections/` with the declared size (409 `verify_failed`, `size_mismatch`, `duplicate`).
- `POST .../sections/clips/<cid>/cancel {fileId?}` → `{ok, state, id, percent}`
- 404 `no_package`, 409 `stale` (an upload nobody spoke for in 30 minutes), 503 `not_ready`.

### The crew page and the Mac (ledger)

- `POST /api/cohost/<code>/section {cid, name?, slot?}` (host key or an operator; a moderator gets 403 "That needs an operator."):
  - 201 `{"section": R}`; while nothing records `{"section": R, "held": true}`; a retry 200 `{"duplicate": true, "section": R}`. 413 at 100 sections.
- `POST /api/cohost/<code>/event` (host key) also takes `section.start`, `section.edit`, `section.assign`: `{cid, kind, eid?, take_ms?, take_no?, end_ms?: number|null, deleted?, data:{name?, source?, slot?, assignee?:{email,name}|null}}`. `eid` is required for edit and assign. Fields left out keep their value from the latest version. When `take_ms` is left out on a start, the server stamps it from the recording clock, or holds the section. Answer 201 `{"event": R}`.
- The record `R` (crew streams, `GET records`, `/event`): `{"kind":"section","seq":"…","id":"s1a2b3c4d","ver":1,"cid":"…","by":{"id","name","role"},"at":1700000000000,"takeNo":1,"startMs":125000,"endMs":null,"name":"Asha's talk","source":"auto","slot":2,"assignee":null,"held":false,"deleted":false,"via":"section.start"}`. `endMs` is the manually set end only; take the resolved end from `GET .../sections` after the session.

## Tests

`section-rules.test.js` (pure rules and the shared fixtures), `sections-scope.test.js` (one test per read path for a scoped reader, fail closed on missing columns and on a read-back mismatch, an old whole ticket after narrowing), `section-clips.test.js`, `cohost-sections.test.js`.

## Known limits

- Held sections are found by wall-clock order: a held section made before the next `rec.start` lands in that take.
- Stale clips stay in WorkDrive until the package is deleted.
- A passthrough clip begins at a keyframe, so up to about 2 s before the start can show.

- **SC25 Sections inside a take (live truth).** A section a take opens with, and every automatic one, exist only inside a take (an automatic one with nothing recording is still 409 `not_recording`). A section a PERSON starts before recording is the queue of SC26. Every `rec.start` makes an auto section (the on-air presenter's name, else "Part N"); the Mac's own opening within 8 s renames it (deduped by `take_no`). The server closes the take's open section at `rec.stop`, real or synthetic. See `live-truth.md` LT13, LT14.
- **SC26 Start new section before recording: queued, the same on the Mac and the web.** The button is live before recording on both (not only while a take runs). With no take running it QUEUES a section instead of starting one:
  1. **Where it lives.** On the service, as the one truth: a `section.start` with `take_ms` null and `data.held: true`, `source` manual (the crew's `POST /<code>/section` and the Mac's `POST /<code>/event` ask the same way). The Mac sends it through its outbox (item `queued`), so it survives a bad link.
  2. **One queue.** Asking again REPLACES it: a newer version (`section.edit`, same `eid`, higher `ver`) with the new name, never a second queued section. Either side may replace the other's. A retry with the same `cid` adds nothing.
  3. **When recording starts** (`rec.start` of take 1, or of the next take after a stop) the service rewrites the queue as an ordinary section of that take: `take_ms` 0, `take_no` N, `held` false, `source` manual. It replaces the take's automatic opening (no "Part N" or presenter-name opening is added), and a Mac opening of the same take loses to it at the same start (SC3: manual wins). The take's first section is therefore the queued one, from time 0.
  4. **If recording never starts** (the session ends, the code is closed) nothing resolves it: a held section with no take after it is not in any list, share scope or clip. The Mac forgets its queue when the session stops.
  5. **Between takes** it queues for the NEXT take. Between takes does not touch an earlier take's sections.
  6. **Words, the same on both.** Line: `“<name>” · Starts when recording starts.` (`SECTION_HELD`; Mac `SectionRules.queuedLine`). Nothing queued and not recording: "Start one now and it opens the recording." (`SECTION_QUEUE_HINT`; Mac `SectionRules.queueHint`). Recording: "Now: <name> · from <clock>" as before. The crew page toasts "Section queued. Starts when recording starts."
  7. **Presenter changes (SC5).** Auto start still needs a take running, so a presenter change before recording queues nothing. At `rec.start` the queued name wins over the opening's presenter name. Once recording, a presenter change within 8 s does NOT rename the queued section (a slip window opens only after an automatic start); it starts a new section like any later change.
  8. **Mac display.** The Mac shows what it asked for at once (its outbox), else the queue in its ledger mirror, so a section queued on the crew page appears on the Mac within one pull (a few seconds) and the other way round at once. If the Mac has not pulled the web's queue by the time recording starts, the service still opens the take with it; the Mac's "Now" line may name the presenter until it next restarts a section (a known gap).

