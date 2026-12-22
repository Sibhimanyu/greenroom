# Crash-safe recording: a crash, a force-quit or a power cut loses at most the last few seconds

Branch: sibhimanyu/crash-safe-recording. Owner asked 2026-11-30: "say something goes wrong and the app crashes, the recording should still be safe, so we should save it fragmented for the main app." Builds on [recording-voices-and-chat.md](recording-voices-and-chat.md) and [recording-layers.md](recording-layers.md).

## Terms

**A take** is one recording, one MP4. Everything a take adds is named after it (`T`).

**Fragmented** means the file is written as a header plus a self-contained piece every 2 seconds (`movieFragmentInterval`), so a file that was never closed still plays up to its last finished piece.

**Recovery** is the pass at launch that finishes what a crashed take left half done.

## Problem

The take's MP4 and the layer files are already fragmented. The separate voice files were not: a crash left them with no header, so they could not be played. Several small files are only written when the take ends (the layers' layout, the voices list, the chat's final files, the click and key events), and nothing at the next launch noticed a take that never ended.

## What a take folder holds, and what a crash loses

| File | Written | Before | After |
| --- | --- | --- | --- |
| `T.mp4` | live, fragmented, 2 s | plays; last piece lost | same (measured by the crash test) |
| `T layers/screen.mp4`, `camera.mov`, `camera.mp4`, `mask.mp4` | live, fragmented, 2 s | plays; last piece lost | same |
| `T layers/layers.jsonl` | one line per moment, live | kept, but `layers.json` never made and the canvas size missing | gains a header line; recovery writes `layers.json` |
| `T layers/layers.json` | at the end | missing after a crash | rebuilt by recovery |
| `T voices/*.m4a` | live, one file closed at the end | no header, unplayable | fragmented (1 s), plays; last piece lost |
| `T voices/voices.json` | at the end | missing, so no voice listed | rebuilt by recovery from the files |
| `T.chat.jsonl` | one line per message, live | kept; `.json` and `.txt` never made | recovery writes them |
| `T.events.json` | at the end | all clicks and keys lost | saved every 5 s while the take runs |
| `pending-clips.json` | live, atomic | kept; never adopted | recovery adopts it as `T.clips.json` |
| `session.json` | on edit | not marked | recovery marks the take recovered |
| `take-in-progress.json` | at start, removed when the take is fully closed | did not exist | tells the next launch which take did not finish |
| Replay buffer (`Replay ...mp4`) | in memory by design | lost | lost, by design |

## Requirements

### R1. Voice files are fragmented

- Each separate voice file (`.m4a`) is written with `movieFragmentInterval` 1 s (`VoiceRules.fragmentSeconds`), half the take's 2 s. A quiet voice is only padded with silence to 1 s behind the take, every 0.5 s (`VoiceRules.padTickSeconds`, it was every 5 s), so 1 s + 0.5 s + 1 s stays inside 3 s. Silence is encoded in 100 ms blocks so a fragment closes soon after its edge.
- Given a voice file that was never closed, when it is opened, then it has a duration of at least the written time minus 3 s, and its last piece decodes.
- Status: built.

### R2. A take that is running says so

- When a take starts, `take-in-progress.json` is written in its session folder with the take's file name, the start time and the process id. It is written before any media.
- It is removed only after the MP4, the layers and the voices are closed and the final files are written (a normal stop, an unexpected stop, a take that saved nothing).
- A marker whose process is still running is left alone by recovery.
- A folder that holds only that marker counts as empty.
- Status: built.

### R3. The layers' live file can rebuild the layers' layout

