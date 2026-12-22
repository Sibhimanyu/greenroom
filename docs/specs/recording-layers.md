# Recording layers: a take also saves its screen, its camera and its layout

Stage 1 of a two-stage plan. Owner approved 2026-11-29. Builds on [recording-voices-and-chat.md](recording-voices-and-chat.md) (the same take folder habit) and [saved-settings.md](saved-settings.md). Stage 2 (the editor re-compositing with per-layer edits) is a separate spec.

## Terms

**A take** is one recording, one MP4. **The composite** is the MP4's picture: the screen, the camera over it, the layout's shape, drawn once. **A layer** (new) is one input of the composite saved on its own. This stage saves two layers and the layout:

- **The screen layer**: what was shared, plus any marks drawn on it, fitted into 1920x1080 on the dark backdrop. Called **the plate**. No camera and no panel shape on it.
- **The camera layer**: the owner's camera, with the person's cut-out in its alpha channel when the look uses one.
- **The layout timeline**: what the layout was doing at every moment, as small changes over time.

The words in the app are "layers" and "Save layers for editing". Never "class".

## Problem

The MP4 is flat. Once the camera bubble is drawn over the screen, nobody can later move it, resize it, change its shape, take it away for one minute, or zoom the screen under it. Stage 2 will let the editor do that. It can only do it if the take kept the pieces.

## What a take leaves on disk

For a take `2026-11-29 10-00-00.mp4` in its session folder, beside the voices folder:

- `2026-11-29 10-00-00 layers/` holding `screen.mp4`, `camera.mov` (or the fallback pair `camera.mp4` and `mask.mp4`), and `layers.json`.
- While the take runs: `layers.jsonl`, one timeline event per line, so a crash loses nothing. It is removed once `layers.json` is written.

Why a folder: like voices, the files are many and belong to one take. Why subfolder-only: every scan of a session folder is shallow, so nothing inside the folder can be listed as a take.

## Design in one page

