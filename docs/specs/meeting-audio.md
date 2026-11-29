# Meeting audio: everyone's voices in the recording

Branch: sibhimanyu/record-meeting-audio. Owner approved 2026-11-29. Related: [shelved.md](shelved.md) (the Mac's own sound stays parked), [saved-settings.md](saved-settings.md).

## Terms

**The meeting's audio** (new): what Zoom hands the SDK as its raw MIXED audio stream while a meeting runs. It is everyone except you, plus Zoom's spoken "this meeting is being recorded" prompt at the start.

## Problem

A recording made during a meeting has the Stage picture and the microphone. Other people's voices are missing.

## Evidence (live probe, 2026-11-29, debug build, host account with Record to computer files on)

- `canStartRawRecording()` Success, `startRawRecording()` Success, then `getRawDataController().getAudioRawDataHelper`, `delegate = self`, `subscribe()` Success.
- `hasRawDataLicense()` was NoLicense (21) before the raw recording ran and Success after.
- `onMixedAudioRawDataReceived` arrived every 10 ms at 48000 Hz, 2 channels (the join and start params ask for stereo and 48 K).
- The mixed stream is everyone except the local user. The local user's voice appears only on the one-way stream for our own user id. So the file's audio is our microphone plus Zoom's mixed stream. The one-way streams are never added, which would double voices.
- `stopRawRecording()` and `unSubscribe()` both returned Success.
- Header: `ZoomSDKAudioRawData` gives `getBuffer` (char pointer), `getBufferLen` (bytes), `getSampleRate`, `getChannelNum`. The sample format is signed 16-bit little-endian PCM, interleaved (the probe's level maths read the buffer as Int16 and got sane dBFS).

## Requirements

### R1. The setting

- R1.1. "Include the meeting's audio" is a saved setting, key `includeMeetingAudio`, default on, declared once in `SavedSettings` and listed in `SavedSettings.all`.
- R1.2. It travels in the settings file (`SettingsCatalog`, `SettingsTransfer`).
- R1.3. Settings, Devices, Recording has the toggle, and so does Home's Microphone panel. Caption: "Adds everyone else's voices from Zoom. Zoom tells the meeting it is being recorded."
- R1.4. It has no sub-options, so nothing collapses.

### R2. When the feed runs

- R2.1. The feed starts only when all hold: a recording begins, a meeting is live, the session is not Record-only, the setting is on.
- R2.2. Record-only recordings are unchanged: no Zoom calls, no extra audio.
- R2.3. The clip buffer alone never starts the feed.
- R2.4. Zoom calls happen on the main thread.

### R3. The feed (App/Zoom/ZoomMeetingAudioFeed)

- R3.1. Start order: `canStartRawRecording`, `startRawRecording`, get the audio helper, set the delegate, `subscribe`.
- R3.2. If any step fails, the feed undoes what it did (unsubscribe, `stopRawRecording`) and reports one refusal.
- R3.3. Stop: `unSubscribe` then `stopRawRecording`, at recording stop, at meeting end and at failure. Stopping twice is harmless.
- R3.4. Zoom types stay in App/Zoom. The recorder gets plain Float samples and a host-clock stamp.
- R3.5. A callback never blocks: it copies the samples, hands them on and returns.

### R4. Converting Zoom's buffer

- R4.1. Signed 16-bit interleaved PCM becomes Float32 (divide by 32768), interleaved stereo.
- R4.2. Mono is copied to both channels. Stereo is kept. More than 2 channels, zero channels, an empty buffer or fewer bytes than one frame is rejected.
- R4.3. Only 48000 Hz is accepted. Any other rate is rejected with a logged reason (the join and start params ask for 48 K, so this is a guard, not a path).
- R4.4. A trailing half frame (odd byte count) is dropped, never read.

### R5. Time stamps

- R5.1. Each callback is stamped on the host clock when it arrives, minus the buffer's own length (the audio was captured before it was delivered).
- R5.2. Delivery jitter must not become clicks. While a stamp lies within 100 ms of where the previous buffer ended, the buffer is placed exactly at that end. A larger difference (a stall) restarts from the stamp.

### R6. The mix

- R6.1. `AudioMixer` has a third source, `.meeting`, a lane of its own (the Mac's sound and the meeting's audio never share one).
- R6.2. The meeting's audio is added at full level with the microphone and clipped at full scale, like the other sources.
- R6.3. The mixer exists whenever the meeting's audio or the Mac's sound is wanted. The encoder has an audio track whenever the microphone, the Mac's sound or the meeting's audio is wanted.
- R6.4. A silent meeting source does not stall the microphone (existing mixer behaviour, extended to the third lane).

### R7. Pause

- R7.1. Pause keeps Zoom's raw recording and subscription running. The recorder drops paused samples through `PauseClock`, so the file has no gap and none of the paused speech.
- R7.2. Why not stop and restart: each `startRawRecording` makes Zoom tell the whole meeting again that it is being recorded, a restart can be refused, and its prompt would land in the file. The cost is that Zoom's recording indicator stays on during a pause. The Pause words and this spec say so.

### R8. Refusals

- R8.1. If Zoom refuses at any step, the recording carries on with the microphone only.
- R8.2. The coordinator logs ONE plain sentence per recording and shows it once as a notification:
  - Not the host: "Recording without the meeting's audio: only the host can record the meeting's audio."
  - Host, or unknown, but `canStartRawRecording` refused: "Recording without the meeting's audio: Zoom didn't allow it. Turn on Record to computer files on zoom.us, Settings, Recording."
  - Raw recording would not start, or the audio would not subscribe: "Recording without the meeting's audio: Zoom would not start sending it."
  - Zoom's audio arrived in a format Greenroom cannot mix (not 48 kHz 16-bit): "Recording without the meeting's audio: Zoom sent it in a format Greenroom cannot use."
- R8.3. The sentences are produced by a pure function from the reason, so tests pin them.

### R9. Cleanup of the probes

- R9.1. `MeetingAudioProbe`, `OwnAudioProbe`, their hooks, `AudioLevelMath` and its test are removed.
- R9.2. `isAudioRawDataStereo = true` and `audioRawdataSamplingRate = 48K` are set on both the join and the start params in every build (both exist on both param types in the SDK header).

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | spec commit |
| P2 | Pure rules, PCM conversion, clock, mixer third lane, with tests (R4, R5, R6, R8.3, R2.1) | built | pure commit |
| P3 | Feed, recorder, coordinator, setting, toggles (R1, R2, R3, R7, R8) | built, needs a live meeting | feature commit |
| P4 | Probes removed, codemaps (R9) | built | cleanup commit |

## What only a live meeting can confirm

Other people's voices are audible in the file and not doubled; our own voice is heard once; the "this meeting is being recorded" prompt is in the file; a non-host sees the host sentence; a host with local recording off sees the Zoom sentence; pause leaves no gap; the recording stops cleanly at End.
