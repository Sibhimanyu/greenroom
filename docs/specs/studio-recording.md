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
- R6.3. If Zoom refuses a subscribe, the track is retried at most 3 times, 8 s apart, then
  given up for the take and logged once.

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

## Phases

| Phase | Delivers | Status |
|---|---|---|
| P0 | DEBUG probe: subscribe raw video for every other person + the share in a live meeting, log size, fps, refusals, and the Meeting window's own tiles' tier and drawing. Sets R3.3, R6.1. Needs the owner and a live meeting. | probe built, needs a live meeting |
| P1 | Pure rules, tested: `PeopleRules` (names, tiers, bitrate, alignment, gap/hold/card decisions), `PeopleTimeline` (camera-on spans, share spans), `PeopleStore` (`people.json`/`.jsonl`). R3.3, R3.4, R4, R5.1, R6.1, R7.3, R8 | built, tests pass |
| P2 | `ZoomPeopleVideoFeed` in `App/Zoom`: one renderer per person + one for the share, plain frames out (`PeopleFrame`: userID, CVPixelBuffer, host time). R2, R5.3, R6 | built, not tried live |
| P3 | `TakePeople` in `App/Recording`: writers, name cards, alignment, finish; wired into `SessionRecorder` like `TakeVoices`. R4, R5, R7, R9 | not started |
| P4 | Setting, coordinator wiring, Recordings and editor show the files. R1, R10 | not started |