All drawing is `StageCompositor.tick()` on `renderQueue` (30 fps). After it delivers the composite to the MP4's sink, it also hands a plain `StageLayerFrame` to layer sinks: the screen picture and marks it drew from, the raw camera buffer and its mask, and a `LayerScene` (the layout's numbers and where things were drawn). It copies and renders nothing. `SessionRecorder` receives that on its own writer queue (a cheap hop that maps the time through the take's pauses) and gives it to `TakeLayers`, which owns two serial queues, one per layer. The screen queue renders the plate with its own `StageRenderer` and its own `CIContext` and encodes it. The camera queue copies the raw frame into its own pool, writes the mask into the alpha channel with vImage, and encodes it. Neither queue is the render queue or the recorder's queue.

## Requirements

### R1. The setting

- R1.1. "Save layers for editing" is a saved setting, key `saveLayersForEditing`, default **off**, declared once in `SavedSettings`, listed in `SavedSettings.all`, and in the settings catalog and file (travels).
- R1.2. The toggle is in Settings, Devices, Recording. Caption: "A screen file, a camera file and the layout, for editing later. About 3 GB more an hour."
- R1.3. It is read when a take starts. Turning it on or off during a take changes nothing until the next take.

### R2. When layers run

- R2.1. Layers run for full takes only: a take started by Record in a meeting, or by Record-only. Never for the clip buffer, Replay saves or clips.
- R2.2. Layers run only when the setting is on and the recorder has a source that can give layers (`StageLayerSource`). `SessionRecorder` still compiles with `StageFrames.swift` alone: it finds the layer source with `source as? StageLayerSource`.
- R2.3. Nothing changes in the MP4, its audio, the voices or the chat, with the setting on or off.

### R3. The folder

- R3.1. `LayerStore.folder(for: take)` is `<take name> layers/` beside the MP4, like `VoiceStore.folder`.
- R3.2. File names: `screen.mp4`, `camera.mov`, `camera.mp4`, `mask.mp4`, `layers.json`, `layers.jsonl`.
- R3.3. A take that wrote no picture deletes its layers folder with its MP4 (`written == 0`).
- R3.4. Moving a take to the Trash also moves its layers folder. Scans of a session folder (`ScreenroomLibrary.recording`, `SessionsIndex`, `SessionFolderRules`) are shallow and never look inside it, so no layer file is listed as a take.

### R4. The screen layer

- R4.1. The plate is the shared screen (or the whiteboard page when it is on) with the marks over it, aspect-fitted into the whole 1920x1080 canvas with margin 0 on the ink backdrop (`StageFrame.ink`), whatever the layout. No camera, no Presenter panel shape, no window margin. It is composed by the same `StageRenderer.compose` with a fixed scene.
- R4.2. HEVC Main, hardware, 1920x1080, 4 Mbps average with a 8 Mbps cap over any one second, a keyframe every 2 s, a fragment every 2 s (equal, so each fragment plays alone), no B-frames, in a fragmented `screen.mp4`. Numbers live in `LayerEncoderRules`.
- R4.3. A tick whose screen picture and marks are the same as the last one's repeats the last encoded picture at the new time instead of rendering again.

### R5. The camera layer

- R5.1. Preferred: `camera.mov`, `AVVideoCodecType.hevcWithAlpha`, straight (not premultiplied) alpha, `TargetQualityForAlpha` about 0.8, 5 Mbps average and 8 Mbps cap, a keyframe and fragment every 2 s, fragmented. RGB is the raw camera pixels; alpha is the mask the look used (the person for Cutout and Presenter, the refined mask for Blur and Image), or 255 when the look uses no mask, or 0 when nobody was found (the composite shows nothing then too).
- R5.2. The take chooses the format at its start. If a hardware `HEVCWithAlpha` session cannot be created, or a decoded frame shows the RGB under alpha 0 was not kept (alpha not straight), the take uses the fallback: `camera.mp4` (H.264, the raw picture) and `mask.mp4` (the mask in the luma, H.264). The check is `LayerAlphaProbe`; `layers.json` says which was used.
- R5.3. The size is fixed at the first camera frame (or 1920x1080 when the take starts with no camera picture). A frame of another size is centred at its own size, never scaled, with alpha 0 around it, and the timeline records the size (`cameraSourceSize`).
- R5.4. A tick with the same camera frame as the last (same `pts`) repeats the last encoded picture at the new time.

### R6. Privacy

- R6.1. While the camera state is Only me or Off (the camera is not in the composite: `showsCamera` is false), the camera layer's frames are fully transparent and hold no camera pixels. The frame handed to the layer sinks carries no camera buffer in that case, so nothing downstream can copy one.
- R6.2. A look that removes the background and finds nobody writes alpha 0, not the room.
- R6.3. Likewise the screen layer: while the layout shows no content, the layer sink frame carries no screen picture and the plate is the empty backdrop.

### R7. Alignment and pauses

- R7.1. The layer writers start their sessions at the MP4's first frame time (the recorder's paused-adjusted `firstFrameTime`). A tick earlier than it is dropped by the layers. A tick the MP4 never wrote is dropped too. So a frame in a layer file and the MP4's frame for the same tick have equal timestamps.
- R7.2. Pauses are the MP4's pauses: the same `recordingClock.offset` and `PauseClock.shifted`. A tick inside a pause is dropped by the layers, and later ticks are moved back by the paused time.
- R7.3. All times in `layers.json` are seconds from the take's first frame, pauses removed (the same clock as chat `positionMs`).

### R8. The layout timeline

