# Editor layers: the editor re-composites a take from its layers

> **Superseded in part (2026-12-14, "One engine" below).** R1 to R2 and R5.2 to R6 describe the FIRST editor (the stage's scenes rebuilt with `StageRenderer`, `LayerFrameRebuilder`, a switch that was off by default). That engine is deleted. What stays true: R3 (one builder for preview and export, now `EditComposition.build(program:)`), R4 (time mapping), R5.1 and R5.5 (the scene index, used for where the screen sits in its file and for the faint ticks), R6.2 (the plate crop), R7, R10 to R16 for the edit kinds that were carried over. Read "One engine" first.

Stage 2 of the plan in [recording-layers.md](recording-layers.md) (stage 1 saved the layers). Owner approved 2026-11-29. This stage only proves the rebuild: with "Edit from layers" on, the editor draws the take's picture from its layers and it looks the same as the recorded MP4. Stage 3 (per-layer edits, engine only) is at the end. Builds on [editor-voice-tracks.md](editor-voice-tracks.md): the same "one function builds the preview and the export" rule.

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
- R5.2. `LayerOverrides` is the place stage 3's edits act (R10 to R17). With no edits `apply(to: scene, at: t)` returns the scene it was given. The compositor always asks `overrides.resolve(index.scene(forFrameAt: t), at: t)`.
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

## Stage 3: per-layer edits (engine)

Owner approved 2026-11-29. Engine only: the edit model, its file, and the compositor applying it. The editor's controls are a later step; the model API below is what they call. Code: `App/Editor/LayerEdits.swift` (pure, Foundation and CoreGraphics), the hook in `LayerCompositor`, the drawing in `LayerFrameRebuilder`.

### R10. The model

- R10.1. A `LayerEdit` has an `id`, a `kind` (`cameraPlacement`, `cameraShape`, `hideCamera`, `blurRegion`, `cameraBackground`, `screenZoom`), a `start` and `end` and `enabled`. A `LayerEditSet` is the ordered list. Both are values and Equatable, so the editor keeps a history by keeping older values.
- R10.2. Rects are normalized: fractions of the canvas (placement, blur) or of the screen picture (zoom), top-left origin. `NormRect.rect(in:)` and `NormRect(_:in:)` convert to and from pixels.
- R10.3. Times are on the recording clock (seconds from the take's first frame, pauses removed), so an edit survives cuts and speed changes. An edit is active when it is enabled and `start <= t < end`.
- R10.4. Placement and zoom hold keyframes (time, rect). Before the first stop the first rect holds, after the last the last, between two stops the rects blend with the edit's ease (`linear` or `easeInOut`, smoothstep). One stop holds still. No stops: the edit changes nothing.

### R11. Laying the edits over the scene

- R11.1. `LayerOverrides.resolve(scene, at: t)` returns the recorded scene with the active edits laid over it, plus the screen's blur regions and zoom (`LayerResolved`). With no active edit the scene is returned untouched.
- R11.2. The order is the list's order. Of the edits of one kind that are active, the last in the list wins (shape, background, placement, zoom). Blur regions all apply, in order. Different kinds do not conflict.
- R11.3. The result goes through `LayerFrameRebuilder.rebuild` and `StageRenderer.compose`, the same path as stage 2. The preview and the export both get `overrides` through `layeredVideoComposition`, so they cannot differ.
- R11.4. Placement turns the rect into the scene's presence box, by the shape in force: the box is kept by its centre, its size comes from the rect's width (the Cutout: its height, flush with the bottom), the picture keeps its own aspect. Outside any placement edit the recorded box stands. The renderer still keeps the box inside the drawn screen. Presenter and the full-frame talking head have a fixed picture: placement changes nothing there.

### R12. Camera shape

- R12.1. A shape edit sets the scene's shape (circle, rounded, square, cutout, presenter). What the camera layer's alpha is used for is worked out again from the new look.
- R12.2. Cutout and Presenter need the person cut out: the camera layer's alpha holds the mask when the take had one (recorded `alpha` is not `none`), or the recorded removal is a green screen that the renderer keys from the raw picture. Otherwise the recorded shape stays for that moment.
- R12.3. `LayerEditSupport.unavailableSpans(of:index:duration:)` lists the stretches of an edit's range where it cannot do what it says (no mask), for the UI to say so. Empty for the other edits and for a bubble shape.

### R13. Hide the camera, zoom the screen

- R13.1. Hide camera sets the scene's camera off (and the owner's mirror off). It beats the camera edits of the same range, which stay in the list.
- R13.2. The scene rules do the rest: the Presenter panel gives way to the whole screen (`StageFrame.usesPresenterPanel`), as the live compositor does with the camera off. A talking head with the camera hidden draws the Audio only card.
- R13.5. Screen zoom shows a part of the screen picture, scaled back to the screen's size before it is placed. Only the rect's width (the zoom, 0.1 to 1) and centre count: the screen's shape is kept and the part stays inside the screen (`LayerEditMath.zoomRect`). Marks and anything else on the plate zoom with it.

### R14. Blur regions

- R14.1. A region (fractions of the canvas, as the viewer sees it) is mapped onto the screen layer: the part that lies on the drawn screen (`StageFrame.contentRect`, which follows the Presenter panel, window margins and bars), taken back to the screen picture's pixels (`LayerEditMath.screenRect`), or to the plate by adding the scene's `plateRect` (`plateRect`). A region that misses the screen does nothing.
- R14.2. The blur is on the screen layer only, before the screen is placed: the camera is never blurred. Several regions are active at once. Strength 0 to 1 (clamped). Style `blur` (Gaussian) or `pixelate`.

### R15. Camera background

- R15.1. A background edit sets the mode (`Normal` is "none", `Blur`, `Image` with the picture's name) and the camera's `CameraEffects` run again with the layer's alpha as the mask. Cutout and Presenter have their own removal and ignore it.
- R15.2. Blur and Image need the mask; with none at that moment the recorded background stays. Normal needs nothing.

### R16. Through cuts and speed

- R16.1. The compositor maps each frame's composition time to recording time (R4) before it asks for the edits, so an edit on cut-away time is simply never asked for. `LayerEditSupport.isCutAway(_:by:)` says so for the UI; the edit stays in the list for undo and a later un-cut.
- R16.2. Speed and joined clips move nothing: an edit covers the same recording frames at any speed. A joined clip's stretch has no recording time and shows no edits.

### R17. The file

- R17.1. The edits are saved as `layers-edit.json` inside the take's `T layers/` folder, atomically, and only when they change. The layer files and `layers.json` are never written. An empty list removes the file. Opening a take reads it and writes nothing (R1.4).
- R17.2. The file has a `version` (1). A file of another version is not used: no edits and one line (`LayerEditStore.Loaded.note`); the file is left as it is. A field a newer writer left out takes its default.
- R17.3. A file that does not decode is no edits and one line. An edit of a kind this version does not know is left out and the rest stay.

### Model API (what the editor calls)

`LayerEditSet` (`add`, `remove(id:)`, `update`, `setEnabled`, `bringToFront(id:)`, `active(at:)`, `edits(of:)`, `overrides(canvas:)`), `LayerEdit` factories (`.placement`, `.shape`, `.hideCamera`, `.blur`, `.background`, `.zoom`), `LayerEditSupport` (`cameraRect` for the starting rect, `unavailableSpans`, `isCutAway`, `hasMask`), `LayerEditStore` (`load`, `save`), and in the editor `EditorLayers.edits`, `setEdits(_:)` (saves, rebuilds the preview video composition), `editsNote`, `activeOverrides` (what the exporter gets). Debug only: `GREENROOM_SAMPLE_LAYER_EDITS=1` shows `LayerEditSet.sample` in the open take (memory only).

### R18. The editor's controls (P4 of the editor redesign)

The controls for R10 to R17 are built: range edits (hide the camera, blur on the screen, zoom into the screen; shape and background were dropped by "One engine") from a
picked stretch, blocks on Screen and Camera lanes, an inspector page per block, undo, saving inside the arrangement. See
`docs/specs/editor-redesign.md` R55 to R66. Edit from layers is on whenever the take can be composed (E2.3). The engine is unchanged.

### Not built (stage 3 later)

A fade between recorded looks, moving a blur region with keyframes (blur regions hold still), moving the camera and a blur box by dragging in the viewer (P5), screen zoom as a crop of anything but the plate.

## One engine (2026-12-14, branch one-editor)

Problem (edit-audit P3): two layer editors. The older one could hide the camera for a stretch, blur only the screen, zoom the screen and move the camera over time; it was shut for every take recorded with a layout timeline (all new takes). The newer one (`TakeComposer`, studio-recording R64.3) composes from the program's own drawing but only had a whole-take camera move and the camera look. The page said "no layers" under the timeline while the inspector offered Edit from layers, H refused, and Shift-B blurred the finished picture including the face.

Decision: the layout-timeline path is the one engine. The older editor's features moved onto it, the older engine was deleted, and old takes are read into the same model.

### E1. One model

- E1.1. An edit is two things in ONE document, `TakeArrangement` (`<take>.arrange.json`, version 1, `edits` is additive and absent in earlier files): the whole-take camera boxes and look (as R64.3), and `edits: LayerEditSet`, the timed edits on the recording clock (R10 to R16): move a camera (keyframes, Camera 1 unless the edit names Camera 2), hide the camera, blur a region of the SCREEN, zoom the SCREEN.
- E1.2. `TakeEditRules.resolve(layout, arrangement, at: t)` is the only place the two are read: the recorded layout, then the whole-take boxes, then the timed edits active at `t` (later in the list wins within a kind; hiding beats moving). The result is the layout to draw and the `ScreenEdits` (zoom, blurs) for the screen picture.
- E1.3. Hiding the camera removes every box that draws a camera (the pieces, My camera, Me); the screen box stays, so the screen fills what it fills. It is offered only for a take that has a screen and a camera (`TakeEditRules.canHideCamera`).
- E1.4. A blur or a zoom acts on the screen layer's picture BEFORE it is placed in its box (`ScreenEditsDrawing`), so the camera, drawn after it, is never blurred. A blur region (fractions of the canvas as the viewer sees it) is mapped through the screen box and the way the screen is fitted (`PictureFitRules.screenWay`) to the screen's own pixels; a region over the bars of a screen shown whole blurs nothing.
- E1.5. Per-stretch camera shape and per-stretch camera background of the first engine are not carried over: the look is the arrangement's, for the whole take (R64.3). A saved edit of those kinds decodes to nothing. `layers-edit.json` is gone: no take had one (no take recorded before today has layers), so there is nothing to migrate.
- E1.6. Undo covers the arrangement with its edits as one value (`Snapshot.arrangement`). An edit is saved beside the take at once; the layers are never written.

### E2. One truth about what a take can do

- E2.1. What a take can do is `TakeFolder.read(take).capabilities` (`TakeCapabilities`). The editor holds it once (`EditorTakeCompose.capabilities`) and every control and every line is a function of it in `TakeEditRules`: `unavailableLine` (the one line why not), `defaultsOn`, `canHideCamera`, `canBlurScreen`, `LayerAccess.init(_:on:)`.
- E2.2. A take that cannot be edited from its layers says ONE line (a take with no layers: "This take saved no screen and camera layers, so the picture is edited as recorded."; other people or Zoom's share in the picture, a layer that failed, and so on: the reason `TakeComposeRules.decide` gives). That line is the line under the timeline, the refusal of H and Shift-B, the reason under each action row and the line beside the switch. Never two different ones. The screen and camera rows show only when the take can be edited, or has layers it cannot use (then they are off with that line).
- E2.3. "Edit from layers" is ON every time a take that can be composed is opened (it was off by default). The switch only turns it off to look at the recording's own picture; with it off the actions say "Turns on Edit from layers" and turn it on.
- E2.4. Shift-B and the Blur tool blur the SCREEN whenever the take can be edited from its layers. Only a take that cannot (a flat recording) blurs part of the finished picture, and that is the only picture it has.

### E3. Old takes

- E3.1. A take with `layers.json` and no layout timeline (one camera, chat burned into the flat copy) is read through `LegacyLayerAdapter` in `TakeFolder.read`: each scene becomes a layout snapshot (the screen box and the Camera 1 box from the scene's own `contentRect` and `cameraRect`, the camera shape, the look), and the take is composed and edited like any other. Its capabilities still say `overlaysBurnedIn` and no layout timeline (its flat copy has the chat in it; nothing is drawn over the composed picture).
- E3.2. What the adapter cannot keep: crossfades between looks (they were cuts in the first engine too), Presenter's inset panel (a screen box and a camera box). A take with no layers at all is as before: the flat copy and the one line.

### E4. One way to a picture

- E4.1. The preview, the save and the Watch page get their composed picture from `FinishedVideo.composedEdit`; the flat takes from `FinishedVideo.editComposition`. `LayerInstruction.Kind` is `.program` and `.clip`; the `.layers` kind, `LayerFrameRebuilder`, `LayerSource`, `LayerAvailability`, the scene overrides, `EditorLayers` and the old switch card are deleted.

### E5. Next (not built here)

Timed camera arrangements in the same document (a box with a time, replacing the whole-take boxes), and one `T.edit.json` for every edit (cuts, crop, speed, text, music). `TakeEditRules.resolve` is where timed boxes would be read; `TakeArrangement` is the document they would join. The camera bubble with Jump and Glide ("From here on" in the Picture section) already makes timed moves as `cameraPlacement` edits.

Status (2026-12-14): built; headless tests only (`TakeEditRulesTests`, `LegacyLayerAdapterTests` with small synthetic takes in a temp folder, `LayerEditsTests`, `LayerEditUIRulesTests`, `ViewerDirectRulesTests`). Untested live: the whole Edit page on a real layered take (including HEVC-alpha decode while a blur runs), the camera bubble over the arranger ("From here on"), an old take's adapted picture against its flat copy (colours, camera place), pixel-level look of a blur over a screen shown whole over its blur, a take with Camera 2 and a timed move of it (the model and rules do it; there is no control that creates it yet). Preview speed: nothing is added to a frame that has no edit; a frame inside a blur does one extra Gaussian pass over the region; not measured (the composer is not compiled in tests and the render scripts were not run, by instruction).

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | spec commit |
| P2 | Pure rules and tests (R1.2, R4, R5, R6.2 to R6.4) | built | rules commit |
| P3 | Rebuilder, compositor, composition and exporter wiring (R3, R6, R7) | built, rebuild check run | compositor commit |
| P4 | The editor switch and row (R1, R2) | built, needs a real take | editor commit |
| P5 | Test take and the rebuild check (R8) | built, run | tool commit |
| P6 | Stage 3 engine: edit model, file, compositor (R10 to R17) | built, rebuild tool renders a sample set | stage 3 commit |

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

### E3b. A camera move is a stretch (2026-12-14, branch edit-document; edit-audit P5, step 3)

- E3b.1. Where a camera sits is ONE model: keyframed moves (`cameraPlacement` edits, `CameraChanges`). A move applies from its time until the next move of the SAME camera; a whole-take move is one key at 0 lasting to the end. `TakeArrangement.boxes` is gone: an arrangement read from a file that has `boxes` turns each box into a key at 0 ahead of the timed edits (and is written without them afterwards).
- E3b.2. Dragging a camera in the viewer (the arranger, or the selected camera's ring) changes it from the playhead on (`CameraMoveScope.fromHere`, the default). "For the whole take" is the picker's other choice (`CameraChanges.placingWholeTake`: the camera's other moves go, one key at 0 stays, other cameras and other edits are untouched). A drag at 0:10 never changes 0:03 (`Tests/CameraMoveScopeTests.swift`).
- E3b.3. Each camera has its own moves: Camera 2's move is not ended by Camera 1's next move.

## One document (2026-12-14, branch edit-document; edit-audit P7, step 4)

Problem: edits were stored three ways. The arrangement (`.arrange.json`), the Timeline's removed comments (`.timeline-edits.json`) and the voice mix (voices `editor-mix.json`) were written at once beside the take; cuts, trims, crop, speed, joins, text and music lived only in memory until Save made a new flat video; edits of edits re-encoded each time ("Edited - Edited - Edited"). Nothing re-opened.

### E4. The edit document

- E4.1. A take has ONE edit document, `<take>.edit.json` (`TakeEditDocument`, version 1, pure Codable, every part optional so later versions can add): trim, cuts, split marks, speed, crop, joined takes (path + their trim), text/arrow/blur annotations, background music, effects toggles (click ripples, key chips, auto-zoom), the voice mix, the arrangement (camera look + timed edits, E3b) and the Timeline removals (R63.4). An empty document is no file.
- E4.2. Every consumer goes through `TakeFolder` (`readEdit`, `saveEdit`, `updateEdit`; `saveArrangement`/`saveRemovals` are read-modify-write of the same document): Edit mode, the session page player (`TakeComposedPlayback`, `hasArrangement`), `FinishedVideo`/`OverlayBurnIn` (removals), the Timeline panel. Trash removes the document with the take; "Remove the editing files" drops its arrangement and keeps the rest.
- E4.3. Migration on read: with no `edit.json`, `readEdit` builds the document from the three older files. Reading never writes or deletes; the older files stay (read-only in effect) until the next `saveEdit`, which writes `edit.json` and then removes them. Once `edit.json` exists the older files are not read.
- E4.4. Opening a take in Edit mode puts back exactly its saved edit (`restoreEditDocument`; a joined take or a music file that is gone is left out). Changes are written about a second after they happen, and at once when the video closes, another take opens, or Save starts. Nothing is written while a take is loading. The Timeline panel's removals on disk are never overwritten by the editor. Leaving with edits asks: Keep Editing, Leave and Keep Edits, Discard Edits (deletes the saved edit), Save.
- E4.5. Save writes the document and renders a new "– Edited" video FROM THE ORIGINAL take (`EditOrigin`: a saved video's `editedFrom` link is followed to the original when Edit mode is opened on it). No edit of an edit; a chain of saves is a chain of renders of the one original.
- E4.6. Not carried: the edited copy keeps no document of its own (its own session records `editedFrom`); the music file and joined takes are stored by path.
Tests: `Tests/TakeEditDocumentTests.swift` (round trip, migration from each older store, older files removed at next save, chain case). Not tried in the running app.

## Layers are free (2026-12-16, branch program-inputs-room)

Owner's complaints: the Edits sidebar said too much, the camera snapped to fixed spots and the screen could not move, and putting the camera over the screen turned it into a cutout by itself.

- L1. Every layer of a take (the screen, Camera 1, Camera 2) is selectable in the viewer (a click, or its chip in the Picture section), dragged anywhere on the canvas, and resized from a corner, which keeps the box's own shape (`LayerEditRules.Drag`). Snapping is light: within 6 viewer points an edge or the middle of the layer is pulled onto the canvas's edges or middle, or another layer's edges or middle, and the guide line is drawn; Option skips it. No fixed slots. Arrow keys nudge 1 pixel of the saved picture, Shift 10 (`LayerEditRules.Nudge`).
- L2. Where a layer sits is the one model of E3b for every layer: `cameraPlacement` edits with `piece` `screen`, `camera1` or `camera2` (`ComposePiece.screen`). "Applies: From here on / Whole take" (one compact control) covers moves, shapes, stacking and layouts alike.
- L3. Shape is the person's choice and nothing changes it by itself. The recording's own shape (Circle or Cutout, judged where the camera sat in the RECORDED layout) is written on the box once (`LayerEditRules.withRecordedShapes`), every other box is Rounded, or Rectangle where it touched the canvas edge, so moving a layer never changes how it is cut. A change carries `shape` (Rectangle, Rounded, Circle, Cutout) and `stack` (its place in the stacking order, higher is in front; bring to front is one more than every other layer, send to back one less). Both last until the layer's next change, like the box, and are inherited by a later move. Cutout is offered only to a camera whose layer carries the person (`TakeComposePlan.maskAvailable`).
- L4. A small floating bar (`.greenroomGlass`) beside the selected layer: the shapes, Bring to front, Send to back, Crop (the existing crop tool).
- L5. The picture and the export are one drawing: `TakeEditRules.resolve` lays the placements, shapes and stacking over the recorded layout, `TakeComposer.design(from:)` turns the boxes (in that order, not the role layers') into the shot, and `ShotDrawing` draws a box's `layerShape` (the new `ShotBox.layerShape`) before the global camera shape, which the editor no longer uses.
- L6. Layout cards in the Picture section are the Stage console's for the take's own sources (`LayerEditRules.cards(of:)` over `StageLayoutRules`; a Record take with the screen and one camera has Record's geometry exactly). A card puts every layer at its rect and stacking place (one undo step, by Applies); Reset puts the chosen card on again.
- L7. The sidebar keeps a title and controls; explanations are `.help`. Empty state: "Nothing edited yet."
- L8. Which files a take writes: screen, camera and, with a second camera on, `camera2` (+ `mask2`) each as its own file in Record and Stage takes (`TakeLayerPolicy`); the editor lays out all three. Older takes keep working: an edit without `shape` or `stack` reads as before.
- L9. A meeting take's boxes (studio-recording R148.10, R148.11) are layers too, named by role: Active speaker, Second speaker, Everyone, Sharer's camera, a person's own box, and My camera and the screen as before. An edit targets the box (`SceneBox`), not who is in it, so it applies wherever that box appears. Cutout is offered only for your own camera with a person mask. The layout cards are hidden for these takes.
- L10. The box edits are their own kinds (`boxPlacement`, `hideBox`, `showInBox`, `leaveOut`), so files written before read and write as they did. A file with a word this app does not know keeps that edit unchanged (R153). Greenroom 1.17 does that and says "N edits need a newer Greenroom."; 1.16 and earlier drop it if they save the edits. That is why a box move is not a new `piece` word: an older app would read it as Camera 1.
- L11. Show: a box of one person offers As recorded, You (when the take has your camera) and every recorded person with a picture at the playhead; past that person's picture the box shows their name card. An Everyone box can leave people out, and keeps at least one. Hide leaves the box out of the picture for the stretch.
- Tests: `Tests/LayerEditRulesTests.swift`, `Tests/SceneBoxEditsTests.swift`, `Tests/MeetingComposeEndToEndTests.swift`; render `scripts/render/meeting-edit.sh`. Not tried in the running app (no launch): the viewer boxes, the floating bar and a real export of a Circle or Cutout are unseen.

## Follow person (2026-12-17, branch follow-person)

Owner's ask: in Edit, click a camera feed, flip a switch, and the camera crops continuously to that person's body, never mistaking a person shown on the slides behind them for the speaker.

- R20. A selected camera (viewer box, or a camera change on the Camera lane) shows a "Follow person" switch in the inspector (`FollowPanel`, `FollowSection`). On: from the picked stretch (else from the playhead to the end of the take) the camera is cropped to one person. It is a `LayerEdit` of kind `followPerson` (`piece` is the camera, nil is Camera 1) with a block on the Camera lane; off or Delete removes it (one undo step). Camera 1 only for now.
- R21. The result is a `FollowTrack` saved in the edit (`follow`): the person picked, the shape the crops were made for, and the crop rects over time (flat `[t, x, y, w, h]` keys, simplified). `TakeEditRules.resolve` gives the crop at a time (`TakeEditFrame.cameraCrops`); `TakeComposer` cuts it in the shape of the box (`FollowCropDrawing`, `FollowRules.adapted`, so resizing the box later still works). Playback and export read the saved keys and never run Vision.
- R22. With one person found the switch picks them; with more than one the viewer shows their boxes and the line "Click the person to follow" (`ViewerFollowPick`). The analysis (`FollowAnalyzer`: `VNDetectHumanRectanglesRequest` with upper body off, `VNTrackObjectRequest` between detections, a detection about every 0.5 s) runs over the camera layer file with progress and Cancel; a cancelled or failed pass leaves no edit.
- R23. The crop (`FollowRules.crop`): head to at least the waist, the whole body when it fits, headroom, side margin; the aspect of the camera box; never more than 1.6x past the source's real pixels (`maxUpscale`); inside the frame. Smoothing (`Smoother`): a dead zone (7 % of the crop across, 8 % down, 10 % in size) so small moves never pan, then a critically damped ease (no overshoot, no jitter on noisy boxes).
- R24. Not people on the slides: a detection is dropped when it sits inside a large bright rectangle that matches the take's screen layer in shape and brightness (`brightRegion`, `isScreenLike`, `isOnSlide`; without a screen layer, a large wide bright rectangle), or when it stood still for 3 s while the followed person moved (`Tracker`), unless it is right where the followed person just was. The same filters decide who is offered to click (`offered`).
- R25. Identity: the followed track only takes a detection close in place (widths of the last box, growing with the time since), size and colour histogram to the last one (`score`). Nobody fits: the last framing is held for 2 s (`frames`), then the crop eases out to the whole camera over about 1.2 s ("Lost them, showing the whole camera"); it never snaps to someone else.
- R26. Words: "Follow person", "Click the person to follow", "Lost them, showing the whole camera". Brand colour through `Brand.green` only.
- Tests: `Tests/FollowRulesTests.swift` (crop, aspect, clamp, zoom limit, smoothing, dead zone, hold and ease-out, a still person on a screen-like region, an identity jump, round trip of the edit). Render: `scripts/render/editor-follow.sh`.
- Status: rules and tests done; inspector, viewer pick, analysis wiring and drawing built and compiled. NOT tried on real footage or in the running app: the Vision pass (its thresholds are first guesses: 0.45 colour match, 3 s still window, 0.7 inside a slide), the click-to-pick overlay, export of a followed take, Camera 2, and a take with no screen layer.
