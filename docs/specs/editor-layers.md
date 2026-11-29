# Editor layers: the editor re-composites a take from its layers

Stage 2 of the plan in [recording-layers.md](recording-layers.md) (stage 1 saved the layers). Owner approved 2026-11-29. This stage only proves the rebuild: with "Edit from layers" on, the editor draws the take's picture from its layers and it looks the same as the recorded MP4. Stage 3 (per-layer edits) is outlined at the end and is not built here. Builds on [editor-voice-tracks.md](editor-voice-tracks.md): the same "one function builds the preview and the export" rule.

## Terms

**A take**, **the composite**, **a layer**, **the plate**, **the camera layer** and **the layout timeline** are as in recording-layers.md. **Edit from layers** (new) is the switch in the editor that makes it draw the composite from the layers instead of playing the MP4's picture. **The rebuild** is that drawing. **Recording time** is the layers' clock: seconds from the take's first frame, pauses removed (recording-layers R7.3).

## Problem

Stage 1 keeps the pieces. Nothing reads them yet. Before any per-layer edit can exist, the editor must be able to draw the composite from the pieces and get the picture the MP4 has, or every later edit would start from a different picture.

## Requirements

### R1. Finding the layers

- R1.1. When a take is opened, the editor looks for `<take> layers/` (`LayerStore.folder`). No folder: no Layers row, everything as today.
- R1.2. The layers are usable when `layers.json` decodes, its `version` equals `LayerRules.schemaVersion`, the screen layer and the camera layer both have status `ok`, and their files exist (`screen.mp4` and `camera.mov`, or the fallback pair `camera.mp4` and `mask.mp4`, as the document says), and the document's canvas equals the MP4's picture size.
- R1.3. Otherwise the row is shown with the switch off and disabled, and one plain line says why (unreadable, another version, files missing, layers incomplete, not this recording). The MP4 path is the only path then and works as always.
- R1.4. Opening a take never writes into the layers folder.

### R2. The switch

- R2.1. "Edit from layers" is a switch in a Layers row under the timeline. Default off, every time a take is opened (stage 2 has no edit that needs it, so it is not saved).
- R2.2. Off: the preview and the export are exactly what they were before this stage (same composition, same video composition, same passes).
- R2.3. On: the preview and the export draw the take's picture from the layers (R3 to R6). Joined clips are drawn as they always are. Sound is untouched (voices and the MP4's audio as before).
- R2.4. Turning the switch on or off rebuilds the preview item once and keeps the playhead and the play state.
- R2.5. The words are "layers" and "Edit from layers". Never "class".

### R3. One builder for preview and export