- R8.1. The first event is a `snapshot` at t 0 with every field of `LayerScene`. After that `scene` events hold only the fields that changed, written when they change. Fields: `shape, cameraShape, presenceBox (widthFraction, rightInset, bottomInset, cutoutHeightFraction, cutoutRightInset), showsContent, showsCamera, mirrorsCamera, contentIsWholeDisplay, removal, background, backgroundImage, liveSlot, fade, contentRect, cameraRect, plateRect, screenSourceSize, cameraSourceSize, cameraSourceRect, whiteboardMode, marksPresent, alpha (cutout, backgroundEffect, none)`.
- R8.2. `scene` events are made per tick on the screen queue from the frame's `LayerScene`; the time is the tick's mapped timestamp minus the first frame's.
- R8.3. The coordinator adds events through `recorder.noteLayerEvent`, stamped with `recordingClock.position` (the chat's clock): `cameraState` (raw value and name), `cameraPiece` (shape), `layoutSwitched` (id and name), `videoStopped`, `share` (what is shared, and the app a slide show moved to), `pausedHere` (when a pause begins and when it ends). Events are kept in time order, and equal times keep the order they arrived in. The snapshot is always first.
- R8.4. `LayerTimeline.scene(at: t)` returns the full scene in force at `t` by folding the snapshot and the later changes. It is what stage 2 reads.
- R8.5. Every event is appended to `layers.jsonl` as it happens. At the end `layers.json` is written and `layers.jsonl` removed.

### R9. `layers.json`

```
{ version: 1, take, canvas: {width, height}, frameRate,
  clock: "seconds from the take's first frame, pauses removed",
  firstFramePTS,
  tracks: { screen: {file, codec, size, frames, repeated, dropped, status},
            camera: {file, codec, alpha, size, status, reason?, maskFile?} },
  events: [ {t, type: snapshot|scene|cameraState|cameraPiece|videoStopped|layoutSwitched|share|pausedHere, ...} ] }
```

- R9.1. `status` is `ok`, `failed` or `off`. `failed` carries a one-sentence `reason`.
- R9.2. It decodes back to the same values.

### R10. Failures and disk

- R10.1. A layer writer failure stops only that layer: one sentence in the log; what it wrote is finished, not cancelled, and listed `short`, or `failed` with a reason when nothing was written (studio-recording R128). The MP4, audio, voices and chat carry on. The other layer carries on.
- R10.2. Below 2 GB free (checked every 5 s) every layer is finished (never cancelled) and listed `short`, and the MP4 carries on. The log says so in one sentence and one notification is posted; a take that needs a short layer is edited from the recording.
- R10.3. A layer that is behind (two pictures already waiting) drops the picture and counts it. It never makes the render queue or the MP4 wait.
- R10.4. At the end layers finish with the MP4, with the same timeout (`StageEncoder.finishTimeout`). An unexpected stop (`endUnexpectedly`) finishes them too.

### R11. The stage hooks

- R11.1. `StageLayerSink.stageDidCompose(_:)` is called on the render queue right after `sinks.deliver`, with the same timestamp. `StageLayerSource` adds and removes layer sinks; `StageCompositor` is one.
- R11.2. `tick()`'s early return counts layer sinks, so layers work with no other sink attached.
- R11.3. No copy or render happens on the render queue for layers. The frame holds references (the screen `CIImage`, the camera buffer, the mask buffer).
- R11.4. `CutoutPublisher.Frame` gains `mask` (the buffer the look used) and `pts`. `StageInputBoard.Screen` gains `seq` (bumped by every offered screen picture and every whiteboard page change). `StageRenderer` publishes `lastCameraRect` beside `lastContentRect`.

### R12. The cost, in the Debug build only

- R12.1. A `layers-cost` log line every 10 s in Debug builds: tick p95, the MP4's busy drops, for each layer frames, repeats, drops, queue p95 and file growth, and process CPU. It is `#if DEBUG`. The Release binary does not contain the word.

### R13. Measurement

- R13.1. `scripts/measure-layers.sh` feeds a moving screen and a camera with a moving mask at 30 fps for a set time (default 2 minutes) and reports: whether a hardware HEVC-with-alpha session can be created; whether straight alpha keeps RGB where alpha is 0; append latency p50 and p95; drops; process CPU; bytes a minute for each layer.
- R13.2. The numbers from a run are in this spec (Measured, below).

### R14. Rebuild check

- R14.1. A Debug tool that rebuilds the composite from the layers and the timeline and compares it with the MP4 by PSNR. **Deferred to stage 2**: it needs the editor's compositing path, which is stage 2's work. Not built here.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | 0cad382 |
| P2 | Pure rules, timeline and tests (R1.1, R3.1, R3.2, R4.1 geometry, R4.2 numbers, R5.2 rule, R6, R7 gate, R8, R9, R10.2, R10.3) | built | b3197e7 |
| P3 | Stage hooks and the encoder generalised (R11) | built | 3c8c71d |
| P4 | `TakeLayers` writers, recorder, coordinator events, setting and Settings row, trash (R1 to R10, R12) | built, needs a real take | 2ed2819 |
| P5 | Measurement harness and numbers (R13) | built, run | harness commit |
| Later | R14, the rebuild-frame PSNR tool | deferred to stage 2 | none |

## Measured

`scripts/measure-layers.sh`, 2026-11-29, Apple M5 Pro, macOS 27.2.1. Synthetic but real-looking sources: a scrolling text screen (new picture every tick, the worst case, or a new one every 2 s, the usual talk) and a noisy 1080p camera with a swaying person and a mask. 30 fps. The composite and the H.264 MP4 run in the same process in every run, so the CPU shows what the layers add. The hardware encoders run outside the process, so their cost is not in the CPU figure.

| What | Busy screen, 120 s | Slides, 60 s |
| --- | --- | --- |
| Hardware HEVC-with-alpha session | yes | yes |
| Straight alpha keeps RGB where alpha is 0 (decoded, wrote B50 G100 R200 A0) | yes (B49 G100 R199 A0) | yes |
| Camera format chosen | `camera.mov` | `camera.mov` |
| Screen layer: append latency p50 / p95 | 2.1 / 2.9 ms | 0.1 / 0.1 ms (repeats) |
| Camera layer: append latency p50 / p95 | 3.0 / 4.4 ms | 2.6 / 4.3 ms |
| Screen layer: frames, repeated, dropped | 3539, 0, 0 | 1739, 1709, 0 |
| Camera layer: frames, repeated, dropped | 3537, 485, 2 | 1737, 305, 2 |
| MP4 not-ready drops | 0 | 0 |
| Process CPU, composite and MP4 alone | 15% of one core | 15% |
| Process CPU, with both layers | 34% of one core | 28% |
| `screen.mp4` | 29.5 MB a minute (3.9 Mbps) | 8.8 MB a minute |
| `camera.mov` | 38.2 MB a minute (5.1 Mbps) | 36.1 MB a minute |
| The MP4 itself | 25.8 MB a minute | 19.7 MB a minute |

What it shows:

- Every layer file's first frame is the MP4's first frame (first PTS 0.0000 in all of them), and each holds the MP4's frame count less the camera's two start-up drops. A 2 s pause left no gap in any file (largest gap between frames 48 ms for the MP4 and the screen, 100 ms for the camera where two frames were dropped at the start).
- A 5 s stretch with the camera turned Only me gave 149 fully transparent frames with no colour in them; an outside-the-person pixel kept its room colour at alpha 0 (B108 G119 R80 A0), an inside pixel was opaque.
- Both layers together cost 45 to 68 MB a minute, 2.7 to 4.1 GB an hour. The Settings caption says "about 3 GB". The camera is the bigger half, because the person and the room are moving the whole time. A real camera is calmer than the synthetic one, so this is the upper end.
- The first camera picture waits about 100 ms for its encoder to be made; the two ticks that arrive meanwhile are dropped, so two camera frames are missing at the start of a take. The screen layer starts clean.

## What only a real take can confirm

A real meeting take with the setting on: the plate matches the screen that was shared, the camera layer lines up with the MP4 to the frame, a pause leaves no gap in either, Only me and Off leave no camera in the layer, the cost line stays inside budget on the owner's Mac for an hour, and `layers.json` events match what was clicked.
