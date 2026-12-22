# Time maps: times through edits

Status: built 2026-12-20 on branch `sibhimanyu/crew-v2-phaseB` (phase B of `.context/plans/one-truth.md`), not deployed. Research and design: `.context/plans/time-maps.md`. Owner's example: a question asked at 5 s of the recording. If the first 2 s of the video are cut, the question is at 3 s of the video. If 3 s are cut, it is at 2 s.

Code: `App/Editor/TimeMapRules.swift` (pure, `Tests/TimeMapRulesTests.swift`), `App/Editor/TimeMapExport.swift` (files); server `appsail/timemap-rules.js`, `renders-rules.js`, `renders.js`, `packages.js` (`test/timemap.test.js`, `renders.test.js`); web `site/app/rules.js` (`takeToOut`, `outToTake`, `mapSpan`, `resolveMap`, `buildModel`, `clipModel`) and `site/app/session/session.js` (`test/app-rules.test.js`).

## TM1 The rule
An item's truth is `(take_no, take_ms)`: milliseconds on its take's clock, pauses removed (`session-ledger.md` L4). An edit never rewrites an item. Every video Greenroom makes carries a **time map** that never changes (the file never changes). Placing an item means looking it up in the map of the video being shown.

## TM2 The map
```json
{"v":1,"length":118.4,"segs":[
 {"takeNo":1,"take":"Take 1.mp4","src":[2000,61000],"out":0,"rate":1},
 {"takeNo":1,"take":"Take 1.mp4","src":[61000,90000],"out":59,"rate":2},
 {"media":"intro.mp4","out":73.5,"len":5}]}
```
`src` is take milliseconds, `out` and `len` are seconds of the video, `rate` is how many times faster the stretch plays (output length = `(src end - src start) / 1000 / rate`). A segment has one speed, so a speed change splits it. Segments may be in any order in the output: cut start, cut middle, reorder, speed, joined takes (`takeNo`), inserted media (`media`, holds no items) and section clips are one shape.

## TM3 Where a take's clock starts
Take time 0 is the take's first picture. On the MP4 that is `EditComposition.firstVideoTime` (`LayerRecomposeRules.swift`). `TimeMapRules.make` subtracts it from the file times; a stretch before the first picture is not on the clock and is left out. `TimeMapExport.videoStart(of:)` reads and remembers it.

## TM4 Which take a file is
A file that is one of the session's takes (`EditorTakesLoader.session(around:)`, the Watch list's time order, which is how the ledger counts `rec.start`) is that take, numbered from 1. Any other file (a clip, a joined other recording) is `media`.

## TM5 Export
`runExport` builds the map from the recipe (`segmentURLs`, `pieces`, `speedRanges`) and writes `<video>.timemap.json` beside the finished file, after the export succeeds. `.renderFinished` carries `versionId` (TM9). A cancelled or failed export leaves no sidecar.

## TM6 Versions
`TakeVersion.timeMap` (optional, in the version file) is built when a version is saved from the editor's own timeline; first pictures come from the cache `TimeMapExport.prime` fills when takes load (0 until then). A version saved before maps has none and reads as before. A version is still never replaced.

## TM7 The recording
The recording's map is the identity (`TimeMapRules.identity`): video second t is take 1, t x 1000 ms. The server answers it for `source=recording` when the package's length is known.

## TM8 Section clips
A section clip's map is one segment: `src [clipStartMs, end]`, `out 0`. The server builds it from `LibSectionClip.clip_start_ms` and the section's end and puts it in the section preview. The Mac's clip uploader also sends it in the commit body (`SectionClipRules.commitBody(takeNo:)`); the server ignores that copy and trusts its own.

## TM9 Renders
`POST .../renders` and `.../commit` take optional `timeMap` (cleaned by `TM.clean`) and `versionId` (at most 64 characters). They are stored in `LibRender.timemap` (Text, 10,000 characters) and `LibRender.version_id` (varchar 64), written by a separate update after the row is made, so a missing column leaves the render working without a map. The list view (`RR.view`) returns `timeMap` and `versionId` when present. `DirectEditor.sendRender` reads the sidecar beside the exported file and sends it with `RenderUploadJob.versionId`.