- R3.1. `EditComposition.build(..., layers:)` adds the layer tracks to the same `AVMutableComposition` the picture and sound are in: the screen track, the camera track, and the mask track for the fallback.
- R3.2. Each kept piece of the take goes into every layer track at the same place as its picture, from the same source range moved by the MP4's first picture time (`firstVideoTime`, the rule voices use: `VoiceAlignment.plan`). Speed is baked in by the same `scaleTimeRange`, so the layer tracks scale with the picture.
- R3.3. `EditComposition.layeredVideoComposition` is the one function that makes the video composition for layers. The preview item (`applyCropPreview`) and the export (`VideoExporter`) both call it. It takes the crop and a `post` step, the editor's own effects (R6), so neither path has a private copy.
- R3.4. With layers on, the picture track still holds every kept piece (so the composition's length and the joined clips are as before), but a stretch of the take names only the layer tracks as its required sources, so the MP4's own picture is not decoded there. A stretch of a joined clip names the picture track.
- R3.5. With layers on the export is one pass, also when there is a crop and effects (the effects are in the same compositor, R6). With layers off the export keeps its one or two passes.

### R4. Time mapping

- R4.1. `LayerTimeMap` turns a composition time into recording time. Composition time is final time (speed applied). It goes final to edited time (undoing the speed ranges), then finds the take's piece that holds it, then recording time is `sourceStart + (edited - pieceEditedStart) - videoStart`.
- R4.2. A composition time inside a joined clip's piece, or past the last piece, has no recording time (nil).
- R4.3. The preview plays the whole files with no speed (its time is the timeline's time), so its map is the identity moved by `videoStart`. Cuts are skipped by the player's seeks, as before.
- R4.4. At a piece boundary the time belongs to the later piece. A time before the take's first frame (negative recording time) maps to 0.

### R5. The scene at a time

- R5.1. `LayerSceneIndex` folds the document's events once into the list of scenes in force and answers `scene(at: t)` by binary search. It returns the same scene as `LayerTimeline.scene(at:)` at every time, including exactly at an event's time (the event applies) and before the snapshot (nil).
- R5.5. A frame stamped `t` takes `scene(at: t + frameSlack)`, where `frameSlack` is just under half a frame. An event is stamped with its tick's own time and the frame it changed is stamped at the nearest frame (up to half a frame away), so without the slack the frame a change was made on would show the old scene.
- R5.2. `LayerOverrides` is the place stage 3's edits will act. In stage 2 it changes nothing: `apply(to: scene, at: t)` returns the scene it was given. The compositor always asks `overrides.apply(index.scene(at: t), at: t)`.
- R5.3. `LayerSceneMapping.stageScene(from:)` makes the `StageScene` the renderer needs: layout (shape, presence box, shows content, shows camera, mirrors), whole display, removal, background and its image, live slot 0. A crossfade (`fade`) is not rebuilt: it draws as a cut to the incoming camera (known gap).
- R5.4. A raw word the app does not know (an old or newer file) maps to the default (circle, automatic, normal), never a crash.

### R6. The rebuild of one frame

- R6.1. `LayerFrameRebuilder.rebuild` is pure on a `LayerScene` and images: it calls `StageRenderer.compose(scene:screen:marks:cameras:)` with marks nil (they are in the plate), exactly as `StageCompositor` does.
- R6.2. The screen: the plate cropped to `plateRect` (integer pixels, `LayerPlateCrop.cropRect`), so the renderer fits the picture the way it did at recording. No plate rect (nothing shared): no screen.
- R6.3. The camera: the decoded frame is split on the CPU into the raw picture (alpha 255, colour untouched) and the alpha plane (R6.5). `LayerCameraUse` decides from the scene's `alpha` word:
  - `cutout`: the cutout is the raw picture with the layer's alpha as mask over clear (colour times alpha), as `CutoutPublisher` makes it.
  - `backgroundEffect`: `CameraEffects.apply` with the layer's alpha as the mask, the recorded mode and the recorded image.
  - `none`: the raw picture only (a bubble, Original, or a green screen, which the renderer keys again from the raw picture).
  - No camera (`showsCamera` false): no camera input at all.
- R6.4. A camera file whose frame is larger than the camera's recorded size (`cameraSourceSize`) is cropped back to that size, centred (stage 1 R5.3).
- R6.5. The colour under alpha 0 is needed for Blur and Image. The decoded alpha movie is split on the CPU into an opaque picture and an alpha plane (`LayerAlphaSplit`), so nothing premultiplies the colour away. The fallback reads the alpha from the grey of `mask.mp4`.
- R6.6. The editor's effects (crop, ripples, key chips, captions, annotations, zoom) are applied by the same compositor after the geometry step, in the same order `EffectsRenderer.previewComposition` uses today: fit and crop first, then the effects on the result.

### R7. Failure

- R7.1. A layer frame that is not there (before the layer's first frame, after its last) draws as nothing: the screen shows the backdrop, the camera is left out. It never throws or stalls.
- R7.2. Unreadable layers or a version mismatch (R1.3) is decided when the take opens. Nothing about the MP4 path changes.

### R8. The rebuild check (R14 of recording-layers.md)

- R8.1. `scripts/rebuild-layers.sh` is a Debug-time tool, not part of the app. It builds the editor's real composition and video composition (the same functions), reads frames at sampled times, and reports PSNR against the decoded MP4 frame for the same time. Target: 35 dB or more.
- R8.2. `scripts/measure-layers.sh` can also write a test take with the real encoders: the MP4, the layers and a `layers.json` with scene changes (a shape change, an Only me stretch, a pause) (`LAYERS_TAKE=1`).
- R8.3. The measured numbers are in this spec (Measured, below).
- R8.4. A unit test proves the rebuild at the picture level with no codec: compose the composite from the real inputs, compose the plate, rebuild from the plate, the camera and its alpha, compare (PSNR, 35 dB or more) for a bubble, a cutout and Blur.

### R9. Known gaps (kept honest)

- Director crossfades rebuild as cuts (R5.3).
- A custom Image background is read from `CameraBackgroundLibrary` on this Mac. If the file is gone the rebuild blurs (what `CameraEffects` does with no picture). Copying it into the layers folder at stop is not done.
- A frame of another size than the camera file's first frame is cropped back by the recorded size, not rescaled.
- Marks that were drawn on a window share are in the plate, so they cannot be moved apart from the screen (by design).
- The layered video composition has a 60 fps frame grid (the editor's frame duration today). At a 30 fps grid two layer frames sometimes fell into one slot and one was dropped (738 of 749 frames in the test take); at 60 every layer frame comes out (749 of 749).
- The layer pictures are read as the values that were stored, with no colour conversion (the writers tagged the files BT.709 and stored the picture's own values; reading the tag back lightened the plate's blue by about 5 dB of PSNR). A real camera's frames were tagged by the camera at recording; if it was a wide-gamut space, the rebuild's colours can differ a little from the MP4's. Only a real take shows this.
- The first 0.7 s of a take is two independent encoders (H.264 MP4, HEVC layers) still finding their rate: 30 to 35 dB in the test take, then 37 to 41 dB.
- Frames are compared with the MP4 frame showing at the same time. An event is stamped with its tick, a frame at the nearest frame, so a change is taken half a frame early (R5.5).

## Stage 3 outline (not built)

Per-layer edits are overrides on the per-time scene: a list of `LayerEdit` values (each a time range and a change) saved beside `layers.json` in `layer-edits.json`, folded by `LayerOverrides.apply(to:at:)` after the scene lookup. The change kinds: move or resize the camera (presence box), shape change (shape, camera shape), blur regions on the plate (a CI blur over a rect before the plate is placed), hide the camera for a stretch (`showsCamera` false). Each needs no new layer file and no new compositor: the compositor already asks for the scene at each time. A timeline lane per edit kind, and an "undo" through the editor's existing snapshots. The plate is not re-fitted: a screen zoom is the editor's existing auto-zoom.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | spec commit |
| P2 | Pure rules and tests (R1.2, R4, R5, R6.2 to R6.4) | built | rules commit |
| P3 | Rebuilder, compositor, composition and exporter wiring (R3, R6, R7) | built, rebuild check run | compositor commit |
| P4 | The editor switch and row (R1, R2) | built, needs a real take | editor commit |
| P5 | Test take and the rebuild check (R8) | built, run | tool commit |

## Measured

`scripts/rebuild-layers.sh`, 2026-11-29, Apple M5 Pro, macOS 27.2.1. The test take (`LAYERS_TAKE=1 scripts/measure-layers.sh`): 25 s, 1920x1080, 30 fps, a busy synthetic screen (new picture every tick, text, the worst case for a codec) and a noisy camera with a swaying person and mask, real encoders (H.264 MP4, HEVC screen, HEVC-with-alpha camera). Looks: circle 0 to 5 s, Cutout from 5 s (the shape change), Only me 9 to 12 s, Blur behind the person in a square 12 to 16 s, rounded 16 to 20 s, Presenter 20 s on; a 1 s pause at 8 s. The rebuild goes through the editor's real `EditComposition.build` and `layeredVideoComposition` (custom compositor, decoded layer files), every frame compared with the decoded MP4 frame showing at the same time.

| Look | Frames | Min dB | Median dB | Mean dB |
| --- | --- | --- | --- | --- |
| Circle bubble | 150 | 30.5 (first 0.7 s) | 37.6 | 37.1 |
| Cutout | 120 | 36.8 | 38.1 | 38.5 |
| Only me (no camera) | 90 | 36.9 | 39.1 | 39.1 |
| Square, Blur behind the person | 120 | 37.0 | 38.7 | 38.7 |
| Rounded rectangle, moved | 120 | 35.2 | 37.6 | 37.5 |
| Presenter | 149 | 34.0 | 40.4 | 39.7 |

Sampled times (first frame of each look, then about every half second): t 0.00 s 31.9, 0.50 s 34.7, 1.50 s 37.5, 5.00 s 38.0 (Cutout begins), 9.00 s 38.1 (Only me), 12.00 s 37.5 (Blur), 16.03 s 37.8, 20.03 s 34.0 (Presenter's first frame), 24.53 s 40.3. After the first 0.7 s, 1 frame of 728 is under 35 dB (34.0 dB at 20.03 s). The first 0.7 s: worst 30.5, mean 33.8 (encoder start-up, see R9). 749 of 749 frames came out; the 1 s pause left no gap that the MP4 did not have.

The same take with a cut (8 s to 10 s) and a 2x stretch (12 s to 16 s), the export's own time mapping, each rebuilt frame compared with the MP4 frame the take's `EditTimeline` says it should show: the looks and numbers are the same (mean 38.5 dB after 0.7 s, 2 frames of 666 under 35 dB: one is the Presenter first frame, the other the cut boundary frame, where the tool's reference mapping and the composition differ by one frame). The rebuild ran at 108 to 137 frames a second on this Mac.

The unit test (`LayerFrameRebuilderTests`, no codec) holds each of bubble, rounded, square, Cutout, Presenter, Blur, a 4:3 screen, a window share, a talking head and screen only at 35 dB or more against the composite.

## What only a real take can confirm

A real take with layers: the colours (the camera's own tags, R9), a real Vision mask for Blur and Cutout edges, a real window share and marks, a long take's speed on the owner's Mac, a custom background picture, a camera of another size mid-take, a Director crossfade (rebuilt as a cut), and the switch in the app (the preview with the rebuilt picture, an export with a crop and effects). The switch and its row were rendered off screen only; the app was not launched.
