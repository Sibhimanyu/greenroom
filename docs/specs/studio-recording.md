# Studio recording: each person's video and the share, saved on the host's Mac

Branch: sibhimanyu/studio-recording. Status: draft, started 2026-12-11. Builds on
[recording-voices-and-chat.md](recording-voices-and-chat.md) (voices),
[recording-layers.md](recording-layers.md) (the owner's own layers),
[crash-safe-recording.md](crash-safe-recording.md) and
[video-subscriptions.md](video-subscriptions.md).

## Terms

**Studio recording** (new): while the owner hosts a normal Zoom meeting from Greenroom and
records a take, Greenroom also saves every other person's camera and the meeting's share as
separate video files, lined up with the take. Speakers join from plain Zoom and do nothing
different.

**A person track** (new): one other person's camera for a take, as its own video file.

**The share track** (new): whatever anyone shares in the meeting, as one video file.

## Problem

The take's MP4 is the owner's composited picture. Voices are already saved per person, but
other people's video and their shares are only drawn on screen and never reach the recording.
An owner who runs a talk, a podcast or a panel with four speakers cannot edit the speakers
apart afterwards.

## Approach

Zoom's raw data renderer (`ZoomSDKRawDataController.createRender`, `ZoomSDKRenderer`,
`subscribe(userID, rawDataType: Video)`, `onRawDataReceived` with I420 frames) delivers a
person's decoded frames to us. The same renderer with a share source id delivers the share.
It needs the raw recording permission the voices feed already holds (host, or recording
allowed). These are different SDK objects from the video elements the Meeting window draws
with, so ADR 0005 (one owner for video *elements*) does not cover them, but they spend the
same per-client Zoom limits (P0 measures how).

Quality is what each person sends to the meeting. This is "studio-style recording of a normal
Zoom call", not local studio quality. A speaker's network drop is in the file.

## What a take leaves on disk

For a take `2026-12-11 10-00-00.mp4`:

```
2026-12-11 10-00-00 people/
  Priya.mp4  Arun.mp4  Meera.mp4      one per other person, video only, HEVC
  share.mp4                            the meeting's share, video only, HEVC
  people.json                          who, file, first seen, camera-on spans, share spans
  people.jsonl                         live list while recording (crash safety)
```

Voices stay in `<take> voices/`; `people.json` names each person's voice file so an editor can
pair them. The owner's own camera and screen stay in `<take> layers/`.

## Requirements

### R1. The setting
- R1.1. "Save each person's video and the share" is a saved setting, key `saveEachPersonVideo`,
  default OFF, declared once in `SavedSettings`, listed in `SavedSettings.all`.
- R1.2. It shows under Recording beside "Save each person's voice separately" and folds away
  (animated) when "Include the meeting's audio" is off, like the voices toggle.
- R1.3. Until P4 ships, the toggle is DEBUG only (`#if DEBUG`).

### R2. When it runs
- R2.1. Only in a take that starts in a live meeting (not Record-only), with the setting on and
  the meeting audio feed running (so Zoom's recording notice is already showing). If Zoom
  refuses the feed, there are no person tracks and no share track; one sentence is logged.
- R2.2. Nothing changes for others in the meeting. The Meeting window's own video must not get
  worse; P0 decides the tiers that make this true (R6).

### R3. Who gets a file
- R3.1. Every other person with their camera on at any point in the take gets a person track at
  first video frame. A person whose camera is never on gets no file.
- R3.2. The owner gets none (their camera is in `layers/`).
- R3.3. At most `PeopleRules.maxPeople` person tracks per take (starting value 8, set by P0).
  Any person after that is logged once and still heard in their voice file.
- R3.4. Names and uniqueness follow voices R4 (`VoiceRules.safeName`, `VoiceNamer`). A person
  who leaves and returns under a new user id gets a second file, as voices R3.5.

### R4. Alignment
- R4.1. Every person track and the share track starts at the take's first video frame and runs
  to the take's end.
- R4.2. Each frame is stamped on the host clock on arrival, moved by the take's pauses
  (`PauseClock`) exactly like the MP4's frames. Frames inside a pause are dropped.
- R4.3. Before a person's first frame, while their camera is off, and after they leave, the
  file shows a still name card (their name on a dark plate, `PeopleRules.cardColour`), written
  once per second, so the file covers the whole take.
- R4.4. A gap in frames longer than `PeopleRules.holdSeconds` (1 s) with the camera still on
  holds the last frame; no frame is invented in between.
- R4.5. Frames that arrive before the take's first frame are dropped.

### R5. Format
- R5.1. HEVC, video only, at the size the frames arrive (no upscale), constant frame rate not
  required (timestamps carry time). Bitrate: `PeopleRules.bitrate(width:height:)`, starting at
  2.5 Mbps for 720p scaled by pixels, 0.5 Mbps floor.
- R5.2. The frame size may change mid-take (Zoom changes tiers). The picture is scaled and
  letterboxed into the file's first size; the file is never restarted.
- R5.3. Writing never happens on a Zoom callback. A callback copies the I420 planes into a
  pooled buffer and returns. At most 2 frames in flight per track; drops are counted.
- R5.4. A failed writer stops that track only; it is logged, the take carries on.

### R6. Zoom limits and tiers (decided by P0)
- R6.1. Each person is asked for at `PeopleRules.tier(count:)`: 720p for up to 4 people,
  360p above that (starting values, confirmed by P0).
- R6.2. The share is asked for at 1080p.
- R6.3. If Zoom refuses a subscribe, the track is retried 3 times 8 s apart, then slowly and without end
  (R28.2); the refusal is logged once.

### R7. The share track
- R7.1. One share track per take. When a share starts, its frames go into `share.mp4`; when no
  one shares, the file shows a still "No one is sharing" card once per second.
- R7.2. When the sharer changes, the same file carries on with the new source.
- R7.3. `people.json` lists share spans `{ userID, name, startMs, endMs }`.
- R7.4. The owner's own share is not in the share track (it is in `layers/screen.mp4`).

### R8. The list (`people.json`)
- R8.1. `{ people: [{ name, userID, file, voiceFile?, firstSeenMs, cameraOn: [{startMs, endMs}] }],
  share: { file, spans: [...] } }`. Written at the end; decodes to the same values.
- R8.2. `people.jsonl` is appended live (one event per line) so crash recovery can rebuild
  `people.json` (crash-safe-recording rule: a file written at the end needs a live twin).

### R9. Crash safety
- R9.1. Every person and share file is a fragmented MP4, fragment = keyframe = 2 s.
- R9.2. `CrashRecovery` rebuilds `people.json` from `people.jsonl` and the files that read.

### R10. Privacy
- R10.1. No person track is made unless Zoom's recording notice is showing (R2.1 guarantees it).
- R10.2. Trash removes `people/` with the take.

## The recording director (owner direction, 2026-12-11)

The owner wants to direct the recording live, like a control room, not only save files per
person. R1 to R10 above become the optional backup ("keep each person's file"); the director is
the main feature.

### R11. Sharing nothing
- R11.1. The share choices gain **Nothing**: the meeting gets only the owner's camera (the Stage
  draws the camera piece full frame, no screen capture runs).
- R11.3. Nothing is picked from the same share menu as any other share, at any time in the
  meeting; it is never a start option.
- R11.2. While the share is Nothing, the live surface is the Meeting window, never the Bar
  (GLOSSARY: Meeting surfaces). Choosing a screen share again returns to today's rule.

### R12. The program
- R12.1. **The program** (new term) is the picture the recording takes. It is built by its own
  renderer from sources: each other person's camera and the meeting's share (P2 feed), the
  owner's camera, the owner's screen, and the Stage picture as a whole ("My stage").
- R12.2. There is no director on/off and nothing to set up before a meeting (owner, 2026-12-11).
  The program always exists in a meeting and the take's MP4 always records it. Its default shot
  is **My stage**, which passes the Stage frame through unchanged, so a host who never opens the
  panel gets exactly today's recording.
- R12.4. Everything changes at any moment, mid-meeting and mid-take, with no new file and no
  gap: the shot, the share (including Nothing and back), the owner's camera, ~~Send to the meeting
  too~~ (replaced by R29: the program only feeds the recorder), and the per-person backup. A backup switched on mid-take starts each person's file at that
  moment, padded with a card from the take's start (R4.3).
- R12.5. Zoom's person and share feeds (P2) run only while they are needed: the live shot uses
  a person or the share, the panel is open (its previews), or the backup is on
  (`DirectorRules.needsPeopleFeed`). With My stage, panel closed and backup off, no extra Zoom
  subscription is made.
- R12.3. The program is 1920x1080 at 30 fps, like the Stage, and never blocks the Stage's render
  queue.

### R13. Shots
- R13.1. A **shot** is one arrangement of sources. The shots:
  - **Active speaker**: whoever Zoom says is speaking, full frame; follows changes.
  - **One person**: a chosen person, full frame.
  - **Share + camera**: the share (the meeting's, or the owner's screen) full frame, with a chosen
    person's camera in a corner (corner and size chosen, default bottom right, 25% width).
  - **Side by side**: two chosen people, halves.
  - **Everyone**: a grid of every camera that is on (1, 2, 4, 6, 9 cells; pages never).
  - **My stage**: the Stage picture as it is today.
- R13.2. A source with no picture (camera off, left, no share) shows a name card in its place,
  never black.
- R13.3. Active speaker holds a person at least `DirectorRules.speakerDwell` (2 s) before cutting
  to another, so a cough does not cut. The owner's own voice counts as a speaker.
- R13.4. Changing shot cuts with a 0.3 s cross-fade; a switch on the panel turns fades off.

### R14. The panel
- R14.1. **The recording panel** (new): a floating `.greenroomGlass` panel opened from the Bar,
  the Meeting window toolbar and a shortcut (⌃⌥⌘T: ⌃⌥⌘P is already Pause, found when checked against `ShortcutModel`).
- R14.2. It shows the live program preview, one button per shot (the live one marked with
  `Brand.green`), and the choices a shot needs (who, which corner).
- R14.3. Number keys 1 to 6 pick shots while the panel is key.
- R14.4. ~~**Send to the meeting too** switch, default off.~~ **Replaced by R29.4 (2026-12-13): the switch and
  the program-to-Zoom path are removed.** History: Off: the meeting gets the Stage as
  today. On: the meeting gets the program instead of the Stage, through the same
  `ZoomVideoSender` (only the source of frames changes).
- R14.5. The panel works without a take running, so the owner can line up a shot before Record.

- R14.6. (Owner, 2026-12-11.) Where the panel lives follows the live surface:
  - On the Meeting window (always so while sharing Nothing, R11.2), the shot controls are a
    side panel INSIDE the Meeting window, opened and closed like the existing side panels
    (People, Chat), from a toolbar button. No separate window.
  - On the Bar (the owner shares a screen), the same controls open as the floating panel, from
    an item in one of the Bar's existing menus. The Bar gets no new button and stays under its
    720 pt width cap.
  - One view, two hosts: the same SwiftUI content in both places; state lives in the coordinator,
    so switching surface mid-meeting keeps the shot and choices.

### R20. The Studio panel as a control room (owner, 2026-12-12)

Replaces the R14.2 layout (six labelled buttons plus a choices row). R14.1, R14.4–R14.6 stand.

- R20.1. Top: the program, large, with a red border and "REC" while a take runs ("LIVE" when not
  recording but the panel is open). It is what the take records right now.
- R20.2. Below: a grid of live preview tiles, one per concrete shot, in this order: Active speaker,
  Everyone, My stage, then one "One person" tile per other participant (and the owner's camera),
  then one "Share + camera" tile per person while a share exists (the sharer's camera first),
  then Side by side for the two most recent speakers. Each tile shows its own picture as it would
  record, its name ("Priya", "Share + Arun", "Priya + Arun") and its key (1–9).
- R20.3. One click on a tile, or its number key, cuts the program to it (no preview-then-take
  step). The live tile has a red outline. There is no separate choices row: who is in a shot is
  the tile itself. The corner of Share + camera keeps its last value (default bottom right) and
  is changed from the tile's right-click menu.
- R20.4. Hovering a tile for 0.5 s shows a larger preview of it over the grid.
- R20.5. Previews are small (at most 320x180) and slow (5 fps), rendered off the Stage and program
  queues; the program itself stays 30 fps. Tiles off screen are not rendered. A source with no
  picture shows its name card (R13.2).
- R20.6. Send to the meeting too, Fades and separate channels (R19) move behind a gear button in
  the panel's header.
- R20.7. Width: the Meeting window side panel shows 2 tile columns, the floating panel 3 or 4; the
  pure rule picks columns from width.

- R20.8. (Owner, 2026-12-12.) When someone else starts sharing, the panel shows a prominent
  "Priya is sharing · Cut to it" button at the top, above the grid (key S). One press cuts to Share +
  camera with the sharer's own camera on top. It stays until the share ends or the program is on a
  shot of that share. The Share + camera tile for the sharer also moves to the front of the grid.

### R21. Overlays: chat and reactions on the recording (owner, 2026-12-12)

The program (R12) gets layers on top of whatever shot is live, like a streaming studio.

- R21.1. **Chat overlay**, choice in the panel's gear: Off (default), **Chat window** (gone, R44.6; a glass
  panel in a corner listing the latest messages, name and text, newest at the bottom, at most 6
  lines), or **Live comments** (each new message rises from the bottom-left as a bubble, holds 6 s,
  fades and drifts up; at most 4 on screen; **superseded by R44.1, R44.2**: a comment column). Corner/side choosable for both.
- R21.2. Only messages sent to everyone appear; private (direct) messages never do. A message
  longer than 140 characters is cut with an ellipsis.
- R21.3. **Reactions overlay**, on/off (default on when the chat overlay is on): Zoom reactions
  float up from the bottom-right with the sender's name, 3 s each, at most 6 at once (R44.3 made them rows; **superseded again by R52**: they float again, in the see-through style, on the right).
- R21.4. Overlays are drawn into the program, so the recording has them, and the meeting too when
  Send to the meeting too is on. They never change the separate chat file (recording-voices-and-chat).
- R21.5. The panel's preview tiles show the overlays too, so what you cut to is what records.
- R21.6. Each overlay change is noted in the layer timeline (R15) with its style, so the editor can
  later show or redo it.
- R21.7. Drawing follows DESIGN.md: system font, glass-like dark plate, readable at 1080p from a
  phone-size playback (text at least 28 px tall in the 1920x1080 frame). No brand green on text.

Status (2026-12-12, P13): all of R21.1 to R21.7 built; rules tested (`OverlayRulesTests`), renders in
`.context/overlays/` (`scripts/render/overlays.sh`). Choices made where the spec was silent:
- The chat window drops a line 60 s after it arrived (`windowIdle`), so a quiet chat does not sit on the
  recording for ever, and the program goes back to passing the Stage through (R12.2) whenever the overlays
  show nothing (`OverlayRules.hasContent`).
- Live comments: rise 0.4 s, hold 6 s, fade 0.8 s drifting up 48 px. A fifth bubble waits until the oldest
  has gone (that one leaves in 0.25 s when the fifth arrives), so never more than four are on screen.
- Reactions default: the saved choice is absent until the owner chooses (`SavedSettings.overlayReactions`,
  optional); absent means "on when the chat overlay is on", so Off + nothing chosen records as before.
  Reactions float up the bottom right, or the bottom left when the chat sits in the bottom right.
- A message is cut to 140 characters including its ellipsis, line breaks become spaces, and a message
  shows at most 4 lines.
- Saved settings: `overlayChatStyle`, `overlayChatCorner`, `overlayReactions` (they travel in the settings file).
- Timeline: each change writes an `overlays` event with `chat`, `corner` and `reactions` strings.
- Not tried live: Zoom's `onEmojiReactionReceived` for the owner's own reactions, and the CPU of drawing
  overlays on a 30 fps program next to the previews.

Status (2026-12-12): R20.1 to R20.8 built, rules tested (`ShotTileRulesTests`), renders in
`.context/control-room/`; not tried in a live meeting. Note: the tile for the owner's own camera uses
`SpeakerDwell.owner` as the person id (`DirectorRules.personSource`), which also lands in the timeline's
`people` for such a shot.

### R22. Moderating what the recording shows (owner, 2026-12-12) - REMOVED (owner, 2026-12-15)

**Removed (owner, 2026-12-15).** Approve-first and the word filter were on by default, so every chat waited for Show and silently expired after 2 minutes: chats looked as if they never arrived. Chats that pass R21.2 (everyone, never private) now go straight onto the overlay. The text below is history; none of it is built any more. The saved keys `overlayApproveFirst`, `overlayFilterOn`, `overlayFilterWords` are gone from the settings file and ignored if an old file or store still has them.

Moderation applies only to the overlays (R21). The Zoom chat itself is never changed.

- R22.1. "Approve before showing", default ON whenever a chat overlay is on. Each qualifying message
  (R21.2) waits in a queue in the Studio panel; it reaches the overlay only when the owner presses
  Show. With it OFF, messages show automatically (R21 as built).
- R22.2. The queue lives in the Studio panel as a "Chat" strip under the grid: newest first, name and
  text, buttons Show and Skip, and "Show all" when 2+ wait. Waiting count on the strip header.
  Keys: Return shows the top message, Delete skips it, while the panel is key.
- R22.3. Hide anytime: every message currently on the overlay is listed with a Hide button; Hide
  removes it from the overlay at once (fade 0.3 s) and it never comes back.
- R22.4. Word filter, default ON: messages containing a word from a small built-in list or the
  owner's own list are held back (never auto-shown, never offered in the queue) and counted
  ("2 held by the filter", tap to review and show anyway). Owner's words edited in the gear.
  Matching is whole-word, case-insensitive.
- R22.5. Approved and hidden decisions are noted in the take's layer timeline (R15) with the message
  id, so an edit can redo them. The kept chat file (recording-voices-and-chat) is unchanged.
- R22.6. A message waiting longer than 2 minutes drops out of the queue quietly (old chat is stale
  on a recording).
- R22.7. (owner, 2026-12-13) Chat state never outlives its meeting. When a meeting ends, and again when the
  next one starts, the whole moderation list (waiting, shown, hidden, held), the "already seen" ids, and the
  program's chat messages and reactions are cleared (`ChatModeration.clear`, `CoordinatorController.resetOverlaysForMeeting`,
  `ProgramCompositor.clearOverlays`). Cause: the coordinator held `chatModeration` for the life of the app and only
  the chat bridge was reset at meeting end.

Status (2026-12-12, P14): R22.1 to R22.6 built; rules tested (`ChatModerationRulesTests`, pure
`ChatModerationRules` + `ChatModeration` in `App/Stage/ChatModerationRules.swift`); renders in
`.context/moderation/` (`scripts/render/recording-panel.sh`, files `moderation-*.png`). Choices made where the spec was silent:
- A filter match is held even with Approve OFF (R22.4 beats R22.1); "Show anyway" is the only way out. Held messages do not expire.
- A shown message is stamped with the time Show was pressed (it rises then); Show all keeps the chat's order, a millisecond apart.
- Hide: a live-comment bubble fades out in 0.3 s; the chat window drops the line at once (its picture is one cached plate).
- Timeline: each Show and Hide writes a `chatModeration` event with `action` (`show`/`hide`) and `id` (plus `filter: shown anyway`
  for Show anyway). Auto-shown messages (Approve OFF) are not decisions and write nothing. Skip is not noted (it never reaches the recording).
- Saved settings: `overlayApproveFirst` (default on), `overlayFilterOn` (default on), `overlayFilterWords` (JSON list, at most 50); they travel in the settings file.
- The strip is a fixed-height list (250 pt) that scrolls; the floating panel grows by it while the chat overlay is on and shrinks back when Off
  (top edge kept). Return and Delete work in the floating panel only (like the number keys); the Meeting side panel has no key handling yet.
- Not tried live: typing in the gear's "Add a word" field inside the panel's popover, and the panel's grow/shrink next to a live meeting.

### R15. The timeline of shots
- R15.1. Each cut is noted in the take's layer timeline (`noteLayerEvent`) with the shot and its
  choices, so the editor can show and later change it.

### R16. When someone else hosts (owner, 2026-12-11)

Evidence (Zoom staff on devforum, Zoom OBF FAQ): raw data needs host, co-host, or "allowed to
record local files". A participant asks with `requestLocalRecordingPrivilege`; the host gets
Zoom's Allow/Deny prompt. Joining a meeting on another Zoom account needs the user's ZAK or an
OBF token (since 2026-03-02).

- R16.1. When the owner is in a meeting as a participant (not host, not co-host) and something
  needs raw data (a take with meeting audio, voices, a drawn shot, the panel's previews, the
  backup), Greenroom asks once: `canStartRawRecording`; if not allowed and
  `isSupportRequestLocalRecordingPrivilege` says yes, `requestLocalRecordingPrivilege`.
- R16.2. While waiting, the Studio panel and the island say "Waiting for the host to allow
  recording." Shots that need other people show name cards; My stage keeps working.
- R16.3. When the host allows (the record delegate's privilege-changed callback), the meeting
  audio feed and the people feed start without the owner doing anything. Being made co-host
  counts as allowed.
- R16.4. When the host says no, or Zoom does not support asking, one sentence: "The host did not
  allow recording, so only your own picture and sound are recorded." No automatic re-ask; the
  panel offers "Ask again" (at most once a minute).
- R16.5. If permission is taken away mid-take, the feeds stop, the take carries on with My stage
  and the owner's microphone, and one sentence is logged and shown.
- R16.6. Joining another account's meeting passes the signed-in user's ZAK when Greenroom has one
  (R16 evidence). Without one, the join is tried as today and Zoom's refusal gets a plain message.
- R16.7. Host-only controls (waiting room, mute others, lock) are hidden or disabled as a
  participant, as today; nothing in the director assumes host.

### R17. Join a meeting (owner, 2026-12-11)

Greenroom only starts its own meetings today; `join(...)` has no caller. Joining someone else's
meeting is needed for R16 (owner reverses the 2026-11-16 "guest join out of scope" call for this).

- R17.1. Home has a quiet secondary action **Join a meeting** beside Start. It opens a small
  sheet with one field: "Paste the meeting link or number", an optional passcode field (shown
  only when the pasted text carries none), and Join.
- R17.2. The link is read by the existing `ZoomMeetingLinkParser` (number and passcode). A bad
  link says "That doesn't look like a Zoom meeting link." under the field; Join stays disabled.
- R17.3. Join runs the same preparation as Start (SDK ready, picture installed, settle), then
  `join` with the owner's Zoom display name. Our Stage is our camera, as when hosting.
- R17.4. After joining, the same live surfaces as a hosted meeting. Host-only controls are hidden
  or disabled (R16.7). End reads **Leave** and only leaves.
- R17.5. A ZAK is passed when Greenroom has one for the signed-in user (R16.6). A refusal from
  Zoom gets one plain sentence (reuse `MeetingEndWords`/join error words; error 63 has one).
- R17.6. Recording, Studio and the ask-the-host flow (R16) work the same in a joined meeting.

- R17.7. (2026-12-13) Hidden until the Marketplace approval: Home's "Join a meeting" does not show while `JoinFeature.isEnabled` is false (the one switch, in `JoinRules.swift`). Nothing is deleted. The only visible entry was Home's button; the menu bar's "My Meetings…" is the meetings list, not Join.

### R18. Share off is just me; one camera tile (owner, 2026-12-11)

"Just my camera" was a fourth share choice and the look had its own Home tile. Both go: share gets an
on/off, and the camera has one tile. Share off is `ShareTarget.kind == .nothing`. It is not *Stop
video* (Zoom's own video off) and not the camera state *Off* (GLOSSARY.md).

- R18.1. The Share pop-out (Home, and Layouts' "Everyone sees this", one view) has a **Share
  something** switch above the tiles. Off is just me: nothing is shared and the camera fills the
  picture. There is no "Just me" / "Just my camera" choice anywhere: the tile is gone from the pop-out
  (`ScreenPanelRules.Tile` is screen, window, whiteboard) and from the in-meeting Present menu.
- R18.2. Turning share on restores the last choice (whole screen, a window, whiteboard). The target
  keeps it as `kindBeforeOff`, saved with the target; `SharePopoutRules.settingShared` is the one
  writer. With nothing remembered, on is the whole screen; a remembered window with no app named
  falls back to the whole screen. Off twice keeps the first memory.
- R18.3. The tiles fold away (animated) with the switch off; the dependents (displays, windows, slide
  shows) already end with the kind. Off needs a camera device: with none, the switch cannot be turned
  off and one line says why: "Turning share off needs a camera. None is connected." Turning it on never
  needs a camera. A camera that is only off by setting is turned on for this meeting by turning share
  off, as Just me did.
- R18.4. In-meeting menu (Present, on the bar, the Meeting window and the menu bar): while sharing, a
  **Stop sharing** row after the share choices (always allowed, R30.10; it was greyed with the camera Off); while off, **Share again** in its place. Picking a
  screen, window or whiteboard while off turns sharing on with that choice.
- R18.5. One camera tile. The Look tile is removed from the Home dock (Screen, Camera, Mic, Layout,
  Record, More: `HomeDockRules.tiles`). The Camera pop-out holds who sees my camera, the cameras and
  switching, then **Look**: Shape (Rounded, Circle, Square, Cutout, Presenter), Background (Normal,
  Blur, Image) or, for Cutout and Presenter, their removal, then Mirror and Stop video. Same settings as
  Settings > Layouts. The dock has no number keys (only arrows inside a panel), so nothing was remapped;
  `HomeDockRules` pins the order and that `look` is not a tile.
- R18.6. With share off, Shape and the removal choice fold away (animated), never grey; Background
  stays (`CameraLookPanelRules.sections`). Values are kept, only hidden, and come back with share. The
  in-meeting **Look** submenu (shapes only) is hidden while off. Settings > Layouts' camera inspector
  folds its shape tiles when that layout's saved share is off.
- R18.7. So the hidden choices have no effect: with nothing shared the camera is always the plain full
  frame whatever the saved shape (`StageFrame.cameraShape`, `StageConfiguration.normalizedLayout`).
  This replaces R37's "Cutout and Presenter keep their removal" under Just me.
- R18.8. Off lands a live meeting on the Meeting window, and code, the speaker tile, a minimise and the
  collapse button never send it down to the Bar. Unchanged: `MeetingSurface` keys off
  `shareTarget.sharesNothing`, which is the same state the switch writes.
- R18.9. (owner, 2026-12-13) While a meeting is live, at least one control surface is always on screen.
  When the person closes the Meeting window (red light, Command-W, or Shrink in the close sheet), whatever
  the share state, the Bar comes up (`MeetingSurface.Event.windowClosedByPerson`; `closeShrink` is no longer
  refused on Just me). Reopening the window (Bar, menu bar, Dock) follows the existing surface rules. The Bar on
  Just me offers the Share menu's "Share again" and share choices (`PresentMenuSpec`) and the Studio
  item (floating Studio panel).

- R18.10. (Owner, 2026-12-13.) "Who sees my camera" is gone everywhere (Home's Camera pop-out, the Layouts camera
  inspector, the Bar and Meeting toolbar camera menus). The camera is in the meeting's picture and on the owner's
  screen, or Off: `CameraState.simplified` reads any saved "Only the meeting" or "Only me" as Everyone & me (the stored
  value is left, no longer read). Home's Camera pop-out is a Camera switch (on = Everyone & me, off = Off, so the
  meeting is joined with video off; off cannot be set while share is off, R18.7; with no camera device it is off,
  disabled, "No camera found.") and, with the camera on, the source list and switching. It carries no "Saved to ..."
  line. The camera starts on at every launch (`LaunchDefaults`, like R23.9). The camera's look (shape, background,
  removal, mirror) moved to Settings > Studio, "Your camera in the recording", shown only with share on and folded away
  otherwise, with one compact link in the Recording pop-out (R24.7). The camera menus keep the cameras and Stop video.
  Tests: `CameraSwitchRulesTests`.
- R18.11. (Owner, 2026-12-13.) Share off is worded "Not sharing" wherever it was "Just me" in what people read: the Home dock's Share tile (`ShareHintRules.tileLabel`), the layout share label, tests and render samples. "Just me" meant nothing to the owner. Sentences that used it as a noun say "you're not sharing your screen". The slashed icon stays; no Swift type is renamed (`ShareTarget.Kind.nothing`). Test: LayoutRefineRulesTests.

### R19. Camera and screen as separate Zoom channels (owner, 2026-12-11)

Today the meeting gets one picture: the Stage (screen with the camera composited on it) as the
owner's camera. The SDK also takes a custom screen share (`ZoomSDKRawDataShareSourceController`
`setExternalShareSource`, `ZoomSDKShareSender sendShareFrame`), so the two can travel apart.

> **R19 is replaced by R29 (2026-12-13).** Separate channels are no longer a choice: they are the only
> model. R19.1 (the choice), R19.3's "camera as today's Just me", R19.5, R19.6's single-picture fallback and
> R19.10 (the Home toggle) are superseded; R19.2's Look on the camera is replaced by a plain camera.
> R19.4, R19.7, R19.8, R19.9 and R19.11 stand. The text below is kept as history.

- R19.1. ~~A choice **Send my camera and screen separately**, default off (today's single picture).~~
  It can change mid-meeting (R12.4).
- R19.2. When on and something is shared: the camera channel (`ZoomVideoSender`) carries the
  camera alone, full frame, with the owner's Look (background, blur; no shape, no cutout); the
  share channel carries the shared screen, window or whiteboard, with drawings, through the
  external share source, as a Zoom screen share.
- R19.3. When on and share is off (Just me): no share channel; the camera channel carries the
  camera as today's Just me.
- R19.4. The recording does not change: the program (R12) still records, and My stage is still the
  local composite (screen plus camera piece). Separate channels only change what Zoom receives.
- R19.5. Send to the meeting too (R14.4) is only offered while separate channels are off (it
  replaces the single picture); with separate channels on it is hidden, with one line why.
- R19.6. Starting the share channel asks Zoom to start a share as the owner. If Zoom refuses
  (another person is sharing and the meeting allows one sharer, or no permission), the meeting
  falls back to today's single picture and one plain sentence says why.
- R19.7. Turning it off, or the meeting ending, stops the share channel cleanly (no stuck share).
- R19.8. Share frames are sent at the screen's own size up to 1920x1080 (letterboxed, never
  stretched), at most 15 fps, never blocking the Stage's render queue.
- R19.9. First live check (P11 probe): whether `setExternalShareSource` works without the raw data
  licence (the camera channel does today).
- R19.10. ~~(Owner, 2026-12-11.) The choice also lives on Home~~ (removed by R29.4) : in the share tile's panel (the tile
  showing "Whole screen" / the share), under "Share something", as "Send my camera and screen
  separately" with a one-line caption. It folds away while share is off (nothing to separate).
  Same saved setting as Settings and the Studio panel; all three stay in sync.
  Status: built, tests pass (`ScreenPanelRules.showsSeparateChannels`); render `.context/tiles/share-panel-separate-*`.
- R19.11. (Owner, 2026-12-11, clarified.) While the share channel is running, the owner's outgoing
  share shows in the Meeting window as one more tile among the people, like a participant:
  labelled "Your screen", same size and rules as a person's tile, live from the share-plate
  frames Greenroom already makes (no Zoom subscription). The owner can pin or enlarge it locally
  like a person's tile. It does not take over the share area. It goes away when the share
  channel stops. On the Bar nothing changes.
  Status: built, tests pass (`OwnShareTileRules`); not tried live. Click pins it to the stage here only.

### R29. One model: Zoom gets camera + separate share; the studio mixes only the recording (owner, 2026-12-13)

Owner: "The screen share and the video is always sent separately to Zoom. Default is just video like a normal
Zoom meeting. If I want to share screen then I can, and that shows to everyone as a separate feed like always
in Zoom. The recording studio mixes our video and screen and whatever else (chat, reactions, other
participants) and that is recorded. That's it." Live bug that prompted it: after the owner stopped sharing,
others saw a cutout (the Stage composite was being sent as the camera, R19.3).

- R29.1. What Zoom gets as video is always the plain camera (`ChannelCompositor.cameraOnly`, drawn from the
  raw camera, full frame): never the Stage or the program, and never a shape, cutout, background, blur or the
  screen. The camera look settings (shape, cutout, background, mirror) affect only the recording. Camera off
  (Off, Only me, no device) is Zoom's real video stop since R30.1 (the name card is only the fallback when Zoom refuses the stop).
  (`ChannelRules.cameraPicture`.)
- R29.2. While the person shares (whole screen, window or whiteboard), the screen goes as a real Zoom share
  through the external share source (`ZoomShareSender`, R19.8 sizes). Stopping the share stops that share;
  the camera is not touched (the sender is not re-attached, no restart).
- R29.3. Default: camera only, no share (R23.4). Nothing shared means no share channel
  (`ChannelRules.plan(sharesNothing:)`).
- R29.4. Removed: the `sendCameraAndScreenSeparately` setting (key no longer read, no toggle in Home's share
  pop-out, Settings > Devices or the Studio panel gear) and "Send to the meeting too" (R14.4,
  `sendProgramToMeeting`, `DirectorRules.meetingSource`). The program only feeds the recorder. The Stage stays:
  it is the input to the recording's My stage shot, so a share's screen + camera look is a recording thing.
- R29.5. The recording is unchanged (R12, default shot My stage).
- R29.6. Everything keyed off the old model: R18's `shareTarget.sharesNothing` keeps its meaning for the
  Bar/Meeting-window choice (it is about the share, not the channel); the "Your screen" tile (R19.11) shows
  whenever the person shares (the share channel runs); the Layouts preview "Everyone" is now "Recording".
- R29.7. Zoom refuses the share (someone else sharing, host only, disabled, no licence, or Zoom ended it):
  log it, toast and show one sentence ("... Nothing is shared with the meeting. Your recording still has your
  screen."), share nothing with the meeting, keep the camera, never fall back to sending the Stage. It is
  tried again when what is shared changes kind (`ChannelRules.stateAfterShareChange`); a late refusal after
  Stop sharing is ignored (`recordsRefusal`).
- R29.8. Trivial states: share on then off mid-take (the share stops, the camera and recording carry on);
  no camera (video off, the share still works); camera off then on (the camera picture follows, the share is
  untouched); recording not started (Zoom still gets the plain camera). A shared window that closes keeps
  its last picture on the share until the person picks something else (the Stage keeps the last picture, as
  before); not detected separately.

Status (2026-12-13, P21): built; tests `ChannelRulesTests`.

### R30. State audit fixes (owner, 2026-12-13)

The owner's standing rule: think through the trivial states. Nothing is shown that cannot apply, there are no dead ends,
nothing leaks between meetings. An audit of the R29 build found these; each is fixed. Pure rules: `StateAuditRules.swift`,
and the files named below. Tests: `StateAuditRulesTests` and the suites noted.

- R30.1. Camera Off and Zoom's video are one thing. The camera button (Bar, Meeting toolbar, the "You" tile), its
  shortcut, the camera menu's "Stop video", the menu-bar item and Home's Camera switch all ask Zoom for a real video stop
  or start (`setMyVideo`) and move the camera state with it, so the recording agrees (`StopVideoRules.requestToMatch`,
  `cameraFollowing`, `joinAction`; coordinator `syncVideoToCameraState`). Zoom's own callback (a co-host stopping the video)
  moves the camera state too. A camera that is Off joins with video off and is never auto-started. The button wears Zoom's
  red video.slash whenever video is off, its caption is "Stop video" or "Start video", and its arrow menu has the cameras and
  Stop video only (no "Who sees my camera"). A refused stop leaves the camera state as asked and logs it; the plain-camera
  picture then falls back to the name card (`ChannelRules.cameraPicture`), so R29.1's card is now only that fallback. A screen
  share is its own Zoom share and goes on with video off (the menu note says so). Recording with the camera off: My stage
  shows the screen alone if sharing, else the "Audio only" card (the Stage already draws it).
- R30.2. Smaller, More > Shrink, Command-M and the collapse shortcut are the person's own ask: with share off they go to
  the Bar like a close (`MeetingSurface.Event.collapseByPerson`, never refused). The first-time shrink tip is marked done
  only when the meeting really moved (`MeetingShrinkTip.markedDoneAfter`).
- R30.3. The Studio side panel in the Meeting window takes the keys its badges show (1 to 9, S, Return, Delete) while it is
  open, the Meeting window is key and no text field has focus (`RecordingPanelRules.panelKey`, `sidePanelTakesKeys`). A key
  that would do nothing is not taken.
- R30.5. (Superseded by R41.4: the keys follow the scene strip.) Keys are pinned by identity: 1 Active speaker, 2 Everyone, 3 My stage, whatever the grid order and whoever joins or
  shares; the rest take 4 to 9 in grid order (`ShotTileRules.pinnedKeys`). Side by side is the same shot in either order.
- R30.6. The overlay style stays a saved start setting (Settings > Studio) that carries into every meeting, so while chat or
  reactions are on the recording the Meeting toolbar's Studio button (a chat mark; the count of waiting messages is gone with R22) and the Bar's Share cell (the mark, its help and the Studio menu item's note) say so
  (`OverlayIndicator.line`: "Chat on the recording"). The panel's caption no longer says the meeting might see it.
- R30.7. The Share menu (Bar, Meeting window, menu bar) has no Layout submenu: Layout is chosen on Home, and a pick there
  silently changed the share.
- R30.8. The shared screen ends while the program is on Share + camera: the recording cuts to Active speaker (My stage when
  alone), logged and noted on the take's `shot` event as `reason: shareEnded` (`ShareEndRules`, checked once a second by
  `stateWatchTick`, which covers someone else's share and the owner's own).
- R30.9. Share off with the camera Off is allowed (`Visibility.cameraEveryoneSees` no longer forces the camera in for Just
  me; the Camera pop-out's switch and the Share pop-out's off switch no longer turn each other on). Zoom's video is off and
  the recording shows the "Audio only" card. Unchanged: with no camera device the share switch cannot be turned off (R18.3).
- R30.10. "Stop sharing" is always allowed (no grey, no "No camera is picked" note); the Look submenu still greys with the camera off.
- R30.12. The Studio shortcut with no live meeting opens Settings > Studio (`ShotsShortcutRules`); the panel needs a meeting.
- R30.13. The Mic pop-out's recording switches read only at a take's start: during a take one line says "Applies from the next
  recording", and in a Record session (no meeting) the whole section is hidden (`MicPanelRules.recordingSection`).
- R30.14. Zoom refused our share because another was running: it is tried again when their share ends
  (`ChannelRules.retriesAfterOtherShareEnded`).
- R30.15. Stop Share (toolbar, Share menu, the pill's menu) is share off while the person shares through Greenroom, so the
  Zoom share, the Stage and the recording all follow; only Zoom's own display share stops the SDK's way (`ShareStopRules`).
- R30.16. One name: "Studio" everywhere in the UI (the Bar's Share menu item, its close and gear labels, the shortcut's name).
- R30.17. The floating Studio panel is capped to the screen's visible height (a margin each side, floor 240 pt) and scrolls
  (`RecordingPanelRules.floatingHeight`); it is pulled back on screen when a saved frame hangs off a smaller one. In the side
  panel the chat list is flexible (72 to 250 pt) and the tile grid keeps two rows.
- R30.18. The program tag reads "Preview" when nothing records; the red outline (the program's and the live tile's) is only
  while a take rolls. The live tile is outlined in the brand green otherwise.
- R30.19. Settings > Devices says under the auto-record switch: "Turns off each time Greenroom opens." (R23.9).
- R30.20. The Share pop-out's "More screen settings..." opens Settings > Layouts with no camera piece selected
  (`SettingsTabs.shareID`), not the camera piece.
- R30.21. (new) The shared window closes, or its app quits (two looks a second apart find it gone,
  `SharedWindowRules`): the Zoom share stops and share is off, with the toast "The shared window closed, so sharing
  stopped." Share again restores the whole screen (the window is gone). The recording follows R30.8.
- R30.22. Lower list. Active speaker skips someone whose camera is off when anyone's camera is on (the most recent speaker
  with a camera, else the owner's); only when nobody's is on does the speaker's own name card show. Alone in the meeting the
  grid shows only shots that differ (My stage; with a share also You and Share + You), never four of you; My stage keeps
  key 3. No microphone has one wording, "No microphone" (the Mic pop-out's header, the Look line, the mic bar, the Meeting
  menu's audio list: `MicPanelRules.noMicrophone`).

Skipped or left as they were: item 4 (moot, R29), 11 (Camera pop-out reworked in R18.10). The Layouts camera inspector and
`CameraStateSession.clickTarget` (the old click rule) are unchanged and no longer used by the camera button.

Status (2026-12-13, P22): built, check.sh green; not tried live (the real video stop, the window-closed watch and the
side-panel keys need a meeting and a screen).

### R23. Home row order and fresh-install defaults (owner, 2026-12-12)

- R23.1. Home's dock reads Camera, Mic, Share, Layout, Auto-rec, More (`HomeDockRules.tiles`). Each tile keeps
  its pop-out; arrows move inside a panel, never between tiles, so nothing else depends on the order.
- R23.2. A fresh install has no layout: "no layout" is the built-in Leave my windows alone, active, which places no
  window (there is no separate None state; it replaced None, see GLOSSARY).
- R23.3. A fresh install has auto-record OFF (`SavedSettings.autoRecordOnStart`, default false).
- R23.4. A fresh install has share OFF ("Just me", `ShareTarget.Kind.nothing`, remembering the whole screen so
  turning share on restores it), set on Leave my windows alone's own share.
- R23.5. With no camera device the share default falls back to the whole screen (`FreshInstallDefaults.share`):
  share off needs a camera (R18.3), and with none the picture would be an empty backdrop.
- R23.6. On a fresh install the defaults apply only where nothing is saved: a saved auto-record value, a saved
  `shareTarget`, or an existing layout library (including one from an older build with legacy layout settings) is
  never changed by the install path. R23.7 to R23.9 then apply at every launch.
- R23.7. (2026-12-13) At every launch the active layout is Leave my windows alone ("no layout"), whatever was
  saved. The layout library is kept: every saved layout stays, pickable, with its own settings and share.
- R23.8. At every launch share is off on Leave my windows alone's own share, remembering the last real kind it
  held so turning share on restores it. With no camera device it stays on (R23.5). Changes made during a run stand
  until the next launch. `LaunchDefaults.applying(to:cameraAvailable:)`, called from `CoordinatorController.init`.
- R23.9. At every launch auto-record is off (`LaunchDefaults.autoRecord`); the stored value is rewritten to off.
- R23.10. (2026-12-13) Every Home pop-out keeps its content inside the panel with the normal padding, whichever dock
  tile opened it: the pop-out's clip view never scrolls sideways (`PopoverPlacement.horizontalOrigin` is always 0).
  Cause of the owner's report: the Camera pop-out's content sat 40pt left of its edge, i.e. the scroll view's clip
  had been moved right; not in the dock or tile placement rules.

Status (2026-12-13, P15): R23.1 to R23.9 built (R23.7 to R23.9: tests `LayoutMigrationTests` "Every launch"); tests `ShareOffTests` (order), `LayoutMigrationTests` (layout, share,
no-camera fallback, saved values kept), `SavedSettingsTests` (auto-record). Render: `.context/dock/`.

### R24. Recording studio settings, a lighter Recording tile, links without lime (owner, 2026-12-13)

Settings > Studio sets how each meeting's recording STARTS; everything stays changeable in the Studio panel during the meeting.

- R24.1. **Starting shot**, saved (`SavedSettings.startingShot`, default My stage): My stage, Active speaker,
  Share + camera or Everyone (`StartingShot`; One person and Side by side need people). The program is set to it when it
  is made (`makeProgram`), so every meeting starts on it. With no meeting running, a change also moves the live program
  (so Home's pick shows in the Studio panel); during a meeting it only changes the next one. Travels in the settings file.
- R24.2, R24.3. (Dropped, owner 2026-12-13.) Zoom always gets the plain camera as video and the screen as a real
  separate share; nothing mixed is sent to Zoom. So Settings > Studio and the Recording pop-out have no "send the
  recording's picture to the meeting" and no "send camera and screen separately" row (the old
  `sendCameraAndScreenSeparately` row is gone from Devices too, R29.4).
- R24.4. **Chat** (Off, Chat window, Live comments), its position (folds away with chat Off) and **Reactions**: the saved
  overlay settings (R21), the very values the Studio panel edits, so the two never disagree.
- R24.5. (REMOVED 2026-12-15, R22.) **Chat moderation**: Approve before showing, Filter words and the owner's word list (R22). The group folds away
  with chat Off, the list with the filter Off (`StudioSettingsRules`). Animated, never greyed.
- R24.6. A read-only line lists the shot keys (`StudioSettingsRules.keysLine`, built from `Shot.key`), and that S cuts to
  the person sharing.
- R24.7. Home's dock tile is **Recording** (was Auto-rec / Manual rec; `RecordLiteRules.tileLabel`); it is green while
  "Start recording with the meeting" is on. Its pop-out is the lite studio: header RECORD with a summary that names the
  starting shot; Starting shot tiles; switches Start recording with the meeting (`autoRecordOnStart`, still reset off at
  every launch, R23.9) and Chat and reactions on the recording (`RecordLiteRules.settingChatAndReactions`); Saved in; "More studio settings..." opens Settings > Studio. "Keep the last few
  minutes clippable" is only in Settings > Devices > Recording.
- R24.8. (Superseded by R44.6: two switches.) One switch for chat and reactions: on keeps an existing chat choice (else Chat window) and shows reactions; off
  hides both and leaves position and moderation as they were.
- R24.10. Links in Home pop-outs and the Studio panel ("Show in Finder", "More ... settings...", "Edit layouts...", "Show
  all", Share's setup links) use `Brand.link`: #2F6118 on light, the app accent #5FA83C on dark, never the lime fill
  (DESIGN.md). Preview capsules over a black picture keep `Brand.text`.
- R24.9. (2026-12-13) No switcher runs past the width of the pop-out it sits in. Cause of the owner's report (the Studio
  gear popover clipped on both sides, Camera's pop-out clipped on the left): a native segmented Picker, and the house
  `GreenroomSegmented` (`.fixedSize(horizontal:)`), both take every segment as wide as the widest label (3 x "Live
  comments", 2 x "Remove automatically"), which is wider than the 272 / 302 pt a pop-out offers; a view wider than its
  container is centred, so it spilled out of both edges (d8972e83's clip pin did not touch this). Now
  `SegmentedMath.rowWidth` caps the row at the offered width (labels scale down to 70%; toolbar switchers still hug),
  and the gear's chat choice is the house switcher at full width. Test: `SegmentedMathTests`. Render:
  `scripts/render/recording-panel.sh` (now with the real `Collapsible` and switch row).

Status (2026-12-13, P16): R24.1 to R24.10 built; tests `StudioStartRulesTests`, `SegmentedMathTests`, `SavedSettingsTests`
(round trips), `HomeTilePanelRulesTests` (tabs). Render of the pop-out: `scripts/render/tiles.sh` (record-panel-*.png,
dock-recording-off); the Settings > Studio page itself is not rendered (no Settings render script; its form is the
real controls). Not tried live.

### R25. Home's live preview has two modes: Meeting and Recording (owner, 2026-12-13)

Owner: the preview header gets a small switch so Home can show what the MEETING gets and what the RECORDING starts on.
(The owner first proposed Meeting / Recording / You; under R29 "You" duplicates the old view, so two modes.)

- R25.1. A segmented switch **Meeting · Recording** (`GreenroomSegmented`, capped to the width left) beside the red dot and
  the "LIVE PREVIEW" label (link green, never the lime, `Brand.link`). Default Meeting. Remembered for the run of the app only
  (`PreviewModeMemory`), never saved. The card keeps its size and shape in both modes (no window jump on a switch).
- R25.2. **Meeting** = what everyone in the meeting gets under R29: the plain camera as one video tile ("Your camera") or, with
  the camera Off / Only me, a "Video off" card, with no device a "No camera" card. While sharing, the screen large ("Your screen")
  and the camera a small separate tile beside it, as Zoom shows a share, both labelled. Never the workspace outlines, the camera
  drag, the chat or the reactions (those are the recording's). With Screen Recording off the screen tile is a "No screen" card
  that says where to allow it (the whiteboard needs no permission).
- R25.3. **Recording** = what the recording starts on, the starting shot of Settings > Studio. My stage is today's live Stage
  picture (camera look applied) with the workspace outlines and the camera drag, exactly as before. The other shots are drawn from
  `DirectorRules.layout` with nobody joined: Everyone is your camera plus a "A guest" name card, Active speaker is a "Whoever is
  speaking" name card, Share + camera is your screen with the camera in the corner (a "No share" card when nothing is shared;
  the "No screen" card without permission). A camera that is not live leaves its cell out, as the director does. No labels on the
  recording's picture.
- R25.4. With the chat and reactions switch on (`OverlaySettings`), Recording draws them where they will sit, as the recording
  draws them (R25.6; it was placeholders). Nothing in Meeting.
- R25.5. Cost: the Stage preview (frame rate, size) is untouched. The plain camera (15 fps, 640 wide) and the screen (10 fps,
  960 wide) are separate `ChannelCompositor`s with their own preview sinks (`PreviewModeFeeds`), attached only while the board in
  view draws them and the card is live and seen, and dropped on a switch, on hide and when Home goes away. They never touch
  the compositors the meeting is sent from.
- Pure: `PreviewModeRules` (`board`, `meeting`, `recording`, `summary`; tests `PreviewModeRulesTests`). Drawing:
  `PreviewModeViews.swift` (`PreviewEyebrow`, `PreviewBoardView`, `PreviewOverlayMarksView`). Render: `scripts/render/preview-modes.sh`
  (sample pictures only, never a real frame).
- R25.5. No words are drawn over the Meeting preview's pictures ("Your camera", "Your screen" removed, owner 2026-12-13):
  a label on the picture reads as part of what is sent or recorded.

- R25.6. The chat and reactions in Recording are live, drawn by the REAL overlay drawing (`OverlayDrawing`, the code behind
  `ShotDrawing.applyOverlays` and so the recording), in the chosen style (Chat window or Live comments) and corner, on a clear
  640x360 picture at 10 frames a second, only while Home shows it (`PreviewOverlayView`, a `TimelineView`; nothing is drawn with
  both overlays off). Outside a meeting it plays a looping 24 s sample (`OverlayDemoRules`): neutral names Ana Ruiz, Sam Okoye and Priya Nair, six
  short messages arriving every 2.5 to 3.5 s, reactions (clap, three hearts, laugh) as rows between them; live comments and reactions slide in, hold and
  fade by `OverlayRules.feed` (R44; the names, messages and times changed with it). No label marks it as a sample (owner, 2026-12-13: the "Sample" chip read as a button and was
  removed; the made-up names and messages read as an example). In a meeting it draws the real recent chat and reactions from the program
  (`ProgramCompositor.overlayPreviewFrame`), exactly as the recording would. Pure and tested: `OverlayDemoRules`, `OverlayPreviewSource` (`OverlayDemoRulesTests`). Render: `scripts/render/preview-modes.sh`
  (`recording-my-stage-chat*.png`, `*-live-comments*.png`, `*-reactions-only.png`, sample data only).
- R25.7. Home's window is never narrower than its content (owner, 2026-12-13: after a relaunch the preview card and the mic bar ran
  past the right edge, corners cut). (a) Whatever the window's frame came from (restored from an older run, a resize that did not
  finish, a display unplugged), Home checks it once the window has stopped moving (launch +0.4 s and +1.2 s, every resize, every
  screen change): narrower than `floorWidth` (the card shown or hidden), or on no screen, and it is widened to it, the top-left
  kept, then moved onto a screen (`WindowFrameRules.homeNeedsFix` / `fixedHomeFrame`). Never wider than the screen
  (`requiredHomeWidth`). Pages, full screen and a zoomed window are left to their own rules. A first launch with no saved frame
  is already the right width and untouched. (b) The card is at most its natural width and takes what is left beside the column in a
  tight window (`layoutPriority`), the picture scaling down inside it, so it can never overflow. Tests: `WindowFrameRulesTests`.
  Root cause not reproduced live; see the commit message.

Status (2026-12-13, P23): built, check.sh green; renders `.context/preview-modes/`; not tried live (the plain camera and the
screen pictures need a running preview with a camera). The camera drag and the outlines now live under Recording / My stage.

### R26. Arrange my windows: an off state for workspaces, and "workspace" in the app (owner, 2026-12-13)

- R26.1. Home's Layout pop-out becomes the Workspace pop-out and starts with a switch, "Arrange my windows", shaped like the Share
  pop-out's. Off is the built-in Leave my windows alone being active (it stays the model). It is not shown as a tile anywhere a
  workspace is picked (Home grid, Settings strip, Shortcuts list); the menu bar picker and onboarding show it as "Off". With the
  switch off the tiles and actions fold away (animated, never greyed). The dock tile shows a slashed icon and reads "Off" (three
  letters, so nothing truncates); on it shows the workspace's name and the plain icon. Off is the launch default (R23.7 to R23.9).
- R26.2. Turning the switch on restores the last real workspace (`LayoutLibrary.lastRealID`, saved with the library, set by every
  pick, by turning off and by a launch), else the first saved one.
- R26.3. With none saved the switch stays off and Settings opens on the workspace strip, which has "New workspace". A remembered
  workspace that was deleted falls back to the first saved one (`delete` clears it; `turnOn` checks it still exists). Leave my
  windows alone is never remembered.
- R26.4. A meeting runs the workspace it started with: the switch and tiles are disabled while a meeting runs, and the dock tile and
  pop-out read what the meeting started with (Off if it started off).
- R26.5. Settings > Workspaces while off: the strip shows the real workspaces with none selected, the caption says "Arrange my
  windows is off ..." and no editor is open; picking a card selects it and so turns the switch on. Switching off from Home while a
  workspace is open in Settings closes the editor (the existing reset on a change of active).
- R26.7. Settings > Workspaces has the same "Arrange my windows" switch at the right of the "At start" header (Reset to defaults sits
  to its left). Off: Leave my windows alone is active, no card is selected, the strip stays, the caption reads "Off: Greenroom won't
  move any windows at start." and the editor folds away. Picking a card turns it on and selects it; turning it on restores
  `lastRealID` (else the first saved), and with none saved makes a new workspace (Home opens Settings for that). Deleting the selected
  workspace leaves the switch off. While a meeting runs the switch is disabled with the line "A meeting runs the workspace it started
  with. ..." (picking a card still sets the next start's workspace). Home and Settings read and write the one library, so they agree.
  The display labels (MAIN DISPLAY, SECOND) and the + glyphs use `Brand.link`, never the lime. Pure: `turnedOnOrNew`, `showsEditor`,
  `settingsSwitchNote`; view: `LayoutPageContent`.
- R26.6. Every user-visible word "layout(s)" in the app is "workspace(s)": Home tile and pop-out, Settings tab and rows, menu bar,
  shortcut names, setup guide, tooltips, accessibility labels, toasts, undo names and log lines. Swift types, files, saved keys and
  tab ids keep "layout". The public website docs/ is left alone. (Video layout in the Meeting window is Zoom's gallery layout and
  is unchanged.) A shortcut bound to Leave my windows alone is dropped; "Turn workspaces off" replaces it.

Status (2026-12-13, P18): built; tests `WorkspaceSwitchRulesTests`; render `scripts/render/tiles.sh` (workspace-panel-*, dock-workspace-off
in `.context/dock/`). Not tried live.

### R27. Microphone bar under Home's live preview (owner, 2026-12-13)

- R27.1. Under the preview, before Start only, a slim bar: mic glyph, the selected microphone's name, a thin level
  meter, so you can see it hears you. Hidden during a meeting (the meeting has its own meters).
- R27.2. The bar spans 50 dB below full scale (`MicBarRules.fraction`); a hairline peak mark holds one second, then
  falls (`MicBarRules.Peak`). Level is Brand.green; no lime text.
- R27.3. Near full scale (0.95) the fill turns amber (`Brand.net`).
- R27.4. Faces (`MicBarRules.face`): No microphone; muted (the rule exists, nothing mutes before Start, so it never
  shows today); "not allowed yet" (the bar never asks for permission); a pinned microphone shows its name without a
  level, because only the system input is tapped (`MicLevelMonitor`).
- R27.5. It listens only while Home is showing, the window can be seen and no meeting runs (`shouldListen`); the tap
  stops when any of those ends. The bar redraws at 20 Hz at most, whatever the audio tap delivers. The one
  `MicLevelMonitor` is reused; the in-meeting dock meter still starts and stops with the stage.

Status (2026-12-13, P19): built; tests `MicBarRulesTests`; render `scripts/render/tiles.sh` (mic-bar-*.png, sample
levels only). Not tried live.

### R28. Raw video and shares for the people feed (first live test, 2026-12-13)

First live test: the second person's camera showed in the Meeting window (the SDK's own video elements) but
the recorder's Shots, control room and program showed only a name card, and their share appeared nowhere.
The log: "Raw video licence (in meeting): no (NoLicense = 21)"; every raw subscribe refused with NoLicense
four times in 24 s, a minute before raw recording started (it started with the take, via the meeting audio),
then the feed never asked again. The SDK headers (`ZoomSDKRenderer.h`, `ZoomSDKRawDataController.h`,
`ZoomSDKMeetingRecordController.h`) say only that `subscribe` returns an error otherwise and that
`hasRawDataLicense` answers the licence; they do not say raw recording unlocks raw video. That link
(without the licence, a raw-recording client may receive raw data) is Zoom's documented route and is the
working hypothesis; the next live test confirms or refutes it.

- R28.1. One owner of Zoom's raw recording (`ZoomRawRecording`, ledger `RawRecordingLedger`). The meeting
  audio feed and the people video feed each hold it while they run; Zoom is asked to start it for the first
  holder and to stop it when the last lets go, so neither feed stopping stops the other. The people feed holds
  it as soon as it turns on, so the director's previews work before the owner presses record (Zoom then shows
  its "being recorded" notice from that moment). A participant follows R16: the feed only runs once the
  host allowed it, and a refusal to start is logged and asked again later.
- R28.2. A refused subscribe never gives up for good (`SubscribeRetry`): three tries 8 s apart, then slower
  (16, 32, 60 s, staying at 60 s). It starts over, at once, when the raw recording turns on or the person's
  camera turns on. Each new reason and the move to the slow schedule is logged once; the listeners' `onRefused`
  fires once until a subscribe succeeds. (Replaces R6.3's "given up for the take".)
- R28.3. Another person's share is found by asking Zoom as well as by its event: `ShareViewer.reconcile()`
  (once a second, from the Meeting controls' tick, the director tick and the probe) reads
  `getViewableSharingUserList` / `getSharingSourceInfoList`, adds sources never announced and drops ones no
  longer listed (`ShareReconcile`), and re-wires the share delegate if something replaced it. The share's
  renderer subscribes with the share SOURCE id and `ZoomSDKRawDataType_Share` (unchanged). On this branch the
  share viewer is unchanged from main apart from the two own-share callbacks; no "otherBegin" line exists in
  any earlier log either, so remote shares have never been seen to work in this app.
- R28.4. Log lines (`Greenroom-video.log`, owner lines also in the session log): `Raw recording owner: ...`
  (who holds it, started, stopped), `People video: user N / share N: subscribed at ... (raw recording on|off)`,
  `refused (why) ...` once per reason, `first frame WxH` per source and `frame size now`, `frame dropped, why`
  once per source (stride, no buffer), `subscribed 6 s ago, no frame yet`, and in `Share view:` the
  `found by asking Zoom` / `gone from Zoom's list` lines.

Status (2026-12-13, P20): built, check.sh green (`RawDataRulesTests`); needs a live meeting.

### R31. The panel is called Studio (owner, 2026-12-13)

**Superseded by R43: the UI word is now Scenes.**

- R31.1. The panel is called Studio, not Shots, in every user-visible word: the Meeting toolbar label, the side panel title, the Bar's Share menu item, the shortcut's name (Control-Option-Command-T), tooltips, accessibility labels and the More menu entry. The pictures inside it are still shots ("Starting shot", shot keys). Swift names are unchanged. Supersedes the name in R30.16.

### R34. Camera 2 (owner, 2026-12-13)

Record a stage and an audience at once: the main camera plus a second local Mac camera (an iPhone through Continuity
Camera, a wifi camera app such as Camo, a USB webcam), shown together in the studio recording (the program) only.
Under R29's one model Zoom still gets the plain main camera and a separate share; Camera 2 never goes to the meeting.

- R34.1. Settings > Studio has a "Camera 2" picker, default None, saved as `camera2UID` (it stays on this Mac: excluded
  from the settings file, the id means nothing elsewhere). It lists the Mac's cameras except the main camera and, while
  switching is on, every camera in the camera-switch list (one capture session per device). The rule is pure
  (`Camera2Rules.choiceIDs`, `effectiveUID`). A saved Camera 2 that is unplugged, or has become the main camera or a
  switch camera, counts as None (the picker still shows it as "not available" so it is not blank). No sub-controls, so
  nothing to fold. Status: built, tested.
- R34.2. Discovery: `LocalDeviceResolver.availableCameras()` also asks for `.continuityCamera` (macOS 14+, guarded),
  still filtered by `CameraDeviceFilterRules.isListable`. Status: built; an iPhone showing up needs a live check.
- R34.3. Recording only: Camera 2 is never a Stage slot, never in `cfg.cameraUIDs`, never seen by `CameraDirector`,
  never in `ChannelCompositor.cameraOnly` or anything Zoom gets. The coordinator owns it
  (`CoordinatorController+Camera2.swift`): its own `CutoutPublisher` with background removal off (so no Vision runs),
  1080p where the camera has it. Status: built; not tried live.
- R34.4. Frames: `ProgramCompositor.offerCamera2` keeps the newest BGRA frame and its seen time under the program's
  lock; after `staleAfter` (1.5 s) it counts as no picture, filtered in `snapshot()` and `previewInputs()` like a
  person's frame. `DirectorSources.camera2On` says whether there is a fresh one. Status: built.
- R34.5. Shots: `ProgramSource.camera2`, `ShotRole.camera2` ("Camera 2"), a `ShotDrawing.Inputs.camera2` picture. A box
  with no fresh Camera 2 frame is left out like any empty role (the all-empty fallback to My stage applies). Two
  built-in shots, offered in the Studio panel only while a Camera 2 is chosen: "Me + Camera 2" (my camera left half,
  Camera 2 right half; named so it is not confused with the speakers' "Side by side") and "Camera 2" (full frame). Keys 1
  to 3 stay Active speaker, Everyone, My stage; the two take the next keys (4, 5) ahead of the people tiles and the
  custom shots. They can be edited and reset like any built-in. Status: built, tested (`Camera2RulesTests`).
- R34.6. Open only when needed: Camera 2's capture runs only while the live shot or a shown shot preview (the open
  Studio panel) draws the camera2 role (`Camera2Rules.needsCamera2`, applied by `syncCamera2` the way
  `syncDirectorFeed` gates the people feed). It closes when the program is torn down (the meeting or Record take ends) or
  Camera 2 becomes None. Status: built, tested; not tried live.
- R34.7. Outside a meeting: the program and the director DO run in a Record take (no meeting): `startRecordingFlow`
  -> `buildScene` -> `ensureStage` -> `makeProgram`, and the recorder takes `program ?? stage`. So Camera 2 works in
  Record mode with no extra work; Zoom's people feed simply has nobody then.
- Not done: a Camera 2 name chip, mirroring, a picture-in-picture shot, and Camera 2 in Home's live preview.

### R36. Camera sources, camera slots, the meeting camera, Record-mode Studio (owner, 2026-12-13)

Owner: "The Continuity camera and the other Wi-Fi routing that we are building should just act as different camera
sources and we should be able to use two at the same time for the meeting, recording or anything by arranging the
layout. And Record mode should also have the recording studio to set up how the recording looks."

- R36.1. **Camera sources and slots** (pure: `CameraSourceRules`, tested `CameraSourceRulesTests`). One list of
  **camera sources**: every video device (built-in, Continuity iPhone, USB, Desk View, `.deskViewCamera` added to the
  discovery) as `LocalDeviceResolver.cameraSources()`, plus the kind `phoneOverWiFi` (a paired phone, R42: it is listed by `LocalDeviceResolver.availableCameras()` while connected) and the protocol
  `CameraSourceProvider`. Two **camera slots**:
  Camera 1 (today's main camera: the first chosen camera that is plugged in, else the Mac's own) and Camera 2 (R34's
  choice, now usable anywhere: the meeting camera, any shot). The same device never fills both: Camera 2's picker
  does not list Camera 1's device (nor, while switching is on, the switch cameras, R34.1); picking for Camera 1 the
  device that is Camera 2 empties Camera 2 and says so in one line (`CameraSourceRules.pick`). One camera only:
  Camera 2's rows are hidden, never greyed (`showsCamera2`). The shot role `me` ("My camera") is now `camera1`
  ("Camera 1"): a saved design that says `me` still decodes (it is written back as `camera1`); `ShotRole.me` stays as an
  alias in code. Status: built, tested.

- R36.2. **The meeting camera** (bends R29.1's "always the plain camera" by owner decision, 2026-12-13; still never the
  screen, which stays the separate Zoom share, R29.2). Setting `meetingCameraDesignID` (Settings > Studio > "Meeting
  camera", Home's Camera pop-out; stays on this Mac, excluded from the settings file): empty = **Camera 1 alone**
  (default, exactly R29.1); otherwise the id of a shot design whose boxes are ONLY camera roles (`ShotDesign.isForMeeting`;
  built-ins "Me + Camera 2" and "Camera 2" qualify; shot cards of such designs say "For the meeting", the chosen one
  "Meeting camera"). Pure: `MeetingCameraRules` (`eligible`, `resolve`, `sentence`, `notice`, `drawsArrangement`).
  Zoom gets that arrangement through the existing camera-only channel: `ChannelCompositor.setArrangement` makes it draw
  with `ShotDrawing` from Camera 1's raw camera and Camera 2's frames (`offerCamera2`, relayed by `Camera2Relay`) at
  1280 x 720 (`MeetingCameraRules.size`; Zoom's sender scales to what it negotiated), at most 30 a second and only when
  a picture is new. Camera 2 is opened for the meeting while the arrangement names it (`syncCamera2`, with
  `Camera2Rules.needsCamera2`'s program need). Falls back to **Camera 1 alone** (the plain camera path) when: Camera 2 is
  None, unplugged, taken by Camera 1 or has no frame for 1.5 s; or the saved shot was deleted or gained a screen box.
  One line says it, once per change, in the log and a toast in a meeting ("Camera 2 is off, so everyone sees Camera 1
  alone."), and stays under the Meeting camera row while it holds. Camera 2 coming back or a Continuity iPhone
  reconnecting returns to the arrangement (device connect and disconnect notifications call `syncCamera2`). The row is
  hidden with one camera only (no Camera 2 and nothing chosen), never greyed. Home's Camera pop-out has Camera 1 (the
  existing list; picking the device that is Camera 2 empties Camera 2 and says so), Camera 2 (menu, None default) and
  Meeting camera (menu). Home's Meeting preview (R25.2) shows the arrangement: Camera 1 live, Camera 2 a labelled
  card (no second live capture in Home), shrunk into the small camera area while sharing. CPU: one line in the log
  after 120 pictures with the average draw time (`Meeting camera: 2 cameras drawn at 1280x720, ...`); **not measured
  on a live meeting yet**. The recording and Zoom's share are untouched. Status: built, tested (`MeetingCameraRulesTests`,
  `PreviewModeRulesTests`); not tried live.

- R36.3. **Record mode has the Studio** (a take with no meeting still records the program, R34.7). Pure:
  `RecordModeRules`. (a) The starting shot (Settings > Studio) applies to a Record take, limited to the shots that mean
  something with nobody else there: My stage and Share + camera; Active speaker and Everyone become My stage
  (`startingShot(_:recordMode:)`; the saved choice is not changed). (b) The panel offers My stage; with a screen shared,
  "Camera 1" and "Screen + Camera 1" (your own screen is the share, `currentShare`); Camera 2's shots while a Camera 2 is
  chosen; and custom or edited designs whose picture boxes are all roles that exist with no meeting
  (`ShotDesign.isForRecordMode`: My stage, Camera 1, Camera 2; overlay boxes are ignored). One camera only: no Camera 2
  shots. Keys and the rest are the panel's own. (c) The panel opens during a take as the floating panel: from Home's
  new Record-mode **Studio** tile (before the take: the starting-shot pop-out, `HomeRecordPanel(recordMode:)`; once the
  take's picture is up: the panel), from the Record bar's Share menu ("Studio", like the meeting Bar's), and by the
  Studio shortcut (`ShotsShortcutRules.target(meetingLive:recordTakeUp:)`). Cut, Fade, Next, Back and the keys work.
  (d) Overlays are hidden: no chat or reactions are drawn (`RecordModeRules.overlays`; the saved choices are kept for
  meetings); the panel has no "On the recording" section, no Auto, no gear. (e) The recording uses the program as meetings
  do. (f) Home's Record view previews the Recording only (`PreviewModeRules.mode(recordMode:)`; the switch is a plain
  label), with no chat marks and the fitting starting shot. Trivial states: no screen permission (My stage is the camera;
  the screen shots show their cards), Camera 2 unplugged mid-take (its box drops out, R33.2), no camera (My stage falls back
  as before). Status: built, tested (`RecordModeRulesTests`, `PreviewModeRulesTests`); not tried live.

### R39. Phone over wifi (owner, 2026-12-13)

A phone with no app becomes Camera 2: the Mac serves a page on the local wifi, the phone's browser sends compressed
video over a secure WebSocket, and the Mac decodes it and feeds `ProgramCompositor.offerCamera2`, the exact path a local
Camera 2 uses. Every R34 rule still holds: recording only, never a Stage slot, never Zoom, never the director. The wire
contract (URLs, messages, frame header) is `.context/wificam/PROTOCOL.md`; the phone's page is `App/WifiCam/Web/`.

- R39.1. **A connected phone is one more camera source** (fitted into R36.1/R38 on merge, 2026-12-13). A reserved id
  (`Camera2Rules.wifiPhoneUID`, "greenroom.wifi-phone") and kind `phoneOverWiFi` with a `CameraSourceProvider`
  (`WifiPhoneProvider`): while a phone is connected, Settings > Studio's Cameras row has one more card named
  `WifiCamWire.cardName` (the phone's model: "iPhone (Wi-Fi)", "Phone (Wi-Fi)" when unknown; never the Mac user's name, 2026-12-18), no live thumbnail (the symbol), and Home's second-camera picker lists it.
  Not connected, no card. **Superseded by R42.2:** a phone can be the main camera too (it was a second camera only here);
  right-click offers "Disconnect" (drops the phone) beside "Make main" and "Stop using". The saved second-camera choice is kept while the phone is away
  (`effectiveUID(wifiConnected:)` is nil, so a look that needs it says "Needs a second camera" and the meeting camera falls
  back per R36.2); it counts again when the phone reconnects. Going while it is the second camera: one line
  (`WifiCamRules.lostLine`, log and the Home pop-out notice). Its pictures take the same relay as a Mac camera
  (`Camera2Relay`: the program and the meeting camera). One phone at a time: a second phone that connects replaces the
  first (one card, the new name). **Superseded by R47:** devices are remembered, listed from pairing on with their state, and a sender is not taken over. Status: built, tested (pure parts); not tried with a phone.
- R39.2. The address: the Mac's LAN IPv4 (`WifiCamWire.chooseLANAddress`: en0 first, then other en*, never loopback,
  link-local or tunnels), plain HTTP on 8742 and HTTPS on 8743 (any free port if taken), the QR code encodes
  `http://<ip>:<http>/?k=<token>&s=<https>`. The token is 32 random bytes, base64url, compared in constant time, replaced
  by "New code" (which drops the phone), kept until then. The address follows a network change (NWPathMonitor). Status:
  built, tested (pure parts); the network side was exercised with a script over loopback, not with a phone.
- R39.3. **Moved by R42.1: the "+ Add a phone" row now ends the camera list on Settings > Devices > Camera, not Settings > Studio.** A last list row, "+ Add a phone" (Brand.link), opens a sheet: the QR code
  (CoreImage, redrawn at whole pixels, about 180 pt, black on white so it scans in dark mode), the address in words, a status
  line ("Waiting for a phone...", "Connected: iPhone · 1920x1080 · 30 fps", "Phone stopped sending", or the reason the
  server could not start), a "New code" button, and "Phone and Mac must be on the same wifi. The phone shows a warning
  the first time: tap Show Details, then visit the website." The sheet closes by itself when a phone connects (its row
  appears). Status: built; not looked at live.
- R39.4. (**R47.3 adds: and while any device is paired.**) The server listens (`WifiCamRules.shouldListen`) while the phone is the saved second camera or the saved main camera (R42.2; from launch, so a
  dropped phone can come back), while the "Add a phone" sheet is open, and while a phone is connected; otherwise it stops and
  lets go of the last picture. Network.framework `NWListener`s (HTTP; TLS for HTTPS and the socket). The HTTP request reader and the RFC 6455
  server (handshake, masked frames, 16/64-bit lengths, fragments, ping/pong, close, 8 MB cap) are hand-written pure files
  (`WifiCamHTTP`, `WebSocketFraming`), tested including the RFC's example key. One phone at a time: a second valid
  connection replaces the first (close 4000); silence for 10 s drops it. Status: built, tested; socket handshake and a
  70 KB frame checked over loopback.
- R39.5. Messages as in the contract: hello and config in, binary frames with the 9-byte header (`WifiCamWire.parseFrameHeader`),
  welcome, keyframe and inUse out. Status: built, tested.
- R39.6. Decoding (`WifiCamDecoder`, its own serial queue, never the Stage's): H.264 through a `VTDecompressionSession`
  made from the avcC record (`WifiCamWire.parseAVCC`), 32BGRA, IOSurface-backed; no decoding until a key frame; a decode
  error, a new config or a backlog (more than 6 waiting) rebuilds and sends `{"type":"keyframe"}` (at most once a second).
  JPEG (kind 3) through ImageIO into a BGRA buffer. Frames are decoded whenever a phone is connected and offered only
  while a program exists. Status: built; real x264 High-profile frames decoded in a script (30 of 30); a phone's own
  encoder output untested.
- R39.7. `{"type":"inUse","on":...}` follows `Camera2Rules.needsCamera2` (and is false when the program ends). Best effort.
  Status: built.
- R39.8. The picture stops counting after `staleAfter` (R34.4) when the phone stops, so a drop shows as "no Camera 2".
  The status line says "Phone stopped sending" when no picture arrived for 2 s. Status: built.
- R39.9. TLS identity: a self-signed certificate ("Greenroom on this Mac", SAN localhost, 127.0.0.1 and the LAN IP at the
  time), made once with `/usr/bin/openssl` (LibreSSL ships with macOS, so no new package), kept as a .p12 in Application
  Support/Greenroom, its random password in the Keychain through `SecretStore`. Imported to memory on macOS 15+; on 14 into
  a keychain file of its own (not tried). The phone warns once. Status: built; memory-only import and a TLS handshake
  checked on this Mac.
- R39.10. `NSLocalNetworkUsageDescription` is in Info.plist. Log lines start "Wifi camera:" in the session log.
- Not done: Bonjour, a second phone, audio from the phone, a certificate that follows the IP.

### R40. Follow the speaker (owner, 2026-12-13)

*Superseded by R59 (Follow me on stage): the second-camera-box option is gone, the framing maths and `CameraFollower` live on, now per camera in the camera picture. R40.3's "frame everybody who fits" changed to one followed person (R59.6).*

An iPhone's back camera points at a stage from the audience; with this on, Camera 2's picture is live-cropped around
the person on stage and follows them as they walk: steady, not too tight, not too wide, no hunting. Works on any frame
given to `ProgramCompositor.offerCamera2`, whichever source made it.

- R40.1. (Superseded by R48.2: a second-camera box always follows; no option.) A per-box option, not a global switch: on a second-camera box in the look editor (Settings > Studio > a look),
  "Follow the speaker" with the line "Crops this picture to the person on stage and follows them as they move."
  (`ShotBox.followSpeaker`, nil when off so saved looks are unchanged; `ShotEditorRules.showsFollowSpeaker`). Only a box with
  it on draws the crop (`ResolvedBox.followsSpeaker`); the detector runs only while a second camera is in use and some look has
  such a box (`ShotLibrary.hasFollowingSecondCamera`). Not applied to the meeting camera's own drawing. Pom's first cut was a
  global `followSpeaker` setting under the Camera 2 picker; it never shipped and is gone. Status: built; not tried live.
- R40.2. Detection: Vision `VNDetectHumanRectanglesRequest` (`upperBodyOnly = false`; a face rectangle stands in for a
  body when none is found) on a copy of the frame about 640 px wide, at most every 0.11 s, on `CameraFollower`'s own
  serial queue, dropping frames while busy. Never on the main thread or the Stage's render queue. Runs only while the
  setting is on and Camera 2 frames arrive. Status: built; not tried live.
- R40.3. Framing rules: pure and Foundation-only (`FollowFramingRules.swift`, `FollowFraming`), tested first
  (`FollowFramingRulesTests`). Rectangles are normalized, top-left origin (Vision's bottom-left is flipped). Constants:
  full height fills 70% of the crop height, headroom 10%, a person is at most 85% of the crop width; widest crop is the
  whole frame (or the output aspect's largest crop), tightest is widest / 2.5 and never under 720 source pixels tall;
  detections under 3% of the frame height or confidence 0.3 are ignored; detections are smoothed (0.25 s); dead zone
  8% of the crop for the centre, 10% for the size; pan eases over about 0.7 s, zoom 1.2 s (critically damped spring,
  no overshoot, at most one frame width a second); lost for 2 s holds, then eases out over 1.5 s, and found again eases
  back in. Several people: all of them when they fit the widest crop, else the biggest, kept until another is 1.3x
  bigger for 1.5 s. The output aspect is a parameter (16:9). The crop keeps it exactly and shifts, never shrinks, at the
  edges. Not done: lead room in the direction of motion. Status: built, tested.
- R40.4. The crop is kept by `CameraFollower`, which `ProgramCompositor` owns beside the newest Camera 2 frame, and is handed to
  drawing as `Inputs.camera2Crop`; `ShotDrawing` cuts the Camera 2 image to it (a Core Image crop, no pixel copy) before the
  usual fit. The spring is stepped with the real clock each time a picture is made, so motion is smooth at the drawing
  rate. Off: the whole frame, as before. Status: built; not tried live.
- R40.5. The program and the Studio panel's and the editor's previews share that drawing path, so they agree. The main
  camera, the Stage and what Zoom gets are untouched. Status: built.
- R40.6. In Debug builds only, a log line every 5 s: "Follow: subject=N crop=... zoom=...x detections/s=...". Status: built.

## Zoom dependencies (2026-12-11)

What waits on Zoom, and what does not. Owner decision: build everything now; sign-in and
cross-account joining come later.

- **Waits on the Marketplace review** (resubmitted 2026-12-11, In review): Sign in with Zoom for
  other accounts, and joining meetings on another Zoom account (R16.6, R17.5; live test gave
  error 63, UnableToJoinExternalMeeting).
- **Separate from that review:** the session log says "Raw video licence: no (NoLicense = 21)" at
  every sign-in. If Zoom refuses raw video, other people's cameras and the share never arrive
  (P2 feed), so drawn shots show name cards and the per-person files have no picture. Voices and
  the owner's own picture are unaffected. First live check: host a meeting, Debug → People Video
  Probe. If refused, the owner decides whether to ask Zoom to enable raw data.
- **Not affected:** hosting your own meetings, My stage, voices, chat, R11 and R18, joining
  meetings on your own account.

### R32. Speaker view's strip is one row (owner, live, 2026-12-13)
- R32.1. With someone else sharing, the strip above the share is one contiguous row: the other people's tiles then yours, each a standard tile gap (4) apart, all the same height, the whole row centred over the stage. You are never pinned to the strip's far end. Pure rule `MeetingVideoLayout.stripWithSelf`; the grid host is the full strip width and `reservedRight(.speaker)` keeps one tile's room for you, so what fits is unchanged. Hide self view drops your tile and the others stay centred. With nobody else, you are the corner preview as before. Your screen's own-share tile is an ordinary roster entry in the row.
- Cause: the others were centred in a grid host cut short by your tile's width while your preview was pinned to the area's right edge, so with two people they sat far apart.
- R32.2. The Studio panel offers only shots that would look different right now (owner, live, 2026-12-13). Each candidate has a content signature (My stage with no share = your camera full = your own person tile; Share + X = the share plus X's camera, or the share alone when X's camera is off; Everyone = the set of people; Side by side = the unordered pair, so it equals Everyone when the two are the whole meeting). A tile whose signature equals one already kept is dropped; priority Active speaker (never dropped), Everyone, My stage, shares, people, Side by side. So: not sharing hides your own person tile; alone and not sharing is only My stage; a share-alone tile is named by the share ("Ana's screen", "Your screen"). Keys 1 to 3 stay pinned; the rest number after them in order. If the program is on a hidden shot, its kept twin is marked live. Pure: `ShotTileRules.tiles`; tests ShotTileRulesTests.
- R32.3. A Share + X tile shows X's face (owner, live, 2026-12-13). The corner camera is the program's own rectangle (`DirectorRules.cornerCameraRect`, margin 48 of 1920 on both sides, was 32, so it sits fully inside the frame and clear of the tile's rounded corner), scaled to the tile (`ShotTileRules.cornerCamera`); in the program and previews it is a rounded picture with a thin light frame (`ShotDrawing.framed`) so it reads apart from the share's own content (a Zoom self-view inside the share is share content, not ours). The tile's name label sits on the side away from the corner camera and is capped so it never reaches under it (`labelOnLeading`, `labelMaxWidth`); a small name chip sits on the camera in the preview tile only (`ShotTile.cameraName`, nil when X's camera is off). The recording itself got the margin and frame, no name chip.
- R32.4. The camera name chip on a Share + X tile is sized by its own text, not by the small camera rectangle, so a short name ("Cy T") fits whole; a long one truncates with an ellipsis, and the full name is the chip's tooltip (owner, 2026-12-13). The chip hangs from the camera's edge that faces the tile's middle (`ShotTileRules.cameraChip`), so it stays inside the tile. Tests ShotTileRulesTests.
Status: built 2026-12-13; test: MeetingViewRulesTests.testSpeakerStrip*, MeetingWindowLayoutTests.

### R33. The shot editor: shots made of roles (owner, 2026-12-13)

Owner: a visual editor for the recording's shots. **Roles only**: a shot refers to roles, never to specific people, so every shot works in any meeting. Glossary: shot, role, shot design.

- R33.1. A **shot design** (`ShotDesign`, pure, `App/Stage/ShotDesign.swift`): id, name, boxes (unit coordinates on a 16:9 canvas, back to front = the z-order), a background (a colour token from DESIGN.md's neutrals, or a blurred copy of the share; an image later) and `locked` for built-ins. A **box** (`ShotBox`) has a role and a rectangle, a corner rounding (0 to 1 of half the shorter side), a border, a fit (Fill covers the box, Fit shows the whole picture) and a name chip. Roles: `me` (my camera, with my camera look), `activeSpeaker`, `secondSpeaker` (the most recent other speaker who has a camera), `sharer` (the camera of whoever is sharing, me included), `share` (the shared screen, theirs, else mine), `myScreen` (shown as "My stage": the Stage picture), `everyoneGrid` (the people grid in the box, R13.1 cells), `chat`, `reactions`. A box that is off the canvas is clamped back on; the smallest box is 6% of the canvas.
- R33.2. **When a role is empty** (nobody sharing, no second speaker, camera off, chat or reactions overlay off): its box is not drawn. If every PICTURE box is empty the shot is My stage (Chat and Reactions boxes never count; they still draw on top). Deterministic, pure: `ShotDesignRules.resolve`. **Built-ins** (Active speaker, Everyone, My stage, Share + camera, Side by side) are designs with `locked = true`: editing one saves an edited copy that replaces it in the list (`ShotLibrary`; "Reset to default" removes the copy); they cannot be deleted. Keys 1 Active speaker, 2 Everyone, 3 My stage stay pinned (R30.5); the edited copy of one of them replaces its tile and keeps its key. Custom shots, and edited Share + camera and Side by side, get tiles after the three pinned ones and number from 4 in their saved order (click only past 9); the people tiles then follow. R32.2's dedupe applies to them: a design's content signature is made from its resolved boxes, so two designs that draw the same right now are one tile, and a design that resolves to only My stage is My stage's tile.
- R33.3. **Saved** in `SavedSettings.shotDesigns` (Codable JSON, only custom shots and edited built-ins), travels in the settings file (`SettingsTransfer.shotDesigns`; a file without it leaves this Mac's shots alone). A file from an older build, or data that does not decode, gives the built-ins only.
- R33.4. **Drawing**: `ShotDrawing` draws a design (`Shot.design`) for the program (recording) and for every preview from the same code, so what is designed is what records: background, boxes back to front, fill or fit, rounded clip, thin light border, a name chip (the overlay plate look), and the people grid inside its box. Chat and Reactions boxes give `OverlayDrawing` the area to draw in (`OverlayRegions`), clipped to it; a design with no such box leaves the overlay in its settings corner as on every other shot. **Decision: the built-in shots stay on their existing drawing path** (no regression risk to the person-specific shots); only designs, custom or edited, go through the new path. Deleting the shot that is on air cuts the program to My stage and logs it (`CoordinatorController.deleteShotDesign`).
- R33.5. **Save applies a change**: the editor edits a DRAFT. The Studio panel and the recording use the saved design only, so no half-edited frame is recorded. Saving a design that is live gives the program the saved design (a cut, with the usual fade). The card of the shot on air says "Live on the recording"; a built-in with an edited copy says "Edited".
- R33.6. **Settings > Studio > Shots** (`ShotEditorView`, `ShotEditorCanvas`): a strip of shot cards (the workspace editor's `LayoutCard`) with "New shot"; a name field, Duplicate, Delete (custom only), Reset to default (edited built-ins), Revert and Save (Command-S); the key line under the name. The Studio panel (side, floating, popped) has an "Edit shots..." link (Brand.link) that opens Settings > Studio and selects the shot on air. Switching cards discards unsaved changes.
- R33.7. (Inspector, layer buttons, background and per-box styling superseded by R48.) **The canvas**: add a box from the "+ Add box" menu of roles; drag to move, resize from the eight handles (the workspace canvas's handles and drag gestures), snapping to the canvas edges and centre and to the other boxes' edges and centres (8 pt, with guides; pure `ShotEditorRules.snapMove/snapResize`); select by click, Backspace deletes, arrows nudge (Shift: ten steps), Escape deselects; bring to front / forward / back / to back. The inspector shows, for a selected box, its role, rounding, border, fit and name chip (each only where the role has it; the dependent ones fold away, never grey), and for the canvas the background (colour swatches fold away with Blurred share). Without a meeting each box is a labelled role card in the neutral tokens (sample, never a real picture); in a live meeting the canvas shows the real shot, drawn by the program's own drawing at the preview rate (5 a second, 480x270, `ShotEditorLive`), with empty roles drawn dashed and labelled. A design with no box cannot be saved (Save off, a hint says to add a box).
- Not done: image backgrounds; the animated chat sample of R25.6 inside Chat and Reactions boxes (they are labelled cards without a meeting).
- Tests: `ShotDesignTests`, `ShotEditorRulesTests`. Render: `scripts/render/shot-editor.sh` (sample data, light and dark).

Status (2026-12-13, P25): built, check.sh green; renders in `.context/shot-editor/`; **not tried live** (the live canvas, the program drawing a design from real frames, the scroll to the Shots section from the panel link).

### R35. The Studio panel is a switcher (owner, 2026-12-13, "A: Switcher")

(**Layout superseded by R53**: the panel is a list; the switcher rules below stand.)

Replaces the R20 layout and the click-to-cut rule (R20.3), R20.4 (hover enlarge), R20.8 (the "is sharing" button) and the keys of R22.2 (Return and Delete moderated chat; moderation was removed with R22, 2026-12-15). Goal: someone who has never used a vision mixer directs a recording on the first try and never cuts to the wrong thing by accident. One view in all three hosts (Meeting window column, popped-out window, the Bar's floating panel). Pure rules: `SwitcherRules` (`App/UI/RecordingPanel/`), tests `SwitcherRulesTests`. Brief: `.context/studio-panel-ux.md`.

- R35.1. Header: "Studio" (floating only; the side column has its native title), the timer (red dot and 12:04 while recording, amber "Paused 12:04" frozen when paused, "Not recording" otherwise), a "?" key-map button, the gear (chat moderation, Fades), close (floating) and the native Pop out.
- R35.2. Two 16:9 monitors side by side, **Next** (green label; "Click a shot to line it up" until something is queued) and **Recording** (exactly what records, overlays included). Not recording: the label reads "Recording starts on" and nothing is red. Under 380 pt wide they stack, Recording on top. Cuts work with nothing recording (they choose the starting shot).
- R35.3. Click a tile lines it up in Next; clicking the tile already in Next un-queues it; clicking the live tile does nothing; double-click cuts straight to it. Keys: 1-9 line up, Shift+1-9 hot cut, Return cuts Next, F fades Next, B or Delete goes back to the previous shot (a hot cut; up to 8 cuts, shots no longer offered are skipped), S lines up the sharer (again: cut), A Auto, ? key map (Esc closes it). Keys work in all three hosts, never while a text field has focus (the side/popped monitor checks the field editor; the gear popover is its own window), and a key that would do nothing is not taken. Cut Return with nothing in Next does nothing.
- R35.4. **Cut** is instant (the very next frame is the new shot). **Fade** is a 0.5 s cross-fade of two whole pictures (`ProgramCompositor.setShot(fadeSeconds:)`, `ShotFade.mix(duration:)`); it already was a Core Image blend of two pictures, so it costs the same as the old 0.3 s fade, only for half a second; no dip was needed. The recording never holds a half-drawn frame: each frame is a complete picture of the old shot, the new shot, or a mix of both. A change during a fade restarts from the new target (the old target pops in; not tried live). Cuts from the switcher only happen with the panel open, where the people feed and the layer feed are already running, so a cut shot's sources are warm. The Fades switch now governs only Active speaker's own change of person (0.3 s), labelled "Fade between speakers"; every other automatic change (share ended, saved design, starting shot) keeps the 0.3 s fade unless that switch is off. The button and every hint in the panel say **Stage this** instead of Cut (owner, 2026-12-24); the code keeps `cut`.
- R35.5. **Auto** (off by default, R12.2) follows the active speaker: turning it on fades to Active speaker. A manual cut to a shot that does not follow the speaker pauses it, showing "Auto paused . Resume" (Resume fades back). Auto never resumes by itself with time: no automatic surprises. It is on again when the recording lands on Active speaker by any route (a manual cut to it, the share-ended cut-back). Decision: the brief's "never fights a manual choice for 10 seconds" is met by the stronger rule that a pause lasts until the owner resumes; no timer exists.
- R35.6. **Someone starts sharing** (another person; the owner's own share is silent): their Share + camera shot is lined up in Next, never cut, under a green banner "Ana started sharing . Return to cut", gone after 8 s or when the share ends; clicking the banner cuts. If Next already holds something else it is not replaced; the banner then says "S to line it up". Fires on a change from no sharer to a sharer, so a panel opened mid-share lines it up once.
- R35.7. **A live share that ends** (R30.8 cuts back) says so in one line for 8 s: "Ana stopped sharing . back to Active speaker" (the name is kept from while the share ran; without it, "The share ended . back to ...").
- R35.8. Feedback: the Recording monitor flashes a 150 ms ring on a cut; rings move between tiles with a spring (matched geometry); tiles fade and slide in and out; hover lifts a tile and shows the pencil; the Studio toolbar icon carries a red tally dot while a take rolls (not paused). Reduce Motion: no flash, spring, slide or lift (opacity changes only). Rings and labels follow state at once (the controller refreshes after every action); only previews lag (5 fps).
- R35.9. **The lined-up shot loses its source** (checked each refresh): the person left, their camera went off after it was lined up, the share ended, or no tile offers it any more: Next clears with a one-line reason for 8 s ("Ben left . Next cleared"). A shot that R32.2 hides because another tile looks the same stays lined up and the twin tile lights. If the lined-up shot goes on air some other way, Next clears quietly. The shot list changing (people joining, tiles reordering) leaves Next alone: it is held by shot, not by key.
- R35.10. A meeting's switcher state (Next, history, Auto, notices) is cleared with the program (`tearDownProgram`).
- R35.11. Words and colours: Recording label red only while recording, amber "Paused" (`Brand.net`, text `Brand.netText`), neutral otherwise. The live tile ring and tag: red "REC", amber "Paused", neutral "Starts here". The queued tile: green ring and "NEXT". Cut is `Brand.labelFill` with a white label, disabled and grey with nothing queued. No lime text.
- R35.12. VoiceOver: a tile reads "Shot 4, Ana's screen plus Ana, recording now" (or "lined up next"), with actions Cut to this shot and Edit shot; the Cut button reads "Cut to Active speaker"; the monitors, Auto (a toggle), Resume, and the section are labelled; a new notice is announced.
- R35.13. Layout: the side column is 400 pt (was 320; `SidePanelRules.columnWidth`; not drag-resizable yet); two grid columns, three in a window wider than 560; "On the recording" moves to a column on the right of a window wider than 900. Monitors and the transport stay put; the shots scroll; the section is pinned under them. The floating panel is 440 x 780, capped to the screen's visible height (R30.17), the shots giving way first (one row minimum).
- R35.14. **On the recording**: a section that folds (remembered, `studio.onRecordingOpen`, not part of the settings file) with the chips Chat (Off / Chat window / Live comments), Reactions, and a Settings link. Overlays off: one line "Nothing is added to the recording". Chat on: the queue ("Chat . 2 waiting", Show all, rows with Show and Skip sliding in at the bottom, at most 3, "and N more waiting"), "Nothing waiting" when empty, shown messages with Hide (at most 2), the held-by-the-filter line. Collapsed it shows the waiting count. The toolbar button still shows the count (R30.6).
- R35.15. Hover pencil "Edit shot" on every tile opens Settings > Studio > Shots on that shot (R33.6); "Edit shots..." stays in the shots header.
- Not done: dragging the side column's width; a real-time test of the double-click timing, the key handling and the spring in a live Meeting window.

Status (2026-12-13, P27): built, check.sh green; renders `.context/studio-panel/` (`scripts/render/recording-panel.sh`); **not tried live** (keys in the three hosts, double-click, the fade on real frames, CPU).

### R37. Fewer recording settings (owner, 2026-12-13)

Settings > Devices > Recording had too many rows. It keeps **Include the meeting's audio**, **Save each person's voice separately** and **Countdown before recording**.

- R37.1. Removed as rows; the feature runs at a fixed value: *Keep the last 5 minutes clippable* (always on; the clip shortcuts keep working), *Save the chat* (always on; also gone from Home's Mic pop-out), *Save layers for editing* (always off, about 3 GB an hour). `CoordinatorController.clipBufferEnabled`, `saveChatWithRecording` and `saveLayersForEditing` are now constants. The old saved keys stay in `SavedSettings` and are never read or deleted; they are `excluded` in `SettingsCatalog` and no longer in the settings file (an old file that names them still imports; the values are ignored).
- R37.2. The "Zoom recording" group (Record to computer files, Play voice prompt for) is no longer shown in Settings. The Zoom account's own setting is untouched; Greenroom never changes it. The view and rules stay in the code.
- R37.3. **Record automatically with the meeting**, with its caption ("Turns off each time Greenroom opens."), moved to Settings > Studio, in "Recording studio" under the starting shot. It is the same `autoRecordOnStart` as Home's Recording pop-out switch (one source of truth).
- R37.4. **Record the Mac's sound** is shelved (docs/specs/shelved.md): its row shows only in DEBUG builds (`#if DEBUG`), never in release.
- R37.5. Layers off is safe: the editor's "Edit from layers" reads the take's own `layers` folder, so a take without one gets the plain "no layers" line; takes recorded earlier with layers still open as before. Nothing else reads the setting; only `recorder.recordsLayers` does.
- Status (2026-12-13, P29): built, check.sh green; renders `.context/settings-trim/`.

### R38. Settings > Studio is one calm page (owner, 2026-12-13)

Owner: "the entire studio setup interface in settings should be rethought. It's a horrible user experience. Why camera 1
and 2 and all, too many options." Chosen: ONE CALM PAGE; mockup `d1.png`. **Supersedes the UI parts of R24 (the old
Recording studio section, the chat position row, the separate reactions toggle, the shot-keys line, the starting-shot
picker), R33.6 (the strip editor inline in Settings) and R36 (the Camera 2 and Meeting camera rows).** Their behaviour
stays; only where and how it is set changes. Pure: `StudioPageRules` (`CameraCardRules`, `LookGalleryRules`,
`StartingLookRules`, `StudioPageWords`), tests `StudioPageRulesTests`.

- R38.1. **Words.** The UI says **look** where it said shot (Studio panel, Home, the editor, keys help, toasts), **main
  camera** and **second camera** (or the device's own name) where it said Camera 1 and Camera 2, **the meeting sees** where it
  said Meeting camera. Swift types and saved ids keep their names (`Shot`, `ShotDesign`, `camera1`, `camera2UID`, `meetingCameraDesignID`).
  Built-in look names: "Me + Camera 2" is now "Two cameras", "Camera 2" is "Second camera". The role titles are "Main camera" and "Second camera".
- R38.2. **Cameras.** (**The list now lives in Settings > Devices > Camera, R42.1; Settings > Studio no longer has it.**) A compact list, no previews (owner, 2026-12-13: no camera is opened by this page): one row per connected camera, an SF Symbol for its kind, its device name, and at the right a capsule or a link. "+ Add a phone" (R39.3) is the last row. Each camera is named by its device. Up to two are in use: the main camera (slot 1, the one the meeting sees by default; badge
  "Main", or "In use" when only one camera is connected) and the second camera (slot 2, badge "In use"). A row not in
  use shows "Use": it takes the free slot; with two in use it asks (a small popover listing the two) which to replace;
  replacing the main camera makes the new one the main camera. Right-click: "Make main" (on the second camera; the two swap),
  "Stop using". One line under: "Pick up to two. The meeting sees your main camera unless a look says otherwise." (not with
  one camera). No camera: "No camera connected." and no cards. A second camera that is unplugged loses its card; its slot counts
  as empty (R36.1), so the looks that use it say "Needs a second camera" and the meeting falls back to the main camera alone (R36.2).
- R38.3. **Looks.** A gallery of 16:9 look cards, a name under each, wrapping (the page scrolls with many). Badges:
  "Starts here" (exactly one: the saved starting look, else the starting shot of R24.1; a deleted starting look falls
  back to that, My stage by default) and "Meeting sees this" (at most one; camera-only looks only; none means the main
  camera alone). "+ New look" at the header's right. Click a card: the editor (R33) opens as a large sheet. Right-click:
  Start recordings here, Show this to the meeting (disabled with its reason for a look that is not camera-only), Duplicate,
  Rename (custom looks), Delete (custom only), Reset to default (edited built-ins). Looks that need what you do not have
  right now still show, with a dimmed note: "Needs a second camera"; in a live meeting with nobody else, "Needs someone else in the
  meeting". `SavedSettings.startingLookID` ("" = the starting shot) holds a custom or other look as the starting look;
  an unedited built-in that has a starting shot keeps using `startingShot`. A Record take starts on My stage when the look needs people (R36.3).
- R38.4. **On the recording.** One card, two rows: "Chat and reactions" (segmented Off / Comments / Window, with a "Moderate..." link, REMOVED 2026-12-15 with R22) and "Start recording
  with the meeting" with "Turns off each time Greenroom opens." Reactions follow the chat choice: Off hides both, Comments and Window show both
  (R24.8's one switch, now the segments; **superseded by R44.6**: two independent switches). The chat's corner is set in the editor, on the Chat box.
- R38.5. (Superseded by R48.2: the editor has no camera look; scenes are for the recording only and the camera settings are built elsewhere.) **The editor gains the camera look.** Selecting a main-camera box shows its shape (Rectangle, Rounded, Circle, Cutout), background, removal and
  mirror, the saved camera look of R18.10 (one setting for every look, applied to the recording per R29). The old
  "Your camera in the recording" group is gone from the page.
- R38.6. **Removed from the page:** the Camera 2 and Meeting camera rows, "Your camera in the recording", the chat position row, the
  separate reactions toggle, the keys line (the keys are on the look tiles and in the Studio panel), the starting-shot picker, the inline editor strip.
- R38.7. **Home is consistent.** The Camera pop-out names cameras by device (main camera, second camera), and "The meeting sees" is one
  compact row: the main camera, or a look. The Recording pop-out says "Starts here" on its tile.
- R38.8. **Trivial states.** One camera: one card, no "pick up to two". No camera: one line. Second camera unplugged: card gone,
  looks say so, the meeting falls back. The starting look deleted: falls back to My stage. "Meeting sees this" look loses its second camera:
  the badge stays, its card says "Needs a second camera", the meeting shows the main camera alone with R36.2's one line. Many looks: the gallery wraps.
  A live meeting: the page stays editable; the editor's Save follows R33.5. Previews open only while the tab is visible.
- R38.9. **One dock tile name.** Home's dock tile is **Studio** in meeting mode (was Recording) and in Record mode, with the same icon, header and accessibility label, matching Settings > Studio and the Studio panel. Green fill still means "start recording with the meeting" in meeting mode; Record mode has no such state, so no fill. Tests `StudioStartRulesTests`.
- Status: see P30. **R38.2 (Cameras), R38.3 (the gallery and its sheet), R38.4 (On the recording) and R38.6 are superseded by R41** (the page layout); the cameras move to Settings > Devices.

### R41. Settings > Studio works like Workspaces (owner, 2026-12-13)

Owner: "Looking at the Workspaces settings page, we have Arrange my windows on/off and a row of presets we choose from. Make the
Studio settings tab just like this: remove all those sections and set it up so we have multiple presets that we use during
the meeting with the numbered keys." **Supersedes R38's page layout.** Owner follow-up: the UI word is **scene** (was look)
and the switch is titled **Scenes**; the app-wide rename of the rest is a separate sweep. Pure: `StudioPageRules.swift`
(`SceneKeyRules`, `StudioSwitchRules`, `LookGalleryRules`), `ShotLibrary.order`, `ShotTileRules`; tests `StudioScenesTests`.

- R41.1. **Same shape and feel.** A grouped Form. Section header "At start" with "Reset to defaults..." (a confirm that states the
  cost: scenes removed, built-ins un-edited, order and the starting scene back to default; one undo restores the library) and a
  switch at the right titled "Scenes". The strip is Workspaces' own (`CardStrip`: scroll, edge fades, the chosen card kept in view; `LayoutCard`
  gained an optional key badge, caption colour and dim, Workspaces looks the same).
- R41.2. **The switch** (`SavedSettings.studioOn`, key `studio.enabled`, default On). On: the studio mixes the recording from
  the scenes and the Studio panel's number keys switch scenes. Off: no studio. `CoordinatorController.setShot` turns every cut into
  My stage (`StudioSwitchRules.effective`), `startingShotNow` is My stage, turning it Off mid-meeting cuts to My stage once, the
  panel lists no tiles (so no keys) and says "Scenes are off. The recording is just My stage...", and Home's Studio tile reads
  "Studio off" and its pop-out drops the starting-scene choice. Turning it On mid-meeting leaves the picture as it is (no jump). The
  switch is changeable in a live meeting (both directions are safe: an immediate cut to My stage, or no change). With Off the strip and editor
  fold away (animated) and one caption says what Off means. Zoom is unaffected (it always gets the plain camera and a separate share, R29).
  Not honoured: the automatic Auto-follow-the-speaker director is part of the panel and is simply idle (no tiles) while Off.
- R41.3. **The strip.** One card per scene (built-ins and custom) in the saved order (`ShotLibrary.order`, key `lookOrder`; empty is
  the current order, so nobody migrates; new scenes join the end), each with its picture (`LookSamplePicture`) and a number key badge 1 to 9
  (none after the ninth). The selected card is the scene recordings start on (`StartingLookRules`, `startingLookID`; a deleted one falls
  back to the starting shot, My stage by default). Click selects. Last card "+ New scene" (a custom scene with one main-camera box, saved
  at once and selected). Right-click: Show this to the meeting (disabled with its reason), Duplicate, Rename (custom; double-click
  the name also renames), Delete (custom), Reset to default (edited built-in), Move left, Move right. Cards that need what you do not have show
  dimmed with a note ("Needs a second camera"); "Meeting sees this" shows under the card that is the meeting camera.
- R41.4. **The number keys follow the strip.** In the Studio panel keys 1 to 9 go to the scenes in the strip's order (`SceneKeyRules`;
  `ShotTileRules.numbered`; supersedes R30.5, whose three pinned keys stay only because the default strip starts Active speaker,
  Everyone, My stage). A scene's key picks its own tile; an unedited Share + camera picks the first Share + tile, an unedited Side by
  side the Side by side tile; a scene with no tile right now (second-camera scenes with no second camera, Share + camera with nothing shared)
  picks nothing and keeps its number. A scene hidden as a duplicate (R32.2) keeps its number: its key picks its kept twin
  (`ShotTile.extraKeys`). The automatic per-person tiles keep working by click and take only the keys left after the scenes (9 minus the number of scenes).
- R41.5. **The editor inline.** Below the strip, in its own section, the selected scene's editor (`ShotEditorView`, inline mode: no strip, no
  Save footer, no sheet). Edits save by themselves half a second after the last change (so a drag is never half-saved; R33.5's
  intent: the scene on the recording changes only on a settled, saved edit, through `replaceShotLibrary`), and each save, duplicate, delete, reset, move and
  rename is one Settings undo step (Edit > Undo), like Workspaces; undo also restores the picture on air. `shotEditorRequest` deep
  links now select that card. Chat and reactions style (Off / Comments / Window; the Moderate link is removed, R22) moved into the inspector of the Chat box.
- R41.6. **Removed from the page:** the Cameras list and "+ Add a phone" (they move to Settings > Devices, built elsewhere), the "On the recording"
  card, the gallery sheet. Kept: "Start recording with the meeting" in a last section "Recording" ("Turns off each time Greenroom opens.").
- R41.7. **Trivial states.** No custom scenes: seven built-ins and "+ New scene". A second-camera scene with no second camera: dimmed
  with its note, still numbered. The selected scene deleted: selection falls back (starting shot), and if it was on air the recording goes to
  My stage. A live meeting: the page stays editable and the switch stays changeable (see R41.2). More than nine: the rest have no key and a
  line in the editor says "Click only: past key 9". Off: strip and editor folded away.
- Status: see P34.

### R42. Cameras live in Settings > Devices; a phone is a normal camera (owner, 2026-12-13)

Owner: "Adding a phone should not be done through Studio. It should be done through Devices. I should be able to add a
device from there, like a device camera. Once I add it there, I should be able to use that camera even from the Home screen
pane as a normal camera as well." Pure: `PhoneCameraRules` (tests `PhoneCameraRulesTests`); `CameraCardRules` is reused.

- R42.1. **One camera list, in Settings > Devices > Camera** (`DevicesCameraSection`, plain-value `DevicesCameraContent`). One row
  per camera: a kind symbol, the device name, "Main" / "In use" or the "Use" link; right-click Make main / Stop using /
  Disconnect (a phone). The last row is "+ Add a phone" (Brand.link) and opens the QR pairing sheet (`PhonePairingSheet`, the
  R39.3 panel plus "One phone at a time"). The old camera cards of `CameraSwitchSection` are gone (one list, no duplicates);
  what still matters stays under the list: "Switch to the camera you are facing" (only with two cameras on this Mac; the gauge,
  delay and transition fold away when it is off). While it is on, right-click a Mac camera for "Add to / Leave out of the
  switching" and "Aim this camera" (the old per-card Aim and numbers). The Studio page has no cameras list any more (that
  page is rewritten elsewhere); `R38.2` and `R39.3` say so.
- R42.2. **A phone is a normal camera.** While connected it is one more entry of `LocalDeviceResolver.availableCameras()`
  (`PhoneCameraFeed.shared.phoneName`, last in the list), so Devices, Home, the Look summary and the Stage's choice of main
  camera all see it like a USB camera. It can be the main camera (slot 1), the second camera (slot 2) or neither
  (`CameraCardRules.use` no longer special-cases it; `WifiCamRules.canBeMainCamera` is always true). **How it feeds the Stage:**
  when it is the main camera the Stage's `syncCameras` makes a phone-backed `CutoutPublisher(phoneSlot:)` (no AVCaptureSession, no
  camera permission) instead of a device one, and registers it with `PhoneCameraFeed.setStageReceiver`; every decoded BGRA
  buffer from `WifiCamDecoder` goes `WifiCameraModel.offer` -> `PhoneCameraFeed.send` -> `CutoutPublisher.submit` (one picture at a
  time; a late one is dropped, never queued) -> the same `process` as a Mac camera (Vision cutout, blur, image background) ->
  `StageInputBoard.setCamera` -> the Stage's render. So Zoom (the plain camera), the recording and the looks (cutout, shapes,
  backgrounds, mirror) work on it. Orientation: the page sends the browser's rotation-correct, unmirrored picture, the same as an
  AVCapture frame, so the mirror setting applies downstream exactly as for a Mac camera; the size is whatever the phone sends (a
  portrait picture is fitted by the Stage as for any camera). **Staleness:** `StageInputBoard.snapshot()` drops the phone's
  picture once it is older than `PhoneCameraRules.staleAfter` (2 s), so the meeting shows no camera rather than a frozen frame.
  The route (`PhoneCameraRules.route`) sends pictures to the Stage while it is the main camera, to the second-camera relay
  (R39) while it is the second, nowhere otherwise; main wins. The server listens while the phone is the saved main camera, the
  saved second camera, the pairing sheet is open, or a phone is connected (`WifiCamRules.shouldListen(mainChoices:)`). The
  "inUse" message is on while the Stage films it as the main camera (`reportWifiCameraInUse`) or a second-camera look needs it.
  Choosing or leaving the phone as the main camera applies at once, even mid-meeting (`camera1Picked` re-applies the Stage's
  cameras); other cameras keep the old rule (a change waits for the next Start). Status: built, tested (pure parts); **not tried
  with a real phone** (the live H.264 path into the Stage, the Vision cutout on a phone picture, the mid-meeting swap).
- R42.3. **Home's Camera pop-out lists the paired phone** (`HomeView.refreshDevices` follows the phone connecting or going).
  Choosing it there makes it the main camera (same `cameraDirectorSettings` and `camera1Picked` as any camera); the second-camera
  list offers it too. One source of truth: the same slots, the same list.
- R42.4. **Trivial states.** (a) The phone goes while it is the main camera: it leaves the camera list, the main camera
  resolves to the next chosen camera that is there, else the Mac's own (`CameraSourceRules.effectiveCamera1`), the Stage is
  re-applied, and one line says it (log, the pop-out notice and, in a meeting, a toast; `PhoneCameraRules.lostMainLine`: "...
  disconnected. Using <camera> until it connects again."). The saved choice is kept: when the phone reconnects it is the main
  camera again, with one line (`backMainLine`). A phone that stops sending while still connected shows no picture after 2 s, and
  the server drops it after 10 s, which takes the same fall back. (b) The phone is the saved main camera and a meeting starts
  before it connects: the meeting starts on the fallback camera and the server is already listening (from launch); when the phone
  connects the Stage switches to it live. (c) No phone ever added: the list is just the Mac's cameras and "+ Add a phone". (d)
  Two phones: one at a time, a second takes over from the first; the sheet says so. (e) Both slots: impossible: picking the phone
  as main empties the second slot when it was the phone (`CameraSourceRules.pick`), `Camera2Rules.effectiveUID` never counts a
  phone that is the main camera, and the second-camera list leaves the main camera out.
- R42.6a. (R47: the camera id is per device, `greenroom.wifi-phone.<id>`; the single id below is the older one.)
- R42.5. This section replaces R39's "second camera only" lines (R36.1/R38.2/R39.1/R39.3 are annotated above).
- R42.6. **Home's Camera pop-out, simplified (owner, 2026-12-13: "the meeting sees two cameras does not make sense").** (a) The
  "The meeting sees" row is gone from Home: from Home's point of view the meeting sees the main camera. The look the meeting
  sees (`meetingCameraDesignID`, R36.2) is set only in Settings > Studio (the looks gallery's right-click "Show this to the
  meeting"); when one is saved, one quiet line shows under the lists, "The meeting sees: <look> . Change in Settings" (and R36.2's
  fallback sentence under it while it holds); with the plain main camera nothing shows. (b) The main camera list shows every
  camera, the chosen one too, with a check, and the paired phone; it shows up to six rows before it scrolls (an unstable sort could
  leave the built-in camera at the bottom, hidden by the four-row scroll; the list is now built-in first, then the order found).
  (c) The second camera is a list in the same style (a "None" row first, a check on the chosen one), never offering the main
  camera. (d) States: one camera only: no Second camera section and no facing switch; camera off: everything below the switch
  folds away; no phone paired: nothing about phones in the lists (pairing is in Settings > Devices). Pure:
  `PhoneCameraRules.mainRows/secondRows/showsSecondSection/meetingSeesLine/showsFacingSwitch`.
- Not done: Aim for a phone (it is not a device on this Mac), the phone as one of the cameras the facing switch cuts between,
  Bonjour, a second phone at once.
- R42.7. **Home's quick camera list** (owner, 2026-12-13): Desk View cameras are left out of Home's Camera pop-out (`PhoneCameraRules.quickList`) unless one is in use (so its tick is never lost); Settings > Devices still lists them. The main list ends with "+ Add a phone" while no phone is connected (`homeOffersAddPhone`); it closes the pop-out and opens the same pairing sheet as Devices over Home, which closes by itself when the phone connects. Tests `PhoneCameraRulesTests`.

### R45. Home's Camera pop-out: one camera, two cameras, or auto-switch (owner, 2026-12-13)

Owner: "Here the format is not nice. I told you to remove the desk views, and also rethink the layout. Either we send one
camera, or we send two cameras, or we use two cams and auto switch to the facing one and send one." Supersedes R42.6 and R42.7's
layout (the list rules stay). Pure: `CameraModeRules` (tests `CameraModeRulesTests`); drawing `HomeCameraModeContent`; adapter `HomeCameraPanel`.

- R45.1. One mode choice with three tiles: "One camera", "Two cameras", "Auto-switch", and one caption under it: "The meeting
  sees this camera." / "The meeting sees both, side by side." / "The meeting sees the camera you're facing." The old "The meeting
  sees: ... Change in Settings" line is gone.
- R45.2. **One camera**: one list of cameras, the main one checked; "+ Add a phone" last while no phone is connected (R42.7). **Desk View
  cameras are never listed** (fix: the saved switch list can hold every camera while auto-switch is off, and it used to count as "in use";
  now only the cameras the current mode really uses count, `CameraModeRules.inUse`), except one that is the current camera in use.
  More than five rows scroll.
- R45.3. **Two cameras**: "First" and "Second" pickers (menus), never the same camera in both (each omits the other's). Choosing the mode sets
  the meeting camera to the built-in "Two cameras" arrangement (R36.2; an arrangement chosen in Settings > Scenes is kept), picks a second
  camera for you when none is saved, and turns auto-switch off. Leaving the mode puts the meeting camera back to the plain main camera.
  The recording still follows Scenes.
- R45.4. **Auto-switch**: two pickers of device cameras on this Mac (a phone is not offered: the facing detection reads device cameras),
  nothing else on Home (owner 2026-12-13, fewer controls: "Switch after" and Cut / Crossfade stay in Settings > Devices only). Writes `cameraDirectorSettings.cameraUIDs` = exactly those two and `enabled = true`; meeting camera = plain.
- R45.5. The mode is read from saved state, no new key: auto-switch enabled is Auto-switch; the meeting camera naming a camera-only arrangement is
  Two cameras; else One camera. With fewer than two usable cameras the mode row is hidden (one list remains); Two cameras needs two usable cameras
  (a phone counts), Auto-switch two device cameras; the saved mode is always offered. Choosing a mode: One = `cameraUIDs [main]`, auto off, meeting plain;
  Two = `[first]` + camera 2 + arrangement; Auto = `[a, b]`, auto on.
- R45.6. Trivial states: a picked camera unplugged shows "<name> (not available)" in its picker (the meeting falls back per R36.2, its sentence under the
  caption); a phone coming and going follows R42.4; changes apply live as before. An Auto-switch saved with more than two cameras shows the first two and is trimmed on the first change.
- R45.7. The pop-out stays short: no list taller than five rows without scrolling; Cut / Crossfade tiles are two wide.
- R45.8. **Off is "nothing selected" (owner, 2026-12-13); there is no Camera switch row.** One camera: tapping the checked camera turns the camera off
  (`setLiveCameraState(.off)`), tapping any camera turns it on with that camera. Two cameras / Auto-switch: tapping a picker's checked entry empties it;
  emptying the first leaves the second as the only camera; both empty is Off (`CameraModeRules.tap`). While off: header "Off", the mode choice is hidden, just the list
  with nothing checked and "Your camera is off. Pick a camera to turn it on."; picking one from there makes it One camera. The checked entry's hover help: "Click again
  to turn the camera off". No camera device at all: "No camera found." only.
- Settings > Devices' camera area is unchanged (it keeps the facing switch); not made consistent with the three modes.

### R47. Phone and browser cameras: remembered devices and a clean connection (owner, 2026-12-13)

Owner, with a real iPhone: "Only after I press Stop on the phone do I get this" (Settings > Devices listed "Sibhimanyu's
iPhone (Wi-Fi)" only AFTER stopping on the phone); a browser camera "does not show up in the camera sources list after
adding it"; "I should also have a way to remove a device. Once removed from the desktop, that should reflect on the phone.
The connection logic should be pristine." Pure: `WifiDeviceRules` / `WifiDeviceBook` (`App/WifiCam/WifiDeviceRules.swift`, tests
`WifiDeviceRulesTests`). Supersedes R39.1's "one phone at a time, a second replaces the first", R39.4's "listens while the saved
choice or a connected phone", R42.4(d) and the single camera id `greenroom.wifi-phone`.

**Root cause of the reports (found in the code, session log agrees).** `WifiCameraModel.state` was `@Published` with a `didSet`
that told `PhoneCameraFeed` who was connected. Combine's `@Published` publishes in `willSet`, BEFORE `didSet`. The Devices list
refreshed from `.onReceive(model.$state...)`, so it ran `refresh()` while the feed still held the OLD answer: on connect it read
"no phone", on Stop it read the previous "phone connected" and listed it. One change behind, always: the phone only appeared when
the next change (Stop) came. A browser camera is the same path, so it never showed while sending. The log shows only the Mac's
side (connected, first picture, gone, stopped) because nothing logged hello or any list change. Also found: the server stopped the
moment the phone was gone and nothing else wanted it (`stopped` after `phone gone`), so a phone could not come back; "phone silent
for 10 s" forgot the phone while the page was only in the background; and there was no way to forget a device.

- R47.1. **A paired device is remembered.** Pairing is the first hello that carries the page's own id (`greenroomDeviceId` in the page's
  localStorage; a random id made once) and the one-time code from the QR. The saved list (`WifiPairedDevice`: id, the page's label
  "iPhone"/"Android"/"Chrome", kind phone or browser, last seen) is in UserDefaults `wifiPairedDevices` (stays on this Mac; listed in
  `SettingsCatalog` as excluded). A page without an id (an older page) is remembered by its label (`legacy-<label>`). Every paired
  device is its own camera id, `Camera2Rules.wifiDeviceUID(id)` ("greenroom.wifi-phone.<id>"); the bare older id still counts as "a
  phone" and moves to the live (else most recent) device (`WifiDeviceRules.migratedUID`, run when the devices change). Each device
  is a row in Settings > Devices > Camera from the moment it is paired, with its state in a word: **Connected** (pictures arriving,
  last 2 s), **Ready** (the page is open and connected, not sending: stopped, backgrounded, paused), **Not connected** (the page is
  closed or out of range). Names: a phone "iPhone (Wi-Fi)" (its model, never the Mac user's name), a browser "Chrome browser camera"; two with one name get "(2)".
  A device can be chosen as the main or second camera while it is Not connected: the row says "Chosen" (not "Use") and the Mac's own
  camera stands in until it connects (R42.4, with its two lines). Home's Camera pop-out lists every paired device too (names only;
  `LocalDeviceResolver.availableCamerasWithPaired`). `availableCameras()` (what the Stage's fallback and resolution read) lists only
  the device that has the live socket.
- R47.2. **One published state, the feed first.** `WifiCameraModel.state` has the rows (`devices: [WifiDeviceRow]`), the address,
  the live hello and `sending`; every write goes through `commit(_:)`, which puts the rows in `PhoneCameraFeed` BEFORE publishing
  (so a subscriber that is told and then reads the feed sees the new list: the fix of reports 1 and 2), then logs, then calls
  `onAvailabilityChange(wasLiveUID, nowLiveUID)` when the live device or the device list changed. Devices, Home and the Look
  summary subscribe to `$state.map(\.devices)` (any change of any device). Session log lines, from `WifiDeviceRules.transitions`
  (the difference between two row lists): "Wifi camera: <name> paired / connected / sending / stopped / gone / removed".
- R47.3. **The server keeps listening** while any device is paired, the pairing sheet is open, a saved camera choice points at a
  phone, or one is live (`WifiCamRules.shouldListen(paired:)`). It stops only when none of those holds, and then after a grace of
  20 s (`WifiDeviceRules.stopGrace`) so a phone that scanned a moment before the sheet closed is not cut off mid-hello. Idle
  listening is two idle sockets; decoding runs only while frames come (the decoder resets when a session starts or ends).
- R47.4. **Remove.** A "..." menu button at the end of a phone or browser row in Settings > Devices (shown on hover and when focused; the same items as right-click), or right-click it: "Remove this phone..." / "Remove this browser..."
  (a confirmation: "Remove <name>? It is forgotten here, and its page stops. To use it again, scan the code again."). Removing
  drops it from the saved list and from any slot (the main camera falls back per R42.4, the second becomes none), sends
  `{"type":"removed","mac":...}` to its page if it is connected and closes the socket (4004). The page stops its camera and shows
  "Removed from <Mac>. Scan the code again to reconnect." (the start screen). A removed id that connects again without the code is
  refused with the same message; scanning the QR pairs it again. **The code flow:** the QR's `?k=` token is one-time for pairing: the
  page sends it in its hello (`{"type":"hello","id","token","kind",...}`; an older page's `?k=` on the socket URL is read too); a
  known device id is accepted without it; a new id with a wrong or missing code is refused (`{"type":"refused"}`, close 4003; page:
  "<Mac> doesn't know this phone. Scan the code on the Mac to connect."); each device the code pairs replaces the code
  (`makeToken`, the QR redraws), so a photographed QR pairs nothing after its first use. The socket is accepted for anyone on the
  network (and the page served, it is only HTML); what a socket may do is decided by its hello, which must come within 5 s.
  "New code" still makes a new code and no longer drops anyone. Home's pop-out has no remove (its panel is being redesigned
  elsewhere).
- R47.5. **One live socket, the calmer way.** The same device on a new socket replaces its old one at once (a phone that switched
  wifi comes back; close 4000 on the old). A different device that connects while one is SENDING is not taken over: it stays
  paired, is told `{"type":"busy","other":...}` (close 4002) and its page says "Another phone is the camera right now" with "Try
  again" (the camera keeps running, nothing is sent). A different device that connects while the live one is only Ready takes
  over (the old page says "Another phone took over" with its button). The sheet says "One phone sends at a time. A second phone
  waits until the first one stops."
- R47.6. **Disconnect is not Remove.** "Disconnect" (right-click, only while it has a socket) sends `{"type":"paused","mac":...}`,
  closes (4005) and keeps it paired: the row goes Not connected, the page says "Paused by <Mac>. Tap Start camera to connect
  again." and does not reconnect by itself. Remove forgets it (R47.4).
- R47.7. **Silence is not forgetting.** The page tells the Mac `{"type":"away","on":true}` when it goes to the background (phone
  locked) and `false` when it comes back; the row is Ready, never frozen on a picture (R42.2's 2 s staleness stays). A quiet
  socket is let go after 10 s (90 s once the page said it went away) and the device only becomes Not connected: it stays in the
  list and in its slot, and the page, back in the foreground, reconnects on its own (existing retry with back-off).
- R47.8. **Trivial states.** First ever pairing (list empty, "+ Add a phone", the sheet closes by itself when a NEW device appears
  while it is open, not when a known one reconnects); the sheet closed before the phone finished (the 20 s grace, and a hello after
  pairing still works while any device is paired); phone switches wifi (new socket, same id, replaces the old; a
  `Can't reach <Mac>. Same wifi?` pill after 3 failed tries while it keeps retrying); the Mac's IP changed (the QR is regenerated
  by the existing network monitor; a paired page whose address is gone says "Can't reach", reload the new URL by scanning); the Mac
  app restarts (devices come back from the saved list as Not connected and the server listens from launch; pages reconnect with
  their id and no code); two browsers on one phone (different storage, two devices; one sends at a time, R47.5; two tabs of the
  same browser share an id and so replace each other); removing a device that is the main camera mid-meeting (it leaves the slot,
  the Stage re-applies, the fallback line is in the log).
- Status: built 2026-12-13, check.sh green; pure parts tested (`WifiDeviceRulesTests`: admission, the one-sender rule, remove,
  disconnect, states, log lines, saved list, listening); renders `.context/devices-phones.png` and `.context/phone-page-*.png`
  (the page's end states in headless Chrome, DOM set by hand). **Needs a real phone to confirm:** the whole flow (scan, the row
  appearing while sending, Stop, reload, lock the phone, Wi-Fi switch, Remove with the phone watching, Disconnect, a second browser
  while the phone sends), that the page's localStorage id survives Safari's storage rules, and the iOS backgrounding timings.

### R43. The studio is called Scenes (owner, 2026-12-13)

Owner: rename "Studio" to "Scenes" and the preset meaning of "look" and "shot" to "scene", in every user-facing string. **Supersedes
R31 and the "look" word of R38.1.** Swift names, file names, saved keys, the Settings tab id `studio`, log lines and the camera look
(shape, background, `CameraLook`, "Camera look") are unchanged: that "look" is a different thing.

- R43.0. **The rename.** Settings tab, in-meeting panel (window and side-panel title, "SCENES", "Edit scenes...", "Click a scene to line it
  up", Fade/Back/Cut help, tile hints and accessibility labels, keys help), Meeting toolbar cell, Bar and menu-bar Share menu item, the
  shortcut's name and help, Home's dock tile ("Scenes", "Scenes off", pop-out title, "More scene settings...", section "Starting scene"),
  Record mode's tile, toasts and notices, the delete and reset dialogs, the editor (New scene, "Scene canvas", key line), the Devices
  caption, and the words files (`StudioPageRules`, `StudioStartRules`, `RecordModeRules`, `ShotEditorRules`, `MeetingCameraRules`).
  Kept on purpose: "Studio Display" (a device name), "YouTube Studio", log lines, `SettingsCatalog` notes, "Starts here" (the live tag on a
  panel tile), "Camera look".
- R43.1. **Devices camera list:** no "cut 1" / "cut 2" labels. With the facing switch on, one plain line under it: "Switches between A and B."
  (`CameraCardRules.switchingLine`; nothing with fewer than two cameras listed).
- R43.2. **Scene cards:** the camera glyph in the picture moves to the top right of its box, so the number key badge (top left of the card)
  never covers it.
- R43.3. **Inline editor Name field:** leading-aligned, no label inside it.
- R43.4. **Chat box inspector:** the row is "Messages sit" with "Which corner of the Chat box the messages gather in." The corner setting
  (`OverlaySettings.chatCorner`) is the corner of the Chat box (`regions.chat`) the messages stack in, so it makes sense only with a Chat box
  selected and stays there; the old caption ("when this look has no Chat box") was wrong.
- R43.5. **The Scenes switch** already uses Workspaces' own styling (small switch, callout label); in the renders it looks grey only because
  the off-screen window is inactive.
- R43.6. **Trivial states walked:** Scenes off (tile "Scenes off", panel note, pop-out drops the starting-scene choice), one or no second camera
  (no switching line, "Needs a second camera"), a live meeting (panel and keys say Scenes).
- Status: see P35.

### R46. Home pop-outs: no master switch; unselect to turn off (owner, 2026-12-13)

Owner: "Instead of having a master toggle, the UX feels weird: why don't we have it so that we can unselect that and that would resolve
to be off? Same for the others." Applies to Home's Share (Screen) and Workspace pop-outs. **Supersedes R18.1's switch and R26.1's switch
on Home.** Settings > Workspaces keeps its header switch (R26.7); Layouts' "Everyone sees this" keeps the Share switch (`.atStart`) (**removed 2026-12-13**: Workspaces have no share control, layouts-builder R50).

- R46.1. No "Share something" / "Arrange my windows" row on Home. The choice tiles carry the state: a tap on an unselected tile selects it
  (on, with that choice; "A window" opens the list and waits for a pick), a tap on the selected tile again turns it off (not sharing /
  Leave my windows alone). Nothing selected is off. Pure: `SharePopoutRules.tapped` (`TileTap`), `WorkspaceSwitchRules.tapped` (`Tap`).
- R46.2. Off is calm and discoverable: no tile has a check, the header value reads "Not sharing" / "Off", one caption under the tiles says
  what off means and how to turn on ("Not sharing. Pick what to share." / "Greenroom won't move any windows. Pick a workspace to use one.",
  or "... Edit workspaces to make one." with none saved). The selected tile's tooltip says "Click again to stop sharing" / "Click again to
  turn off" and VoiceOver gets the selected trait and the same hint. Dependents fold away (animated) when off: the workspace actions; the
  display list shows only for Whole screen as before; the Share caption hides while the window list is open. `HomeTileChoice` gained
  optional `help` and `hint` (the row also adds the selected trait for every user).
- R46.3. The remembered choice is untouched: tapping a tile is an explicit choice; turning off remembers it (`kindBeforeOff`, `lastRealID`),
  so Settings' switch and Layouts' switch still restore it.
- R46.4. Other Home pop-outs with a switch: Camera (Camera switch, owned elsewhere), Record (Start recording with the meeting, Chat and
  reactions: plain settings), Mic (Include the meeting's audio: plain setting), Scenes (Scenes switch, R41). Only Share and Workspace changed.
- R46.5. Trivial states: a live meeting: share changes apply live; the workspace tiles are disabled with the existing note, so nothing can be
  deselected; with no camera device the selected Share tile does nothing (R18.3, the hint explains); no second display: no display list;
  Whiteboard: deselects like the others; "A window" with no window picked: the list shows, nothing is selected and the caption hides.
- Status: see P36.

### R44. Chat and reactions look like a live-stream comment column (owner, 2026-12-13)

Owner: "The chats appearing now and the reactions showing up and hovering is not nice. Instead go for this format [a live-stream comment column]:
semi-transparent, and as the comments get older they fade out as they go up." **Supersedes** the bubble look and life of R21.1 (Live comments),
the floating reactions of R21.3, and R25.6's "floating". Pure: `OverlayRules.feed` (`Row`, `ageOpacity`, `maxRows`, `initials`,
`avatarColourIndex`, `reactionsJoinComments`), tests `OverlayRulesTests`, `OverlayDemoRulesTests`. Drawing:
`OverlayDrawing.column` and `drawRow`, which the recording, Home's Recording preview (`OverlayDemoRules`) and the scene previews all go through.

- R44.1. **Format.** A row is a round avatar on the left and, outside it, a soft rounded bubble (black at 60%, radius 34 px, no outline, no
  brand colour) with the sender's name in bold white on the first line and the message in regular white below, two lines at most then
  an ellipsis. The bubble hugs its text up to 640 px. The avatar is a circle with the sender's initials (first letters of the first and last words,
  "?" for none) on a colour from an 8-colour mid-tone palette chosen stably from the name (`avatarColourIndex`, not `hashValue`); no photos.
  Sizes are in the 1920x1080 frame and scale with the box or picture (avatar 80, text 28). Newest at the bottom; a top corner mirrors the column
  (the column is always bottom-left, R44.6). 
- R44.2. **Motion** (`OverlayRules.feed(messages:reactions:now:maxRows:)`, a pure function of the events with arrival times and now). A new
  row slides in from just below the column and fades in over 0.35 s (ease-out), pushing every older row up by one row over the same time. A row's
  opacity falls with its place in the column, `1 - (slot / rows)^1.4` (rows up from the bottom: 1, 0.89, 0.72, 0.51, 0.27 for five rows, 0 at the
  row past the top), so a row pushed past the last row has faded to nothing as it goes. A comment holds 7 s from its arrival, then fades over 0.8 s
  in place; rows above it come down smoothly as it goes. At most `maxRows` rows (2 to 5 by the box height: 96 px a row and 16 px between;
  5 for the whole picture) are at rest; a sixth is mid-fade while the column slides.
- R44.3. (**Superseded by R52**: reactions float again and are never rows.) **Reactions are rows.** Nothing floats or hovers. A reaction joins the column as a compact row: the emoji large in a dark circle (the avatar
  place) and the sender's name in bold with "reacted" below. The same reaction from several people within 1.5 s of the first becomes one row:
  "Ana and 2 others" over "reacted ×3". A reaction row holds 4 s (a burst clears itself), then fades 0.8 s; it ages and fades with the same rule
  as a comment. With **Live comments** they share one column with the comments, in arrival order.
- R44.4. **No Chat window.** The Chat window style is gone (see R44.6): the chat is always the comment column. A shot design with a Reactions
  box (R33) still gives reactions their own place in that box (R52.4).
- R44.5. (REMOVED 2026-12-15, R22.) Moderation (approve-first, Hide, the word filter) is gone; the column draws every admitted chat as it arrives.
- R44.6. **Two plain switches, nothing else to choose (owner, 2026-12-13: "the only thing the user can change in a scene is the layout").**
  Chat has no style (Off / Comments / Window dropped) and no corner: it is the comment column, bottom-left of the Chat box (or of the picture).
  "Chat on the recording" and "Reactions on the recording" are two independent switches (`OverlaySettings.chatOn`, `reactionsChosen`; a never-chosen
  reactions value is off). They live in Home's Scenes pop-out and in Settings > Scenes > Recording, under "Start recording with the meeting";
  the panel's gear and chips use the same two. Reactions show as rows even with the chat off (the column then holds only reactions). (The "Moderate..." link and sheet are removed, R22, 2026-12-15.)
  The scene editor's inspector has no chat style, no reactions row and no "Messages sit" corner; a Chat or Reactions box says one line
  (`StudioPageWords.overlayBoxNote`). **Migration** (`OverlaySettings.migratedChatOn`, `migratedReactions`): saved chat style "off" or nothing is off,
  "liveComments" and the old "window" are on (a Window user gets the column); a never-chosen reactions value that used to follow the chat becomes on
  when the chat was on; an explicit reactions choice wins; the saved key stays `overlayChatStyle` ("off" / "liveComments"); `overlayChatCorner` is
  dropped. Tests: `OverlayRulesTests`, `StudioStartRulesTests`, `StudioPageRulesTests`.
- R44.7. **The Home sample** (`OverlayDemoRules`, 24 s loop) draws exactly what is switched on (chat only, reactions only, both): Ana Ruiz, Sam Okoye,
  Priya Nair; six messages at 1, 3, 5.5, 9, 12.5 and 16 s; reactions clap at 4.5 s, three hearts at 7.5 to 8.1 s (one row, "x3"), laugh at 14.5 s, clap
  at 19 s; every row finishes inside the period.
- Status: see P37. Render `scripts/render/overlays.sh` (`.context/chat-bubbles.png`).

### R52. Reactions float again, in the see-through style (owner, 2026-12-13)

Owner: "You seem to have merged reactions and chats. The template I gave you (the transparent profile-style chats coming in on the side and
fading away) is only for chats. You initially had randomized reactions floating to the top and disappearing, which is what I want to keep for
reactions. And those reactions can also be in that transparent style." **Supersedes R44.3** (reactions as rows) and the "reactions share the
column" lines of R44.2, R44.4, R44.6. Pure: `OverlayRules.floaters` (`Floater`, `stableHash`, `reactionLife`, `maxReactions`, `reactionLanes`,
`laneGap`), tests `OverlayRulesTests`, `OverlayDemoRulesTests`. Drawing: `OverlayDrawing` `floating` and `drawReaction`.

- R52.1. The comment column (R44) shows chats only. `OverlayRules.feed` takes messages only; a reaction never becomes a row, never reads
  "reacted" or "x3".
- R52.2. **Reactions float.** Each appears near the bottom (of the picture, or of its Reactions box), in one of 4 lanes picked from a stable hash of
  its id (plus a small jitter), so renders and tests are repeatable. It rises about 72% of the picture's height (the box's height inside a box),
  slowing a little, with a gentle sideways sway, pops in from 60% and grows 20% as it goes, fades in over 0.25 s and out over the last 1.1 s;
  3.6 s of life. Lanes are handed out in arrival order and a lane is free again 0.9 s after its last reaction, so a burst spreads out
  and a reaction keeps its lane for its whole life.
- R52.3. **See-through style.** The emoji sits in a soft dark circle (black at 60%, the chat bubbles' value, no outline), 88 px in the 1920x1080
  frame, no sender name (the calmer choice; the chat is where names live). At most 12 in the air (the newest); the same emoji from several
  people stays individual.
- R52.4. **Placement.** By default along the RIGHT side of the picture, in a 420 px band inside the margin; the chat column is bottom-left, so
  they never cross. A scene with a Reactions box floats them inside that box (clipped to it).
- R52.5. **Switches unchanged** (R44.6): "Chat on the recording" and "Reactions on the recording" are independent. Home's sample loop floats its
  reactions on the right and shows its comments on the left, each only when its switch is on (the three hearts are three floaters).
- Status: see P43. Render `scripts/render/overlays.sh` (`f-reactions-float.png`; copied to `.context/reactions-float.png`).

### R53. The Recording panel is a list (owner, 2026-12-13)

Owner, on a screenshot of the grid of scene pictures: "It's not very easy for the user to understand. Instead: at the top is what is being
recorded right now. Below that, a list of names of the different recording scenes we have. Then a queue part underneath: whichever one we
click on in the list gives a preview there, instead of showing all the previews. Once we click on the name, the preview shows up in the
queue, and then we press Enter to cut, or the Cut button, or Fade, or whatever. That may be a more economical way to run this."
Supersedes the layout of R35 (R35.2 two monitors side by side, R35.3's tile grid, R35.8's ring moving between tiles, R35.11's tile tags,
R35.13's columns); every rule of R35 about Next, cuts, fades, Back, Auto, the smart queue, notices and keys (R41.4) stands. Pure:
`PanelListRules` (`App/UI/RecordingPanel/PanelListRules.swift`, tests `PanelListRulesTests`). View: `RecordingPanelView`.

- R53.1. **Recording now** (top): one big live picture of the program (what is recorded, overlays included), the same width as the panel, with the
  state (a red dot, "REC" and the clock; amber "Paused 12:04"; "Not recording" with the label "RECORDING STARTS ON") and the live scene's name on the
  picture. Its ring is red while recording, amber paused, neutral before; a cut still flashes it (R35.8).
- R53.2. **Scenes** (middle): one row per scene, about 30 pt: the key badge (1 to 9; none past the ninth), the name (Active speaker adds who is speaking), and a
  small state on the right: "On air" (red with a red dot while recording, amber "Paused", neutral "Starts here" before a take), "Next" (a green pill and
  a green outline). The automatic tiles (one person, Share + person, the two recent speakers) are rows after the scenes, with the keys the scenes leave
  over (R41.4). A scene that cannot show right now stays listed, dimmed, with a short reason: Active speaker and Everyone "Needs someone else" (nobody else in
  the meeting), Share + camera "Needs a shared screen", Side by side "Needs two speakers"; it cannot be clicked. A scene hidden only because another looks the
  same (R32.2) gets no row of its own (its twin's row has its key). Click lines up, clicking the lined-up row takes it out, clicking the live row does
  nothing, double-click cuts, the number key lines up (Shift+number cuts), a pencil on hover opens the scene in Settings > Recording, right-click on a
  Share + row sets the corner. "Edit scenes..." in the list's header opens Settings > Recording. The list is as tall as its rows, six at most in the
  side panel and the floating panel (then it scrolls), giving way to the section down to four rows in a wide window.
- R53.3. **Next** (bottom): the lined-up scene's one picture (green outline and its name; "Click a scene to line it up" in a dashed box when nothing is lined up),
  with the controls: Cut (Return, primary green, grey with nothing lined up), Fade (F), Auto (A, not in a Record take), Back (B or Delete). Auto paused
  still shows "Auto paused . Resume" under them. Every key and the "?" key map are unchanged.
- R53.4. **Cheaper.** Two pictures are ever drawn: Recording now (the program's 10 fps look, as before) and Next (`ShotPreviewRenderer` draws the lined-up scene alone,
  5 fps, nothing when nothing is lined up). The per-scene tile previews, their scroll-range bookkeeping (`ShotTileRules.visible`, the `setVisible` action) and
  `ShotTileFace` are gone; `ShotPreviewStore` now holds only Next's picture.
- R53.5. **Hosts.** Side panel (400 pt) and the floating panel (440 pt): stacked, one column: Recording now at the full content width, the list, then Next with its
  picture at 196 pt on the left and Cut, Fade, Auto, Back on the right, then "On the recording"; the column scrolls when the window is shorter. A window of 640 pt
  or more (the popped-out one): Recording now over Next on the left (their width fits the window's height, 560 at most, 240 at least, `PanelListRules.pictureWidth`),
  the controls row under Next, and on the right a 300 pt-and-more column with the list and "On the recording" under it. Chosen because the live and lined-up
  pictures sit one over the other for comparing, and the owner's eye goes list, Next, Cut in one line. The help, gear and (floating) close buttons stay small:
  on the Recording now label row in the side column, in a header row otherwise.
- R53.6. **Trivial states.** Not in a meeting (a Record take): the list has only the scenes that make sense without one (Me, My camera scenes, Share + camera
  dimmed until you share); the scenes that are about other people are left out, not dimmed. Nobody else in the meeting: Active speaker, Everyone and Side by side are
  dimmed with their reasons; Me stays. Scenes off (R41.2): Recording now and the line "Scenes are off. The recording is just Me. Turn Scenes on in Settings to
  switch." (no list, no Next, no keys); "On the recording" stays reachable. More than nine rows: the rest have no badge and work by click. A scene deleted while it
  is lined up: R35.9 clears Next with its reason, the row is gone and Next shows its empty line (`testASceneDeletedWhileLinedUpHasNoRowAndNothingIsNext`).
- Status: built 2026-12-13, check.sh green; renders `.context/panel-list-side.png`, `panel-list-window.png` (`scripts/render/recording-panel.sh`, whose compile
  list was fixed; sample data and colour stand-ins only); **not tried live** (the real previews, double-click and the scroll feel). Decision: the neutral "Starts here"
  replaces "On air" before a take rolls (nothing is on air then).

### R50. The phone feed survives real use (owner, 2026-12-13)

Owner, live, iPhone + iOS Safari: "If I turn the Wi-Fi camera iPhone horizontally it disconnects. There are still many issues with the
live-feed receiving part." Session log, rotation test: `first picture 1080x1920 ... first picture 720x1280 ... first picture 1080x1920 ...
phone gone` (no reason), and earlier `phone silent for 10 s`. Pure: `WifiFeedRules` (`App/WifiCam/WifiFeedRules.swift`, tests `WifiFeedRulesTests`).
Page: `App/WifiCam/Web/cam.js`. Builds on R39.6 and R47.7.

**What the code showed (diagnosis; the exact phone-side trigger is NOT proven, see the status).**
(a) *No reason was ever logged.* `Connection.receive` turned a read error or a TCP end into `cancel()` with no line; a WebSocket close frame
from the page was answered and dropped with no line; the page closed its socket without saying why. `phone gone` was the only trace. So a
page-initiated close, a reset by iOS, and a Mac-side timeout all looked the same.
(b) *The log shows three pipeline rebuilds in 1.2 s, all portrait, none landscape.* The page rebuilt its encoder on every `resize` after
300 ms, with no check that the size had really changed, and each rebuild went through a fallback that swapped 1080x1920 for 720x1280 when
High level 4.0 was refused for a moment (`pickH264`), drawing the video STRETCHED onto the smaller canvas when the aspect differed.
(c) *Every repeated config reset the decoder.* The page re-sends its last config with every hello (each rebuild, each new socket) and
`WifiCamDecoder.configure` always tore the session down, waited for a key frame and asked the phone for one: a stall of at least one
round trip per rebuild, and a storm when the page rebuilt repeatedly.
(d) *Liveness depended on the page's JavaScript.* Only the page pinged (every 5 s); iOS throttles timers and the main thread while the
camera and encoder work hard or the page is hidden, so one slow second was "silent for 10 s" while the socket was alive. A browser
answers a protocol-level ping by itself even when its page is busy; the Mac never sent one.
(e) *Backpressure allowed 2 MB* of unsent data (more than 5 s at 3 Mbps): the picture ran seconds late, then a long stall, and the Mac
had no way to drop frames that arrived late (it only counted its own decoder queue).
(f) An encoder error three times set `preferJpeg` forever, with no note of why; an exception in a page script was invisible.

- R50.1. **Say why.** Mac: every socket logs `Wifi camera: socket N ended after S s: <why>` with one of: `read error ...`, `the phone closed
  the connection (end of stream, no close frame)`, `the page closed it, code C "reason"`, `framing error ...`, `silent for N s (no frame,
  message or pong)`, `the Mac closed it, code C "reason"`, `no hello`; plus `session starts: ...`, `config <codec> WxH (was WxH, turned |
  resized | same size, new parameters)`, `keyframe requested (<why>)`, `decode error <OSStatus>; rebuilding the decoder`, `frame gap N s`
  (over 0.5 s) and, every 10 s while pictures come, `feed 29.8 fps, 2310 kbps, 0 gaps (longest 0.0 s), 0 dropped`. Page: always sends
  `{"type":"bye","reason":...}` before closing, and `{"type":"note","text":...}` lines that the Mac logs as `phone says: ...`: the camera's
  size on start, `picture WxH -> WxH`, `encoder h264 WxH from WxH avc1.... hardware K kbps`, encoder errors, hidden/visible, the camera ended or
  muted, wake lock released, backpressure steps, `previous socket closed: code C "reason" clean=... after S s` (the page's own account of
  the last socket, sent after it reconnects) and, every 10 s, frames/kbps/dropped/buffered. A page script error never closes the socket.
- R50.2. **Rotation.** The Stage gets the phone's real orientation: the page sends the picture the way the phone is held, shrunk to fit the
  quality's long side (1280 for 720p, 1920 for 1080p), never stretched (`encodeSize`; no more 720x1280 swap). A turn is noticed from the
  video's `resize`, `orientationchange` and `screen.orientation`, debounced 300 ms and re-checked once at 1.2 s (iOS reports the new size a
  moment late); the encoder is rebuilt only when the captured size really changed. The page sends hello (same device, same socket: no new
  session) and a new config; the Mac rebuilds the decoder only for a config that differs (`WifiFeedRules.configAction`: `.keep` for the same,
  `.rebuild` for a new size or parameters), so the picture continues within a key-frame round trip. The socket is never closed for a
  rotation or an encoder error: a failed rebuild retries.
- R50.3. **Resilience.** Keepalive both ways: the Mac sends a WebSocket ping every 2 s (a browser pongs by itself), answers the page's
  ping text with `{"type":"pong"}`; the Mac lets go only after 10 s with nothing at all (90 s once the page said it went away,
  `WifiFeedRules.isDead`); the page closes (code 4100) and reconnects when the Mac says nothing for 10 s while visible. Reconnect back-off
  0.5, 1, 2, 4, 8 s, keeping the device id (R47). Backpressure: the page drops frames rather than queueing above 256 KB unsent, and after
  8 dropped frames in a second lowers the bitrate one step (100, 70, 50, 35 %), one step back up after 15 calm seconds. Mac side
  `WifiFeedRules.Gate`: delta frames more than 300 ms later than the phone's best case (measured against the smallest arrival-minus-capture
  gap, so the two clocks need not agree) or with more than 6 frames waiting are dropped, a key frame is asked for once, and nothing decodes
  until it arrives; a decode error rebuilds the session and asks for a key frame, never closes the socket.
- R50.4. **Page states while live.** Whenever sending stops the page says why in one line: page in the background ("Sending paused while this
  page was in the background"), the camera taken by another app or stopped ("The camera stopped. Another app may be using it." with Try again,
  and one automatic retry), the phone paused the camera (track mute), slow wifi ("Slow wifi: lowering the picture quality."), the Mac gone
  (the pill: Reconnecting). Screen Wake Lock is held while the page runs and re-requested when the system releases it or the page comes
  back; where the browser has none, the page says to turn off Auto-Lock. `playsinline muted autoplay` stay.
- R50.5. **Quality.** Default 720p (1280x720 or 720x1280) at 30 fps, H.264 (High, falling back to Baseline; hardware preferred), key frame every
  2 s, 2.5 Mbps stepping down; 1080p (5 Mbps) stays as the page's other choice. Back camera by default with the Back/Front button.
- Status: built 2026-12-13; pure parts and the decoder following a turned picture (VideoToolbox encodes a portrait then a landscape stream,
  the decoder shows both) are tested. **Needs the real phone:** that a turn now keeps the socket (the log will say which close it was if
  not: read the `socket N ended after` and `previous socket closed` lines), the iOS Safari encoder at the new sizes, the Wake Lock
  behaviour, the backpressure steps on a bad wifi, and the 300 ms late-frame limit on real networks.

### R51. The phone keeps sending (owner, 2026-12-13)

Owner, iPhone + iOS Safari, after R50: "When turning the Wi-Fi camera in the browser horizontal or vertical, it disconnects. When I change the
quality or something on the phone and refresh, it works again." The Mac's log: the socket survived every turn; the phone STOPPED SENDING 5 to
15 s after each (re)start (`stopped`), a turn (encoder rebuild) restarted it, no `phone says:` line ever appeared (the tab ran a cached, older
`cam.js`), and the size went 1280x720 then 1920x1080 within 3.5 s (`turned`, then `resized`). Pure: `WifiFeedRules` (`pageVersion`, `shouldRestart`;
tests `WifiFeedRulesTests`) and `App/WifiCam/Web/rules.js` (tests `scripts/test-wificam-page.js`, run by `scripts/check.sh` with `node --check`).
- R51.1. **The page is always the Mac's build.** The welcome carries `version` (a fingerprint of cam.html, cam.js and rules.js); the Mac serves
  `/cam.js?v=<it>` and `/rules.js?v=<it>` (everything is already `no-store`); the hello carries the page's own `ver`. A page whose version differs
  reloads itself once per Mac build (`sessionStorage` guard, `Rules.versionAction`; no storage means no reload, never a loop) and notes it. Mac
  log: `Wifi camera: phone page is old (<ver>), asked it to reload`.
- R51.2. **The phone keeps sending.** Page: a watchdog (every 500 ms) notices no encoded output for 2 s while it should be sending (socket open, page
  visible, H.264) and restarts the frame source and encoder without a reload, noting why (`restarting the pump (page #n): no encoded picture for
  2.0 s; enc configured queue 5 fed 91 out 90 source video-callback; video playing ready 4 track live; buffered 0 B`); three restarts in a row
  with no picture reopen the camera; a socket stuck above 4x the backlog limit is closed and reconnected (`socket jammed`). Never faster than
  one action per 2 s. Mac: after 3 s with no frame from a live, foreground page it sends `keyframe` and `restart` (`no picture for N s from a
  live page: asked it to restart`), at most every 4 s; the page obeys `restart` the same way. **A key frame is never dropped for backlog**
  (`Rules.outputAction`, `Rules.feedAction`): a key frame is bigger than any sensible limit, so "drop while backed up, then wait for a key
  frame" could never recover; now only delta frames are dropped, a due key frame is always encoded and sent.
- R51.3. **One decision per turn.** A turn or resize starts a watch of the picture's size; only when it has held for 500 ms is the encoder rebuilt,
  once, and only if that size differs from the one encoding (`Rules.createSettle`, `Rules.shouldRebuild`). No second recheck. The encoded size is
  the chosen quality's cap (720p: long side 1280 at 2.5 Mbps; 1080p: 1920 at 5 Mbps; `Rules.encodeSize`), never above.
- Status: built, pure parts tested; **not tried on the phone.** The stall's cause on iOS is not proven from the log. Candidate found in the old page:
  `feed()` returned on `enc.encodeQueueSize > 4` and nothing ever recovered it if the encoder stopped answering (a new encoder, i.e. a turn,
  was the only cure), and the frame source (`requestVideoFrameCallback`) was never re-armed or the video resumed after a pause. The watchdog
  and the Mac's restart now heal any of these, and the note line says which it was.

### R48. Scenes: only the layout is yours (owner, 2026-12-13)

Owner: "we are handing out way too much control; standardize everything; the only thing the user can change is the layout." Also: Scenes are ONLY for the recording; nothing in a scene is shown to the meeting (the Zoom camera channel belongs to the camera settings, built separately).

- R48.1. **Kept in the editor:** name, Duplicate / Delete / Reset to default, the key line, "+ Add box" (what it shows), move, resize, delete, and the "Shows" picker. The stacking is automatic (`ShotStandard.layer`): screens and the people grid at the back, cameras and people above, Chat and Reactions on top; added order inside a layer. The four layer buttons are gone.
- R48.2. **Removed:** canvas background (Colour, swatches, Blurred share), per-box rounding, border, Picture fit and Name chip, the camera look group (shape, background, removal, mirror; the underlying settings and their other UIs are untouched, and nothing relocates them), and Follow the speaker as an option. **Fixed rule for Follow:** a second-camera box always follows the speaker (`ShotStandard.normalized`; the detector therefore runs whenever a second camera is in use, since the built-in second-camera scenes follow too). Also removed from the page: the "Meeting sees this" badge and the "Show this to the meeting" menu row (UI only; the coordinator's meeting-camera plumbing is untouched for the camera work to replace; the Home Record pop-out's "Your camera in the recording" link, which pointed at the removed group, is gone).
- R48.3. **The standard look** (`ShotStandard`, pure): background always Ink (the dark neutral, never a blurred share); a box inside the canvas has corner rounding 0.2 and a thin light border; a box touching a canvas edge is flush (square, no border); Overlay boxes have neither; fit by role (screens Fit, faces Fill); a name chip on active speaker / second speaker / sharer boxes unless the box covers the whole canvas. Saved designs are normalized when the library loads (`ShotLibrary.init`) and on every save; the editor normalizes its draft after each edit. Built-ins are already standard (tested).
- R48.4. **Snapping** (`ShotEditorRules.stickyLines`, 8 pt): canvas edges, centre, thirds, the standard margin (2% of the width, the same pixels vertically), other boxes' edges and centres, and the standard gap (2%) beside another box's edge. Canvas stays 16:9.
- R48.5. **The inspector is one line under a wider canvas:** nothing selected, "Drag boxes to arrange the scene. Click a box to change what it shows."; a box selected, a "Shows" picker with its one-line detail and "Delete box" (a Chat or Reactions box says its R44.6 note). No side column.
- R48.6. **Trivial states:** a scene with no box shows the add-a-box hint and cannot be saved; a live scene being edited still saves after the pause (R41.5); built-in vs custom unchanged (built-ins: no Delete; edited: Reset).
- Status: see P38. Tests `ShotStandardTests`, `ShotEditorRulesTests`, `StudioPageRulesTests`. Render `scripts/render/studio-page.sh` (`scene-none-*`, `scene-chat-*`).

### R49. Your camera is one picture; scenes are recording-only (owner, 2026-12-13)

Owner: "No scene layout should be shown to the meeting. Scenes are just for recording. If they want a two-camera setup that sends through the Zoom video channel, they go through the camera settings. The camera settings should handle everything sent to that channel." Model A: your camera is ONE picture, built in the camera settings; in a meeting Zoom gets exactly that picture; scenes show the same picture in one "My camera" box. Supersedes R34.3/R34.5/R34.6 (second-camera shots), R36.2 (the meeting camera as a scene design), R38.3's "Meeting sees this", R40 (follow the speaker, dropped with the second-camera box), R45.3's "Two cameras = the built-in scene", R48.2's fixed follow rule. Pure: `CameraPictureRules`, `CameraModeRules`, `CameraInUseRules`; drawing `CameraPictureDrawing`.

- R49.1. **The camera picture.** Mode One / Two / Auto-switch (`CameraModeRules.mode`, from auto-switch on and the saved `cameraArrangement`: "" not Two, "sideBySide" or "corner"). Two draws both cameras on a 16:9 picture (`CameraArrangement.rects`: side by side halves, or the second one small, rounded and framed, bottom right); Auto draws the faced camera (CameraDirector cuts the Stage's live slot); One draws the camera. The look's background (Blur / Image, from the Stage's `StageLayerFrame.cameraLook`) applies to the first camera; with a Cutout or Presenter shape the Stage makes none and the picture is the raw camera. Mirror stays a self-view setting and never reaches Zoom. Zoom: `ChannelCompositor.cameraOnly` (One/Auto: camera fit into 1920x1080; Two: 1280x720 by `CameraPictureDrawing`). Two with the second camera unplugged or stale (1.5 s) is One, with one line (log and a toast in a meeting). Migration: saved `meetingCameraDesignID` = "meAndCamera2" becomes `cameraArrangement` = sideBySide, anything else One; the old key is cleared. Status: built, tested (`CameraPictureRulesTests`); not tried live (CPU of the Two drawing and the blur look on Zoom's picture are unmeasured).
- R49.2. **Scenes use the picture.** One role "My camera" (`ShotRole.myCamera`) draws the same frames (`ShotDrawing.cameraPicture`). A saved design decodes `me`, `camera1` to it and drops `camera2` boxes (a design with only camera2 keeps one as My camera; one My camera box is kept; `ShotDesign.migratedBoxes`). The built-ins "Two cameras" and "Second camera" are removed (a saved copy is dropped on load). Final built-ins: Active speaker, Everyone, Me, Share + camera, Side by side (the two other speakers). Follow-the-speaker is dropped (`CameraFollower`/`FollowFramingRules` are no longer used). Nothing in a scene goes to the meeting. "Me" (the Stage picture) still uses the Stage's own camera, so in Two it shows the first camera only; the My camera box is where Two shows.
- R49.3. **Where it is set.** Settings > Devices > Camera: the cameras list (R47 states), then "Camera picture" (`CameraPictureContent`): mode, pickers, Two's arrangement, Auto's own controls (Switch after, Cut / Crossfade), Background (None / Blur / Image), Mirror. The removal choice (Automatic / Green screen) is not shown there: it only matters to the Cutout and Presenter shapes in Workspaces, which keep it. Home's Camera pop-out: mode, pickers and, for Two, the two arrangement tiles; "More camera settings..." opens Devices. Both write through `CoordinatorController.applyCameraChange`.
- R49.4. **Words by mode.** Meeting: "The meeting sees this camera." / "...both, side by side." / "...both, one in the corner." / "...the camera you're facing." Record mode: "Your camera shows ..." (`CameraPictureRules.caption`).
- R49.5. **Home's camera list and phones** (revised after live feedback). Home lists only cameras that can be used now: a paired phone or browser appears only while connected (Ready or Connected); Settings > Devices lists every paired device with its state (R47). The dock chip, the header and the tick show the camera actually in use (`CameraInUseRules.resolve`). A saved phone that is away stands in with the Mac's own camera and one quiet line: "<Phone> isn't connected. Using <camera> until it is." The saved choice is kept; the phone takes over again when it connects (R42.4). "+ Add a phone" is last.
- R49.6. **My stage is called Me** everywhere user-facing (scene, tile, captions, notes, keys help); saved ids are unchanged and an unedited built-in shows the new name.
- R49.7. **Trivial states.** No camera and camera off (R45.8) unchanged; Two with the second unplugged is One with one line; Auto is not offered with a phone (R45.4); Record mode says "Your camera shows"; a live meeting applies changes live (`syncCamera2` runs on every change); old designs and settings migrate (tests).
- R49.8. **The feature is called Recording** (owner): Settings tab, the in-meeting panel, toolbar cell, menus, "Show or hide Recording", Home's dock tile and pop-out ("Recording" / "Recording off", "More recording settings..."), accessibility labels and captions ("in the Recording panel"). Presets stay "scene"/"scenes"; the switch on the page is still "Scenes"; the page's section "Recording" is now "When recording". Supersedes R43's feature name.
- Status: see P40. Renders `scripts/render/devices-cameras.sh` (`camera-picture-*`) and `studio-page.sh`.

### R54. No camera bubble; "Me" is drawn by the program; the Room screen is the Projector (owner, 2026-12-13)

Owner: "Because we're no longer sending the screen and the camera through a single video channel in Zoom, we should remove the camera
cutout, camera box view, everything. During recording or whatever, the camera bubble should not show to us anymore." And for the room:
"It should show everything being recorded, the entire recording scene, except the webcam." Supersedes R6's bubble rules, R18.10's Look
shapes, R37.3's Presenter panel, the Home preview camera drag, and layouts-builder R47 ("Show my camera"). Pure: `MeSceneRules`
(`MeScene.decide`, `DirectorSources.withoutOwnCamera`), `RoomScreenRules.picture`; drawing `ShotDrawing.mePicture`, `ProjectorRenderer`.

- R54.1. **No bubble, no shapes.** Removed: the floating camera bubble and everything that fed it (window, interaction view,
  `CoordinatorController+Presence`, `PresenceVisibility`, the 0.15 s debounce, the 0.25 s poll, the `objectWillChange` sink, the Stage's
  self-view handler, `RecorderVisibility`), the saved camera piece (`MeetingSetup.Setting.cameraPiece`, the shape, spot and size keys),
  the Present menu's Look submenu, Home's preview drag, the shape tiles, `WebcamShapePreview`, the onboarding shape picker, Cutout and
  Presenter person-removal (`CutoutPublisher.removesBackground`, `BackgroundRemoval` in the look and the settings file). Old keys are ignored
  and removed once on launch (`MeetingSetupStore.dropOldBubbleKeys`); an old settings file that names them still imports.
- R54.2. **The camera picture keeps its look** (R49): Background None / Blur / Image (the person mask stays for them) and Mirror. With no
  shapes there is no case where the look is skipped.
- R54.3. (Superseded by R60.8: Me is the camera picture only, never the screen; the corner camera moved to Share + camera.) **Me** is the program's own scene: not sharing, the camera picture (R49, so Two cameras shows both) fills the frame; sharing,
  the shared screen fills it with the camera picture in the fixed standard corner (`ShotStandard.cornerCamera`, bottom right, standard size
  and rounding, thin border); no camera and not sharing, a calm card with your name. The Scenes-off recording (R41.2) is the same Me. The
  program no longer passes the Stage frame through: it draws every shot, the Stage is its clock. The Stage still composes a screen-and-camera
  frame (fixed rounded corner look) for Home's preview and the Start gate.
- R54.4. **Projector** (was "Audience screen"; saved workspaces keep the piece kind `roomScreen`): for the people in the room, **the screen only, full
  frame, like an HDMI feed** (owner, 2026-12-15; earlier it drew the recording's layout minus your camera, which left a framed, blurred slide
  and a hole). The picture is whatever the program puts in the screen slot (`ShotDrawing.screenPicture`: your screen or, in Stage, the
  presentation feed with its cards, else a screen someone shares), fitted whole and centred on pure black corner to corner
  (`RoomScreenRules.fitRect`): never cropped, never stretched, no frame, rounding, blur, background, lower-thirds or chat. No screen yet:
  a calm card, "Waiting for the screen." Your camera is never drawn. Wording: tile "Audience screen", hint "Just the screen, full frame, for a
  screen in the room". Rendered only while a Projector window is placed and not hidden and a session runs (`ProjectorRenderer`, its own queue, 30 fps).
  **Outside a session** it shows a calm placeholder card, never the desktop (the old own capture could show notes; the calmer choice).
- R54.5. **Old recordings** still open and play: the Editor keeps decoding camera layers, `presenceBox` and shapes from old layer timelines
  (`LayerTimeline`, `LayerEdits`, `LayerRecomposeRules`) and recomposes them with the renderer's shape code, which is now Editor-only.
- R54.6. **Trivial states, walked.** No camera (card, or screen alone); camera off (same); Two cameras (both in Me, both gone in the
  Projector); sharing on/off; Scenes off; Projector with one display (cannot be placed, existing rule); a live meeting (nothing about the
  camera shows on your screen); old settings with bubble keys (ignored, removed).
- R54.8. **The Projector at up to 60 fps; everything else at 30** (owner, 2026-12-15). `ProjectorRenderer` draws on arrival of a new screen picture (capped at 60 a second, 2/s fallback for cards, nothing between for a still picture; `ProjectorPacing`), reading the newest picture straight from the Stage. While it runs the owner's own screen is captured at up to 60. The recording, the console and co-host previews and the editor are unchanged (30, on the Stage's tick). Presenter side: docs/specs/stage-webrtc.md S18.
- R54.7. **Floating surfaces and Start/Stop** (owner, "the bubble appears for a moment when starting and stopping"). Cause: the bubble's
  visibility was computed from a snapshot of about ten inputs that settle at different moments (`stage != nil`, `phase.isCameraBusy`,
  `myVideoIsOn` true before joining and after leaving, captured frame, content rect) on a debounced refresh and a poll. It is deleted outright,
  no flag. Audit of the rest: the Projector now follows only two explicit moments, the window being placed and the program being made or let go
  (`RoomScreenRules.picture(windowOpen:hidden:programExists:)`, test `testStartAndStopNeverFlash`). The Recording panel is opened and closed
  explicitly (`directorPanelOpen`, cleared at the meeting's end); its 0.5 s refresh only updates content. The notch island is event-driven
  (notices, countdown). The floating control bar had the same shape of risk and is fixed in R56.
- Status: see P45. Renders `scripts/render/no-bubble.sh` (`no-bubble-*.png`), `scripts/render/layouts.sh` (Add panel shows the Projector).

### R55. A portrait picture is never cut off (owner, live, 2026-12-13)

Owner, in a live meeting: "Active speaker is in portrait, then why does the Active speaker recording cut it off like that? Don't do
that." A phone held upright in Zoom filled the 16:9 Active speaker scene and lost most of the picture. Pure: `PictureFitRules`
(tests `PictureFitRulesTests`).

- R55.1. A face box (cameras, speakers, people) fills its box only when the picture has about the same shape (aspect ratios within
  1.4 of each other, so a 4:3 webcam still fills 16:9). Otherwise the whole picture is shown, centred, over a blurred and darkened
  fill of itself (`ShotDrawing.fitOverBlur`), never cropped, never on flat bars. Applies to every scene box and to the two-camera
  camera picture (R49).
- R55.2. Screens and shares always fit, as before.
- Status: built 2026-12-13, check.sh green; not tried live.

### R56. Floating surfaces follow the lifecycle, never settling inputs (owner, 2026-12-13)

Owner: "When starting and stopping the meeting the camera bubble appears for a moment and then goes away. Something is architecturally
wrong." R54 deleted the bubble; this applies the same check to the control Bar (R18.9). Pure: `MeetingSurface` (phase idle, starting,
live; ending is idle) with `WindowFacts` and `events(for:)`. Tests `MeetingSurfaceLifecycleTests`.

- R56.1. **Inputs.** The Bar shows from one state (`MeetingSurface`), driven only by events: the lifecycle (`startBegan`, `wentLive*`,
  `sessionEnded`, the close sheet), the person's choices (collapse, expand, toggle, close), and window reports. It had two other readers
  of window facts: a 0.5 s settle and a 1 s safety poll.
- R56.2. **Window reports are events, and only a live meeting hears them.** `MeetingSurface.events(for:)` turns the window's facts into
  events and returns none while idle, starting or ended. A window the model wants (go-live on the window, Expand, Reopen) that has not
  yet been reported is *opening*, not gone (`windowOpening`, event `windowAppeared`): a missing window is read as closed only after it
  was seen. Before, go-live on a layout that places the Meeting window read "no window yet" as "closed by code", the model chose the
  Bar, the Bar came up, then the window opened and the Bar went away (the same shape as the bubble). The same read after Expand from the
  Bar.
- R56.3. **Ending hides the Bar at once.** `MeetingControlBarController.render` orders the panel out whenever the model is not live
  (the panel itself still goes in `close`). The Bar is never drawn while starting, and appears only once live.
- R56.4. **Timers.** The 1 s safety poll is gone: every window change already arrives as a notification and an event. The 0.5 s settle
  stays, because a window dragged over or across the screen flaps its covered fact and the settle holds both surfaces for that time; it
  can only start in a live meeting (test `testSettleOnlyExistsWhileLive`). One one-shot remains, 3 s, only while a wanted window has not
  appeared: it looks once more, then sends `windowOpenTimedOut` so a window that never opens lands on the Bar (R18.9, never zero
  surfaces); it never polls.
- R56.5. **Other floating surfaces, checked.** The notch island is event-driven (notices, countdown, hold timers it owns). The Recording
  side panel follows `MeetingSurfaceOwner.send` (`RecordingPanelController.surfaceChanged`); its 0.5 s tick only refreshes content.
- Status: built 2026-12-13, check.sh green; **not tried live** (Start on a layout that places the Meeting window; Expand from the Bar).

### R57. One phone is one entry; the preview is never black (owner, 2026-12-13)

Owner, Record mode on Home: the dock chip said "Sibhim...-Fi) (2)" and the Camera pop-out's First camera was "Sibhimanyu's iPhone (Wi-Fi) (2)"; with Two cameras (First that phone, Second the MacBook camera) the Recording live preview was black. Pure: `WifiDeviceBook`, `WifiDeviceRules.mergeDuplicates` (`WifiDeviceRulesTests`), `CameraPictureRules.pane` / `previewShowsCard` (`CameraPictureRulesTests`).

**Root causes (evidence).**
1. *Duplicate:* the saved list `wifiPairedDevices` held two entries, both label "iPhone", kind phone, ids `e8ef8c48...` and `d3beef1f...`. The session log shows the same Mac address and ports every time (`listening on 192.168.68.71, http 8742, https 8743`), so it is not http versus https, not a changed IP and not a changed port: the page's origin did not change. What changed is the page's own id (`greenroomDeviceId`, kept only in the page's localStorage): at 12:45:18 a hello with a NEW id and a valid QR code arrived (`session starts: iPhone ...` then `... (2) paired`). A browser that does not give the page the same storage twice (another browser app on the phone: Chrome and Safari on iOS both say "iPhone"; a private tab; Safari clearing script storage after days) is a new id, and the Mac had no way to tell it from a second phone. The log did not say which of these it was (see R57.1 "page identity").
2. *Black:* the chip named the phone, so it was connected (Ready or Connected) and the Stage's main camera. A phone that is Ready but not sending has no fresh picture, and `StageInputBoard.snapshot` drops a phone frame older than 2 s (R42.2), so the Stage composes only its ink backdrop. Home's Recording preview of "Me" is the Stage's own picture (R25.3, first camera only), and the Second camera is not open before a take (R49.1), so nothing in the preview could show it: black. (The program's own "Me" on a take already drew the second alone, via `twoCameras(first: nil, ...)`.)

- R57.1. **One phone, one entry.** (a) One origin: the page is only ever served from `https://<ip>:<https port>` (the http port serves the intro that redirects to it), so there is no second origin to fix; the id is now also kept in a cookie (same host, 400 days) so a browser that clears script storage but not cookies keeps it, and the page tells the Mac's log once per connection `phone says: page identity: origin <origin>, id <8 chars> from storage|cookie|new, <browser>` so the next duplicate has its cause on record. (b) Merge rule: a NEW pairing (valid code, unknown id) whose label and kind match an existing entry that is not connected now replaces that entry, in its place in the list, without "(2)"; the slots that used the old id move to the new one (`CoordinatorController.wifiDeviceMerged`); log `<device> paired again with a new page id: it replaces the earlier one (<old> -> <new>) and keeps its camera slots`. Two phones of one label that are both connected stay distinct (nothing to replace); with no code nothing merges. (c) One-time cleanup at launch (UserDefaults `wifiDuplicatesMerged`): in each group of the same label and kind, entries a slot uses stay (none in a slot: the most recently seen stays); another entry that is older than the keeper is dropped and its slots (it has none) follow; entries in a slot are never touched. Log `<device> was paired twice: the older entry (...) is merged into ...`. Known limit: two real iPhones paired one after the other, the first not connected, count as one phone; pair the second while the first is connected, or keep both in slots, to keep two.
- R57.2. **The picture is never black.** `CameraPictureRules.pane(arrangement:firstHasPicture:secondHasPicture:)` is the one decision `ShotDrawing.cameraPicture` uses: both (Two), the first alone, the second alone (the first has no picture), or no camera (the calm card with the owner's name, R54.3). Home's live preview (the Stage picture) shows that card, with "No picture from <camera> yet.", once the Stage's first camera has had no picture for 2.5 s (`firstCameraSilent`, from `StageStatus.camerasLive`); it goes away the moment pictures come. Log: `Home's preview: <camera> has sent no picture for N s, so the preview shows the camera card, not black.` and `... is sending a picture again.` Not done: the preview does not draw the SECOND camera (it is opened only with a program); on a take the program draws it alone.
- Status: built 2026-12-13, check.sh green; **not tried with the phone** (the merge on a real second-browser pairing, the card on Home with a silent phone).


### R59. Follow me on stage (owner, 2026-12-13)

Owner: "In Record mode I should be able to screen-share and have two camera sources recorded. And I should also have the option to track the person who is moving on stage." Applies to the camera picture everywhere (meeting and Record mode).

- R59.1. **A per-camera option.** "Follow me" for each camera of the camera picture (the main camera, the second camera in Two cameras / Auto-switch; kept by camera id, `SavedSettings.followMeCameras`, so Auto-switch gives each camera its own). On, that camera's picture is a smooth crop that keeps the person framed. Detection: Vision on a 640 px copy of the camera's frame at most every 0.11 s (about 9 a second) on `CameraFollower`'s own queue (never the main thread, no full-size copy). Framing (`FollowFraming`, pure): the person's full height fills 70% of the crop, 10% head room, at most 85% of the crop width; the crop keeps the picture's own shape (a 16:9 camera stays 16:9, a portrait phone stays portrait, R55 then draws it as before); never tighter than 1/2.5 of the frame and never under 720 source pixels tall (a 1080p camera zooms to 1.5x at most); detections are smoothed (0.25 s); dead zone 8% of the crop for the centre and 10% for the size; pan eases over about 0.7 s, zoom 1.2 s, at most one frame width a second; nobody found: the crop holds for 2 s then eases out to the whole frame over 1.5 s; found again eases back in. Not done: lead room in the facing direction (the person is centred). Status: built, tested (`FollowFramingRulesTests`, `FollowMeRulesTests` incl. a presenter walking left to right, pausing, leaving and returning).
- R59.2. **It is the picture itself.** `FollowMeHub.shared.follow` is applied where the camera picture is drawn: `ChannelCompositor` (what Zoom gets, one camera or Two) and `ShotDrawing.cameraPicture` (every scene's My camera box, and Me including the corner while sharing). Record mode and meeting mode alike. Not applied to the Stage's own plain "Me" self-view on Home's preview (it is the Stage's picture, not the program's). Status: built; not tried live.
- R59.3. **Where it is set.** Settings > Devices > Camera picture: a "Follow me" switch under each camera picker (one camera: one switch), "Keeps you in frame as you move. Best with a wide camera." (`FollowMeRow`). Home's Camera pop-out gets its row later (another change is editing Home's tiles). Render: `scripts/render/devices-cameras.sh` (`camera-picture-devices-two-*.png`).
- R59.4. **Apple's Center Stage first.** A camera with a Center Stage format (`AVCaptureDevice.formats.contains { $0.isCenterStageSupported }`) gets Center Stage (`centerStageControlMode = .app`, `isCenterStageEnabled = true`, turned off again when no followed camera needs it) and no crop of ours; any other camera (most webcams, the Wi-Fi phone) gets the Vision crop. The session log says which, once per camera ("Follow me: X uses Apple's Center Stage." / "... has no Center Stage, so Greenroom keeps you in frame itself."). Center Stage is a system-wide switch, so it applies to every Center Stage camera, not only the followed one. Status: built; **not tried with a Center Stage camera**.
- R59.5. **Cost.** Detection runs only while the option is on and that camera's picture is being drawn (`CameraFollower.offer` is called from the drawing). The log says once, after 120 runs: "Follow me (main camera): person detection takes N ms a run on average over 120 runs."
- R59.6. **Trivial states, walked.** Two people: one is followed (the nearest to where the subject was; first the largest, nudged toward the middle); another takes over only when 1.3x bigger for 1.5 s, so a passer-by never pulls the crop. The person leaves: hold 2 s, ease out. Low light: detections under confidence 0.3 are ignored, so the crop holds then widens. Portrait phone: keeps its own shape (R55 draws the result). Auto-switch: followers are per camera id; the first slot is whichever camera the director has live (`syncFollowMe` runs on every cut). Toggled mid-recording: on eases in from the whole frame; off eases out (`FollowFraming.release`), never a jump. Not tried live: Vision on a real stage, Center Stage, the cost on a long take.
- R59.7. **Home has one "Follow me" switch** (Camera pop-out and the Record-mode Recording tile), under the pickers: it covers the cameras the picture uses now (`FollowMeRules.camerasInUse`: the main camera; both in Two cameras; the two the auto-switch cuts between) and reads on only when all of them follow (`homeIsOn`). Hidden with the camera off or no camera. Settings > Devices keeps one switch per camera.

### R60. Your camera's shape in the recording (owner, 2026-12-13)

Owner: "Say I don't want my cam view to look like that; maybe I want cutout or circle: where would I change that?" One setting, **Your camera in the recording: Rounded / Circle / Cutout**, in Settings > Recording ("When recording"); the Recording tile on Home gets it later. It applies wherever my camera sits OVER something in the recording; Zoom's picture is never shaped (R49). Pure: `CameraShapeRules` (+ `HeldValue`, `SegmentationCostMeter`), `MeScene`, `ShareCameraScene`; drawing `CameraShapeDrawing`, `CameraEffects.cutout`, `ShotDrawing.shapedCamera`.

- R60.1. Setting `recordingCameraShape` (`RecordingCameraShape`, default rounded = the standard look), saved, in `SettingsCatalog` (travels, key `recordingCameraShape`), new so it migrates nothing.
- R60.2. **Rounded**: the standard rounding and thin border (R48.3), as before. **Circle**: a circle of the box's shorter side, centred in the box, the picture centre-cropped to the square (no face detection: cheap, the face is usually mid-frame), thin border; with a Blur/Image look the circle shows the look. **Cutout**: the person only (raw camera, the look's background ignored) from the person mask the Stage already finds for Blur/Image (`CutoutPublisher`, `VNGeneratePersonSegmentationRequest`, refined by `MaskRefiner`: one segmentation a frame, never a second), soft edge (S-curve plus a feather), no border, a soft shadow from the outline, drawn 1.25 times larger from the bottom centre so head and shoulders fill the corner, and standing on the bottom edge when the box is within 6% of it (`cutoutBox`). No mask yet or Vision found nobody: Rounded for that frame; the last good mask is held 0.5 s (`HeldValue`) so nothing flickers. The mask goes to `StageLayerFrame.personMask`, never into the recorded layers (`mask` stays the look's).
- R60.3. Two cameras: Circle = two circles side by side; Cutout = both people cut out in the two halves of the box (the second camera's own capture finds its person; a phone over wifi has no mask, so Cutout falls back to Rounded for the pair); Rounded = as today. Zoom's two-camera picture (R49.1) is untouched.
- R60.4. `CameraShapeRules.isOver(rect, behind:)`: a box that fills the frame is a rectangle; a box is "over" when it overlaps a picture box drawn behind it. Used for a My camera box and for my camera as the sharer's in the corner; other people's cameras stay Rounded (`ShareCameraScene.cornerShape`). The Projector still leaves my camera out (R54.4).
- R60.5. Settings > Recording, "When recording": a row "Your camera in the recording", three tiles (Rounded / Circle / Cutout) with flat sample art, caption "Used where your camera sits over your screen. Zoom always gets the plain picture." Scene cards show the shape on a My camera box over a screen (`SceneSchematic`, environment `recordingCameraShape`); the editor canvas role cards do not.
- R60.6. Cost. Cutout turns segmentation on (`StageConfiguration.wantsPersonMask`, the second camera's `setWantsPersonMask`) even with Background None. Logs: "Camera N: finding the person for the Cutout shape (no Blur or Image behind you uses it)." once, then "...costs X ms a frame (average of 120)." every 120 frames. With Blur/Image on, the same segmentation serves both and nothing extra is logged. Not measured on hardware. Known cost: it runs while a Stage exists with the Cutout chosen, and for every open camera under Auto-switch, whether or not a scene shows the corner camera.
- R60.7. Trivial states, walked: no camera or camera off (card / screen alone, no shape); camera off in Share + camera; Two cameras; Cutout with Blur/Image (raw camera used); Cutout with no mask (Rounded); nobody sharing (Share + camera is Me); Scenes off; Record mode and meeting mode; scene card previews. Not done: the Home preview (another change), real mask edge quality on a real person, a phone camera as the main camera in Cutout (its Stage publisher does segment).
- R60.8. (Owner, supersedes R54.3.) **Me** is exactly my video channel: the camera picture as the meeting sees it (R49: one camera, two, auto-switch, with its look), full frame, always; it never shows the screen, even while I share. No camera: the calm name card (`MeScene.decide(camera:)`). **Share + camera** is whoever is sharing (may be me): their screen with their camera in the standard corner; when I share, my screen and my camera picture in the corner, where the R60 shape applies. Nobody sharing: the Me picture, never an empty scene (`ShareCameraScene.decide`, the built-in design falling back to Me, `DirectorRules.layout`). **Scenes off** follows sharing by itself: Share + camera (Me when nobody shares): in a meeting the built-in scene, in Record mode the legacy shot with my screen and camera (`StudioSwitchRules.scenesOffShot`). The Projector: Me is the calm card; Share + camera with me sharing is my screen alone.
- R60.9. **On Home too:** the same three tiles ("Your camera in the recording", Rounded / Circle / Cutout, one caption) in Meeting mode's Recording pop-out and Record mode's Recording tile (`HomeCameraShapeSection`), above "Saved in". One saved setting.
- Status: see P50. Tests `CameraShapeRulesTests`. Renders `scripts/render/camera-shape.sh` (`.context/camera-shape-*.png`), `studio-page.sh` (`camera-shape-*`).

### R61. Record mode: pick cameras and screen, arrange them on the live preview (owner, 2026-12-14)

Owner (screenshot of Record mode's preview, two cameras as one small picture in the corner): "I should be able to resize and place cameras and screens. The workflow for record mode: I add the number of cameras I want, one or two, then I select if I want to screen share or not, and whatever I have selected shows up in the live preview, and throughout the app I should be able to drag around and edit from the live preview." Supersedes, for Record mode only, R49's "the camera is one picture" and R58's starting scenes. Meeting mode and Zoom's channel are unchanged (R49 still decides what Zoom gets).

- R61.1. **Pieces.** A Record take shows up to three pieces, each its own box: **Camera 1** (always, the main camera with its look), **Camera 2** (when the camera choice is Two cameras and a second camera is set), **Screen** (when something is shared; Share off has no Screen piece). Auto-switch in Record mode is one camera piece showing the faced camera. No scenes in Record mode: the Recording tile has no "Starting scene" rows; the take records the arrangement.
- R61.2. **The two choices** live on Home's Recording tile (Record mode): cameras One / Two (the existing camera mode tiles; Two shows its second-camera picker) and the Screen tile (what to share, or Off). Nothing else decides what is in the recording.
- R61.3. **Starting arrangements** (16:9, `ShotStandard` margins): one camera = full frame; two cameras = side by side, halves; screen + one camera = screen full, camera in the standard corner; screen + two cameras = screen full, the two cameras as two corner boxes side by side along the bottom right (the standard gap between).
- R61.4. **Each combination remembers its own arrangement** (one camera, two cameras, screen + one, screen + two), saved across launches (`recordArrangement`). Editing one never moves another. "Reset arrangement" puts the current combination back to R61.3.
- R61.5. **Editing on the live preview.** Hover a piece: thin outline and its name. Drag to move; the four corners and four edges resize; snapping and guides are the scene editor's (`ShotEditorRules.snapMove`/`snapResize`), never off the canvas, never under `ShotBox.minimum`. Cameras are always above the screen; between cameras, the one last touched is on top. A camera fills its box (cropped; a portrait camera follows R55); the screen is shown whole. Camera shape (R60) applies to a camera that sits over the screen. Edits are saved when the drag ends and drawn live during it.
- R61.6. **Everywhere the Record-mode live preview is**: Home's preview, and while a take records, the same preview (edits change the take from that frame on). The preview shows the real pictures; a piece with no picture yet shows its name card in its box.
- R61.7. Trivial states: camera off (no camera piece; the screen alone, or the calm card with nothing); Two chosen but the second camera unplugged (the Camera 2 piece drops out; its saved place is kept); share chosen but Screen Recording not allowed (the Screen piece shows its card); the share window closed (as R58.3); a piece dragged to the very edge (clamped).
- R61.8. Meeting mode: dragging on the Recording preview edits the scene that is on air (or starts) the same way. Which scene: on air when a program is up, else the starting scene; Scenes off = the Share + camera scene (the director now takes it from the library, so the edit reaches the recording). Edits go to the library, then the director sees the changed library in its next snapshot (R65.2, R123). Status: built (`MeetingArrangeRules`, tests); untested live: the picture updates at drag end, not during it.
- R61.9. (Revised 2026-12-14, owner: "the screen in the recording is getting cut off".) A screen is never cropped: it fills its box only when the shapes match; otherwise (16:10 and 3:2 included) it is shown whole over a blurred copy of itself (R55). Never plain black bars anywhere in the recording.
- Status (2026-12-14): R61.1-R61.4, R61.7, R61.9 built on branch record-pieces (rules, roles, drawing, coordinator, Recording tile); R61.5, R61.6, R61.8 are the UI and preview work.

### R62. One picture of the recording: the preview IS the recording (owner, 2026-12-14)

Owner (Home, Meeting mode, Share + camera, Cutout chosen; the preview still drew a rounded camera): "even though I change these they are not being changed. All of these are architectural issues and not patches." Cause: Home's Recording preview was a second drawing of the recording (`PreviewModeRules`/`HomePreviewScene`/`PreviewBoardView`) that re-implemented the scenes and never knew the camera shape, the chat or reactions style, two cameras, or the arrangement; and each setting reached the program by its own `program?.setX` call, only when a program existed. Every new setting had to be added twice and drifted.

- R62.1. **One renderer.** The `ProgramCompositor` is the only thing that draws the recording. Home's Recording preview, the Recording panel's preview, the Projector and the recorder all show its frames. The recording-only preview drawing (`HomePreviewScene`, the Recording board in `PreviewModeRules`/`PreviewBoardView`) is deleted. The Meeting tab keeps showing what Zoom gets, from the real channel compositor (R57.3).
- R62.2. **The program runs while something watches it**: a take, Home's Recording preview while visible, the Projector, the Recording panel. A viewer count (like the second camera's open reasons) starts and stops it; none = no program, no cost. The preview may ask for a smaller, slower feed (e.g. 640x360 at 15 fps) without changing the recording.
- R62.3. **One configuration.** Everything the recording depends on (shot or Record arrangement, camera plan and second camera, camera shape, overlays and their style, speaker fades, names, record mode) is one value `ProgramConfiguration`, made by a pure function from the coordinator's state and applied in one place whenever any input changes (and when a program starts). No other code calls the program's setters. A new setting is added to that value once and the preview, the take and the Projector all follow.
- R62.4. Before a meeting, chat and reactions in the preview are sample messages drawn by the program itself (preview only, never recorded; `OverlayDemoRules`). Stage never plays the sample: it is its own session mode (stage-mode S2.6), and `mode == .meeting` leaves it out.
- R62.5. Tests: the configuration function (every setting reaches it; Record vs Meeting); the viewer count (start, stop, overlapping viewers). Render: Home's Recording preview with Cutout, Circle, two cameras.
- **Status (2026-12-14):** built on branch sibhimanyu/one-program. `ProgramConfiguration` + `ProgramConfigurationRules.make` (pure), `ProgramCompositor.apply` (idempotent, the only settings entry), `CoordinatorController+ProgramConfig.swift` (one pipeline), `ProgramViewerRules` and a viewer set with the two log lines, `ProgramPreviewController` (640 px / 15 fps sink) behind `ProgramPreviewView` (with an `overlay` slot). Deleted: `HomePreviewScene`, `CroppedLivePicture`, the Recording board in `PreviewModeRules`/`PreviewBoardView`, `PreviewOverlayView`, `OverlayPreviewSource`, the Recording tab's workspace outlines. Program lifetime is still the stage's lifetime (the stage is held by Home's preview, a session and the panel, which are exactly the viewers); the viewer set drives the log, the sample chat rule and the preview feed. Render: `scripts/render/program-preview.sh`. Not live-tested in the app.

### R63. A session's Timeline (owner, 2026-12-14)

Owner: "When I am watching the video, at the side I have the Notes tab; instead change that to Timeline and have everything that happened there with a filter: clips, notes, comments, reactions, etc. That way I can remove comments post video from there as well, and view clips and everything easily on the timeline."

- R63.1. The session page's side card: **Timeline** replaces **Notes** and **Chat** (Transcript, Takes, Voices, Links stay). One time-ordered list of everything in the take: clips, notes, chat messages, reactions, scene cuts, share starts and stops, pauses. Each row: time, a glyph, who/what, one line. Click seeks the video; the row at the playhead is marked while playing (as the chat panel does today).
- R63.2. **Filter**: chips (Clips, Notes, Chat, Reactions, Moments), only those with something behind them, wrapping onto a second line at the side card's width (no sideways scrolling). There is no All chip: tapping the chosen chip again unselects it and shows everything. "Export all clips" shows only when the list shows clips (no chip or Clips) and the take has clips. Chat and note rows wrap to 3 lines; the choice is remembered per app run. Empty: one calm line.
- R63.3. Reactions are logged per take (like the chat log, crash-safe JSONL then a final file) so they can be listed; takes from before have none.
- R63.4. **Removing a comment or reaction from the video**: a row's menu "Remove from the video" marks it hidden (saved beside the take, undoable, the row stays dimmed with "Removed"). What that changes depends on R63.6.
- R63.5. Clips play from their row (the existing clip actions move here); notes keep add / edit / delete.
- R63.6. (Owner, choice A.) **Chat and reactions are never drawn into the take's video file.** The recorder gets the program picture without overlays; the live preview and the Projector still show them. The take saves what is needed to draw them later: the chat log, the reactions log (R63.3) and, over time, where the overlays sat and their style (the shot's overlay regions and the overlay settings, logged on every change). The session page's player draws them on top while watching (the same `OverlayDrawing` the program uses, R62's one-renderer rule), and every export (clips, Edit mode, share) burns them in, leaving out what was removed (R63.4). The raw file in Finder has none; the session page says so once ("Chat and reactions are added when you export."). Takes from before keep theirs burned in and the Timeline says "Already in this video" on their chat rows (Remove is off).
- Status (2026-12-14): R63.1 to R63.5 built, tests pass (`SessionTimelineRulesTests`); render `scripts/render/session-timeline.sh`. Not tried in the running app. R63.3 reactions are logged only for takes that save chat; a crashed take's `.reactions.jsonl` is listed but not finalised by the launch recovery. R63.4 saves the marks only: the MP4 and the overlay drawing are unchanged until R63.6. The chip row hides when the take has fewer than two sorts of thing.
- Status R63.6 / R64.2 (2026-12-14, branch clean-take): built, not tried in the running app. The program renders the recorder a picture WITHOUT chat and reactions (`StageOverlayFreeSink`; a second render adds them for the meeting sender and previews only when something shows). The take saves `<take>.layout.jsonl` then `.layout.json` (`ProgramLayoutTimeline`, version 1, `overlaysBurnedIn:false`; absent = burned in): layout snapshots on every change (shot boxes, camera shape, chat/reactions on, Chat and Reactions boxes) plus each chat message shown or hidden (with its words) and each reaction that arrived while Reactions were on, so playback needs no chat log. The session page player lays `OverlayDrawing`'s output over the video at the playhead (30 times a second, 960 px wide, leaving out removed items); clip export and Edit mode's flat export draw them in. Old takes: Timeline rows say "Already in this video", Remove is off. Left: Edit mode export with a crop or a joined clip has no overlays; the clip-buffer ("save the last N minutes") clips and the Screenroom exports have none; a crashed take's `.layout.jsonl` is read as it is but not finalised by the launch recovery; chat and reactions are drawn from the timeline whether or not "Save the chat" is on, but only rows from the saved logs can be removed.
- Status R63.6 finished video (2026-12-14, branch finished-video): built, unit and synthetic-take export tests pass (`FinishedVideoRulesTests`, `FinishedVideoExportTests`), not tried in the running app. ONE module, `FinishedVideo` (`App/Recording/FinishedVideo.swift`, decisions in `FinishedVideoRules.swift`), is how every output gets its picture, drawing chat and reactions (minus removals) through `OverlayBurnIn`/`OverlayDrawing`: YouTube upload (manual and automatic, a drawn temp copy that is deleted after), clip export from a take, clip-buffer clips (the recorder notes which take and what time the replay ends: `noteReplay`), Screenroom's annotated video, Edit mode's save and Edit mode's flat preview (same `editComposition`, so crop, cuts, speed and joined takes show and save alike; each joined take draws its OWN chat). Takes with overlays burned in, or nothing showing in the stretch, pass through unchanged (clips stay lossless copies). Untested live: a real recorded take; clip-buffer clips line up within a segment or two of the truth (no pause mapping) and a buffer kept with no recording has no timeline so its clips have none; Finder/AirDrop reveal the raw file (no Share copy exists); composed takes draw them in `TakeComposer` as before.

### R64. Every take is stored as layers, plus a flat copy (owner, 2026-12-14)

Owner: "We should store them as separate layers. Even the screen and video can be separate layers so the blur only applies at one place, or so we can move the video across the video later as well." Then: keep a flat copy too (choice A). Builds on docs/specs/recording-layers.md and editor-layers.md (stage 1 to 3, built for the old one-camera Stage and switched off by R37 for size); supersedes R37.1's "Save layers for editing: always off".

- R64.1. Every take saves, beside its MP4: the **screen** at its own shape (never fitted to 16:9, so fill or fit is decided at composition, R61.9); **Camera 1** and **Camera 2** each raw (no look) with the person mask; the **layout timeline** from the program (the shot or Record arrangement's boxes, camera shape, look settings, overlay regions and style, every change timed); the **chat and reactions logs** (R63.3) and the removal marks (R63.4).
- R64.1 decision (2026-12-14, layer-storage): layers are saved **only in Record takes** (`TakeLayerPolicy`). A meeting take with another person or Zoom's own share in the picture cannot compose from layers (they exist only in the flat copy, `TakeComposeRules`), so its 2 to 4 GB an hour was disk spent on files nothing could use; a meeting take keeps the flat copy, voices, chat, reactions and the layout timeline. When other people's video and Zoom's share are saved as layers, pass `othersSavedAsLayers: true` and meetings follow.
- R64.2. **The flat copy** is the take's MP4: the program picture WITHOUT chat and reactions (R63.6), crash-safe as today, opens and shares instantly, clips cut from it.
- R64.3. **One drawer.** Watching on the session page, Edit mode and every export compose from the layers with the program's own drawing (`ShotDrawing` + `OverlayDrawing`, R62), so a look, shape or position can change after the take: blur/background applied once at composition, the camera moved or resized by dragging in Edit mode's player (the R61.5 arranger), removed comments left out. Watching shows the flat copy with the overlays drawn on top until an edit exists; then it composes.
- R64.4. Size: about 3 GB an hour for the layers plus about 1.5 GB for the flat copy (to measure). A take whose layers fail (disk, encoder) still has its flat copy; the session page says what cannot be edited.
- R64.5. Old takes (no layers, or one-camera layers) keep working with what they have.
- Status (2026-12-14, branch take-layers): R64.1 media files, R64.4, R64.5 built; layers are always saved (`CoordinatorController.saveLayersForEditing` is constant true, superseding R37.1). Screen at its own shape (`screen.mp4`, long side at most 2560, even sides, HEVC 4/8 Mbps), Camera 1 raw `camera.mov` (or `camera.mp4` + `mask.mp4`), Camera 2 raw `camera2.mov` (or `camera2.mp4` + `mask2.mp4`) when two cameras are drawn (the program adds `camera2`/`camera2Mask` to the relayed `StageLayerFrame`; never while the camera is out of the picture). Each camera has its own writer and queue (`CameraLayerWriter`); a failing layer stops alone, `layers.json` says `failed` with a reason, and the session page's Timeline tab shows one line ("Camera 2 could not be saved for editing. The recording itself is complete."). Pauses are the MP4's own (same clock mapping), so layers stay in sync. The measured MB a minute is logged once at stop. **Not built**: the layout/overlay timeline file (clean-take), composing from layers and Edit-mode dragging (R64.3). **R64.3 must read**: `layers.json` through `TakeLayerManifest` (`entries`: file, maskFile, size, startOffset, status per `screen`/`camera1`/`camera2`; skip entries not `ok`), the per-camera files from the first frame (startOffset added), the mask in the alpha of the `.mov` or in the mask file, and the screen's place in its file from each scene's `plateRect` (now the file's own fit rect). `layers.json` keeps `version: 1` so the old editor path still opens one-camera takes; Camera 2 is an additive `tracks.camera2`. The person mask exists only while a Cutout shape, Blur or Image look, or a green screen asks for it (R60.3, R67); with none of those, alpha is opaque (no mask file content). Expected cost with two cameras and a screen: three extra encoders (about 4 + 5 + 5 Mbps, about 6 GB/h of layers at the average bitrates, against the spec's 3 GB/h for one camera and a screen) beside the flat copy; not measured live. Untested live: two real cameras, a real screen, pause/resume across layers, hardware-alpha fallback for Camera 2.
- Status R64.3 (2026-12-14, branch edit-from-layers): built, not tried in the running app or on a real layered take. **The edit model** (simplest correct): ONE per-take arrangement saved beside the take as `<take>.arrange.json` (`TakeArrangement`, version 1, pure Codable): where Camera 1 and Camera 2 sit (program space) and the camera look; it applies to the WHOLE take (a camera's box in the arrangement replaces that camera's box in every layout snapshot; the recorded layout still decides everything else over time). Nothing recorded is changed; an empty arrangement is no file. **Composing**: Edit mode's "Edit from layers" switch (off on opening, on when an arrangement exists) makes the preview and every export from Edit mode draw each frame from the layers with the program's own drawing (`TakeComposer`: `ShotDrawing` for the boxes from the layout timeline's snapshot at that time, `OverlayDrawing` through `OverlayBurnIn.Painter` for chat and reactions minus the removal marks), inside the existing `LayerVideoCompositor` (a third instruction kind, so crop, effects, joined clips and the one-pass export are the old path's). The look (Blur or a picture behind the person) is applied once, on Camera 1's layer with its mask (`CameraEffects.apply`, as the Stage did); only Camera 1 has a look (Camera 2 is drawn raw, as the program draws it). The layout snapshot now also records the camera look and the shot's backdrop (`look`, `lookImage`, `backgroundKind`, `backgroundColour`, additive, absent in earlier files). Dragging: `PreviewArranger` over the player's picture, moves and resizes the camera boxes at the playhead; a drag shows live and one undo step is made on release. **Which takes compose** (`TakeComposeRules.decide`): a layout timeline with `overlaysBurnedIn:false` and every layer a layout draws saved `ok`. Otherwise the flat copy and one calm line: a layer failed or is missing ("Camera 2 could not be saved for editing, so this take is edited from the recording."), another person's picture or Zoom's own share was in the picture (only in the recording), or no layers at all. Takes from before the timeline keep the older "Edit from layers" path unchanged. A camera with no recorded person mask (no Cutout shape, Blur or Image on): "This camera was recorded without a person cut-out, so its background cannot be changed. It can still be moved and resized." (the Look row is replaced by that line; moving works). **Watching** on the session page shows the flat MP4 with overlays drawn over it until an arrangement exists, then composes (`TakeComposedPlayback`). Tests: `TakeComposeRulesTests` (decisions, masks, look, arrangement model and file, layout at a time with the arrangement, watching, fallbacks); `scripts/render/take-compose.sh` builds a small synthetic layered take (colour blocks, never real footage) and runs the real composer on it (4 PNGs, and 194 frames a second at 1920x1080 on this Mac with H.264 stand-in layers; real HEVC alpha layers decode slower). **Untested live**: a real recorded layered take, HEVC-with-alpha decode cost of three layers in the player, colour match of the layers against the flat copy (layer files are tagged BT.709 over the picture's own values, read untagged as in the older path), pause/resume alignment of layers, Follow me (the live crop is left out of a composed take, so a take recorded with Follow me on is composed without that crop), the screen's `plateRect` crop with a window resized mid-take, a crashed take. **Left**: clip export and "Share" from the session page, the clip-buffer clips and the Screenroom exports still cut the flat copy (with overlays, R63.6) and do not compose from an arrangement; "Me" and two-camera "My camera" pictures are not composed (flat copy, their arrangement is not kept); one arrangement for the whole take (no per-moment moves); the owner's name on a name chip reads "You".
- Status R64.1 shot boxes (2026-12-14, branch shot-boxes): built, unit tests pass (`ShotBoxRulesTests`), not tried on a real take. The layout timeline now records real boxes for EVERY shot: `ShotBoxRules.result(shot:sources:)` (pure, `App/Stage/ShotBoxRules.swift`) gives a designed shot's `ShotDesignRules.resolve` boxes and a built-in's `DirectorRules.layout` cells (Me, Active speaker, One person, Side by side, Everyone as one grid box, Share + camera with its corner and width, the R60.8 fallbacks to Me), so a stretch on a built-in composes back the same picture and a take of only built-ins is composable. Format unchanged (still version 1; the `boxes` field is just no longer empty for built-ins). `TakeComposeRules.decide`: a take whose snapshots hold no picture box (written before this) is edited from the recording with its own line (`noBoxesLine`), never "saved no layers" (that line is for a take with no layers at all) and never composed as "Me". Not built: built-ins carry no Chat/Reactions boxes (the overlays sit in their corner, as the program draws them); old takes keep the flat copy.

- R64.6. **The clip buffer sleeps while a take records.** It encoded a second copy of the picture nobody uses during a take (a clip key marks the take). The take's start drops its encoder and ring; when the take ends it starts again from nothing, so "save the last N minutes" works outside takes and, after the first segment, right after one. (`ClipBufferRules`)
- R64.7. **Editing files, on the session page.** A take with layers shows one quiet line in the Timeline tab, "Editing files: 3.2 GB", and Remove. Remove asks "Remove the editing files?" ("The video stays. You won't be able to move cameras or change the background afterwards.") and deletes only the layers folder and the camera moves that depend on it (`TakeFolder.removeLayers`); the MP4, voices, chat, reactions, layout timeline and removed comments stay, and the take's capabilities read as a take with no layers. Not shown on the take that is recording.
- Status R64.1 decision / R64.6 / R64.7 (2026-12-14, branch layer-storage): built, tests pass, not tried in the running app. Untested live: the buffer's restart after a real take (first segment arrives about 2 s later), the confirm dialog and row in the real session page, a composed player swapping back to the flat video on Remove. Old meeting takes with layers keep theirs.
- Status R64.3 one engine (2026-12-14, branch one-editor): the layout-timeline path is now the ONLY layer editor. The older "Edit from layers" (per-stretch hide camera, screen-only blur, screen zoom, keyframed camera moves) was brought onto it as timed `edits` inside `TakeArrangement` (`<take>.arrange.json`), resolved by `TakeEditRules.resolve` over the recorded layout and drawn by `TakeComposer` (`ScreenEditsDrawing` blurs or zooms the screen picture before it is placed, so the face is never blurred); the older engine (`EditorLayers`, `LayerFrameRebuilder`, scene overrides, `layers-edit.json`) is deleted; takes from before the layout timeline are read through `LegacyLayerAdapter` into the same model. One truth from `TakeFolder`'s capabilities drives every message and control (`TakeEditRules`); "Edit from layers" is on by default whenever a take can be composed. The composed picture reaches preview, save and Watch through `FinishedVideo.composedEdit`. Spec: `docs/specs/editor-layers.md` "One engine". Tests: `TakeEditRulesTests`, `LegacyLayerAdapterTests`, `LayerEditsTests`. **Untested live** (no window was opened): a real layered take in the Edit page, HEVC-alpha decode while a blur runs, the camera bubble ("From here on") against the arranger, the adapted picture of a real old take. **Not built** (next steps): timed arrangement of the cameras in the same document, one `T.edit.json`; per-stretch camera shape and background (the look is whole-take). The render harnesses `scripts/render/editor-p4.sh`, `editor-p5.sh`, `editor-p6.sh` stage the deleted `EditorLayers`/`LayerSource` and need porting (not run, by instruction); `scripts/render/editor-layers.sh` and `scripts/rebuild-layers.sh` were deleted with the engine they tested.
- Status R64.3 camera moves as stretches (2026-12-14, branch edit-document, edit-audit P5): a camera drag in Edit mode changes the camera from the playhead on until its next move (the picker's default, "From here on"); "For the whole take" is an explicit choice (one key at 0). Whole-take boxes in `<take>.arrange.json` are read as a key at 0. Tests: `CameraMoveScopeTests` (the audit's scenario: a drag at 0:10 leaves 0:03 as recorded). Not tried in the running app.
- Status R63.4/R64.3 one edit document (2026-12-14, branch edit-document, edit-audit P7): every edit of a take is `<take>.edit.json` (`TakeEditDocument`, via `TakeFolder.readEdit/saveEdit/updateEdit`): trim, cuts, speed, crop, joins, text, music, voice mix, the arrangement and its timed edits, the Timeline removals. The older `.arrange.json`, `.timeline-edits.json` and voices `editor-mix.json` are read into it and removed at the next save. Edit mode restores exactly the saved edit on reopening and saves as it goes; Save renders from the original take (opening an Edited video opens its original), so no more "Edited - Edited - Edited" chains. See editor-layers.md E4. Tests: `TakeEditDocumentTests`. Not tried in the running app; the Back / switch-take dialogs have new wording and a "keep edits" button that nobody has clicked.

### R65. One Program director and one session mode (owner, 2026-12-14)

- R65.1. **One session mode.** `SessionMode` (`meeting` or `record`) is one value owned by the coordinator. It follows Home's mode switch while nothing runs (including while Home's preview has already made the program) and is held through the session and the take. Every decision about the recording reads it; nothing else decides "is this Record mode".
- R65.2. **One director.** `ProgramDirector` (pure, `App/Stage/ProgramDirector.swift`) decides which shot is on the recording. The coordinator gives it one snapshot of program inputs and tells it of only six events (R123), and applies the one Decision it gets back (shot, fade, reason) through `applyProgramConfiguration()`. No other code sets the shot or writes the switcher state.
- R65.3. **Record mode ignores scenes.** In Record mode every event that would cut to a scene, and the Scenes switch, resolves to the arrangement of the live pieces (R61). A Record take started from a program made earlier by Home's preview begins on the arrangement, and moving a piece on Home's preview with no take redraws the preview at once (R61.5).
- R65.4. **Scenes off follows sharing** (R41.2, R60.8): the shot is Share + camera, which is Me when nobody shares.
- R65.5. **Automatic switching does not need the panel.** The coordinator ticks the director while a program exists: someone starting to share lines their shot up in Next, a lined-up shot that lost its source clears with a reason, notices fade, and a share ending cuts back (R30.8), whether or not the Recording panel is open. The panel renders a snapshot the coordinator publishes and sends its cuts as events.
- R65.6. Tests go through the director's interface (`ProgramDirectorTests`).

### R66. One owner for the second camera (architecture, 2026-12-14)

Before: eighteen calls to `syncCamera2`/`stopCamera2` in five files; the "should it be open" decision was inline in the coordinator (`meetingNeeds`, `programNeeds`, `previewNeeds`) and `syncCamera2` was a general camera pump (wifi server, follow me, camera picture, relay targets, capture). Triggers existed for things that never decided it (the live shot, the open panel, the shot library). Home's view wrote a compositor into the coordinator, whose `didSet` reopened the camera.

- R66.1. **One module, `SecondCamera`** (`App/Stage/SecondCamera.swift`; its pure decision in `SecondCameraRules.swift`). Interface: `want(_ consumer, target:)` and `letGo(_ consumer)` with consumers `meeting`, `program`, `preview`; `update(plan:source:)` for the two facts that are not a consumer's (the camera plan, and the source: a device by id, or the phone over wifi). It opens while any consumer wants it and the plan needs a second camera (`CameraPictureRules.needsSecondCamera`), sends each frame to the wanting consumers' targets only, and closes when none wants it or the plan is One or Auto-switch. One log line each way ("The second camera opened for ...", "The second camera closed: nothing draws it now.").
- R66.2. **The capture is behind a seam** (`SecondCameraOpener` / `SecondCameraCapture`): the real adapter opens the Mac camera (`CutoutPublisher`, with the camera-permission and in-use lines); the phone over wifi has no capture, its pictures come in through `sendPhoneFrame`; tests use a fake. A source change while open restarts it; a target that is gone counts as no consumer.
- R66.3. **Consumers say when they need it**, once: the meeting channel when it is made and when it goes (`tearDownChannels`), the program when it is made and when it goes, Home's preview through `previewWantsSecondCamera(target:)` / `previewReleasedSecondCamera()` (the view no longer writes into the coordinator). The coordinator's `cameraSetupChanged()` is only for facts about the cameras (a setting, a device plugged or unplugged, a phone coming or going): it resolves the camera picture and hands the plan and source on. The wifi server (`syncWifiCamera`), Follow me (`syncFollowMe`) and the camera picture (`updateCameraPicture`) are their own calls, not part of opening the camera.
- R66.4. Deleted: `syncCamera2`, `stopCamera2`, `Camera2Relay`, `CameraPictureRules.secondCameraOpens` and `secondCameraDrawers`, and the triggers that never decided anything (the live shot, the Recording panel opening, the shot library changing).
- R66.5. Tests (`SecondCameraRulesTests`, `SecondCameraTests`): open and close by consumers; overlapping consumers; plan to One while wanted closes and back to Two reopens; phone source vs device; source change while open restarts; frames reach only the wanting consumers' targets; a dead target is no consumer; the open failure line.
- **Status (2026-12-14):** built on branch sibhimanyu/camera2-owner. Not tried in the running app. `setShot` still calls an empty deprecated `syncCamera2()` shim (the Recording panel's change owns that function); delete both together.

### R67. Green screen or person finding, chosen by itself (owner, 2026-12-14)

Owner: "Can we make it so that it automatically switches from using greenscreen and using auto bg remove when needed for cutout view?" No setting.

- R67.1. Each camera (Camera 1, Camera 2) watches its own picture: a cheap check about once a second on a small copy measures how much of the background (outside the person, else the frame's border band) is screen green. A green screen is found after about 2 s of clearly green background and lost after about 2 s without it (hysteresis, so lighting flicker never toggles it).
- R67.2. With a green screen, the person mask comes from the green-screen key (the tuned keyer in `StageRenderer`: similarity, smoothness, spill pulled to grey) instead of person finding, for everything that uses the mask: the recording's Cutout (R60.2) and Zoom's Blur / Image look (R49). Without one, person finding as today.
- R67.3. Green clothing or a partial screen: the key never removes the person. Person finding keeps running at a low rate (about 5 a second) as a guard, and the key's mask is united with it; where the screen does not reach (frame edges outside the green), the person-finding mask decides.
- R67.4. One line in the log each way ("Camera 1: green screen found; cutting out with it." / "...gone; finding the person instead."). Settings > Devices shows a quiet note "Green screen in use" under the camera's look while that camera's screen is found (with two cameras: "Camera 1: green screen in use" and so on); it goes when the screen is lost.
- R67.5. Cost: keying is cheaper than person finding; with a green screen, person finding drops to the guard rate. Measured on this Mac and logged like R60.6.
- R67.6. A phone over wifi has no mask today (R60.3); the key works on its picture too, so a phone in front of a green screen gets Cutout.
- R67.7. The cutout never trails (owner, 2026-12-23: green round a waving hand). While keying, the guard is up to 0.2 s old, so it may only add green CLOTHES: pixels that were green and inside the guard on the guard's own frame, in pieces wide enough to be clothing. The key's mask is not smoothed over time. Person finding's mask still is, but a pixel that changed a lot follows at once.
- R67.9. **Plain removal when the screen fills the picture** (owner, 2026-12-23, amends R67.3). Once everything round the person is green for two looks (about 2 s), person finding stops and the key alone makes the cutout; green clothes then turn see-through, which the owner accepted. When the room shows at the top or a side again, person finding comes back as the guard. One log line each way.
- R67.8. A found screen is remembered while no scene uses the mask, so the next cutout is keyed from its first frame.
- Status (2026-12-14): built, `check.sh` green (`GreenScreenRulesTests`, `SecondCameraTests`); renders `.context/green-screen-*.png` (generated figures: full screen, green clothes, partial screen, corner of room, no green; `scripts/render/green-screen.sh`). **Not tried with a real green screen** (thresholds, the key's similarity on a real lit screen, Vision's real guard mask and its edge looseness are all unmeasured). Design: `GreenScreenRules` (pure) + `GreenScreenTracker` per camera inside `CutoutPublisher` (the one place the mask source switches; Cutout, Blur/Image and layers all read the same `personMask`). Inside the screen's reach the guard is eroded (~1% of the width) so Vision's loose edge never brings the green back; spill is pulled only in a band just inside the mask edge and only where the key itself saw the person, so green clothes keep their colour. The despilled picture replaces `Frame.raw`, so Zoom's plain camera also has a clean person edge (the screen itself stays as the camera saw it). Cost on a generated 720p frame, optimised build: about 5 to 10 ms a frame for the key (mask, union, refine, spill render), against Vision's ~12 ms (R60), and Vision drops to ~5 a second; real numbers come from the "green screen key costs" log lines. No setting. R67.4's note is built (2026-12-14, `GreenScreenRules.noteLines`, `CutoutPublisher.onGreenScreen` -> `StageStatus.greenScreenFound` -> `CoordinatorController.greenScreenFound` -> `CameraPictureContent` under Mirror; tested as pure lines only; **not seen live**: it shows only while the picture runs, so it needs a real screen and a meeting or Record session).

### R68. The camera's background on Home (owner, 2026-12-14)

Owner: "I should be able to set blur bg or image bg and so on. That is what the camera settings is after all." Home's Camera pop-out (and Record mode's merged Recording tile) had no way to set the look. **Amends R49.3** (the look was Settings > Devices only). No new setting: the same `look` (`cameraBackground`, `cameraBackgroundImage`, `cameraMirror`) as Settings > Devices; both read and write it, so they stay in sync. Pure: `HomeCameraLookRules`; drawing `HomeCameraBackgroundSection` (`HomeCameraModeContent.swift`).

- R68.1. **Background**, under the camera list / pickers and above Follow me: two tiles, **Blur** and **Image**, in the Home tile style. Nothing selected is no background (R46): the selected tile tapped again turns it off; there is no "None" tile. Tooltip and VoiceOver hint on the selected tile: "Click again for no background".
- R68.2. Choosing Image reveals (`Collapsible`, animated; folds away when not Image) a row of the library pictures (the five bundled ones, then "Yours" when the user has one) with the chosen one ticked, and a "+" that opens the existing chooser (`chooseCameraBackgroundImage`, which also selects Image).
- R68.3. **One caption, true by mode.** Meeting: "Everyone in the meeting sees this background. The recording's Cutout always uses your plain camera." Record mode: "The recording shows this background." (no meeting words, R49.4). Two cameras adds " It goes on your first camera." because the look is drawn on the first camera's picture only (R49.1); Auto-switch and a phone as the main camera use the same path as a plain camera, so they say nothing extra.
- R68.4. A saved custom picture whose file is gone: its "Yours" thumb shows as missing (grey with a picture symbol), still ticked; the drawing falls back as `CameraEffects` does.
- R68.5. **Trivial states.** Camera off: Background and Mirror are hidden, like Follow me. No camera device: only the "No camera found" note. Nothing selected: no tiles ticked, no pictures. Settings > Devices keeps its segmented control (None / Blur / Image); making it tiles too was left alone (it is the Settings page's own style).
- R68.6. **Mirror my camera** is a switch row next to Follow me (the same setting and words as Settings > Devices).
- Status (2026-12-14): built; tests `HomeCameraLookRulesTests`; renders `scripts/render/devices-cameras.sh` (`home-camera-look-*`). Not tried in the running app.

### R69. Your screen inside your video, as an option (owner, 2026-12-14, choice A)

Owner: "What if the person wants to send both screen and video through the video channel? Sending individual streams should be the default, but how can we present that as an option?" Decided (A): a choice in the Share pop-out. Amends R49 (what Zoom gets) only while the choice is In my video.

- R69.1. **The choice.** One saved setting `shareDelivery`: `asShare` (default, today: plain camera to the video channel, the screen as a Zoom share) or `inMyVideo` (the program picture, the same one the recording draws with the screen, cameras, shape, Cutout and arrangement, goes out as the video channel; no Zoom share is started). Pure rules in `App/Stage/ShareDeliveryRules.swift`.
- R69.2. **Where it is set.** The Share pop-out, under the screen choice, a row "How everyone sees it" with two tiles: **As a share** ("Sharp, full size. Zoom shows it as a share.") and **In my video** ("Your screen and you in one picture, as you lay it out. Softer text."). The row shows only while something is chosen to share (Share off: hidden, the setting kept). Meeting mode only; Record mode has no meeting and hides the row.
- R69.3. **Home with In my video.** The preview's Meeting / Recording switch is replaced by one label "Everyone and the recording see this" (they are the same picture). Dragging boxes on the preview (R61.8) moves them for everyone live. The Share chip's value line says "In my video". The Camera pop-out's caption becomes "The meeting sees your scene, with your screen in it."
- R69.4. **In the meeting.** The video channel's source is the program output (R62's one renderer: the meeting channel compositor takes program frames instead of the plain camera, at the channel's size: 1080p when the SDK and account allow it, else 720p; logged once). Starting the share when In my video sends nothing to Zoom's share; switching the choice mid-meeting stops/starts the Zoom share and swaps the channel source without dropping the video. The Recording panel says "On air to everyone" and its cuts are live for everyone.
- R69.5. **Sound.** There is no share audio channel: the owner's shared sound (meeting-audio R11) is mixed into the microphone sent to Zoom (once; never also to Zoom's share), and the recording keeps it as today (its own track, R11.10).
- R69.6. **Trivial states.** Nothing shared: the program shows the camera scene, same channel. Camera off with In my video: the screen stays on air (the camera piece drops out); "Stop video" in the meeting stops the whole picture. Camera off and nothing shared: video off as today. The program not yet running when the meeting starts: the plain camera until the first program frame, then the program (no black frame). The share target closed: as R58.3 in the picture. Someone else starts sharing: Zoom's rules as today (our video keeps going).
- R69.7. Tests: the rules (what the channel sends, whether a Zoom share starts, where shared sound goes, captions and labels by state); renders: the Share pop-out with the row, Home with the merged preview label.
- Status (2026-12-14): model and pipeline built (`ShareDeliveryRules`, `MeetingVideoSwitch`, `ZoomOwnSoundRoute`; tests `ShareDeliveryRulesTests`); the UI is built too: the Share pop-out row (`SharePopout`, `HomeScreenPanel`), Home's preview label in place of the switch (`PreviewEyebrow(label:)`, the Recording tab shown), the Share chip value, the Camera pop-out caption (`HomeCameraModeContent.shareDelivery`), "On air to everyone" on the Recording panel (`RecordingPanelState.onAir`); render `scripts/render/share-delivery.sh`. Untested live, needs the owner in a meeting: (1) the size Zoom takes (the log line "In my video: the meeting gets WxH"); (2) Zoom shows us as video only, no share; (3) the shared sound is heard once, from the microphone, and the owner's own voice is still heard (Zoom's microphone is replaced by ours); the shared sound is silent while the owner is muted in Zoom (Zoom stops asking for the microphone). Chat and reactions are not drawn into everyone's video (overlay-free sink, as the recording). The Meeting window's own "Your screen" tile has no share plate to show while In my video.

### R70. Whiteboard as the share: the pictures follow it, and its window opens (owner reports, 2026-12-14)

Two owner reports, both before a meeting on Home (Meeting mode, camera on, the Share pop-out): (1) "I have switched to a whiteboard but it has not switched": Share = Whiteboard (tile ticked, chip says Whiteboard) but Home's Meeting preview and the Recording tab still showed the whole desktop. (2) "When I am in whiteboard mode I should also start the meeting with a whiteboard window."

Cause, as far as reading the code can say (nothing was run): what is shared was a kind that five readers each turned into "capture", "page" or "nothing" for themselves, and the whiteboard needed three of them to land in order (the page pushed on one hop, the Stage's mode flag on the debounced apply, the screen capture retired in a detached task) before the picture changed; the Zoom share plate also kept its last picture whenever a tick had no screen. Any one landing late or lost leaves the desktop (or its last picture) on every preview, the program and the plate, because all of them read the Stage's one screen picture. The fix is one decision and one step, not a patch for this case.

- R70.1. **One plan per kind.** `ShareSurfaceRules.plan(kind:)` is the only place a `ShareTarget.Kind` becomes a content: `capture` (display, app, window), `page` (whiteboard) or `none` (share off). Whether a capture runs (`ShareTarget.Kind.capturesScreen`), whether the page is the screen, whether the screen marks apply, whether the Zoom plate has a picture, and which drawing surface is used all read it.
- R70.2. **One picture for every reader.** The Stage's board hands out "the screen" by `ShareSurfaceRules.picked`: a capture plan shows the capture, a page plan shows the page, off shows nothing; one never stands in for the other (a whiteboard with no page yet is nothing, never the desktop). The Stage's own frame, the program (Me, Share + camera, My screen), Home's Meeting and Recording previews, the Zoom share plate and the layers all read that. The plate redraws when WHAT is shared changes, not only when its picture counter does, and forgets its last picture when there is none (`plateNeedsRedraw`). In my video (R69) uses the program, so it follows the same picture.
- R70.3. **One step.** A change of share runs `CoordinatorController.syncShareSurface()`: the whiteboard page first, then the Stage's configuration immediately (not only on the debounced apply), then the whiteboard window. Same step both ways: whiteboard to whole screen, to a window, to off, and back.
- R70.4. **The window opens with the meeting.** With Share = Whiteboard, the whiteboard window opens when the meeting (or a Record session) is live, and when Whiteboard is chosen during a live meeting. It does not open before a meeting (the page feeds the preview only). A window the start opens is shown without taking keyboard focus (`orderFrontRegardless`; Start hands focus over once, at its end); a window the owner just asked for (choosing Whiteboard live, Draw, W) takes it as before. `ShareSurfaceRules.windowAction` / `opensActive`.
- R70.5. **Where.** Layouts have no whiteboard piece, so today it opens at the default: 16:9, 62% of the main display's usable width, centred. `ShareSurfaceRules.frame(layoutFrame:visible:)` already takes a layout's place (clamped into the display) for the day a layout has one; the coordinator passes nil.
- R70.6. **It goes away.** It closes (hides) when the share changes away from the whiteboard and when the meeting ends. If the owner closes it with its own button it stays closed while the same share and meeting stand; choosing another share or ending the meeting forgets that, so the next whiteboard opens again.
- R70.7. Trivial states: camera off (the page is the whole picture; the window opens the same), no stage yet (the page is pushed when the stage is made, as before), share off (no window, no page), Record mode (a live Record session opens the window; Meeting-only rules are not involved).
- R70.8. Tests: `ShareSurfaceRulesTests` (a plan per kind agreeing with the old flag; what is picked in both directions, off and with a missing picture; plate redraw; window open/close for before-meeting, live, chosen live, share away, meeting end, owner closed; focus by reason; placement default, small display, a layout place).
- Status (2026-12-14): built; `scripts/check.sh` green (3569 tests, 0 failures). **Not tried live.** Files: `App/Stage/ShareSurfaceRules.swift` (pure), `StageCompositor` (board plan), `ChannelCompositor.drawShare`, `CoordinatorController` (`syncShareSurface`, `syncWhiteboardWindow`, `showWhiteboardWindow`), `WhiteboardWindowController.show(frame:activates:)`. The first report could not be reproduced by reading, so the fix is the single-step design above; if the preview still shows the desktop after it, the log's "Screen wanted: whiteboard ... (round N)" and "The whiteboard was chosen for Behind you" lines say whether the Stage received the change.

### R71. One look for every picture (owner, 2026-12-14)

Owner: "recording, layouts, sending to meeting each seems to change in the format that they use. one uses plain bg, one uses corner radius, one uses blur effect. we have to make all uniform." Pure numbers are `PictureLook` (with `ShotStandard` and `PictureFitRules`); every Core Image path draws through `PictureKit` (this stream's renderers); the SwiftUI previews, editor canvas, thumbnails and cards are another stream.

- R71.1. **One backdrop.** Ink (`PictureLook.backdrop`) behind every box and every letterbox, in the recording, the camera Zoom gets, the Stage and recomposed takes. Never black, never a blurred share (a design that records `blurOfShare` still decodes and is drawn on Ink).
- R71.2. **One rounding and border.** A box inside the canvas is rounded at `ShotStandard.radius` of half its shorter side with a white 0.85 border, 3 px at 1080 high scaled with the picture (`PictureLook.cornerRadius`, `borderWidth(canvasHeight:)`); a flush box is square with no border. A legacy corner box records `ShotStandard.radius` (a 0...1 fraction; it was 14, a pill after Edit-from-layers). Takes recomposed in Edit are `ShotStandard.normalized`.
- R71.3. **One fit over blur.** A camera or person fills its box within `PictureFitRules.fillTolerance`, else the whole picture sits over a blur of itself; a screen fills only when the shape matches, else the same. Never plain bars: the legacy shots, Me, the camera Zoom gets, the two-camera picture and the Stage's no-content camera all use it. The share plate keeps the screen's own shape (no bars by design).
- R71.4. **One card.** A box with no picture is a flat Ink card to the box's own edges with the name in white semibold (`PictureLook.cardFontSize`), no inset plate; the camera Zoom gets shows "Camera off", the Stage with nothing to show "Audio only". The old `AudioOnlyCard` is gone.
- R71.5. **One corner.** The camera over a screen sits at `ShotStandard.cornerCamera`, derived from `ShotStandard.margin`/`marginY` (x 0.73, y 0.7144); the two-camera corner arrangement, the legacy corner camera (`DirectorRules.margin` is now the standard margin, 38.4 px, was 48), and `PresenceBox` defaults read it. Intended change: Tests that pinned 0.725/0.706 now pin the derived corner.
- R71.6. Tests: `PictureKitTests` (flat Ink backdrop and card, upright picture over its blur, close shape fills, rounded and bordered frame, flush stays square), `ShotBoxRulesTests` (legacy corner radius is a fraction, one corner), `CameraPictureRulesTests`, `PresenceGeometryTests`.
- Status (2026-12-14, branch look-renderers): built; unit tests via `scripts/check.sh`. **Untested live** (no render run, by the owner's rule). Not uniform yet: circle and cutout camera shapes (R60, own shapes by choice), the chat and reaction chips, name chips, and the Stage's circle/square/cutout bubble shapes (only the rounded one and the presenter panel were moved onto the standard look).

## Phases

| Phase | Delivers | Status |
|---|---|---|
| P0 | DEBUG probe: subscribe raw video for every other person + the share in a live meeting, log size, fps, refusals, and the Meeting window's own tiles' tier and drawing. Sets R3.3, R6.1. Needs the owner and a live meeting. | probe built, needs a live meeting |
| P1 | Pure rules, tested: `PeopleRules` (names, tiers, bitrate, alignment, gap/hold/card decisions), `PeopleTimeline` (camera-on spans, share spans), `PeopleStore` (`people.json`/`.jsonl`). R3.3, R3.4, R4, R5.1, R6.1, R7.3, R8 | built, tests pass |
| P2 | `ZoomPeopleVideoFeed` in `App/Zoom`: one renderer per person + one for the share, plain frames out (`PeopleFrame`: userID, CVPixelBuffer, host time). R2, R5.3, R6 | built, not tried live |
| P3 | `TakePeople` in `App/Recording`: writers, name cards, alignment, finish; wired into `SessionRecorder` like `TakeVoices`. R4, R5, R7, R9. Now the optional backup; after P5 to P7. | not started |
| P4 | Setting, coordinator wiring, Recordings and editor show the files. R1, R10 | not started |
| P5 | Pure director rules, tested: `DirectorRules` (shot model, shot geometry for 1920x1080, grid cells, corner placement, speaker dwell, fade timing, the send-to-meeting routing, R11.2 surface rule). R11.2, R13, R14.3, R14.4 | built, tests pass |
| P6 | `ProgramCompositor` in `App/Stage`: second renderer drawing the live shot from P2 frames and Stage sources; recorder and (optionally) `ZoomVideoSender` take frames from it. Share Nothing. R11.1, R12, R13.2, R14.4, R15 | built, tests pass; not tried live (no shot drawn from real Zoom frames yet); review fixes: no shot events on My stage, layers relayed behind their program frame, merged frames counted in the drop line, Share Nothing keeps the window (go-live, close, tile, minimise), one shared people feed |
| P10 | Share off is just me; one camera tile. R18 | built, tests pass; not tried live. Pure: `SharePopoutRules.settingShared`, `CameraLookPanelRules`, `HomeDockRules`, `PresentMenu` (Stop sharing / Share again). `ScreenPanelRules.Tile.camera` and the Home Look tile are gone; `HomeCameraLookSection` is the Look part of the Camera pop-out. Stage: share off is always the plain full frame (R18.7). Renders: `scripts/render/tiles.sh` |
| P11 | Separate camera and share channels: pure routing rules, external share source sender, the choice, fallback. R19 | built, tests pass; not tried live (R19.9 probe needs a meeting). **The choice and the single-picture path were replaced by R29 (P21).** `ChannelRules` is pure; `ChannelCompositor` draws the camera-only and share-plate pictures from the Stage's layer feed (no second Stage render); `ZoomShareSender` + `ZoomMeetingSDKClient+ShareChannel` start the share with `setExternalShareSource` and stop it with `stopShare`. Choice: Settings > Devices > Recording and the Studio panel; saved as `sendCameraAndScreenSeparately`. A Cutout or Presenter look sends the plain camera on the camera channel (no cutout, R19.2). Log: "Share channel:" lines in `~/Library/Logs/Greenroom-video.log`. Also: the choice on Home's share panel (R19.10) and the "Your screen" tile in the Meeting window (R19.11, `OwnShareFeed`) |
| P12 | The Studio panel as a control room: preview tiles renderer, tile list rules, grid UI, hover, gear, the "is sharing" button. R20 | built 2026-12-12, check.sh green; untested live (CPU of the previews unmeasured) |
| P13 | Overlays: chat (window, live comments) and reactions drawn into the program. R21 | built 2026-12-12, check.sh green; renders in `.context/overlays/`; untried in a live meeting (real Zoom reaction callback and live frame cost unmeasured) |
| P14 | REMOVED (owner, 2026-12-15): Moderation of the overlays: queue, approve/skip, hide, word filter. R22 | was built 2026-12-12, check.sh green; renders in `.context/moderation/`; untried in a live meeting (see the R22 status for the keyboard and popover-field caveats) |
| P15 | Home row starts with camera and mic; every launch starts with no layout, no auto-record, share off. R23 | built 2026-12-12, check.sh green; render `scripts/render/tiles.sh` into `.context/dock/` |
| P18 | Arrange my windows switch on the Workspace pop-out; "workspace" replaces "layout" in every user-visible string. R26 | built 2026-12-13, check.sh green; renders `.context/dock/` (workspace-panel-*); not tried live. Pure: `WorkspaceSwitchRules`; view `WorkspacePopout` (HomeLayoutPanel is its coordinator adapter) |
| P16 | Settings > Studio, the lite Recording pop-out, links without lime. R24 | built 2026-12-13, check.sh green; renders `.context/dock/`; not tried live. Pure: `StudioStartRules` (`StartingShot`, `StudioSettingsRules`, `RecordLiteRules`). Switchers capped at their offered width (R24.9, `SegmentedMath.rowWidth`) |
| P17 | Camera pop-out is a switch and sources; "Who sees my camera" removed; the look moves to Settings > Studio. R18.10 | built 2026-12-13, check.sh green; renders `.context/dock/` (camera-panel-*, studio-look-*); not tried live |
| P36 | Home pop-outs: no master switch; unselect to turn off. R46 | built 2026-12-13, check.sh green; renders `.context/popout-{share,workspace}-{on,off}.png` (`scripts/render/tiles.sh`); **not tried live** |
| P37 | Chat and reactions as a live-stream comment column: avatar and bubble rows, slide in, fade as they rise, reactions as rows. R44 | built 2026-12-13, check.sh green; renders `.context/chat-bubbles.png` (`scripts/render/overlays.sh`) and `.context/chat-bubbles-settings.png` (`studio-page.sh`), sample data; **not tried live** (real Zoom reaction cadence, frame cost of the row pictures). Pure: `OverlayRules.feed`; drawing `OverlayDrawing.column`/`drawRow` |
| P40 | Your camera is one picture; scenes are recording-only; Recording is the feature name; Me. R49 | built 2026-12-13, check.sh green; renders `.context/camera-picture-*.png`; **not tried live** (Two on Zoom, the blur look on Zoom, a phone coming and going, migration of real saved scenes). Pure: `CameraPictureRules`, `CameraInUseRules`; drawing `CameraPictureDrawing`; UI `CameraPictureSettings.swift` |
| P38 | Scenes: only the layout is the user's; one standard look, automatic stacking, tidier snapping, a one-line inspector. R48 | built 2026-12-13, check.sh green; renders `.context/editor-layout-only-{none,box}.png`; **not tried live** (Vision follow on every second camera, saved scenes normalizing on first load) |
| P35 | The studio is called Scenes; polish from the renders. R43 | built 2026-12-13, check.sh green; renders `.context/scenes-page.png`, `.context/devices-page.png`; words and layout only, **not tried live** |
| P24 | The panel is called Studio (now Scenes, R43). R31 | built 2026-12-13, check.sh green; words only (labels, titles, help, tests, codemaps, render scripts) |
| P22 | State audit fixes. R30 | built 2026-12-13, check.sh green; **not tried live** (Zoom's real video stop on camera Off, the shared-window-closed watch, side-panel keys). Pure: `StateAuditRules.swift` (`ShareStopRules`, `ShareEndRules`, `SharedWindowRules`, `ShotsShortcutRules`), `StopVideoRules.requestToMatch`/`joinAction`, `OverlayIndicator`, `RecordingPanelRules.panelKey`/`floatingHeight`, `MicPanelRules.recordingSection` |
| P21 | One model: Zoom gets the plain camera and a separate share, the studio mixes only the recording. R29 | built 2026-12-13, check.sh green; **not tried live** (the external share and the plain camera need a meeting). Replaces P11's choice and R14.4's switch. Pure: `ChannelRules` (`plan`, `cameraPicture`, `stateAfterShareChange`, `recordsRefusal`, `refusalSentence`) |
| P23 | Home's live preview: Meeting and Recording. R25 | built 2026-12-13, check.sh green; renders `.context/preview-modes/`; **not tried live**. Pure: `PreviewModeRules`; drawing `PreviewModeViews`; feeds `PreviewModeFeeds` |
| P20 | Raw video and remote shares for the people feed: one raw-recording owner, retry that never gives up, shares found by asking. R28 | built 2026-12-13, check.sh green; **needs a live meeting** (the NoLicense link to raw recording is a hypothesis). Pure: `RawRecordingLedger`, `SubscribeRetry`, `ShareReconcile` in `App/Zoom/RawDataRules.swift` |
| P19 | Microphone bar under Home's live preview. R27 | built 2026-12-13, check.sh green; not tried live. Pure: `MicBarRules`; view `HomeMicBar.swift` (`MicBarView`, `LiveMicBar`); `HomeView.syncMicBar` starts and stops the shared `MicLevelMonitor`. Render: `scripts/render/tiles.sh` |
| P25 | The shot editor: shot designs made of roles, drawn by the program, edited in Settings > Studio > Shots. R33 | built 2026-12-13, check.sh green; renders `.context/shot-editor/`; **not tried live**. Pure: `ShotDesign` (model, `ShotLibrary`, `ShotDesignRules`), `ShotEditorRules`; drawing `ShotDrawing.designPicture`, `OverlayDrawing` regions; views `App/UI/ShotEditor/` |
| P31 | Phone over wifi: the phone page, the server, a connected phone as a camera card, "Add a phone". R39 | built 2026-12-13, check.sh green; pure parts tested; **not tried with a phone** |
| P32 | Follow the speaker: framing rules, Vision detection, a per-box option on second-camera boxes. R40 | built 2026-12-13, check.sh green; **not tried live** |
| P42 | The phone feed survives real use: reasons in the log, rotation, keepalive both ways, late-frame drop, adaptive bitrate, page states. R50 | built 2026-12-13, check.sh green; pure parts and a decoder-follows-a-turn test; **not tried with a real phone** (`WifiFeedRules`, `WifiCamDecoder`, `Web/cam.js`) |
| P41 | The phone keeps sending: page version handshake, pump watchdog and Mac restart, key frames never dropped, one decision per turn. R51 | built 2026-12-13; pure parts tested (`WifiFeedRulesTests`, `scripts/test-wificam-page.js`); **not tried on the phone** (`WifiFeedRules`, `Web/rules.js`, `Web/cam.js`, `WifiCamServer`) |
| P43 | Reactions float again in the see-through style, on the right; the column is chats only. R52 | built 2026-12-13, check.sh green; render `.context/reactions-float.png`; **not tried live** (real Zoom reaction cadence) |
| P44 | The Recording panel is a list: Recording now, Scenes rows, Next with Cut/Fade/Auto/Back; two pictures drawn. R53 | built 2026-12-13, check.sh green; renders `.context/panel-list-{side,window}.png`; **not tried live** |
| P45 | No camera bubble; Me drawn by the program; the Projector. R54 | built 2026-12-13, check.sh green; renders `.context/no-bubble-*.png`; **not tried live** (Me on a real take, the Projector on a second display, a Start/Stop with a camera). Pure: `MeSceneRules`, `RoomScreenRules.picture`; `ProjectorRenderer` |
| P48 | Follow me on stage: a per-camera option in the camera picture (Settings > Devices), Vision crop or Center Stage, applied to Zoom's picture and every scene's My camera / Me. R59 | built 2026-12-13, check.sh green; render `.context/follow-me-devices.png`; pure parts tested; **not tried live** (Vision on a stage, Center Stage, cost) |
| P50 | Your camera's shape in the recording (Rounded / Circle / Cutout); Me is the camera only; Share + camera follows sharing. R60 | built 2026-12-13, check.sh green; renders `.context/camera-shape-*.png`; **not tried live** (a real mask, Cutout cost, Two cameras cutout, Scenes off in a meeting). Home preview and pop-outs not yet updated (another change) |
| P47 | One phone is one entry (merge on a new pairing, one-time cleanup, cookie id, identity note); the preview is never black (`CameraPictureRules.pane`, the calm card on Home). R57 | built 2026-12-13, check.sh green; **not tried with the phone** |
| P46 | Floating surfaces follow the lifecycle: window reports are events heard only while live, a wanted window is opening not gone, Bar hidden at once on end, safety poll removed. R56 | built 2026-12-13, check.sh green; **not tried live**. Pure: `MeetingSurface.events(for:)`, tests `MeetingSurfaceLifecycleTests` |
| P39 | Phone and browser cameras: remembered devices, states Connected/Ready/Not connected, remove and disconnect, one-time pairing code, the list refresh fix. R47 | built 2026-12-13, check.sh green; renders `.context/devices-phones.png`, `.context/phone-page-*.png`; pure parts tested; **not tried with a real phone** |
| P33 | Cameras live in Settings > Devices; a phone is a normal camera (main or second, from Devices or Home); Home's Camera pop-out lists, never a "The meeting sees" picker. R42 | built 2026-12-13, check.sh green; render `.context/devices-cameras.png` (`scripts/render/devices-cameras.sh`); pure parts tested; **not tried with a real phone**. Pure: `PhoneCameraRules`; app: `PhoneCameraFeed`, `CutoutPublisher(phoneSlot:)`, `DevicesCameraSection` |
| P28 | Camera sources and slots, the meeting camera, Record-mode Studio. R36 | R36.1 to R36.3 built 2026-12-13, check.sh green; renders `.context/cameras/`; **not tried live** (needs two cameras, a meeting and a take). Pure: `CameraSourceRules`, `MeetingCameraRules`, `RecordModeRules` |
| P27 | The Studio panel is a switcher: Next and Recording monitors, Cut, Fade, Auto, Back, smart queue, key map, On the recording. R35 | built 2026-12-13, check.sh green; renders `.context/studio-panel/`; **not tried live**. Pure: `SwitcherRules`; views `RecordingPanelView`/`RecordingPanelController`; program `setShot(fadeSeconds:)` |
| P29 | Fewer recording settings: three rows left in Devices > Recording, auto-record moves to Settings > Studio. R37 | built 2026-12-13, check.sh green; renders `.context/settings-trim/` |
| P30 | Settings > Studio as one calm page: camera cards, looks gallery, On the recording; look/main camera words app-wide; dock tile Studio. R38 | built 2026-12-13, check.sh green; renders `.context/studio-settings/` (`scripts/render/studio-page.sh`); **not tried live** (live camera thumbnails next to the Stage's own capture, the replace popover, the editor sheet, right-click menus) |
| P34 | Settings > Studio works like Workspaces: scene strip with keys, a Scenes switch, the inline editor with undo, saved order. R41 | built 2026-12-13, check.sh green; render `.context/studio-presets.png` (`scripts/render/studio-page.sh`); **not tried live** (Off mid-meeting, the settle-then-save edit on a live scene, undo on air, the keys in a meeting) |
| P49 | Record mode: one Recording tile (Camera and Recording merged), Me / Share + camera starting scenes, the preview draws the recording's first frame with two cameras. R58 | built 2026-12-13, check.sh green; renders `scripts/render/devices-cameras.sh` (`record-mode-tile-*`), `tiles.sh` (`dock-record-mode`), `preview-modes.sh` (`record-preview-two-cameras*`); **not tried live** |
| P9 | Join a meeting from Home. R17 | **hidden until the Marketplace approval (R17.7, `JoinFeature.isEnabled`)**; built, tests pass; not tried live (needs someone else's meeting). `JoinRules` is pure; Home has "Join a meeting" beside Start (`HomeJoinAction`), the panel is `JoinMeetingSheet`; the coordinator's `joinMeeting` runs the Start sequence with `joinByLink` in place of the host start. A join skips the host-video PATCH, personal-room host key, local-recording account setting, invite copy and the "account refused" memory. ZAK: `zoomAccess.fetchZAK()` when there is one (for the signed-in route it is the user's own; with own Zoom apps it is the account's), else joined without. End reads Leave and only leaves (`joinedAsGuest`). Renders: `scripts/render/join.sh` |
| P8 | Recording as a participant: ask the host, wait, start on allow, refusal words, ZAK on external join. R16 | built, tests pass; not tried live (needs a meeting hosted by someone else). `RecordPermissionRules` is pure; the coordinator (`+RecordPermission`) gates the meeting audio, voices and people feed on it. R16.6: `join(...)` accepts `zak`, but the app has no join-another-meeting path and no per-user ZAK (only the account's server-to-server host ZAK), so nothing passes one yet. R16.5 sentence is ours: "The host took recording permission away, so only your own picture and sound are recorded." |
| P7 | The recording panel UI, opening points, shortcut. R14 | built, tests pass; not tried live. Shortcut is Control-Option-Command-T (P is Pause). R14.6 done (2026-12-11): on the Meeting window the panel is a side panel (`MeetingSidePanel.shots`, Meeting toolbar Studio cell, first into More when narrow); on the Bar it is the floating panel from a "Studio" item in the Share menu; the Bar has no new button and is back to 713pt (cap 720). The shortcut opens the host the live surface uses and a surface change moves an open panel. Keys 1 to 6 work in the floating panel only. Renders: `scripts/render/recording-panel.sh` (floating and side) |

### R57 (continued). Home's preview shows both real cameras (owner, live, 2026-12-13)

- R57.3. Camera pop-out on Two cameras (Side by side or In the corner), not in a meeting: Home's live preview used to draw the second camera as a
  flat "Second camera" card and the first in a half-size box with plain bars. Now the Meeting board is ONE tile holding the camera picture as Zoom gets
  it (`CameraPictureDrawing`, from the preview's own `ChannelCompositor(.cameraOnly)`), and the Recording tab's "My camera" boxes use the same feed.
  `CoordinatorController.previewCameraCompositor` (set by `PreviewModeFeeds.onCameraSource` while the board draws the camera and the card is
  on screen) is a third `Camera2Relay` target and a third reason the second camera is open (`CameraPictureRules.secondCameraOpens`): it
  opens while the preview is visible and closes when it is hidden (the preview stops feeding), with a log line each way ("The second camera
  opened for Home's preview." / "...closed: nothing draws it now."). Auto-switch needs no second capture (the director opens its cameras and the
  Stage's picture is what the preview shows). A box that is not the picture's shape draws the whole picture over its own blur (R55), never over
  plain bars (`PreviewBoardView.cameraPicture`). Tests: `PreviewModeRulesTests` (one tile, the open rule). Not tried with a real Continuity iPhone.

### R58. Record mode: one Recording tile (owner, 2026-12-13)

Owner (screenshots of the Camera and Recording pop-outs in Record mode): they overlap, so Record mode merges them (choice C). Meeting mode keeps both tiles. Scenes were redefined by the owner the same day: **Me** is just your video channel (the camera picture, full frame, never the screen); **Share + camera** is whoever is sharing (here, you) with their screen and the camera picture in the corner, and Me until you share. Pure: `RecordTileRules`, `HomePreviewScene`, `HomeDockRules.tiles(recordMode:)`.

- R58.1. The Record-mode dock has five tiles (Camera and Recording are one; More stays last). The one tile is the camera tile, named "Recording" (help, VoiceOver); its value line is the camera summary ("MacBook Pro", "Two cameras", "Camera off"). Icon: the CAMERA glyph, not the Recording glyph: the tile mostly controls the camera, its value line names the camera, and the glyph carries the camera state (off, no device, video stopped) that the Recording glyph cannot. The cells share the width equally (`DockFace` is `maxWidth: .infinity`), so five stay level.
- R58.2. Its pop-out, top to bottom: the header (art, "RECORDING", the camera summary, "What the recording shows: your camera, and your screen when you share."); the Camera sections exactly as the Camera pop-out in Record mode (mode tiles, "Your camera shows ..." captions, pickers, arrangement, off is nothing selected, "+ Add a phone"); "Starting scene" rows: **Me** and **Share + camera** (note "when you share") always, then your own scenes that only use My camera and My screen (an edited built-in too); Active speaker, Everyone and Side by side, and any scene that needs a meeting, are hidden (`RecordTileRules.sceneSection`); "Saved in Documents/Greenroom, Show in Finder"; footer "More recording settings...". No meeting words (R49.4, tested). Scenes off: no rows, one line "Scenes are off. The recording follows sharing by itself." (R60.8) While a take records: the starting scene no longer applies, so one row "Open the Recording panel" takes its place (the old Record-mode Studio tile did this).
- R58.3. The Screen tile in Record mode: "Screen · this recording", "Your screen in the recording. Off shows just you.", the gone-app and slide-show lines say "the recording"; its dock help does too (`RecordTileRules.screen*`, `SharePopout.recordMode`).
- R58.4. Dock: see R58.1. `HomeDockRules.tiles(recordMode:)`.
- R58.5. Trivial states (renders): no camera (the note, scenes still listed), camera off (nothing selected), a phone away (the R49.5 line), Scenes off, a take running, custom scenes that need a meeting (hidden). Switching Meeting to Record mode closes the Meeting-mode Recording pop-out (`closesRecordPopout`); the Camera pop-out is the same tile and redraws in place.
- R58.6. **Home's Recording preview is the recording's first frame** (owner, live: Camera = Two cameras, Side by side, the preview showed one camera). The Stage picture films the first camera only and the program does not exist before a take. `HomePreviewScene.decide(shot:sharing:twoCameras:)`: Me with Two cameras, or while you share, is the camera feed (`CameraPictureDrawing`, both cameras) full frame; Me with one camera and nothing shared stays the live Stage picture (it is the camera picture); Share + camera is your screen with the camera feed in the standard corner (`ShotStandard.cornerCamera`, rounded and framed like `ShotDrawing.framed`) while you share, else the camera feed; Active speaker / Everyone as before. The Meeting tab already drew Two cameras as one tile (R57.3). The second camera opens for it through R57.3's `previewCameraCompositor` ("The second camera opened for Home's preview."). Not done here: the drawing of Me and Share + camera in the recording itself (`MeScene`, `ShotDrawing`; another branch).
- R58.7. (Cancelled by the owner's scene redefinition: "Share + camera" stays a starting scene in Meeting mode.)
- Status: built, check.sh green (`RecordTileTests`, `PreviewModeRulesTests`); renders `.context/record-mode-tile-*.png`, `.context/record-preview-two-cameras*.png`; not tried live.

### R77. Record mode: the Recording tile chooses the layout; Camera and Screen choose the sources (owner, 2026-12-14)

Owner: "here for the recording mode I want one more control called recording just like the ones in meeting. so that that will decide on the layout and the screenshare and camera popouts would just control number of sources. depending on the number of sources the recording tab would show recommended layouts."

- R77.1. **The Recording tile is back in Record mode** (supersedes R58.1's merged tile): the dock has the same six tiles in both modes (Camera, Mic, Screen, Workspace, Recording, More). The Camera tile is the plain Camera pop-out again (cameras, mode, background, mirror, follow me); the Screen tile only chooses what is shared. The Recording tile's value line is the layout's short name ("Corner camera", "Full frame", "Custom"), or "Screen only" / "Nothing yet" when the camera is off. Six cells share the width as in Meeting mode, so the row fits at the minimum window width (480 px of dock / 6 = about 79 pt per cell; every short name is 13 characters or fewer at 10.5 pt, scaling to 85%).
- R77.2. **Recommended layouts by number of sources** (the live `RecordCombo`; `RecordLayoutRules.presets`, all inside `ShotStandard` margins and gaps, drawn as `SceneSchematic` cards with the one look, flush boxes square). One camera: Full frame (default), Framed. Two cameras: Side by side (default), Picture in picture (camera 2 in the standard corner, on top), Framed pair (two 16:9 boxes centred). Screen + one: Corner camera (default), Side by side (screen 2/3 left, camera 1/3 right, 16:9 each, centred), Camera large (the mirror: camera 2/3 left, screen 1/3 right; the screen is always drawn behind, so a screen corner over a full camera is not possible). Screen + two: Two corners (default), Cameras stacked (screen left, the two cameras stacked on the right as tall as the screen). The first preset of each combo is `RecordArrangementRules.defaults`.
- R77.3. **Choosing** a card replaces the combo's saved places and draw order (the other combos keep theirs); the default card stores nothing. Saved with the existing `recordArrangement`; no new setting. Open during a take too (the layout reaches the take from that frame on).
- R77.4. **Custom.** Dragging on the preview (or touching which camera is on top) after a preset means no preset matches: the pop-out shows a selected "Custom" card and the tile says "Custom". "Reset arrangement" (shown whenever the combo is not at its default) returns to the default card.
- R77.5. The pop-out, top to bottom: header ("RECORDING", the layout), the layout cards (a selected card wears the green ring like every choice tile), the quiet Reset row, "Your camera in the recording" (collapses away unless a screen is shared and a camera is on), Saved in, More recording settings. No scenes. Trivial states: camera off shows one line instead of cards ("Only your screen is in the recording..." or "Turn a camera on or share your screen..."). Nothing in the Camera or Screen pop-outs chooses an arrangement in Record mode (the Camera pop-out's old Record extras, Reset and the shape moved here). In Meeting mode the camera pop-out's Two-cameras arrangement tiles (Side by side / In the corner) are the meeting's camera picture, not the recording's layout, so they stay.
- Status (2026-12-14): built on branch record-layouts; tests `RecordLayoutRulesTests`, `RecordTileTests` (check.sh); not tried live (the pop-out, the cards in a real window, a preset reaching a running take).
### R74. One camera setup (owner review, 2026-12-14)

Shaped like the Meeting setup (docs/adr/0004). `CameraSetup` (`App/Stage/CameraSetup.swift`, Foundation only) owns which cameras are in use as one value: the switch list and auto-switch with the director's tuning (`CameraDirectorSettings`), the saved second camera and the arrangement.

- R74.1. **Answers.** Given `CameraSetup.Devices` (the connected cameras, the fallback, the live phones) it says `main`, `secondChoices`, `effectiveSecond`, `slots`, `mode`, `picture` (the plan Zoom and the program draw), `stageCameras` and `modeState`. There is ONE main camera: Home's mode rules, Settings > Studio and the Stage all read it. Off leaves the saved main alone; only `modeState(cameraRuns: false)` shows it unselected (R45.8), the same for Home and Settings.
- R74.2. **Changes.** One kind: `CameraSetup.Change` (`pickMain`, `pickSecond`, `toggleSwitchCamera`, `setAutoSwitch`, `setArrangement`, `mode`, `tune`, `wifiRemoved`, `wifiRenamed`, `imported`), applied by `apply` and, in the app, by `CoordinatorController.applyCameraSetup`. After every change the saved main and the saved second are never the same device (the second is emptied, and a pick says so). `tune` never touches the list or auto-switch. Home, Settings > Devices, Settings > Studio, the Wi-Fi cameras (removed, merged, legacy id) and the settings file import all come through it. `cameraDirectorSettings` is read-only for the list (a write there is `tune`); `camera2UID`, `cameraArrangement` are read-only conveniences.
- R74.3. **Saved state.** The three keys are the ones before (`cameraDirectorSettings`, `camera2UID`, `cameraArrangement`); `CameraSetup.load`/`save(since:)` write what changed. The old meeting-camera migration (R49.1) is saved once at launch (it used to be read and lost).
- R74.4. **Folded rules.** `Camera2Rules.choiceIDs`/`effectiveUID`, `CameraSourceRules.pick`/`choices`/`effectiveCamera1`/`effectiveCamera2` and `CameraSlot` are deleted (the setup does it; the unused ones were dead). Left alone: `CameraModeRules` (the mode's pickers and words), `CameraPictureRules` (the plan and its words), `SecondCameraRules` (when the second camera opens), `CameraSourceRules` (kinds and the list).
- R74.5. Behaviour changes: ticking a camera into the cut order (Settings > Devices) that is the second camera empties the second and says so (it used to leave both slots on one device until a later read hid one); a mode or pick from Off now starts from the saved main (it picked the first listed camera because the state said no main); one change is one save and one `cameraSetupChanged` (it was up to three).
- Tests: `CameraSetupTests` (main with the list, off and unplugged; the second camera list and what counts; the slot rule for pick main, pick second, ticking and mode; modes; tuning; a removed and a renamed phone; import; the three old keys; save only what changed).
- Status: built; unit tests only (check.sh). Not tried live: the Wi-Fi phone as main mid-meeting, an unplugged camera with the mode Two, import on a Mac with other cameras.


### R72. The scene a recording starts on is one saved value (architecture review, 2026-12-14)

Before: two saved values (`startingShot`, which travelled in the settings file, and `startingLookID`, which stayed on the Mac) merged by `LookGalleryRules.startsHereID` / `StartingLookRules`. Home's Recording pop-out wrote only `startingShot` and named only it, so with a custom or edited scene as "Starts here" Home's pick was ignored and Home named the wrong scene.

- R72.1. **One value.** `SavedSettings.startingSceneID`, a scene id (default Me), published as `CoordinatorController.startingSceneID`; `startingScene` is the id every surface shows (an id the library lacks reads as Me). Pure module `App/Stage/StartingScene.swift`: `resolve`, `design`, `name`, `shot` (R73: the starting scene straight to its design), `quickChoices` (Home's four tiles), `migrated`, `imported`, `load`.
- R72.2. **Every surface reads and writes it.** Home's pop-out (a tile pick is `startRecordingsHere(id)`; a custom scene selects none of the four tiles; its header value, summary line and the Home preview's VoiceOver line name the scene by its own name), Settings "Start recordings here", Reset to defaults (Me), the director (`startingSceneChanged(id)`, its first shot), `MeetingArrangeRules.editedScene`.
- R72.3. **It travels.** `startingSceneID` is in the settings file; an id this Mac lacks falls back to Me. `startingShot` is import-only (an older file imports as that built-in's id); `startingLookID` is read only to migrate. Neither is written any more.
- R72.4. **Migration.** With no `startingSceneID` saved, `StartingScene.load` derives it from the old keys exactly as `startsHereID` did: the saved look while the library has it, else the legacy shot's built-in, else Me. Loading never writes; the key is saved the first time the owner changes it.
- R72.5. Deleted: `StartingLookRules`, `LookGalleryRules.startsHereID`, `StudioSwitchRules.selectedID`. `StartingShot` stays for the four quick tiles, the legacy-shot mapping and the migration.
- Status: built; tests `StartingSceneTests` (resolve/fallback, migration in every combination, old-file import, Home's custom pick named and honoured), `ProgramDirectorTests`, `MeetingArrangeRulesTests`, catalog golden updated. Not tried live: Home's pop-out with a custom scene, an old settings file imported through the real Import menu.

## R76. One module decides the meeting window <-> Bar flow

- R76.1. `MeetingSurface.Facts` is the one snapshot (screen facts from `MeetingSurfaceOwner.screenFacts()`, session facts from the coordinator's `meetingFacts`). `movePlan`, `expandPlan`, `togglePlan` and `closePlan` return the plan (move, model event, whether the neighbour takes the room and the speaker tile counts as hidden); the coordinator performs it and decides nothing (person-vs-code guard, R11.2, R16, R18.9, R20 all live in the module).
- R76.2. Deleted: `MeetingCollapse`, `MeetingCollapseContext` (`MeetingCollapseRules.swift` keeps views' chrome, pop-out fold and `ShowOnShare`). Behaviour unchanged; `MeetingFlowTests` carries the old cases over.
- Status (2026-12-14): built; unit-tested only; not exercised live (collapse, expand, close by person, close by code, shared-nothing guard).
### R79. The Meeting tab shows separate things, not one picture (owner, 2026-12-14)

Owner (screenshot of Home's LIVE PREVIEW, Meeting tab): "this view is misleading: makes the user feel like they are going to be viewed like this". Screen small on the left and camera small on the right on one Ink canvas read as one composed video. Revises R57.3.

- R79.1. **Sharing as a Zoom share:** the screen fills the main area in its own shape (`PreviewModeRules.Inputs.screenAspect`, from the share's picture), captioned "Your screen share" under it; your video is a small 16:9 tile in its own panel (a strip, like Zoom's speaker strip) at the right, captioned "Your video". Nothing overlaps; the share is outside the strip.
- R79.2. **No share:** your video fills the whole card, edge to edge (flush: square, no border), no caption (owner, 2026-12-14: "why this padding"). Nothing else is there to tell apart.
- R79.3. **In my video (R69):** unchanged: the Meeting tab is replaced by the Recording tab's one picture with the label "Everyone and the recording see this", the only case where one composed picture is true.
- R79.4. VoiceOver summary: "Everyone sees your screen as a share and, separately, your camera as your video."
- Status: built; tests `PreviewModeRulesTests` (captions, strip, no overlap, own shape, camera off). Not seen live or rendered (no renders this round).
### R78. A take's first frame has every piece the take will have (2026-12-14)

Bug: a Record take with the screen and two cameras began on Ink with only the phone camera in its box (Recording 2026-12-14 14-53). The program draws the owner's screen and camera 1 from the Stage's layer feed; the feed (re)attaches when the recorder joins the program (and drops while no sink is attached, as when Home's preview closes at Start), so the first program frames can be drawn before any layer frame has arrived. Camera 2 comes by another road (`offerCamera2`), so it alone was in the picture.

- R78.1. **Readiness.** `FirstFrameRules.swift` (`FirstFramePieces`, `FirstFrameGate`): the recorder writes no video frame until a layer frame holding every expected piece (screen while sharing and shown, camera 1 when in the picture, camera 2 when two are drawn) has come, and then only a program frame stamped after it. Audio, the voices, the layers and the pause clock all start from the first written frame, so they stay in step.
- R78.2. **Bounded.** After 3 s the take starts anyway and the log names what was missing ("The recording started without its camera 2 picture...").
- R78.3. **Where.** `SessionRecorder.stageDidRender` asks the gate; `stageDidCompose` feeds it (the recorder joins the layer feed whenever pieces are expected, even with layers off). `TakeSettings.firstFramePieces` is filled in `CoordinatorController.prepareTake` from the stage configuration, so Meeting takes get it too.
- Status: built; `FirstFrameRulesTests`. Not tried live (screen + two cameras take; unplugged camera costs a 3 s wait and a log line).
### R75. The scene library owns its saving, import and undo (architecture review #4, 2026-12-14)

- R75.1. **Saving.** `SceneLibraryStore` (App/Stage/SceneLibraryRules.swift) loads and saves the library (scenes and order) through `SavedSettings`; `shotLibrary` is `private(set)` and its didSet saves; the director sees the new library in its next snapshot (R123).
- R75.2. **Import keeps this Mac's order.** A settings file brings the scenes; `SceneLibraryImport.imported` keeps the order of this Mac (it is declared "stays here"; importing used to wipe it).
- R75.3. **One undo for every surface.** `SceneLibraryHistory` lives on the coordinator; Settings' editor, Home's preview arranger and Reset all send edits through `replaceShotLibrary` / `editShotLibrary`, so Edit > Undo/Redo takes back an edit made on the other surface. Edits of one kind within one second (a drag) are one step.
- R75.4. Deleted: the 0-caller `saveShotDesign`, `deleteShotDesign`, `resetShotDesign`. `overlaySettings` and `cameraDirectorSettings` are left as they were.
- Status: built; tests `SceneLibraryRulesTests`. Not tried live: Edit > Undo in Settings after a drag in Home's preview, and the reverse; importing a settings file on a Mac with a custom scene order.
### R81. Record mode's camera pop-out is a list of sources (owner, 2026-12-14)

Owner: "for record mode ... just a list of camera sources which I can select and small btns near it to enable the settings per cam like blur effect and bg remove ... as I select to add sources it can add to the number of sources and with the recording tab I should be able to pick the layout". Record mode only; Meeting mode keeps `HomeCameraPanel`.

- R81.1. `HomeRecordCameraPanel` (Record mode's Camera tile): one row per camera (built-in, iPhone, Wi-Fi phone, others), each on or off. No One/Two cameras tiles, no arrangement, no separate Background section. The selected rows are the cameras in the recording, main first.
- R81.2. `RecordCameraRules.tap` returns the same `CameraModeRules.Change` Meeting mode writes (Two cameras, auto-switch off), so `applyCameraChange` is the one path. Off: a tap turns that camera on alone. Second tap on another row: two cameras (`RecordCombo` follows, so the Recording tile offers layouts for two). Tapping a selected row turns it off (the other becomes the only camera; the last one turns the camera off).
- R81.3. Record mode holds two cameras: a third tap is not taken and one calm line says so.
- R81.4. A selected row has a small Look button that opens the look controls (Background: Blur / Image), collapsed until asked. No Mirror in Record mode (owner, 2026-12-14): Mirror flips only your own view in a meeting, and a recording is never mirrored. The look is ONE saved setting for the camera picture (`cameraBackground`), not per camera (only camera 2's person mask is separate), so the controls are the same from each row and a note says so with two cameras. Per-camera looks need a pipeline change and were not made.
- Status (2026-12-14): built; tests `RecordCameraRulesTests`; not tried live.

### R80. The scene on air follows my own screen (owner, 2026-12-14)

Owner (screenshot): Share pop-out Whole screen + In my video, Home's preview ("Everyone and the recording see this") showed only the camera. The starting scene is Me, which never shows the screen (R60.8), and the director moved to a share scene only on Zoom's share events, which never fire for my own share with In my video, nor before a meeting.

- R80.1. **The rule** (`OwnerShareFollowRules`, pure): a scene shows the screen when it is Share + camera or a design with a Shared screen (`.share`) box. Me (`.myScreen`) is the camera picture only and does not count. While my screen is on, a scene with no screen is replaced by Share + camera (the library's copy, so edits apply).
- R80.2. **The director** sees my screen going on or off in its snapshot (R123: the Room's `ownScreenChosen`, which is `ownShareStatus.screenIsChosen`; no event of its own). On: the scene on air changes if it has no screen, and remembers what it replaced. Off: it goes back to that (the starting scene, or the scene the owner had chosen). A scene that already shows the screen stays. A program that starts while sharing starts on Share + camera. In a meeting, someone else's share ending does not cut away from my own screen.
- R80.3. A cut the owner makes by hand while sharing wins: stopping the share then leaves it alone; the next share change follows again.
- R80.4. Record mode (R61 arrangement) and Scenes off (already Share + camera, R41.2) are not affected.
- Status: built; tests `OwnerShareFollowTests` (rule + director). Not tried live: Home's preview with a real In my video share, a screen share started and stopped before and during a meeting.
### R73. A scene has one representation (architecture review, 2026-12-14)

Before: built-in scenes went on air as named-case `Shot`s (`.myStage`, `.activeSpeaker`, `.onePerson`, `.shareAndCamera`, `.sideBySide`, `.everyone`) while every other scene was `.design(ShotDesign)`. Hand-written id/case tables disagreed (the editor's selection, "Live on the recording", tile sameness, the starting scene, the arranger), the drawing, the box recorder and the director each had a legacy branch, and the split caused bugs: an edited Share + camera did not cut away when the share ended, the built-in scenes recorded no chat or reactions region, and dragging Active speaker while One person was on air moved nothing.

- R73.1. **A scene is a design, optionally cast.** `Shot` is `{ design: ShotDesign, cast: ShotCast }`. `ShotCast` ("this role is filled by this person id") names the Active speaker, Second speaker and Sharer's camera roles. One person is the Active speaker scene cast with one person; Side by side is the Side by side scene cast with two; Share + X is Share + camera with its Sharer's camera box cast to X, at the chosen corner (the corner is that box's rectangle, `ShotStandard.cornerRect`). `Shot.myStage`, `.onePerson(_)`, `.sideBySide(_, _)`, `.shareAndCamera(...)` and the rest remain only as constructors. The named cases and their id/case mappings are gone.
- R73.2. **One resolver.** `ShotDesignRules.resolve(shot, sources)` serves the drawing (`ShotDrawing`, one path), the box recorder (`ShotBoxRules`), the overlay regions, `DirectorRules.layout` (cells), the tile signature, "Live on the recording" (`ShotLibrary.isLive`, by design id) and the editor's selection. A cast role shows that person whether or not their camera is on (a name card); the Sharer's camera shows only while a screen is shared (nobody sharing is Me, as before). Active speaker with nobody on camera shows the speaker's name card (R30).
- R73.3. **The director follows the scene, not a case.** The share ending cuts away from the Share + camera scene whether or not it was edited (`Shot.isShareScene`), to the library's copy of Active speaker (Me when alone); the switcher's share banner and lost-source line use the same test. The scene on air follows its saved version with its cast kept (`StudioSwitchRules.shotAfterReplacing`); an unedited Share + camera keeps the corner picked from the menu. The arranger on Home's preview edits the scene a cast shot was cast from.
- R73.4. **The starting scene is its design.** `StartingScene.shot` replaces `legacyShot`.
- R73.5. **Old values still read.** `Shot` decodes the old synthesized enum JSON (`{"onePerson":{"_0":7}}` and the others, `{"design":{"_0":...}}`). The take's `shot` timeline event now writes the design id (and `people`, and the corner for Share + camera); nothing reads that event's name back (the moments list reads `label`), and the take's layout timeline records resolved boxes, so old takes open as before; a snapshot with no boxes is still "edited from the recording".
- R73.6. Deleted: the legacy branches of `DirectorRules.layout`, `ShotBoxRules.builtInBoxes` and `ShotDrawing.picture`; `Shot.timelineName/key/forKey`, `ShotChoices.person/second`; `ShotLibrary.replacement(forPinned:)`, `shotAfterRemoving`, `liveShot(afterSaving:)`; the coordinator's `saveShotDesign`, `deleteShotDesign`, `resetShotDesign` (no callers).
- Visible differences: Side by side and Share + camera show the built-in design's name chips (the scene editor and the cards always did; the old program picture had none). Share + camera with no one cast, while someone else shares, shows the sharer's camera in the corner (it was the owner's). Everything else (corner place and size, radius, border, grid, halves, name cards) is pinned in `OneSceneTests` against the old geometry.
- Status: built; tests `OneSceneTests`, `DirectorRulesTests` (cast, old JSON), `ProgramDirectorTests`, `ShotTileRulesTests`, `ShotBoxRulesTests`, `StartingSceneTests`. Not tried live: a meeting with a real share ending on an edited Share + camera, One person / Share + X / Side by side tiles drawing on air, the arranger drag while One person is on air.
### R82. Double-click a box on the live preview to change its source (owner, 2026-12-14)
- R82.1. On Home's live preview, a double-click on a source's box opens that source's own dock pop-out, the same one and in the same place as clicking its tile (under it in the dock). Your cameras (Camera 1 / 2, My camera, the "Your video" tile) open the Camera tile's pop-out (Record mode: the list of sources, R81; Meeting mode: `HomeCameraPanel`); your screen (Screen piece, Shared screen, Me, "Your screen share") opens the Screen tile's. Other people's pictures, chat and reactions open nothing (chat and reactions are drawn by the program and are not changed from a dock tile). One pop-out is open at a time. Pure mapping: `PreviewBoxTargetRules`.
- R82.2. A single click and a drag are unchanged (the double-click is a simultaneous gesture; a click never saves a move). Boxes carry the help "Double-click to change" and an accessibility action "Change…" that does the same.
- R82.3. Not done: the pop-out does not scroll to or highlight the camera row of the box that was clicked (the list is short and its selected rows already show which cameras are on).
- Status: built; tests `PreviewBoxTargetRulesTests` (mapping). Not tried live: the double-click itself on the Recording tab arranger (Record and Meeting) and the Meeting board, and the accessibility action.

### R83. A second camera that sends no picture shows its card, never black (owner, 2026-12-14)

- R83.1. A camera has a usable picture only with a frame that is fresh (`CameraPictureRules.staleAfter`) and not all black (`CameraPictureRules.hasUsablePicture`, `looksBlack`; `FrameBlackness` samples a BGRA frame's grid). Root cause of the black box: a Continuity Camera that is open but not sending hands over pure black frames, which are fresh by the clock, so the old staleness rule kept drawing them. `SecondCamera.deliver` now drops such frames and clears every target.
- R83.2. The second camera's box then shows the Ink card named for the camera ("Sibhi's iPhone Camera", else "Camera 2") with the line "Not sending a picture" (`PictureKit.card(note:)`), in the Record preview and in the take. Meeting mode and Zoom's two-camera picture fall back to Camera 1 alone (R49.1), never black.
- Status: built; tests `CameraPictureRulesTests`, `FrameBlacknessTests`, `SecondCameraTests`. Not tried live: a real iPhone Continuity Camera that is open but not sending.

### R84. The arranger's outline is where the picture is (owner, 2026-12-14: "this edit has some architectural problem ... look at the box placement")

- R84.1. **Root cause: two sources of truth for a box.** The program draws `ShotDesignRules.resolve(onAirShot, sources)`, where the shot on air can differ from the library's copy of its scene (a corner or width picked from the menu: `Shot.movingCorner`, applied by `ShotTileRules.shareWith` even over an EDITED Share + camera, though `StudioSwitchRules.shotAfterReplacing` drops it for an edited one; a cast; a refine from the corner menu). The arranger read `library.design(live.design.id)`, so it outlined a box the picture did not use. Second: a shaped camera is drawn in the shape's slots (Circle: a square; Cutout: the box snapped to the bottom edge within 6%, `CameraShapeRules.cutoutBox`), but the outline was always the raw box.
- R84.2. **One module, `ShotOutlineRules` (pure).** `outlines(of: shot, sources:, cameraShape:, cameraCount:)` resolves with the program's own `ShotDesignRules.resolve` and, for your own camera over something (`isOver`, `showsOwnCamera`: the same two questions `ShotDrawing` now asks), replaces the box by the union of `CameraShapeRules.slots(shape, in:, canvas:, count:)`, the one geometry `CameraShapeDrawing` also draws into. So the outline, the drawn picture and the Cutout's person (cropped to its slot) are one rectangle. The arranger is its second adapter; Home reads the shot, sources, shape and camera count from the program itself (`ProgramCompositor.onAirNow()`), never from a copy. Chat, Reactions and the Me fallback are not outlined. Both modes: Meeting and Record (`RecordPiece(boxID:)` maps an outline back to its piece) use the same function.
- R84.3. **An edit changes what is shown.** The scene being arranged is the design of the shot on air, verbatim (`MeetingArrangeRules.editedScene`; scenes off no longer overrides a program that is up). A drag saves THAT design with the box moved (`MeetingArrangeRules.library(_:afterMoving:to:in:)`), so whatever the on-air shot carried that the library did not (a menu corner) now lives in the scene and the override is gone (`shotAfterReplacing` follows the library, cast kept). A drag that moves nothing saves nothing. For a shaped camera the dragged rectangle (the circle's square, the snapped cutout slot) becomes the box.
- R84.4. **The menu corner never overrides an edited scene** (`ShotTileRules.shareWith`): an edited Share + camera owns its box; an unedited one still takes the chosen corner.
- Status: built; tests `ShotOutlineRulesTests` (Share + camera unedited with a menu corner, edited, cast to another person, Me, Everyone, Record arrangement, Cutout near the bottom, Circle, two cameras, not-over cases, edit then follow), `MeetingArrangeRulesTests`, `OneSceneTests`. Not tried live: the owner's exact screenshot (the numbers in it were not reproduced from code alone); a Cutout whose mask is not ready draws Rounded for a frame while the outline stays the Cutout slot; with nobody sharing, Share + camera falls back to Me and has no outlines to drag.


- R61.10. **Reset link** (owner, 2026-12-14): under the Recording preview, while the scene being arranged is a built-in that was edited (a drag on the preview can do that quietly), a calm "Reset <scene>" link puts it back (one undo step). Not shown for the owner's own scenes.

### R85. Camera boxes keep the camera's own 16:9 shape (owner, 2026-12-14; refines R71)

Owner compared the Recording panel's "Everyone" (two people in 16:9 cells on plain Ink) with Home's Recording preview, two cameras Side by side (each camera in a full-height half, 8:9: the 16:9 camera fit over a heavy blur band). "Here you have plain bg but here blur bg, we have to uniformize it." Chosen: boxes keep the camera's 16:9, centred on plain Ink; blur only when a picture truly has another shape (a phone held upright).

- R85.1. `ShotStandard.row(count:in:gap:)` is the one helper: the largest `count` boxes side by side in an area (default `ShotStandard.safeArea`, the margins), each 16:9 (unit w == unit h on the 16:9 canvas), a standard gap apart, the group centred both ways.
- R85.2. Every built-in, preset and starting box that holds a camera or person is 16:9: `RecordArrangementRules.defaults` (two cameras: `row(2)`, old: halves 0.5 x 1), `RecordLayoutRules` (one camera Framed: `row(1)`; "Framed pair" removed, it is now the starting Side by side; the screen presets were already 16:9), `CameraArrangement.sideBySide` (what Zoom gets with Two cameras: `row(2)`, both boxes framed like R71.2), `ShotBuiltIns` Side by side (`row(2)`). Full-canvas boxes were already 16:9. Screen slots stay 16:9 too (a 16:10 screen fits with a hair of blur, R61.9).
- R85.3. Saved arrangements are the owner's and are not rewritten, except a saved place equal to the old starting halves (`RecordArrangementRules.legacyDefaults`), which `RecordArrangement.rects(for:)` reads as the new starting place. A saved copy of the old built-in Side by side scene or old Framed preset is left as saved (it shows as Custom).
- R85.4. Tests: `SixteenByNineBoxesTests` (in `ShotStandardTests.swift`), plus the pinned rects in `RecordArrangementRulesTests`, `CameraPictureRulesTests` and `RecordLayoutRulesTests` updated (intended change).
- Status: built 2026-12-14, check.sh result in the commit; untested live (the Home preview, the Zoom picture and a take with two cameras).
- R82.4. What a box shows decides first (owner, 2026-12-14): a box drawing your own camera (whatever its role, e.g. "Sharer's camera" while you share) opens Camera; your own screen opens Screen; someone else's picture opens nothing.

### R86. The screen's sound has room to work (owner, 2026-12-14)

- R86.1. Two crashes on 2026-12-14 (09:18 and 21:13, the second two minutes into a live meeting) were the same: the shared dispatch worker carrying the screen capture's sound ran out of its 512 KB stack on a short, ordinary path (sound router lookup; buffer conversion). The exact consumer was not found from the reports.
- R86.2. `SoundLane` (App/Stage/SoundLane.swift, Foundation only) carries that work instead: one thread per capture with an 8 MB stack, items in order, one at a time; `stop()` ends it (called from `StageScreenSource.stop(because:)` and `deinit`).
- R86.3. Tests: `SoundLaneTests` (order, off the caller's thread, stack size given, nothing after stop). Untested live.

### R87. The Recording window reads like the meeting's other windows and uses its space (owner, 2026-12-14)

- R87.1. The layout is the one that makes the Recording now picture biggest: wide enough for beside (640), a window still stacks when one full-width picture beats beside's by a quarter (beside also shows Next big). A tall window (the owner's ~950 x 1570) stacks; a landscape one stays beside. `PanelListRules.layout(width:height:rows:)`.
- R87.2. Beside, the pictures take what the list leaves (the 560 cap is gone), still fitted to the height.
- R87.3. The floating Recording panel sits on the same dark frost as Chat and Participants (`WindowFrost.material`, dark appearance, 14 pt corners, a hairline), not Liquid Glass: it is a panel of content, which DESIGN.md keeps off glass, and the two now look alike side by side.
- R87.4. Tests: `PanelListRulesTests` (layout by size, uncapped pictures). Untested on screen.

### R88. The bar's window menu is windows (owner, 2026-12-14)

- R88.1. Spotlight person is not offered in the Views menus (retired in R51); a saved one that is open still shows so it can be closed.
- R88.2. Greenroom's own windows join the list after the meeting views: Recording (checked when the floating panel, the side column or its own window shows; choosing it toggles it where the live surface puts it) and Projector (checked when open; opens filling the first display that is not the main one, closes when open; off with "Needs a second display" when there is none or the displays are mirrored). A layout that places a Projector takes it over on its next apply.
- R88.3. With the Meeting window away, the bar's menu is the windows, then Meeting info and "Open this meeting in the Zoom app". Microphone and speaker, Camera, Raise hand and react, Security and Sharing are gone from it (the bar's cells hold the microphone, camera and sharing). An open title-less Shared screen window's own picker stays, with the windows.
- R88.4. Tests: `ViewsMenuTests`. Untested on screen.

### R91. The Share cell wears no chat badge (owner, 2026-12-14)

- R91.1. The bar's Share glyph no longer carries a chat-bubble badge when chat or reactions are on the recording (R30.6): beside the Chat button it read as a chat icon stuck on the share symbol. The cell's help and the Share menu's "Recording: Chat and reactions on the recording" line still say it. Untested on screen.
### R89. The empty note shows only when nothing is drawn (owner, 2026-12-14)

Alone in the meeting, sharing your screen with your camera on, the window drew "Your screen" and "You" side by side with "Waiting for others. They appear here as they join." showing over the edge between them. Its visibility was a hand-built boolean (`roster.isEmpty || everyoneHidden`, minus a share on stage and your share card) that did not know "Your screen" is a tile in the plan.

- R89.1. `MeetingEmptyNote.text(_:)` (MeetingViewRules.swift, Foundation only) is the one decision: nil when the plan has any tile (the stage, large or rest, "Your screen" included), someone's share is on the stage or beside, or your share card is drawn; else the filter note when everyone is hidden, else the admit text when people wait, else "Waiting for others". The view only applies it (`MeetingRootView.updateEmptyNote`, from layout and `updateChromeText`).
- R89.2. Unchanged: alone with only your own camera (the corner picture, no share) still shows "Waiting for others".
- R89.3. Tests: `MeetingEmptyNoteTests` (in `MeetingViewRulesTests.swift`). Status: built 2026-12-14; untested live.
### R90. Stopping my own share is not a warning (owner, 2026-12-14)

Bug: stopping the share from the Meeting window's own-share card or Gallery chip showed "Zoom ended your screen share. Nothing is shared...". That message is only for Zoom ending the share on its own. Root cause: that path asked Zoom to stop directly and left the share target on; Zoom reports "stopped" the same way whoever caused it, and nothing recorded who asked.

- R90.1. Every ask to Zoom to stop the owner's share goes through one door (`ZoomMeetingSDKClient.askZoomToStopOwnShare`, used by the channel stop, a refusal's clean-up and the SDK stop) which records the request in `OwnShareStopLedger`; "stopped" with a request open is expected and says nothing. Every Greenroom control (toolbar, pill, Meeting window card and chip, bar, Present menu) reaches it: Stop Share is `CoordinatorController.stopOwnShare()` (share off while sharing through Greenroom).
- R90.2. "Stopped" with no request is Zoom's doing: the warning "Zoom ended your screen share." as before.
- R90.3. "Stopped" with no request while another person is sharing is said as "Someone else is sharing, and this meeting allows one sharer.", which also asks again when their share ends (R30.14).
- R90.4. A request is used once and is forgotten after 10 s (`OwnShareStopLedger.patience`) if Zoom never reports the stop; a share starting clears a stale one (R90.5).
- R90.6. Tests: `OwnShareStopLedgerTests`. Untested live: the real Zoom callbacks (the other-sharer check reads the viewer, which may update just after Zoom's stop).
- R90.7. One truth for "am I sharing with the meeting": `ChannelRules.sharesWithMeeting` (a share is chosen and Zoom has not refused or ended it), read by `CoordinatorController.sharesWithMeeting`. When Zoom ends the share by itself (the warning stays), the Share menu ticks nothing and offers "Share again" instead of "Stop sharing" (which asks Zoom again), and Draw is greyed (`ShareStopRules.canDraw`); Zoom's own green band and the Meeting window's share tile already follow Zoom's state. The chosen target is kept, so the recording still has the screen.
- R90.8. Log evidence (2026-12-14, 16:23:12 and 16:29:19 UTC): both "Zoom ended your screen share" lines came one tenth of a second after "Stopped sharing" with no "stopShare returned" line before them, so Greenroom's own direct SDK stop (the Meeting window's card and chip) was the cause, not Zoom (R90.1).

### R94. The Meeting window opens the same windows as the bar (owner, 2026-12-14)

- R94.1. The Meeting window's View menu ends with a "Windows" submenu: the same list as the bar's menu (the meeting views, Recording, Projector, each ticked when open), built from the same `MeetingControlsModel.viewsMenu()`, without the Meeting window itself. `MeetingMenus.windowsSubmenu`. Tests: `WindowsSubmenuTests`. Untested on screen.

### R95. A narrower screen is letterboxed into the share, never read past its rows (owner, 2026-12-14)

- R95.1. The owner's share reached the meeting as their screen plus a strip of its own left edge on the right. Cause: `I420Converter` made a canvas only when the picture had to be scaled; a 1662x1080 screen in a 1920x1080 share fits at its own size (letterboxed, not scaled), so the copy read 1920 pixels from each 1662-pixel row, running into the next row (and past the buffer's end on the last). It now uses the canvas whenever the picture is not the whole output. Tests: `I420ConverterLetterboxTests` (the 1662x1080 case with padded rows; same size copies as is). Untested live.
### R92. Draw appears only while sharing (owner, 2026-12-14)

Owner: "Draw should only appear if we are screen sharing." Draw was greyed (disabled, dimmed) when it could not apply; it is now absent.

- R92.1. One input, `showsDraw` = `ShareStopRules.showsDraw(canDraw:drawing:)` (StateAuditRules.swift; `canDraw` is R90.7's `pictureUp && sharing`), read as `CoordinatorController.showsDraw`, `MeetingBarSnapshot.showsDraw`, `MeetingToolbarState.showsDraw`. It feeds the pure layouts: `MeetingToolbarLayout.specs(showsSecurity:recording:showsDraw:)` (so the fit, the More list and the minimum-width check all follow; absent Draw is not in More either), `MeetingBarLayout.cells/width(videoButtons:showsDraw:)` (the capsule and the panel) and `MeetingBarLayout.recordOnlyWidth(showsDraw:armed:)` (the record-only bar). No view greys Draw any more.
- R92.2. Draw stays while the tools are open (`drawing`), so they can be closed.
- R92.3. The floating bar's panel follows the width: `MeetingControlBarController.fitToContent()` (from `onChange` of `showsDraw` and `videoButtons`, and from `render()`) resizes with `MeetingBarPlacement.resized` on the same spring as a collapse, so the edge nearest the screen edge stays put. The record-only bar's panel does the same (`RecordingControlBarController.fit`, no spring) and keeps the full width while its stop question is armed.
- R92.4. Tests: `MeetingToolbarLayoutTests` (absent in specs and More, never overflows at any width 760 to 1600 with End armed or not, one cell narrower, shows while drawing), `MeetingBarModelTests` (cells and widths, record-only width). Status: built 2026-12-14; untested live (the panel resize on a real share start/stop).
### R93. One share to show: the Shared screen view tracks your own share (owner, 2026-12-14)

Bug (owner screenshot, "this does not track well"): while the owner shared their own screen (Share menu ticked Whole screen) the "Shared screen" view window said "No one is sharing". The Meeting window drew the own share as a "Your screen" tile (R19.11), but the two surfaces decided "what share is there" separately and the view window only knew other people's shares from Zoom's viewer.

- R93.1. `ShownShareRules.ownShown(feedRunning:sharesWithMeeting:)` (App/UI/MeetingVideo/ShownShareRules.swift, Foundation only): your own picture is there to look at while the share feed runs and the meeting really gets the share (the R90.7 truth, `ChannelRules.sharesWithMeeting`). `OwnShareFeed.isShowing` reads it; the Meeting window's "Your screen" tile (`ownShareRunning`) now reads the same, so a Zoom-ended share removes the tile too.
- R93.2. `ShownShareRules.decide(other:ownShown:preferOwn:)`: someone else's share from Zoom, else your own, else none. Only "none" says "No one is sharing" (`emptyMessage`).
- R93.3. The Shared screen window draws your own share from the same frames as the tile (`OwnShareFeed.makeView()`, another view on the one `StagePreviewSink`; no second renderer; a view can have one parent, so the Meeting window and this window each hold their own). Zoom's viewer element is released while the own share is the one drawn.
- R93.4. The picker (title bar, and the bar's "Whose screen to watch" menu) lists the others, then "Your screen" (`ShownShareRules.choices`), the shown one ticked. Choosing "Your screen" shows it even while someone else shares (`preferOwn`, counts only while it is shown); choosing a person goes back to theirs.
- R93.5. Tests: `ShownShareRulesTests` (own shown, decision order, preference, empty message, choices, source id). Status: built 2026-12-14; untested live: the view window with a real own share, picking between own and another's share.

### R97. Surfaces sweep: one fact, one decision, one entry point (owner, 2026-12-14)

Method: followed muted, video, sharing, recording, hand, unread, people count, host, waiting room, drawing and open windows from where each is decided to every surface that shows or acts on it (toolbar, bar, puck, menu bar, notch, record-only bar, view windows, People and Chat).

- R97.1. Stop Share left a Zoom display share running. What the user saw: after "Zoom ended your screen share" (target kept, R90.7) they chose Share > "Also share a display on its own", then pressed Stop Share: Greenroom's target went to Nothing (the recording lost its screen) and the Zoom share kept going, the button still red. Cause: `CoordinatorController.stopOwnShare` chose its route from "a target is chosen" alone, not from whether that share is really up. Fix: `ShareStopRules.stopsGreenroomShare(sharesWithMeeting:)`, fed by the R90.7 truth (`ChannelRules.sharesWithMeeting`); otherwise the SDK stop through the one door (`askZoomToStopOwnShare`). Test: `StateAuditCameraTests`.
- R97.2. A Mute press with no audio did nothing. What the user saw: with this Mac off the meeting's audio, the toolbar said "Join audio", but the floating bar showed an ordinary mic (and the "recording still hears you" dot), the puck's Mute and the Mute shortcut did nothing, silently. Cause: only the toolbar cell knew `hasAudio`. Fix: one rule `MuteHintRules.joinsAudioInsteadOfMuting(inMeeting:hasAudio:)`, read by the toolbar cell, the bar's mic cell (now "Join audio", headphones, red; `MeetingBarSnapshot.hasAudio`) and `MeetingControlsModel.toggleMute` (so the puck and the shortcut join). The bar's recording hint now passes `hasAudio` as the toolbar does. Test: `MuteHintRulesTests`.
- R97.3. The bar's Views menu ticked "Meeting window" while the bar was up because the window was not. Cause: the tick read "the panel exists" (`meetingWindowIsOpen`) while choosing it toggles on "is showing" (`toggleMeetingWindow`). Fix: `MeetingSurfaces.meetingWindowTicked(open:showing:)` feeds `MeetingViewWindows.menuState`. Test: `ViewsMenuTests`.
- R97.4. The puck's right-click menu offered a greyed "Stop Recording" with nothing recording. Fix: `MeetingBarModel.puckRecordingRows` gives Pause/Resume and Stop only while recording. Test: `MeetingBarModelTests`.
- Untested live: join-audio on the bar needs a meeting joined without audio; Stop Share with a Zoom display share after a Zoom-ended share; the Views tick with the window collapsed.

### R98. One microphone choice, whichever control picks it (sweep of the session lifecycle and sound, owner, 2026-12-14)

- R98.1. The microphone is one choice (`micDeviceUID`); the recorder, the meeting and the shared-sound route follow it. Two ways it was not. (a) A pick made mid-meeting on Home or in Settings reached the recorder but never Zoom: `micDeviceUID.didSet` told Zoom only `if isRunning`, which is true only while the Start runs (`phase.isRunning` is the start task), not while the meeting is live. Now `MeetingMicRules.appliesToMeeting(starting:live:clientReady:)`, read with `isRunning` and `stageLive`. (b) The meeting toolbar's audio menu called Zoom's `selectMicrophone(id:name:)` directly, so Zoom changed and the recording kept the old microphone (and Home still showed the old one). Now `MeetingControlsModel.selectMicrophone` goes through `CoordinatorController.pickMeetingMicrophone`, which maps the pick to the Mac's own id (`MeetingMicRules.localUID`, by id, then by name) and sets `micDeviceUID`; a device the Mac does not list stays Zoom-only, as before. Side effect to know: a pick from the meeting menu is now also the saved default microphone, as a pick on Home is.
- R98.2. While the owner's shared sound rides in Zoom's microphone (In my video), changing the microphone left that route reading the old device. `applyMeetingMicrophone` now calls `remakeSharedSoundMicrophone()` (Channels), which lets the route go and brings it up again on the new device through the same `syncSharedSound`.
- R98.3. Tests: `MeetingMicRulesTests` (a pick reaches the meeting while starting or live, not with no meeting or no client; id match, name match, unknown pick). Untested live: Zoom's real device ids against the Mac's (the SDK client matches by id then name already, `selectMicrophone(uid:name:)`), the route being remade during a share with sound, and the meeting menu's tick following the pick.
- Found, not fixed (needs a decision or cannot be proved from code): see the sweep report; none of it is built.
### R96. Picture pipeline sweep (owner, 2026-12-14)

- R96.1. A new share did not start on the last share's picture. Seen: sharing a window, stopping, then sharing the whole screen, the meeting (and the own-share tile) could get the old window's last picture first, and the share took the old window's size (the share sender takes its first frame's size as the share's size), so the whole screen then went out letterboxed small. Cause: `ChannelCompositor` kept its newest layer frame when its feed was let go (`detach`), and drew it again the moment the plate was picked up for the next share, before the Stage said anything. Fix: the feed's newest frame is let go with it (`detach` clears it; a frame already in flight is not kept once detached). Test: `ChannelCompositorTests` (ChannelCompositor, StageFrames, FollowMeHub, CameraFollower and CameraPictureDrawing now compile in the test target). Untested live.
- Found, not fixed (needs a decision): the share's size stays the first frame's for the whole share (`ZoomShareSender.target`); sharing a small window and then switching to the whole screen mid-share letterboxes the screen into the small size. Following the new shape means changing the size Zoom is sent mid-share, which has not been tried against Zoom.
- Untested live: the share restart (window, stop, whole screen).

### R99. Stopping a meeting recording always asks first (owner, 2026-12-15: choice B)

- R99.1. Every way of stopping a meeting take asks first: the toolbar's Record, the bar's REC pill and its menu, the round button's menu, the menu bar, Home, and the keyboard shortcut. The one decision is `SessionRunRules.recordPress` (`.confirmStopMeetingTake`); `toggleRecording` arms the same question the REC pill always had (`confirmStopRecording`, ExitAsker `.stopRecording`), and the second press anywhere stops and saves. Esc, a click elsewhere or the timeout keep recording.
- R99.2. The Meeting window's Record cell shows the armed question in place (Confirm, an exclamation mark), as the bar's pill does. Starting a take and Record mode's own stop (already asked, `confirmStopTake`) are unchanged; the meeting's auto-record only ever starts.
- R99.3. Tests: `SessionRunRulesTests`. Untested live.

### R101a. Every Stop and End asks first, through one entry point (owner, 2026-12-15: "globally, any time we try to end a session or a recording, that countdown-style confirmation should come")

- R101a.1. Every surface that can end a recording, a session, a meeting or the app names itself with an `EndTrigger` (`App/Recording/EndAskRules.swift`: Stage console and co-hosts, menu bar, shortcuts, the floating bar and its menu, the Meeting window's toolbar, Home, Record's bar, the window's close, Quit) and calls `CoordinatorController.requestEnd(intent, from:)`. `EndAskRules.resolve` decides: arm the countdown question (`ExitAsker`: Keep / confirm, draining fill, Esc / click elsewhere / timeout withdraw), end at once because nothing is lost (a Record view with no take), or do nothing. The old per-surface functions (`confirmAndStop`, `confirmStopTake`, `confirmStopRecording`, `confirmStopStageRecording`) no longer exist.
- R101a.2. Quit while a meeting or Record view is live asks the same question (`ExitAsk.quit`, the quit prompt's words) as a floating glass card; nothing is torn down until it is confirmed, and the confirm quits. The Meeting window's close button raises ONE card (`ExitAsk.closeWindow`): End / Leave with the countdown, "Shrink to bar", or Keep going; no sheet first. An upload alone still uses the alert (it ends no session or recording).
- R101a.3. Where it is drawn: on the surface the person used (or the session's own surface when it is up: the console page only while the main window is on screen, not minimised or hidden; Record's bar, the control bar or Meeting window); otherwise as a small floating `.greenroomGlass` card near the control bar, else under the menu bar (`ExitAskPanel`). Quit and window close are always the card.
- R101a.4. Co-hosts: a co-host's Stop recording / End press is the console's own action, so the first press arms the question on the Mac (and in the snapshot's `endAsk`); the page's "Are you sure?" confirm sends the second press, which confirms. A co-host can never end around the question, and the Mac's log names who asked ("Co-host Ravi: stop recording").
- R101a.6. ONE confirm view (`App/UI/EndConfirmStrip.swift`: `EndConfirmStrip` / `EndConfirmButtons`, the red confirm button with the draining `EndCountdownFill`, an optional third answer for Shrink to bar) draws every end / stop / quit / close ask: the meeting bar, the Meeting toolbar, Record's bar, the Stage console's bottom bar and the floating `ExitAskCard`. The question wraps, never cut at its start. The fill drains from what is left, so a redraw does not restart it. `EndAskRulesTests.testEveryAskIsDrawnByTheOneCountdownView` fails if any other UI file builds its own ask button. The co-host page mirrors the fill (CSS animation from the snapshot's startedAt, the Mac's clock offset).
- R101a.5. Exempt, because nobody pressed: macOS shutdown / restart / logout (finishes cleanly and saves), the recorder ending the take itself (disk full, crash recovery), Zoom or the host ending the meeting, cancelling a start still building, and the Debug UI tour.
- R101a.6. Tests: `EndAskRulesTests` (the trigger table, exhaustive, with a reason for each exemption; decisions per mode; placement; a source scan that no file outside the teardown owners calls the ending functions directly). Untested live: the floating card's look and position, Quit's card, the window-close sheet followed by the question.

### R100. Share size, one Stop, one "notes are open" (owner, 2026-12-15)

- R100.1. The share sent to Zoom is always 1920x1080 (`ChannelRules.shareSendSize`), from the first frame, not the first frame's own size (`ZoomShareSender.target`). A small window shared first and then the whole screen no longer squeezes the screen into the small size; every picture is letterboxed into the 16:9 frame by `I420Converter` (R95). This closes the R96 "found, not fixed" note. The share plate (`shareFrameSize`) keeps the screen's own shape (R71); only what is sent is fixed. The log line "Share channel: sharing at WxH." stays. Test: `ChannelRulesTests`.
- R100.2. The Share menu while sharing has one Stop: "Stop sharing" in "What everyone sees". The second "Stop Share" (under "Your display share", same effect, `model.stopShare`) is dropped whenever the Present entries carry "Stop sharing" (`MeetingMenus.share`); the Meeting menu's Sharing submenu, which has no Present entries, keeps its own. Test: `MeetingToolbarTests`.
- R100.3. One rule for "notes are open": `SidePanelRules.notesOpen(barWanted:inPanel:)` (the floating bar is wanted, or notes are a side or popped panel). The Meeting toolbar's Notes cell (`MeetingToolbarState.notesOn`), the notes bar's cell (`RecordingChrome`), the bar's menu state and the menu bar all read it, so the toolbar cell is lit while the floating bar is open. Test: `SidePanelRulesTests`.
- Untested live: a real share restarted window then whole screen against Zoom at 1920x1080, and the toolbar cell lighting with the floating notes bar.
### R101. Leaving, ending and quitting read one set of facts (owner, 2026-12-15)

- R101.1. The End/Leave and quit prompts decide "Greenroom started this meeting" from the same fact End uses (`meetingCreatedHere`), not from the Home Mode switch, which can move mid-meeting. One rule, `LiveExit.createdHere(meetingCreated:startedInCreateMode:startInFlight:)`, read through `CoordinatorController.meetingStartedHere`. Fixed for the session: `sessionStartMode` is snapshotted when the Start begins and cleared with the meeting's facts when the session is over (`clearSessionMeetingFacts`). While a Start is still creating the meeting (no number yet) the mode the Start began with stands in, so a prompt then says End for everyone; once the Start has finished only a meeting actually created counts.
- R101.2. Quit waits for a take's file to close in both modes. Record mode holds no `savingTask`, and `isRecording` is already false while the file closes, so quit skipped the wait. One fact, `phase.isSavingRecording`, read through `LiveExit.quitTakeStep(isRecording:fileClosing:)` (`stopNow`, `waitForFile`, `nothing`); `windDownForQuit` logs "Saving…" and waits up to 8 s (`waitForFileToClose`) for End Session's background close and Record mode's stop alike.
- R101.3. Quitting mid-meeting logs the right cause and runs one teardown. `prepareForTermination` sets `quitting` before its `leave()`, and the meeting-ended observer asks `LiveExit.meetingOver(quitting:stopping:startInFlight:inMeeting:)`: `quitOwnsTeardown` logs "Quitting — leaving the meeting." and does nothing else, so `windDownForQuit` is the only teardown (no second `stop()` beside it).
- R101.4. Tests: `LiveExitCreatedHereTests`, `QuitTakeStepTests`, `MeetingOverTests` (in `LiveExitRulesTests.swift`). Untested live: quitting mid-meeting (log line, no second "Stopping"), quitting while a Record-mode take's file closes, switching the Mode mid-meeting and reading the End prompt, and the in-flight Start moment.

### R102. How everyone sees it, from the Share menu (owner, 2026-12-15)

- R102.1. The Share menu (bar, meeting window, menu bar: one list, `PresentMenu`) ends with a "How everyone sees it" header and two ticked rows, **As a share** and **In my video**. Picking one sets `shareDelivery`, which R69.4 already applies live (the Zoom share stops or starts, the video channel swaps source without dropping).
- R102.2. Same rule as the pop-out (R69.2): shown only while something is shared, Meeting mode only.

### R103. A stored handler never grows (owner, 2026-12-15, "greenroom crashed")

- R103.1. `LockedBox` (`App/Stage/LockedBox.swift`) reads with `load()` and replaces with `store(_:)`; `withLock` is only for changing a value in place. Reading a function through `withLock { $0 }` wraps it once more on every read (the generic `inout` is re-wrapped and written back). The screen sound read its handler that way about 50 times a second, so in a meeting it grew thousands deep and the app crashed when it was called (2026-12-14 21:13, depth 6,661) or freed at the end of the meeting (22:09, depth 47,492; 2026-12-15 06:32, depth 3,045). R86's bigger stack only postponed it. Tests: a function read 50,000 times is called and freed on a 256 KB stack.
- R103.2. The pattern cannot come back: `scripts/check-locked-reads.py` (run by `scripts/check.sh`) fails on `withLock { $0 }`, on `withLock { $0 = value }`, and on any `withLock` on a box declared to hold a function; `LockedBox.withLock` also asserts in debug runs when its value is a function. All four sound crashes on record (2026-12-14 09:18, 21:13, 22:09; 2026-12-15 06:32) were this one bug.

### R106. In my video: the Meeting tab shows the meeting's picture, without chat and reactions (owner, 2026-12-15)

Revises R69.3 and R79.3. The meeting never got chat and reactions (its video takes the clean program picture, like the recorder, R63.6), but Home said "Everyone and the recording see this" over a picture with them, and hid the switch.
- R106.1. The Meeting / Recording switch stays In my video. One rule, `PreviewModeRules.picture(mode, meetingSeesProgram:)`: Recording shows the program with chat and reactions (as the finished video shows them); Meeting shows the separate pieces (R79) as a share, or In my video the program WITHOUT chat and reactions, exactly what the meeting's video carries. `ShareDeliveryRules.meetingSeesProgram` replaces the label rule.
- R106.2. Home's program preview can ask the program for the clean picture (`addPreviewSink(_:chatAndReactions:)`, the same buffer the recorder and the meeting get). Arranging boxes works on either tab while it shows the program.
- Status (2026-12-15): built, unit tests pass; not tried in the running app.

### R105. The Zoom half of sound cannot crash a long meeting (owner, 2026-12-15, "make strong")

Audit of the sound coming in from the meeting and going back to it, beyond R103's growing handler. Every callback arrives on an SDK or capture thread, at any moment, also after teardown.

- R105.1. The SDK audio callbacks do their work in `MeetingAudioIntake` (`App/Zoom/ZoomSoundSafety.swift`, Zoom-free). The four handlers (`onSamples`, `onVoiceSamples`, `onShareSamples`, `onUnusable`) were plain properties set on main and read on SDK threads (a torn read of a function); they now sit behind the intake's lock, are copied out under it and called outside it. A block that arrives before `begin` or after `end` is dropped; a bad format is reported once per start and never stamped; the host's own id is never handed on. The feed also lets go of the SDK helper's delegate on stop.
- R105.2. Bad numbers never travel. A block over one second (`MeetingAudioPCM.maxFrames`) is refused, not allocated (a wrong length from Zoom would otherwise ask for gigabytes); `MeetingAudioClock` never returns a non-finite stamp (a bad host time would trap in the mixer's frame maths) and ignores negative frame counts; the per-person clocks (voices, shared sound) are capped at 256 and start over past that (every new id used to add one for the rest of the meeting); `ShareDeliveryRules.mix` turns a NaN into silence (`min`/`max` turned it into full scale, a loud click in the meeting); a Zoom buffer length is never negative.
- R105.3. The shared sound in the microphone (`ZoomOwnSoundRoute`) starts the tap asynchronously, so a stop or a second start could land in between. `SoundTapLifecycle` gives each start a generation: an answer, a block or a lost-device event from an older tap is ignored; a second start while one is in flight joins it (it used to answer "running" at once and Zoom's microphone was replaced before ours read anything); a release before the answer cancels the start (`sharedSoundMicBusy`, used by `syncSharedSound` and `remakeSharedSoundMicrophone`, so a share turned off or a mic changed mid-start is not missed). The tap, the sender, the lost handler and the failure count were touched from main, the tap's queue and Zoom's threads; they are behind one lock now, and the ring, the lifecycle and "Zoom asked" in `OwnSoundMicCore`.
- R105.4. Zoom's share-audio sender is kept only while a share channel is armed (`ShareAudioSenderSlot`); `onStartSendAudio` after the channel ended (or before it began) is ignored, so a dead share is never fed sound. `arm()` when the channel starts, `disarm()` when it is cleared.
- R105.5. Soak (`ZoomSoundSoakTests`): about an hour of synthetic Zoom sound in all (summed over the mixed stream, four people's voices, a shared sound, the ring and the microphone) at real 10 ms block sizes, compressed in time, from six threads on 512 KB stacks (mixed stream, one-way voices, shared sound, the shared-sound ring and the microphone mixing) while handlers are swapped, the intake restarted and the route stopped and remade; asserts no crash, the ring stays under its limit, under 10 s.
- R105.6 (2026-12-24, owner: "others cannot hear me"). Zoom's microphone is replaced only once the owner is in the meeting's audio. Put in before the join (any meeting started with My scene chosen), Zoom never called `onMicStartSend`, so every block was dropped and the owner was silent: 8 of 8 installs that day, while 2 of 2 made mid-meeting worked. `OwnSoundMicWatch` looks twice a second: it installs after the join, takes ours out when the audio is left for 2 s (a reconnect) and puts it in again after the next join, and if the owner is unmuted and Zoom takes no block for about 3 s it gives Zoom's own microphone back, says so in a notification, and does not try again until the share choice or the microphone changes. The voice comes before the shared sound. With the system's microphone in use, a change of the Mac's input takes ours out and puts it in again on the new one; a lost microphone gives Zoom's back; a refusal to give it back is asked again (5 times, half a second apart). Tried in a real meeting 2026-12-24 (started with My scene): Zoom asked for ours in the second after the join and the owner was heard. The reconnect, the input change and the lost microphone are not tried live.
- Left alone on purpose: `ZoomRawRecording` is main-thread only and its ledger is balanced by `release` of a non-holder doing nothing (tested in R28). `ZoomSoundSink` and `ZoomShareAudioSource.send` take a lock only to read the sender and call Zoom outside it. `int16Bytes` already skips NaN and clips.

Status (2026-12-15): R105.1 to R105.5 built and tested (`ZoomSoundSafetyRulesTests`, `MeetingAudioIntakeTests`, `OwnSoundMicTests`, `ZoomSoundSoakTests`). Untested live: the real SDK callbacks, a mic change or share toggle during a live meeting, Zoom offering the share-audio sender late.

### R104. The recording half of sound cannot crash or grow over a long meeting (owner, 2026-12-15, "make strong")

Audit of the sound from the screen capture and the microphone to the files on disk, beyond R103's growing handler.
- R104.1. `AudioMixer` refuses a stamp that is not a real time (`SoundGuards.isSaneTime`), starts its grid over when a stamp jumps more than 30 s from the output (instead of filling an hour of silence or dropping a source forever), cuts a half frame so the channels never swap, turns NaN or infinite samples into silence, and never traps: frame maths goes through `SoundGuards.clampedInt`, and an out-of-range mix is skipped. `floats(from:)` drops big-endian, more than 64 channels, more than 10 minutes in one buffer, an oversized buffer list and broken stamps, and reads planar buffers no further than the shorter plane.
- R104.2. `SoundLane` holds at most 400 pieces of sound; past that the newest is dropped (a gap, never a queue that grows while a handler stalls).
- R104.3. A voice block stamped NaN or more than 10 minutes past the take is not placed (it would be filled with hours of silence); voice frame maths never traps.
- R104.4. The recorder's writer queue holds at most 4,000 pieces of sound across the microphone, the mixed sound and the voice tracks (`SoundBacklog`): a stalled disk costs a gap, not memory.
- R104.5. Objective-C exceptions are prevented by state: an audio buffer with an invalid stamp or no samples is not appended; `markAsFinished` runs only on a writer that is still writing (voice discard and finish); a non-numeric pause offset drops the buffer.
- R104.6. Soak (`RecordingSoundSoakTests`): three minutes of synthetic sound by default (an hour with `SOAK_STEPS=36000`; ten minutes passed in 25 s with nothing dropped and at most 37 pieces waiting) through the mixer, the lane and the backlog from three threads on 512 KB stacks; no crash, bounded counts.
- Status (2026-12-15): built, unit tests pass; not tried in the running app. Untested live: a real disk stall, a real capture clock jump.

### R107. One Meeting tab: New and My Meetings merge (owner, 2026-12-15)

"you need to find a nice cohesive way of merging the new and meeting labels into one on the top. i dont think they need their separate places"

- R107.1. The toolbar switch is Meeting | Record (`HomeTab`). `MeetingMode` (create / join / record) stays the one truth for what Start does; the tab is read from it (`MeetingMode.tab`), and clicking Meeting returns to the kind of meeting last picked (a new one when none was).
- R107.2. Inside Meeting, one picker says which meeting: "New meeting" first (sets `.create`), then "Your meetings": the personal room and scheduled ones (picking one sets `.join`). A new meeting keeps its folder-name field beside the picker; a chosen meeting shows the Edit pencil. The schedule button is now a calendar-plus so it is not read as "new meeting".
- Status (2026-12-15): built, unit tests pass; not looked at in the running app yet.

### R108. The status log is safe from any thread (crash 2026-12-15 07:56)

The second camera said "is sending a picture" from its frame queue (`SecondCamera.deliver`, on the cutout queue). `log` appended to the published `statusLines` there, SwiftUI re-ran the menu bar's commands off the main thread, and `MainActor.assumeIsolated` trapped.

- R108.1. `CoordinatorController.log` is `nonisolated`: on the main thread it writes at once; from any other thread it hands the line to the main queue (in order). Eleven helpers get a `log:` hook (second camera, layout engine, camera director, Cues, window keeper, display rescue...); all are covered at this one entry point.
- Status (2026-12-15): built, unit tests pass; the second camera path is untested live.

### R109. Callbacks into the coordinator run on main (owner, 2026-12-15)

Sibling hunt after R108. The compiler does not see actor violations in Swift 5 mode, so every closure `CoordinatorController` hands to another object was traced to the thread its callee fires it on (about 100 hookups across the coordinator files).
- R109.1. Result of the audit: `log` was the only hookup that reached published state from a worker. The rest already hop (`onCut`, `onSharedWindowClosed`, `onActiveAudio`, `onMeasure`, `onProgramCarried`, `onUnusable`, `onPrivilege`, the phone server's address, hello, merge and book, the stage status's `post`, the shared-sound tap, `FollowMeHub.onLog`, `onMicState`, the recorder's start and end), are called by `@MainActor` helpers (the Zoom client and its delegates, Cues, `DisplayMonitor`, `WindowStackKeeper`, the grid and whiteboard windows, `MeetingsDirectory`, `ZoomCredentials`), or run on a main-queue timer or notification. No further code change was needed.
- R109.2. `SecondCamera.onChange` is main-only by construction: `reevaluate` runs only from `want`, `letGo` and `update`, all called from the coordinator on main; frames reach `deliver` on the capture or decoder queue and only log (R108) and offer to lock-guarded targets. `sendPhoneFrame` (decoder queue, via `PhoneCameraFeed`) touches the lock, the key and the targets only.
- R109.3. Guard: `scripts/check-coordinator-callbacks.py`, run by `check.sh`. A closure assigned to a callback or passed as a labelled argument in a coordinator file, that touches `self`, must hop to main, only call `log`, or be listed in `MAIN_ONLY` with the reason its callee fires it on main. `MainActor.assumeIsolated` alone does not count (it traps off main). A new hookup fails the check until its author has read the callee.
- Status: unit tests pass; untested live.

### R110. A starting scene picked by hand wins; one answer to "what the recording starts on" (owner, 2026-12-15)

Owner (screenshot: Recording panel, Starting scene Me ticked, preview still Share + camera): "I selected me here but the recording did not change. these are more basic architectural issues". Two truths: the panel ticked and named the saved scene (Me) while the director, following my shared screen (R80), started on Share + camera; and picking the scene already saved sent nothing at all.

- R110.1. **One answer.** `ProgramDirector.startsOn` is what the recording starts on: the starting scene, or Share + camera in its place while my screen is on (R80). The program starts on it, and the Recording panel's selected tile, its "starts on" line and the preview's words read it (`CoordinatorController.recordingStartsOn`).
- R110.2. **A pick by hand wins.** A tile tap is its own event, `startingScenePicked` (one of the six, R123), sent even when the scene is already the saved one. Picked while sharing, the scene goes on air and stays the start (across a new program) until the share changes; then R80 follows again, as with a cut by hand (R80.3). A change from settings or an import (a different starting scene in the next snapshot) still follows the share.
- Status (2026-12-15): built; `OwnerShareFollowTests` (3 new). Not tried live.

### R111. One answer to "is my own screen on the recording" (owner, 2026-12-15)

Owner (screenshot: sharing the screen in a meeting, the Recording panel's Share + camera row "Needs a shared screen"). Two truths: the director's follow (R80) read the share chosen, while the panel's tiles and the program's sharer read Zoom's own-share report (`selfSharing`) or In my video. When Zoom had not reported (or never does), Share + camera could not be picked, and the follow put a Share + camera on air drawn as Me.

- R111.1. `CoordinatorController.myScreenIsOn` (a program exists and a share is chosen; the program draws it from this Mac's capture) is the one answer. The director's follow, the room the tiles come from and the program's sharer all read it. `ownerShareIsOnAir` is gone.
- Status (2026-12-15): built, unit tests pass; not tried live.

### R112. The Recording panel from the Bar is a normal window (owner, 2026-12-15)

Owner: "it should act as a normal window but it is not. I am not able to move it around or resize it." The Bar's Recording panel was a borderless overlay of its own (dragging its picture or rows did nothing, no edges to resize), a third kind of window for a panel whose popped-out form (PoppedPanels, side-panels R4) is already an ordinary window.

- R112.1. It is now that same kind of window: titled, movable, resizable (minimum 360 x 400), closable and minimisable, with the side style's content as wide as the window (`PoppedStudioView`) and the shared dark frost and eye (`MeetingSidePanelWindow.install`). It stays non-activating, floating, and keeps the scene keys (1-9, S, Esc). The title bar's close lets the feeds go like Esc does. A dragged height is kept; only a window that no longer fits the screen is shrunk. Its frame is saved under a new name.
- Status (2026-12-15): built, unit tests pass; not looked at in the running app.

### R113. One answer to "which camera is filming" (owner, 2026-12-15)

Owner: "why are there so many architectural issues like this". Audit section 1 (`docs/specs/one-answer-audit.md`). The one owner is `CameraSetup.main` (and `effectiveSecond`, `stageCameras`); every tick, chip, menu and the Stage read it, and every pick goes through `applyCameraSetup`.

- R113.1. **A camera pick applies live.** A new main camera is filmed at once, mid-meeting and in Record, whatever camera it is (`applyCameraSetup` calls `applyMainCameraLive` when `main` changes). Before, only a phone took effect; any other pick was ticked and named but waited for the next Start. Decision: apply live (the Stage re-reads the setup), as the phone already did.
- R113.2. **No jump to the built-in camera.** Turning auto-switch off mid-meeting leaves the Stage on the main camera (`applyCameraDirectorLive` reads `mainCameraUID`, not `physicalCameraUID`).
- R113.3. **Home's chip and panels name what films.** `CameraInUseRules.resolve(main:...)` only names `CameraSetup.main` (and says the away-phone line); `CoordinatorController.cameraInUse(among:)` feeds the chip (`LookSummary.cameraText`, "N cameras, switching" from `stageCameras`), the Camera pop-out header and the Record panel. `CameraSetup.Devices(listing:liveWifi:)` builds the facts from a list a screen holds.
- R113.4. **"Is there a camera" is one answer**: no `CameraSetup.main` means none. Home no longer counts a paired phone that is away (`HomeView.noCameraDevice`), so a Mac mini shows the warning the Stage would deserve.
- R113.5. **Record's list ticks what films**: `CameraModeRules.State.secondInUse` (the effective second); `RecordCameraRules.selected` reads it, so a saved but away second is not ticked.
- R113.6. **Make main / card actions keep an away second**: `CameraSetup.changes(from:to:)` writes only what moved; `applyStudioCameraSlots` no longer erases the saved second when the main camera changes.
- R113.7. **The meeting toolbar's camera menu follows Greenroom**, as the mic menu does (R98.1): the tick is the Zoom entry that is the camera in use (`MeetingCameraRules.selectedID`, none beats a wrong one), and a pick that is a camera the Mac knows becomes the main camera (`pickMeetingCamera`); one it does not know stays Zoom's alone.
- Status: unit tests pass (`OneAnswerCamerasTests`, 9 new); untested live.
### R115. One answer: what the recording starts on, Meeting or Record, where it is up to, how my camera is drawn (owner, 2026-12-15)

Owner: "why are there so many architectural issues like this". From `docs/specs/one-answer-audit.md` sections 5 to 8: each question had two or more answers with different logic, so one surface said one thing while the app did another. Each now has one owner every surface reads; each is checked by an agreement test (`OneAnswerRecordingTests`).

- R115.1. **Does it start by itself?** `RecordingStartRules.startsWithMeeting` (the Settings switch, in a meeting; a Record or Stage session has no meeting to start with), fed through `CoordinatorController.recordingStartsWithMeeting`. Home's Recording tile (value "Auto-start" or "Manual", lit green when on) and its panel, `planInputs` (so `MeetingStartRules.plan`) and the island's counted steps (`resetStartReadiness` now marks Recording and Tiling skipped from `startPlan`, the plan Start runs) read it. The Scenes switch is no input: Scenes off with "Start recording with the meeting" on used to read "Recording off" and unlit, then Start recorded anyway.
- R115.2. **What does it start on?** `RecordingStartRules.start` (id and name) through `CoordinatorController.recordingStart` (and `recordingStart(for:)` for Settings, which is about meetings whichever tab Home is on): Record or Stage mode starts on its arrangement ("your layout"); Scenes off on Share + camera (Me while nobody shares); otherwise the starting scene, or Share + camera while my screen is on (the director's `startFollowsMyShare`, R80, R110). The Recording panel's selected tile, header and line, the preview's words and VoiceOver, Settings' "Starts here" and the preview arranger (`MeetingArrangeRules.editedScene` now takes the start's id and no longer copies the Scenes-off rule) read it. `recordingStartsOn` is gone. With Scenes off the panel's line is "Recording starts ... . Scenes are off. ..." rather than naming a saved scene.
- R115.3. **Where is the recording up to?** `RecordingPhase` (idle, countdown, recording, paused, saving; was the Bar's `MeetingBarRecordPhase`), `CoordinatorController.recordingPhase`, and the words every surface says about it: the Bar's pill and menu and the puck's rows, the menu bar's rows and status line, the toolbar's Record cell and its More item, the Recording panel's header, status chip, scene rows and VoiceOver, `SwitcherRules.tileSpoken`. During the countdown the menu bar and the toolbar now offer "Cancel Countdown" (was "Start Recording" and "Record"); while the file saves the panel says "SAVING THE RECORDING" and the scene "Ended here" (was "RECORDING NOW", "Saving..." and "Starts here" at once). `SwitcherRules.monitorLabel`, `MonitorLabel` and the unused `liveTag` are gone.
- R115.4. **Chat and reactions in Record mode.** The scene tiles' room (`directorRoom`) takes `RecordModeRules.overlays`, the same filtered settings the program draws with, so a Record take's tiles no longer count chat as on while the program turns it off.
- R115.5. **Meeting or Record?** `coordinator.sessionMode` is the one value for all UI: the Mic pop-out (was `phase.sessionMode`) and the take-layer policy read it, and `SessionPhase.sessionMode` is deleted. The Home tab is locked while a session is up (`HomeTab.isPickable`: the switch is dimmed with "End the session to switch.", and `homeTab`'s setter refuses), so Home cannot flip to Record under a meeting. `HomeView.isLive` is `phase.isSessionUp`, so a Record or Stage session counts as live between takes too (it was `isInMeeting`, which left it out).
- R115.6. **How is my camera drawn?** `ShotOutlineRules` decides which boxes wear the chosen shape: `isOver(role:rect:behind:)`, `mayShowOwnCamera`, `wearsShape` (the drawing and the arranger's outlines), `cardShape` and `hasShapedCamera` (cards and Settings' shape row). `ShotDrawing.designPicture`'s two inlined copies are one call; `SceneSchematic` now shapes Record layouts' camera pieces and the Share + camera card's corner camera (in the meeting's dark, as whose camera it is is not known on a card); `RecordLayoutRules.sections` asks the same rule as the drawing, and `RecordArrangementRules.isOverScreen` is gone.
- Decisions: Share + camera's card wears the shape although the recording draws a shaped camera only when it is my own (a card cannot know who shares); the Home tab lock also dims the current tab's neighbours rather than hiding them; a Record or Stage session between takes now shows Home's live row and disables its dock tiles, as a meeting does.
- Status: unit tests pass; untested live.
### R114. One answer: Zoom's video, "am I sharing", and what the meeting's video carries (owner, 2026-12-15)

Owner: "why are there so many architectural issues like this". Sections 2, 3 and 4 of `docs/specs/one-answer-audit.md`.

- R114.1. Rules: `ShareDeliveryRules.meetingVideo` (plain camera, your scene, off), `ShareDeliveryRules.zoomVideoShouldBeOn`, `OwnShareStatus` (new, `App/Stage/OwnShareStatus.swift`). Tests: `OneAnswerVideoShareTests` (each rule, plus the surfaces fed the same state), `ShareDeliveryRulesTests`, `StopVideoRulesTests`.
- R114.2. **Is my video on for the meeting?** One rule, `zoomVideoShouldBeOn` (camera Off or Only me stops it, except In my video with a screen shared: the screen is in the video, so it stays on, R69.6). The video request (`syncVideoToCameraState`, also run when the share or its delivery flips, `syncVideoIfWantedChanged`), Zoom's callback follow (`cameraFollowing`), the join action, Stop video (`toggleStopVideo`) and every label read it: the labels read `CoordinatorController.videoIsStopped`, so the bar button, the toolbar caption, the camera menu row, the menu bar and Home's chip say the same ("Start video" no longer beside "Stop video"). Only me now stops Zoom's video like Off (it used to count as off on Home and leave Zoom's video on). Start video turns the camera on only where its being off kept the video off. A settings import no longer changes this Mac's camera state from the stale `cameraDirector.noCamera` a current file always carries: only an old file (it has `cameraShownOnMyScreen`) does, and as the simplified state.
- R114.3. **Am I sharing right now?** `OwnShareStatus` (none, share, inMyVideo, zoomDisplay, endedByZoom, refused) is built from the chosen target, the delivery, the share channel and Zoom's report. The toolbar's Share / Stop Share, the Share and Present menus, the pill's Stop Share, the Meeting window's card, Draw, Stop sharing (`stopOwnShare`), `OwnShareFeed.isShowing`, Home's Meeting board and `myScreenIsOn` (R111, now derived from `screenIsChosen`) read it. `ChannelRules.sharesWithMeeting` and `ShareStopRules.stopsGreenroomShare` are gone. With In my video there is a Stop Share and no "also share a display"; a refusal does not follow the screen into In my video, and a change of delivery clears a refusal; Home's Stop sharing is never blocked by having no camera (it matches the menu, R30.10); the Present menu ticks Whole screen for a saved One app like Home; the saved display that is not plugged in reads as Automatic in the pop-out and the Present menu (`capturedDisplayChoice`); when the chosen app or window is not there and the capture falls back to the whole display, the eyes describe the display (`ShowOnShare.capturedKind`).
- R114.4. **What does the meeting's video carry?** `meetingVideo` is the one formula; `channelPicture`, `wantsProgram`, `meetingSeesProgram`, `showsRow`, the Share chip, the Camera pop-out caption and the Recording panel's "On air to everyone" derive from it (no on-air line while the meeting gets no video or Zoom's video is stopped). With nothing shared but In my video on, the "How everyone sees it" row now shows (in Home's pop-out and the Present menu), so it can be switched back.
- Decisions: Only me stops Zoom's video (a mirror is not seen by the meeting); Home may stop sharing with no camera; with In my video there is no "Your screen" tile (it is fed from the share plate, which In my video does not run), the Meeting window's small card shows instead.
- Status (2026-12-15): unit tests pass; untested live.

### R116. One answer: the small ones (one-answer audit section 9, owner 2026-12-15)

Owner: "why are there so many architectural issues like this", then "A" (list, then fix).

- R116.1. **Shortcuts that work.** `ShortcutBindings.working(among:unavailable:)` clears a key that lost a duplicate to an earlier slot or that another app owns; `ShortcutStore.shownBindings` (kept by `ShortcutRuntime.refresh` with the registered slots and the failed ones) is what every hint reads: the menu bar, the Bar and its menus, the record-only bar, the Stage console, the Meeting window's shrink hint and key, `ShortcutStore.glyphs`/`phrase`. Settings' rows keep the raw bindings and say why a key does nothing.
- R116.2. **What is wrong before a start.** `CoordinatorController.readinessItems()` (new `CoordinatorController+Readiness.swift`) is Home's pills and the menu bar's problems; the menu bar gains "Finish setup" (it opens the setup guide on the first gap). One id-to-fix map (`MenuBarProblem.Fix.forReadiness`).
- R116.3. **The workspace in use.** `CoordinatorController.workspaceInUse`: while a session is up the one it started with (nil when it arranges nothing), else the captured or the chosen one. Home's chip, the menu bar, `layoutChoiceName`, Cues' browser, opening apps, Snap Back and the setup guide's Accessibility check read it.
- R116.4. The microphone's help says a change applies at once (it does, R98.1).
- Status (2026-12-15): built, unit tests pass; untested live.

### R117. Home's preview asks for what it draws, whatever changed (owner, 2026-12-15)

Owner (screenshot: Share pop-out, Whole screen + In my video ticked, Meeting tab, the preview dark): "pressed in my video and does not seem to work". The Meeting tab draws the program as soon as In my video is on (R106), but the program was only asked for (`setHomePreview`) when the tab, the board, the window or the first frame changed; turning In my video on changed none of them, so the preview drew a program nothing was feeding.

- R117.1. `HomeView.modeFeedInputs` holds every input of `syncModeFeeds` (the board, the shown picture, seen, ready) and is watched as ONE value, so any change to what the preview draws re-asks for it; there is no list of triggers to forget.
- R117.2. Same shape fixed for the microphone bar: `micBarShouldListen` (page, window, session, the bar's face) is the watched value.
- Status (2026-12-15): built, unit tests pass; not looked at in the running app.

### R122. The Wi-Fi phone's microphone is saved as its own voice track (owner, 2026-12-15)

Owner: "record the Wi-Fi phone camera's own microphone as a separate audio track, for editing later." The phone is often
closer to the speaker (or the demonstration) than the Mac's microphone. Its sound is NOT mixed into the live program, the
meeting or the recording's mix; it is one more voice file beside the take.

- R122.1. **The phone sends it.** The phone page asks for the microphone after the camera starts, with
  `echoCancellation: false` (the Mac plays nothing there, and cancellation chops words), `noiseSuppression: true` (a handheld phone
  hears wind and handling), `autoGainControl: false` (a level that pumps cannot be edited later), one channel. Refused or
  missing: the picture goes on, the page says so in one line, and the Mac is told (`audioOff`). Pure parts in `Web/rules.js`
  (`audioConstraints`, `audioPlan`, `audioAction`, `floatToPcm16`, `audioNote`), tested by `scripts/test-wificam-page.js`.
- R122.2. **The format.** Opus, 48 kHz, mono, 64 kbps, 20 ms packets (WebCodecs `AudioEncoder`) when the browser has one that
  takes it; otherwise 16-bit little-endian PCM (about 96 KB/s). A text message `{"type":"audio","codec":"opus"|"pcm16","rate":48000,
  "channels":1}` follows every hello; each block is a binary message with the picture header (`WifiCamWire.FrameKind` 4 = Opus,
  5 = PCM; the capture time in microseconds, the phone's clock). Audio is never counted as a picture (no "sending" signal, no
  picture decoder). A block waits behind at most 1 MB of unsent picture data, else it is dropped.
- R122.3. **The Mac records it.** `WifiMicIngest` decodes (Opus through AudioToolbox, `OpusPacketDecoder`), meters and aligns it
  (R122.6) and hands 48 kHz mono blocks, on the host clock, to the take's separate voices (`TakeVoices.Speaker.phoneMic`,
  `SessionRecorder.appendTrack(..., mono: true)`): its own `<phone name> mic.m4a` (`PhoneMicRules.voiceName`, "iPhone mic"), AAC mono 64 kbps like the other voices, starting at the take's first frame, listed in `voices.json` with `beside: true`.
  Paused time is dropped like every other sound. It never goes to the mix, the program, Zoom or the Mac-sound lane.
- R122.4. **When.** A take opens its voice files whenever a phone is paired (`TakeSettings.recordsPhoneMic`,
  `PhoneMicRules.takeWantsPhoneMic`), and the phone's microphone is recorded whenever that phone is connected during the take,
  whether or not its picture is on or in the shot (a phone whose camera is off is still a microphone). A phone that connects
  mid-take starts its file from then (silence before). A take with no sound from the phone leaves no file (silent voices are
  deleted as for everyone). The meeting-audio setting does not matter.
- R122.5. **In the editor** the phone's voice is one more lane ("<phone> mic", Mute / Solo / volume like the others). It starts
  muted (it hears the room the main microphone already hears; unmute or solo it to use it). When the take has only phone voices
  (Record mode, where the owner's microphone is not a voice file) "Use separate voices" plays them BESIDE the recording's own
  sound (`EditComposition.build(voicesBesideRecordingSound:)`), so turning it on never drops the main sound; with people's voices
  in the list they carry the whole meeting as before. `VoiceEntry.beside`, `VoiceLaneOrder.besideRecordingSound` / `startsMuted`.
- R122.6. **Drift.** The phone's stamps are trusted only for their spacing: `PhoneAudioAligner` turns them into host time with one
  offset (the lowest arrival - stamp seen, a leaky minimum that may creep up 200 ppm), writes blocks back to back counted in
  samples (network jitter never shows), and compares that count with where the stamps say the block belongs. Under 10 ms: left
  alone. Over that: up to 0.5% of the next block is squeezed or stretched (linear resampling, a quarter of the error per block), which
  follows a phone clock running fast or slow (tested at plus and minus 100 ppm over ten minutes). Over 250 ms (a stall, a
  reconnect): placed at its stamp, so the file has a real gap or overlap, as for any voice (`VoiceTrack`).
- R122.7. **In the Stage console** the phone is a SOUND row "<phone name> mic" with a live meter and the note "Recorded on its own
  track", while it is connected and sending; no switch (it is always recorded, R122.4). Its level is read from the decoded blocks
  (not the recorder), so it moves before Record. The co-host snapshot has `phoneMic` (the row's name, null when none) and the
  levels message `phoneMic`; the co-host page draws the same row.
- R122.8. **One level source for the meters** (the bug that started this): the console's microphone meter read the recorder's
  microphone, which is only open for a take, so it was dead before Record. `CoordinatorController.liveMicLevelDB()` is now the one
  place a meter reads; a read takes a 2 s lease on the recorder's microphone probe (`LiveLevelRules`), released by the
  one-second sound tick when nobody reads. A paused take's meters still move (it is a sound check; only the file pauses).
  The Mac-sound level is noted before the take-active check, so it reads before a take too.
- R122.9. Not verified live: a real phone's permission prompt and Opus path, real drift, the phone's audio-versus-picture delay
  (aligned by arrival, not by a shared clock: any constant offset between sound and picture would show in the editor), iOS
  Safari's script-processor fallback. A take recovered after a crash loses `beside` for the phone's file (it is then a person's voice).

### R121. The phone camera says when the Mac's firewall blocks it (from Camera 2, 2026-12-13; numbered R35.11 there)

- R121.1. While the phone server runs (at start, then every 30 s while no device is connected) the app asks
  `/usr/libexec/ApplicationFirewall/socketfilterfw` (`--getglobalstate`, `--getblockall`, `--getappblocked <bundle path>`;
  no root) off the main thread. When the app is blocked, or all incoming connections are, the phone panel's status line
  says so in plain words and "Open Firewall settings" opens System Settings (re-checked every 5 s for a minute after the
  click, and when the panel appears). Logged once per change as "Wifi camera: firewall ...". Parsing:
  `WifiCamWire.firewallVerdict`, tested in `WifiCamWireTests.testFirewallVerdicts`. Status: built; not tried with the
  firewall on.

### R124. Switching tabs never animates the window's size (crash, 2026-12-15)

The test app crashed twice while the owner switched quickly between Meeting, Record and Stage. The system log showed SwiftUI's hosting view animating the main window's size on every layout pass (`updateAnimatedWindowSize`) until AppKit stopped the app. The switcher wrote its choice inside `withAnimation`, so the meeting mode, Home's resize and the window's held minimum all changed inside a spring, and SwiftUI animated the window against Greenroom's own resize.

- R124.1. A switcher (`GreenroomSegmented`, `GreenroomUnderlineTabs`) writes its selection with no animation and slides its pill with `.animation(_:value:)` on its own row. Guard: `SourceScanTests.testSwitchersWriteTheirChoiceUnanimated`.

### R125. Hours of recording left on the Sessions page (owner, 2026-12-16)

- R125.1. Hours left = (free bytes on the save folder's volume, `SessionFolders.recordingsFreeBytes` = available for important usage, minus a 2 GB reserve) divided by bytes an hour for the Home tab's CURRENT mode (Meeting, Record or Stage). Bytes an hour is MEASURED per mode: the newest 5 sessions of that mode with a known video length (at least 60 s), the WHOLE session folder (flat mp4, the layers folder, voices, sidecars) over video seconds; saved edits (`editedFrom`) are copies, not samples. A session's mode is `session.json` `mode` (written for new Record and Stage takes), else `kind` "recording" means Record, else Meeting. A mode with no takes falls back to the configured encoders: flat copy (`StageEncoderRules`, 1080p + 128 kbps audio), plus for Record/Stage the screen layer and each camera (`LayerEncoderRules`, camera 2 only when chosen), or for meetings 4 voices at 64 kbps when "save each voice" is on. Rules: `StorageEstimateRules` (`StorageEstimateRulesTests`). Measured on 2026-12-16: Record with layers about 690 KB/s, Meeting about 535 KB/s.
- R125.2. The hover help lists all three: "Meeting about 1.9 GB an hour · Record about 2.5 GB an hour · Stage about 2.5 GB an hour (estimate). ... Saving an edit makes a new copy. Keeps 2 GB free."
- R125.3. Refreshed when the Sessions page appears, after every scan (a take saved or deleted) and when the mode, the voices switch or camera 2 changes.
- Status (2026-12-16): built and unit-tested; not looked at in the running app. Untested: the configured estimate against a real hour of a Record take with two cameras.


### R126. Ending a Stage session saves the take first; every take file is fragmented (owner, 2026-12-16)

- R126.1. End order, for Stage's End session (`RecordSession.stopSession`), whatever is in flight: a start or take still starting is cancelled and waited for; a file already closing (the console's Stop recording pressed a moment before) is waited for (`RecordSessionHost.waitForTakeFileToClose`, up to 30 s); then `finishTake` (`SessionRecorder.stop`: mixer flushed, flat writer, layers and voices `finishWriting` awaited, question, layout, chat and reaction logs written final, `take-in-progress.json` removed, `session.json` already saved at the take's start); only then `tearDownRecordingScene` (cameras, screen capture, program), `sessionEnded` (questions room closes) and the after-recording card. Before the fix the middle step was missing: End session during a closing file saw "no take rolling" and put the picture away under the finishing writer. Test: `RecordSessionTests.testEndSessionWhileTheFileIsStillClosingWaitsForItBeforeTearingDown`, and `testEndSessionSavesARollingTakeThenClosesTheSession` for the plain order.
- R126.2. Quit during a take (`windDownForQuit`): `LiveExit.quitTakeStep` stops a rolling or paused take and awaits the writer (bounded 8 s), or waits for one already closing, before `stopStage`. A Mac that sleeps or a closed lid is not handled specially: capture stalls, the take carries on at wake, and the fragments keep what was written.
- R126.3. One constant, one helper: `RecordingSafety.fragmentSeconds` (2) and `RecordingSafety.apply(to:fragmentSeconds:)` (sets `movieFragmentInterval`, forces `shouldOptimizeForNetworkUse` off). Used by `StageEncoder` (the flat mp4, the screen, camera, camera 2 and mask layers, the people's and share files: all through `.file`) and `TakeVoices` (each voice and shared-sound m4a, half the interval: `voiceFragmentSeconds`). `StageEncoderRules`, `LayerEncoderProfile`, `PeopleRules` and `VoiceRules` read it. Not covered: the clip buffer (segments held in memory, never a file), the Screenroom scratch WAV and exports.
- R126.4. Sidecars are crash-safe by shape: `.questions.jsonl`, `.layout.jsonl`, `.reactions.jsonl`, chat and `layers.jsonl` are append-only lines (a torn last line is skipped on read); finals and `session.json` are written atomically.
- R126.5. Recovery at the next launch (`CrashRecovery.run`, crash-safe-recording R5 to R11): the marker or an unfinished sidecar names the take; the video, layer files and voice files are left as they are (they play to the last fragment), layers and voices lists are rebuilt from what reads, sidecars finished, and the take is marked in `session.json` `recovered`. It then lists in Sessions like any take. The `recovered` mark is not drawn anywhere yet.
- R126.6. Tests: `RecordingSafetyTests` (every writer config uses the constant: a source scan that fails on a take writer not calling `RecordingSafety.apply`, or a hand-set interval; and a real AVAssetWriter written for 7 s and abandoned with no `finishWriting` still reads a duration above 0). Status: built, checked by `scripts/check.sh`; the kill -9 of the whole app is `scripts/crash-test.sh`, not run here. Untested: a Stage take recovered after a crash opened in the editor.


### R127 to R132. What was recorded is kept when something later fails (2026-12-22)

Nothing already recorded is deleted because something later failed.

- R127. A take the writer ends by itself is **saving** until its file, layers and voices are closed. A Stop, a new start, End session and quit during that time wait for the one shared close (`SessionRecorder.closing`, `SessionRun.closing`); the start is refused. The finished-take steps run once, after the close.
- R128. A layer that stops early (under 2 GB of disk, or its writer failing) is **finished**, never cancelled, and listed as `short` in `layers.json` with how many seconds it holds. A take that needs a short layer is edited from the recording. One notification per take. The MP4 carries on.
- R129. Voices: losing the meeting's audio after it has delivered sound closes the meeting's voice files with the take and keeps them; a voice writer that fails keeps its file and is listed with the length that reads; `voices-live.json` names the tracks while the take runs, so recovery can.
- R130. A chosen camera, or a shared screen capture, without a picture for 5 s while a take rolls posts one notification for that outage and shows the same line on the island until it is back. A still screen is not an outage: the screen counts only when its capture is lost or has never delivered (`PictureOutageRules`).
- R131. An extra microphone that goes away, or was busy when the take began, is tried again by uid with the main microphone's backoff and goes on in the same file, silence between. One notification for each loss. The retries stop with the take.
- R132. A live `.jsonl` (chat, reactions, questions, layout) is removed only once its final `.json` is written (`TakeFiles.finishLog`); otherwise readers fall back to it and the next launch tries again. A crash marker's process number counts only if that process started before the take did.
- Status: built, unit-tested. Untested in the running app; a real `AVAssetWriter` failure, a real camera or microphone unplug and the recorder's own shared close (R127, tested with a fake recorder) have not been exercised.

### R134. Home offers every scene to start on (owner, 2026-12-22)

Owner (screenshot of Home's Recording pop-out, four tiles, "New scene" chosen but not among them): "I want it scrollable and show the new ones we create too, allowing us to start on that."

- R134.1. The pop-out's "Starting scene" row lists the whole library (`StartingScene.choices`), in the same order as Settings and the Recording panel. It replaces R24.7's four tiles. The row scrolls (`CardStrip`), opens on the selected scene, and cuts the last visible tile so more is expected. Arrow keys keep the focused tile in view.
- R134.2. An untouched built-in keeps its symbol. A scene you made, or a built-in you changed, is drawn as its boxes (`SceneSchematic`).
- R134.3. A tile picks through `startRecordingsHere`, as before.

### R135. A Recording panel the workspace places stays where it was placed (owner, 2026-12-22)

Owner (screenshots: Workspace 4 with the Meeting window at 8 of 12 and the Recording panel at 4 of 12; in the meeting the panel was inside the Meeting window and its third of the screen was empty): "this is what it opened but this is what I had as the layout". Start placed the panel, then the Meeting window became the live surface and R14.6 moved the panel into its side column.

- R135.1. While the workspace in use places the Recording panel, its host is always its own window (`RecordingPanelRules.host(workspacePlaces:)`, `LayoutShareChoice.placesRecordingPanel`). Amends R14.6, which holds for every other workspace.
- R135.2. The Meeting toolbar's Recording button, the shortcut and the menus open and close that window. Closed by the owner, it stays closed until Start, a workspace choice or Snap Back.
- R135.3. Those three also move a panel out of the side column to its place (amends layouts-builder R51.4). A popped-out panel is left alone.

### R133. A Chat or Reactions box always shows (2026-12-22, amends R44.6)

A meeting scene with a Chat box showed no chat because "Chat on the recording" was off and overrode the box.

- R133. While its scene is on air, a **Chat box** shows the chat and a **Reactions box** shows reactions, whatever the switches say. The switches (R44.6) decide only the scenes without that box. In a Chat box messages stay until newer ones push them out (no 7 s fade); scenes without one keep the fade. Reactions float away as before. Private messages never appear (R21.2), and Record and Stage takes, which have no meeting chat, show nothing. One rule decides it (`OverlaySettings.effective(regions:)`); the two facts behind it (`available`, `chatStays`) are never saved.
  - The take's layout entries say what showed (`chatOn`, `reactionsOn`, and the optional `chatStays`; a file without it replays with the fade). Reactions that could show are logged to every meeting take, and a take that starts logs the newest messages already held, each with its age (a negative time), so a staying box replays as it looked.
  - The marks that say what is on the recording (R30.6) and the panel's Chat and Reactions chips count the scene's boxes; a chip kept on by a box says so and cannot be turned off there.
  - The scene editor says "Chat: no messages yet" and "Reactions: none yet" for empty boxes.
- Status: built, unit-tested. Untested in the running app with a real meeting.

### R136. "In my video" is now called "My scene" (owner, 2026-12-22)

Owner: the Meeting preview "still shows the recording view" with In my video on. Asked whether the meeting should get its own picture: "this should be same as recording, as it is right now. You can rename it maybe?"

- R136.1. What it sends is unchanged (R69, R106): the meeting gets the same scene as the recording, without chat and reactions.
- R136.2. The name everywhere people see it is **My scene**, with "Everyone gets the same picture as the recording. Softer text." The saved value stays `inMyVideo`; older rules in this file say "In my video" for the same thing.
- R136.3. Under Home's Meeting preview, while the meeting gets the scene: "Everyone sees your scene: <name>". VoiceOver says the same. A display or share note takes that line's place when there is one.

### R137. The Everyone grid suits the shape of its box (owner, 2026-12-22)

Owner (screenshot: a nearly square Everyone box): "say two people enter, then even though vertical space is given it would show side by side, right?" It did: the grid was fixed for a wide frame.

- R137.1. The grid uses the columns and rows that make each 16:9 picture biggest in its box (`DirectorRules.gridColumns(for:in:)`). A tie goes to more columns, so the full-frame Everyone scene is unchanged (R13.1). Still nine pictures at most: you first, then whoever spoke most recently.

### R138. My scene applies only while something is shared (owner, 2026-12-22)

Owner (screenshots: Not sharing, the Meeting preview the same as the recording): "why is the meeting still showing the same as recording? When screen share is off then it should default to different meeting and recording".

- R138.1. With nothing shared, the meeting gets the plain camera (or no video with the camera off), whatever "How everyone sees it" says. Amends R69.6 and R114.4, which kept sending the scene. One rule: `ShareDeliveryRules.meetingVideo`; the preview, the meeting's video, the labels and the scene line follow it.
- R138.2. "How everyone sees it" shows only while something is shared. The choice is kept, so the next share uses it again. Starting or stopping a share in a meeting swaps the picture without dropping the video.

### R143. A Chat box holds a chat panel; the switch is live comments (owner, 2026-12-22; amends R133, R44.4, R44.6)

Owner (screenshot: a message popping up from the bottom of a Chat box): "This is the wrong logic. If I have a chat box then the chat window type thing should show (without the type interface, a recording optimized chat box) and not the coming from underneath like live chat. The toggle should only be if I want the livestream. And if I have the chat on the screen it can default to off."

- R143.1. **The panel.** A Chat box draws a chat window made for a recording: a plate with every box's look (rounding, border, square at the canvas edge), the title "Chat", then the messages from the top down with avatar and name (a person's next message continues without them), whole, 28 px text. When they fill it the newest stays at the bottom and the older ones move up and out. No typing area, no fading. Before the first message it says "No messages yet". Pure: `ChatPanelRules`; drawn by `OverlayDrawing`.
- R143.2. **The switch is "Live comments"**: messages that pop up bottom left over the picture and fade (R44). It has its own answer in scenes with a Chat box: off at the start of each meeting, and can be turned on there, over the whole picture. The saved switch is for the scenes without one.
- R143.3. A take keeps `chatPanel` in its layout entries, and at its start the messages already held (up to 40), so edits and exports show the same panel. Older takes replay as they were; takes made earlier on 2026-12-22 (`chatStays`) get the panel.

### R144. The recording and the tiles come back after Zoom reconnects (2026-12-22)

Owner, live: both videos went blank, and the recording had a name card for the other person. Zoom had reconnected; Greenroom still believed the raw recording was running, so every request was refused (NoLicense) and nobody's sound or picture reached the recording again; the tile of your own picture still belonged to the user id from before.

- R144.1. On Reconnecting everything tied to the old connection is let go, as at the end of a meeting: raw recording, people video, the meeting's sound, the share channel, every video element and the container. The take keeps going with your own picture and sound.
- R144.2. When the meeting is back they start again by themselves, in the same take; what was shared is shared again. One notification while recording, and a log line each way.
- Untested live: a real reconnect cannot be made in the unit tests. To try: in a test meeting, turn Wi-Fi off for 10 seconds and on again.

### R145. A screen Zoom refused can be turned off (owner, 2026-12-22)

Owner, live (green border on, macOS saying "Greenroom ... Stop Sharing", Zoom not sharing): "I am not sharing the screen right now but I see a green box and it says the screen is being shared. Why?" Snap Back had turned the share on again (meeting-setup R5.0); Zoom refused it; the recording still captured the screen (R29.7), and the Share menu offered only "Share again".

- R145.1. When a screen is chosen but the meeting does not get it, the Share menu has **Stop recording my screen** under Share again. It turns the screen off everywhere.

### R139. You are in a scene once (owner, 2026-12-22)

- R139. A scene with a box that already shows you (My camera, Camera 1, Camera 2, or Me) leaves you out of its Everyone box. A scene without one still starts with you. With nobody else to show, the Everyone box is empty and hidden (R33.2). The rule is in the one resolver (`ShotDesignRules.resolve`). Your camera in a Sharer's camera box is not on that list.

### R140. Places in Everyone stay put (owner, 2026-12-22; amends R137.1)

- R140. People keep their place. Someone new (joined, or camera on) goes at the end; someone gone is removed and the rest close up. With more people than fit, the dwelled speaker who is not among the first eight swaps with the one of those eight who has been quiet longest (never spoke counts as longest; a tie takes the later place). One value holds the order (`EveryoneSeats`, held by the program); it starts again each meeting. Speaker scenes still follow recency.

### R141. Choose who is in Everyone (owner, 2026-12-22)

- R141. In a meeting with someone else in it, while the scene on air or lined up has an Everyone box, the Recording panel has a folding section **In Everyone**: a row for each other person with a camera on (and anyone hidden), with an eye button. Folded it says how many are hidden; "Show all" brings everyone back. Hidden people are left out of Everyone boxes only, not the speaker scenes, the meeting or the Meeting window. It lasts for the meeting and is not saved. Someone who leaves and comes back has a new Zoom id, so they show again.

### R142. The recording asks Zoom only for who it needs (owner, 2026-12-22; amends R6.1 for the people feed)

- R142. Zoom allows two 720p, four 360p, 17 180p and 34 90p from a shared pool of 34 units (360p costs 8, 180p 2, 90p 1). One rule (`PeopleFeedRules`) decides who and at what size.
  - Up to eight others with a camera on: all of them, as before. More: the people drawn by the scene on air, then the lined-up scene, the speakers (dwelled, pending, two most recent) and the previews, at most ten. People with the camera off are not asked for.
  - Size from the tallest box that draws them: 500 px or more 720p, 250 360p, 120 180p, else 90p. With more than four others on camera the total is kept inside the budget by lowering the least important first.
  - No churn: someone no longer needed is kept 5 s unless the room is needed; a size is raised after 1 s and lowered after 5 s; at most four new subscribes in a 0.5 s tick.
  - A refusal is retried only while the person is wanted, one size lower.
  - The log says `People video: wants N (720:a 360:b 180:c 90:d), windows use U units, share yes/no`, on change and with each refusal, with no names.
- Status for R139 to R142: built, unit-tested, the panel section rendered off screen. **Untested live**: a real meeting of more than eight, what Zoom actually grants, how the windows' units and the recording's requests add up (only the recording's own are held to the budget), how quickly a swapped-in picture arrives, and the eye buttons in the running app.

### R146. A built-in Discussion scene (owner, 2026-12-22)

Owner (screenshot of their own scene: shared screen top left, chat under it, Active speaker and Second speaker on the right): "Add something like this as a default layout. Arrange it in a neater way, but everything should be like that in proper ratios."

- R146.1. **Discussion** is the sixth built-in scene. The screen and both speakers are 16:9, the chat is as wide as the screen, every gap is the standard one and all outer edges line up (`ShotStandard.discussion`).
- R146.2. It is offered like your own scenes: in Settings, Home's Starting scene (drawn as its boxes), and the Recording panel in a meeting. Like every built-in it can be edited, reset and duplicated, not deleted. A Record take does not offer it (its people and chat need a meeting).
- R146.3. In an untouched order it takes key 6; scenes you made follow it.

### R147. A share started in a meeting is a separate share (owner, 2026-12-22)

Owner: "Right now when I share it becomes recording and meeting while I am in a meeting. While I'm in a meeting the default should be a separate screen share, but if I chose it before then it is fine, and I should be able to change that during a meeting as well from that Share menu."

- R147.1. A meeting that starts with nothing shared uses **As a share** for shares started in it, whatever was chosen for an earlier share. One that starts while you are sharing keeps what you chose (`ShareDeliveryRules.forNewMeeting`, `CoordinatorController.meetingShareDelivery`).
- R147.2. "How everyone sees it" is in the Share menu all through a meeting, before you share as well, with a line saying what each does. A pick there is for this meeting and applies at once; the saved choice (Home) is untouched and back after the meeting.

### R148. A meeting take is saved as layers too (owner, 2026-12-23)

"why are we not storing separate layers and everything like the recording and stage ones? Can we not edit the positions of the video afterward?" Supersedes the R64.1 decision that a meeting take saves no layers. The bar is the one Record and Stage takes meet: crash-safe, in sync, and never at the recording's cost.

**What is saved**
- R148.1. A meeting take saves the owner's screen and cameras as R64.1 does, and besides: **each other person** whose picture the people feed holds (R142, at most 10), as `person-<id>.mp4` (`<id>` is Zoom's id; someone who rejoins is a new id and a new file), and **the screen someone else shares** as `share.mp4`. Everyone the feed holds is saved, not only who is on air, so the editor can put someone else in a box. Never more is asked of Zoom for this: the feed's plan (R142) and the meeting windows' video do not change.
- R148.2. A person's file is 1280 x 720, whatever size Zoom sends (it changes during a meeting): the picture is fitted, centred and scaled up if small. Where it sits in the file is an event each time it changes, so composing cuts the bars off. The share's file has the shape of its first picture (`TakeLayerRules.screenFileSize`), later shapes fitted.
- R148.3. A picture is written when a new one came, and the last one again at least once a second, not on every tick: a camera at 15 fps costs 15. The file starts at the take's first frame like every layer (time before the person came is their first picture held; the events say they were not there).
- R148.4. Presence is an event: a person is `on` while the program had a fresh picture of them. Off, a box draws their name card, as it did live.

**The format** (additive; older takes read as before)
- `layers.json` `tracks.people`: a list of `{ id, name, info }` (`info` is a `LayerTrackInfo`), and `tracks.share` (a `LayerTrackInfo`). Absent: none.
- Events in `layers.jsonl` and `events`: `person` `{ id, on, x, y, width, height }` (the rectangle in file pixels, top-left origin; only with `on: true`), `zoomShare` `{ on, x, y, width, height }`, `personName` `{ id, name }` for everyone a box can show, also people with no camera, and `ownerName` `{ name }`.
- The layout snapshot gains `cameraArrangement` (how two cameras sit in the camera picture; absent: one camera), so "My camera" of a take with two cameras composes too.

**Never at the recording's cost**
- R148.5. Each file has its own queue and at most 2 pictures waiting; a full one drops and counts. A file that fails stops alone. The MP4, sound, voices and chat go on in every case.
- R148.6. **People go first when the Mac is behind.** If the MP4 drops frames, or people files keep dropping, saving stops for people one at a time, first those never on air, then the longest off air; the owner's own layers are stopped only by the rules they have. A stopped file ends properly and says `short`. Said once in the log and as the one calm notice.
- R148.7. Low disk (R10.2), pause, crash recovery, Remove editing files (R64.7), the storage estimate (R125), cloud upload and sharing treat these files as they do the other layers.

**Composing**
- R148.8. A meeting take composes when every picture its boxes draw has its layer. A box draws the sources RECORDED for it (never worked out again from who speaks), an Everyone box the recorded people in their recorded order. A person with no file and no `on` event is their name card, and does not stop composing. A person ON AIR whose file failed, stopped short or is missing sends the take to the recording with one line naming them; one never on air does not.
- R148.9. With no edits, the composed picture is the recording's, but for encoding, fades between scenes, and where one stale picture was held.

**Editing**
- R148.10. What a person moves in a meeting take is a **box of the scene** (Active speaker, Second speaker, Everyone, a person, the share, your camera), not whoever is in it: moved, resized, reshaped, stacked or hidden with the same tools, scopes and undo as Camera 1 has. A move applies wherever that box appears.
- R148.11. **Show someone else**: a box of one person can be given another recorded person, or you, from the playhead on or for the whole take, and put back to as recorded. Only people with a picture at that time are offered; past their picture it shows their name card. An Everyone box can leave people out.
- R148.12. Takes from before say why they cannot (`otherPeopleLine`).
- Status R148.1 to R148.12, all halves merged (2026-12-23, branch meeting-layers). **Built and tested, all with made-up pictures**: (a) recording, small real files from the real writers read back (`Tests/MeetingLayersTests.swift`); (b) composing and editing, from hand-written takes (`Tests/MeetingComposeRulesTests.swift`, `MeetingComposeEndToEndTests.swift`, `SceneBoxEditsTests.swift`); (c) both together (`Tests/MeetingRecordComposeTests.swift`): a meeting written by the real `TakeLayers` and writers, read by `TakeFolder.read`, exported by the saved-version recipe and compared with the program's own drawing. It covers two people and one with no camera, a camera going 16:9 to 4:3, a person leaving and rejoining under a new id, a share starting mid-take, a pause, your camera going off, a file stopped short off air (composes) and on air (falls back with its line), and a crash (only the live files; rebuilt by `LayerRebuild`, then composed). R148.11 "you" is offered only while your camera had a picture. Measured off screen (`scripts/measure-layers.sh`, `LAYERS_PEOPLE`, 36 s, a busy Mac: process CPU 15% of one core with no people, 33% with 4, 45% with 8, 49% with 8 and a shared screen; people files 15 MB a minute for 4, 30 for 8; no drops at 8 without the share). The editor's page was rendered off screen (`scripts/render/meeting-edit.sh`). **Nothing was tried live**: no real meeting, Zoom picture or Zoom share, no shedding on a Mac that is really behind, no low disk, no real app crash, and nobody has used the editor controls in the running app. The tests drive the layers directly, not through `SessionRecorder`, `ProgramCompositor` or `CrashRecovery`. Choices: a person's file is 1.5 Mbps HEVC; a take opens at most 24 people's files; shedding needs two bad 2 s windows in a row (MP4 lost 3 or more, or the people files 6 or more) and then stops one person each two windows, those on air last.

### R149. The Chat box is the only chat; reactions rise anywhere (owner, 2026-12-23; replaces R143.2, R44.6's chat switch, R52.2's lanes, R52.4 and R133's Reactions box)

Owner: "remove the toggle, the chat on or off toggle ... if the chat window is placed on top of another screen or another window, then it can turn into a transparent type that will mimic that livestream action ... Whatever size I adjust that window to, that will equate to the number of messages that stay in screen ... persistent unless the window is minimized to a specific size ... what if photos or links are sent there? ... reactions should come from random places on the screen on the entire recording, and that is a normal toggle".

- R149.1. **No chat switch.** Chat is on the recording exactly when the scene has a Chat box. The "Live comments" / "Chat on the recording" switches go from the Recording panel, Home and Settings > Studio. The saved key is still read and written untouched, so an older build keeps its answer, but nothing acts on it.
- R149.2. **Two looks, chosen by where the box is.** *Solid*: the panel of R143. *See-through*: no plate, no title, the comment rows of R44.1 over the picture. See-through when other boxes that are drawing now lie under at least 15% of the Chat box's area (their union, not their sum); solid otherwise. Pure rule; recomputed when the layout changes, never per message.
- R149.3. **See-through keeps its messages.** The newest sits at the bottom left of the box; older ones move up and stay until pushed out at the top. As many rows show as fit the box's height, with no fixed limit. Nothing fades with time. Only what crosses the top edge fades, over the top 48 px. A bubble is never wider than its box. Before the first message nothing is drawn.
- R149.4. **A small box is a ticker.** Under 320 px tall in the 1920x1080 frame (fewer than 3 rows), see-through messages stay 7 s and fade (R44.2), so an old message never sits there for the whole class. A small solid box keeps its messages.
- R149.5. **Photos.** A picture sent to everyone shows in the chat as a rounded thumbnail under the name: whole, never cropped or enlarged, at most the bubble's width and 260 px tall (180 px see-through), and never more than 60% of the box's height. It appears once downloaded (Zoom's pictures up to 25 MB download by themselves). A larger one, one that cannot be read, or one the owner has not accepted shows as a file row until it can. An animated picture shows its first frame.
- R149.6. **Files.** Any other file sent to everyone is one row: a document symbol and the file's name, cut in the middle so the ending shows.
- R149.7. **Links.** A link is shown short and underlined: no "https://" or "www.", no query, cut to 40 characters. Nothing is fetched: no page previews. Links are shortened before the 140-character cut of R21.2.
- R149.8. **Kept with the take.** Each shown picture is saved small (long side at most 1280 px, JPEG or PNG) in the take's folder and named in its timeline event, so the editor, the finished video and the cloud copy draw the same chat without the original. A missing picture falls back to a file row. Removing the message in the editor removes its picture from the video. Private messages and private files never appear and are never copied (R21.2).
- R149.9. **Reactions rise from anywhere.** With the switch on, each starts at a place picked from its id (so a replay matches), anywhere in the picture inside the 48 px margin, rises about a quarter of the picture's height, swaying, and fades. One that would start within 160 px of another still in the air takes another place. At most 12 at once. There is no Reactions box any more: it is gone from the editor's boxes and the built-in scenes, and is dropped from saved scenes when they load.
- R149.10. **Older takes replay as they were made.** The two looks and the new reaction motion are marked in the layout entries by new, optional fields; an entry without them draws as before, Reactions box included.

**Status (2026-12-23): built, unit tested and rendered off screen (`scripts/render/overlays.sh`); not tried in a real meeting.** As built: a file of the owner's own appears once Zoom says it was sent; pictures are kept in `<take> chat/` and left out of a share without chat; a see-through row that does not quite fit fades in over the first 12 px past the edge, and a single message taller than the box is shrunk; boxes under 360 px wide drop the initials circle. Older builds show a see-through take's chat as comments and a file as its name. Untested live: Zoom's file transfer events (downloaded and sent), the player's still redrawing when a picture arrives, sharing a take with pictures, the settings screens in the running app, and performance with many pictures and reactions.