## TM10 A long map
A map whose JSON is over 10,000 characters is not put in the column. The Mac uploads it as `renders/<video name>.timemap.json` (best effort) and the server reads that file when the column is empty.

## TM11 The preview answer
`GET .../preview` gains `timeMap`: a render's column, else its sidecar in `renders/`; an export's sidecar beside it (same folder, `<name>.timemap.json`); the recording's identity; a section clip's own map. It is `null` when there is none. A sidecar that does not read as a map is no map.

## TM12 Limits
`timemap-rules.js` `clean()`: version 1, 1 to 2,000 segments, at most 60,000 characters, `rate` 0.1 to 16, `src` end greater than start, times not negative. One bad segment makes the whole map unusable (a half map would place items wrongly).

## TM13 Lookups (web)
`R.takeToOut(map, takeNo, ms)` is the video second, or `null` when the moment is cut or on another take. `R.outToTake(map, sec)` is `{takeNo, ms}`, or `null` inside inserted media, in a gap or past the end. `R.mapSpan` maps a range and returns the pieces the video keeps (a reordered video can show one range in two places; a cut in the middle closes up into one stretch).

## TM14 The model
`R.buildModel(d, {map})` sends every mark through the map: clips, questions (asked and on-screen times), notes (with `takeNo` when known, else take 1), sections (their own `takeNo`). The duration is the real video length, else `map.length`. An item with nothing left is unplaced with `cut: true` and the words "Cut from this version." The model has `mapped`, `warning` and `cutCount`. Reaction buckets go through `R.mapBuckets`; chat lines through the same map.

## TM15 One path for section clips
`R.clipModel(d, scope, clip)` is `buildModel` with the section's one-segment map (time 0 = the section's start), then the scope filters. A range that began before the section is kept from its start (before, it was dropped). `R.partSpan` reads the clip's start from the preview's map when `clipStartMs` is absent.

## TM16 The session page
`session.js` keeps the preview answer of the video it plays and calls `R.resolveMap(preview, realLength, recordingLength)` on every `refreshModel`; the timeline, the lists, chat and reactions use the result. A YouTube video has no preview answer and is placed as the recording until phase D (YouTube uses the map of its job's source).

## TM17 Cut items
A cut item stays in its list with "Cut from this version." and a "Watch in the recording" button (`?source=recording`). Under the timeline a line says how many items were cut, with the same button; while watching the recording, "Back to the edited video".

## TM18 Old videos, no map
The recording: identity. A render or export with no map whose length is within 0.5 s of the recording's: uncut, identity. Otherwise `resolveMap` says `unknown`: items are drawn faded (`.faded`), with "This version was edited before Greenroom kept edit maps; times may be off." and the switch to the recording. Until the video's length is known it is treated as identity. A bad map (`v` not 1) counts as no map.

## TM19 Degrading
Until `LibRender.timemap` and `.version_id` exist on the Data Store the render rows work without them (the update is a no-op); previews still read sidecars, so exports and long maps work. A server that does not know `timeMap` ignores the extra fields the Mac sends.

## TM20 Not built, and not verifiable without real recordings
- The owner's Mac filling in maps for old renders from a matching local version (needs `version_id` on old rows: none have one).
- (Built, TM21.) Several recordings in one session in the web picker.
- (Fixed, live-truth.md LT11.) Notes keep milliseconds.
- How far take time 0 sits from the MP4's first frame, drift in server-stamped notes, crash-recovered and clip-buffer takes, variable frame rates and AAC priming at cut edges, keyframe snapping in section clips (the cut uses the take clock as file time), YouTube's seeking after its re-encode.
- `EditorConfig.writeMetadata(forEditIn:)` (the edited-save session folder) is unused today; if it comes back, it must keep the sidecar next to its video.

## TM21 One map per recording (live truth)
A session with several takes has one map per recording: the page's picker (`Recording 1`, `Recording 2`) loads that take's video (`preview?take=N`, chosen by take number, never by size) with the identity map of its own take unless an edit or render supplies one. A take whose video is not in the cloud says "Recording N is only on the host's Mac". See `live-truth.md` LT17, LT18.