- `layers.jsonl` starts with a header line (`type` `header`: canvas width and height, frame rate) and gets a line (`type` `first`: the first frame's time) when the MP4's first frame is known.
- Header and first lines are never events: `layers.json`'s events are the other lines, in time order, the snapshot first.
- Status: built.

### R4. Clicks and keys are saved while the take runs

- While a screen-sharing take runs, the events sidecar is rewritten (atomically) every 5 s when it changed, so a crash loses at most 5 s of clicks and keys.
- Status: built.

### R5. Which takes need recovery

- A take needs recovery when its marker is there and no live process owns it, or when it has a live file without its final one: `chat.jsonl` with no `.chat.json`, a `layers.jsonl` with no `layers.json`, voice files with no `voices.json`.
- `pending-clips.json` is adopted only for a take that has the marker (the folder may hold several takes).
- A finished take (marker gone, finals present) is never touched.
- Status: built.

### R6. Recovery rebuilds `layers.json`

- From the header, the lines and what the layer files show (readable or not), recovery writes the same `layers.json` the end of a take writes (`LayerDocument`), then removes `layers.jsonl`.
- With no header (a take from before this change) it uses the screen file's size and the frame rate it finds; with neither, it leaves `layers.jsonl` as it is.
- A layer file that cannot be read is listed as failed with the reason, never deleted.
- Status: built.

### R7. Recovery rebuilds `voices.json`

- Each readable `.m4a` in the voices folder gets an entry: name from the file name (a trailing " (you)" is the owner), the file's duration as seconds heard. An existing `voices.json` entry for a file wins.
- Status: built.

### R8. Recovery finishes the chat and the clips

- `chat.jsonl` becomes `.json` and `.txt` the way a stop does (`ChatLogStore.finish`). `pending-clips.json` is adopted for the take. The take's `.layout.jsonl` becomes `.layout.json` and its `.reactions.jsonl` becomes `.reactions.json` (`TakeRecoveryPlan`: `.finishLayout`, `.finishReactions`), so a crashed take keeps its chat/reactions timeline for Edit mode.
- Status: built.

### R9. A recovered take is marked

- `session.json` gets the take's file name in `recovered` with the time, and the log gets one sentence: "Recovered after the app stopped unexpectedly: T.mp4 (about N s kept)."
- The take then shows in Sessions, Watch and Edit like any take.
- Status: built.

A marker's process number counts as the take's recorder only if that process started before the take did, and a live `.jsonl` goes only once its final file is written (studio-recording R132).

### R10. Recovery never deletes media

- Recovery removes only `take-in-progress.json`, `layers.jsonl` (after `layers.json` is written), `chat.jsonl` (after its final files are written) and `pending-clips.json` (after adoption). It never removes or rewrites an MP4, a layer file or a voice file.
- A take whose MP4 cannot be read is left as it is, logged, and still listed.
- Status: built.

### R11. Recovery runs once at launch, off the main thread

- It runs before anything records, never blocks the window, and does nothing when there is nothing to recover.
- Status: built.

### R12. The crash test

- `scripts/crash-test.sh` writes synthetic frames and audio with the real `StageEncoder` and `TakeVoices` (and layer-shaped files) for about 10 s, kills the writer with `kill -9`, then checks with AVFoundation (and `ffprobe` when present) that the MP4, each voice file and each layer file open, last at least the written time minus 3 s, and decode their last fragment.
- Status: built. Measured numbers are in the section below.

## Measured

`scripts/crash-test.sh`, run three times on 2026-11-30 (same numbers each run, to 0.05 s). Seconds of media lost, against the picture appended when the writer died. Every file opened, its last second decoded, recovery ran and no media byte moved. The worst loss anywhere was 2.07 s.

| Kill point | Take MP4 | screen.mp4 | camera.mp4 | Sam (you).m4a | Priya.m4a (quiet most of the time) |
| --- | --- | --- | --- | --- | --- |
| `kill -9` at 3 s wall (2.3 s written) | 0.3 | 0.3 | 0.3 | 0.3 | 1.3 |
| `kill -9` at 7 s wall (6.7 s written) | 0.7 | 0.7 | 0.7 | 0.7 | 0.7 |
| media 3.97 s, just before a fragment edge | 1.97 | 1.97 | 1.97 | 1.0 | 1.9 |
| media 5.97 s, just before a fragment edge | 1.97 | 1.97 | 1.97 | 1.0 | 1.9 |
| media 4.07 s, just after an edge | 2.07 | 2.07 | 2.07 | 0.1 | 2.0 |
| media 9.97 s | 1.97 | 1.97 | 1.97 | 1.0 | 2.0 |

(The wall-clock rows vary by about 0.3 s from run to run with the kill's timing; those figures are from the first run, later runs read 0.6 and 1.6 s.)

Before: the same voice file written without fragments, killed at 6 s, had no header (`duration nil`, ffprobe "Invalid data found"). A take MP4 and layer files were already fragmented and lose up to 2 s, as before.

Not covered: the harness uses the real `StageEncoder` (take MP4 and the layer profiles, H.264 and HEVC) and the real `TakeVoices`, but not `SessionRecorder` or `TakeLayers` themselves, and not the HEVC-with-alpha `camera.mov` (it needs a hardware session).

## What only a real crash can confirm

A real power cut (the disk's own cache), a crash inside the Zoom SDK, and recovery on a take recorded by a build from before this change.

### R13. One bad audio buffer never ends the take
A recording stopped by itself on 2026-11-30 01:48:53Z ("The operation could not be completed", AVFoundation's
generic writer failure) 14 s into a second take in the same meeting. The audio path did not check that buffers
move forward in time; an audio buffer that starts before the previous one ended makes the writer fail the
whole file. `StageEncoder.appendAudio` now drops such a buffer and counts it. A writer failure is logged with
its domain, code and underlying errors, the last video time, how far audio reached and how many overlapping
buffers were dropped, so the next one says why.
Status: built; the cause is not proven (the guard and the log are the fix until a failure line says otherwise).

### R14. The Mac stays awake while a take is open
While a take is rolling, paused or still saving its file, in every mode (Record, meeting, Stage), `StayAwake` holds one `ProcessInfo` activity (idle system sleep and idle display sleep disabled, reason "Greenroom is recording"). `CoordinatorController.apply` calls it after every phase change, so Stop, End Session, the recorder ending itself and quit all release it through the phase; a dead process loses it. `StayAwakeRules` is the pure decision (tested for idle, countdown, recording, paused, saving, ended). The session log says when it begins and ends. A MacBook with its lid shut and no external display still sleeps (macOS rule).
Status: built; `StayAwakeTests` pass; not watched in `pmset -g assertions` against a live take.
