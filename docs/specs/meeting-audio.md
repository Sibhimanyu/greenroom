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
  - Host, or unknown, but `canStartRawRecording` refused: "Recording without the meeting's audio: Zoom didn't allow it. Turn on Record to computer files in Settings, Devices, Recording."
  - Raw recording would not start, or the audio would not subscribe: "Recording without the meeting's audio: Zoom would not start sending it."
  - Zoom's audio arrived in a format Greenroom cannot mix (not 48 kHz 16-bit): "Recording without the meeting's audio: Zoom sent it in a format Greenroom cannot use."
- R8.3. The sentences are produced by a pure function from the reason, so tests pin them.

### R9. Cleanup of the probes

- R9.1. `MeetingAudioProbe`, `OwnAudioProbe`, their hooks, `AudioLevelMath` and its test are removed.
- R9.2. `isAudioRawDataStereo = true` and `audioRawdataSamplingRate = 48K` are set on both the join and the start params in every build (both exist on both param types in the SDK header).

### R10. Shared sound (computer audio a participant shares with their screen)

Why: Zoom's header says nothing about the mixed stream carrying share audio (`onMixedAudioRawDataReceived`: "the mixed audio raw data"; `onShareAudioRawDataReceived:userID:`: "the share audio raw data", a separate callback). Zoom's own raw-data docs list them as two streams. We believe the mixed stream does NOT include shared sound, so today it is dropped. Not confirmed by a live test (R10.9), so the feed logs one line the first time share audio arrives.

- R10.1. `onShareAudioRawDataReceived(_:userID:)` is handled by `ZoomMeetingAudioFeed`. The old form without a user id (deprecated in the header) is ignored: without a sharer there is no name and no way to skip the owner.
- R10.2. The owner's own share is skipped: a block whose user id is the local user's is dropped (`SharedSoundRules.accepts`). The owner's own computer sound is a separate, undecided question (shelved.md). With no local id known the block is accepted.
- R10.3. A block is converted exactly like the mixed stream (`MeetingAudioPCM.floats`: 16-bit to stereo Float32 at 48 kHz, same rejections; a bad block is skipped, not reported as a refusal) and stamped on the host clock by a `MeetingAudioClock` of its own, one per sharer (`SharedSoundClocks`). The share clocks never touch the mixed stream's clock. Each feed start resets them.
- R10.4. In the mix: the block goes to the take's `AudioMixer` on a fourth lane, `.share`, at full level, clipped with the rest, so the flat MP4 has it. It is wanted only when the meeting's audio is wanted (the same `includeMeetingAudio` rule, R2.1) AND the participant-recording permission lets the feeds run (studio-recording R16: `RecordPermission.feedsMayRun`). `SharedSoundRules.wantsMix` is that rule. The coordinator hands the feed its share closure only where it hands the meeting audio's (`launchMeetingAudio`) and takes it away where it halts the feed (`haltMeetingAudio`), so permission, refusal and revoke act on shared sound exactly as on the meeting's audio.
- R10.5. As a layer (studio-recording R64): when separate voices are wanted (`recordsVoices`, recording-voices-and-chat R2.1), the block is also written to its own AAC file beside the take, in the take's voices folder, by `TakeVoices`, the same way a person's voice is: one file per sharer, mono 48 kHz, on the take's clock, paused time dropped, silence before and after, deleted when it was silent. `SharedSoundRules.wantsTrack` is the rule (voices wanted AND permission allows).
- R10.6. Names. The file is `Shared sound - <name>.m4a` (`SharedSoundRules.fileLabel`; "Shared sound.m4a" when the name is unknown; a repeat gets " (2)" like voices). The `voices.json` entry's name, and so the session page's voice list (`SessionVoicesPanel`), reads `Shared sound: <name>` (`SharedSoundRules.title`). A crash-recovered file named `Shared sound - Priya` gets the same title (`CrashRecoveryRules.name(fromStem:)`). A sharer's shared sound is a different track from their voice: one person can have both.
- R10.7. When it starts and ends: a sharer's track exists from the first block that arrives; its silence before that, between their shares and after the last one (a stopped share, or the sharer leaving, is just no more blocks) is filled by `VoiceTrack` and the pad timer, up to the take's end. Its start and heard time are in `voices.json` (`firstHeardMs`, `secondsHeard`).
- R10.8. Trivial states. Share starts or stops mid-take: the lane and the track just get blocks or none; a stall longer than 100 ms restarts from the stamp (R5.2). Two people share one after another: two tracks, one mix lane (the blocks do not overlap; two shares at once would keep the first's and trim the second's overlap in the mix, but each keeps its own track). Pause: the recorder drops the paused blocks with `PauseClock`, for the mix and the track alike (R7). Share audio with nobody recording: the feed only runs during a take, and the recorder ignores blocks when no take is active. The sharer leaves: nothing special, no more blocks. The owner shares: skipped (R10.2). Meeting audio off, or no permission: no share sound, no track. Separate voices off: in the mix only.
- R10.9. Status: built, not tried live. A live meeting must confirm: share audio does arrive on `onShareAudioRawDataReceived:userID:` (look for "Shared sound: first block from ..." in the log); it is in the flat MP4 and not doubled (if the mixed stream turns out to carry it too, drop the `.share` lane from the mix and keep the track); the track is named after the sharer and lines up under the video.

### R11. My shared sound (the owner's own computer sound while they share)

Owner's choice A, automatic, no switch. Related: R10 (other people's shared sound), shelved.md (the Mac's whole sound for the microphone-only recording stays parked; this is not that).

- R11.1. What is captured follows what is shared (`OwnSharedSoundRules.capture`): sharing an app or a window gives that app's sound only; sharing a whole screen gives the Mac's sound without Greenroom and without Zoom's own processes (no echo); the whiteboard and "no share" give nothing.
- R11.2. One capture serves everything. It is the screen share's own ScreenCaptureKit stream with audio on (`SCStreamConfiguration.capturesAudio`, `excludesCurrentProcessAudio`; the whole-screen filter excludes Greenroom's apps and every app whose bundle id starts `us.zoom.`, `OwnSharedSoundRules.isExcluded`). It starts and stops with the share and restarts when the share's target changes (the existing share key); the sound of a replaced capture is never heard twice (only the capture on air is heard). Screen Recording permission covers it; no new permission.
- R11.3. To Zoom: while the share channel runs, the sound goes into the meeting through the external share audio source (`setExternalShareSource(shareSender, shareAudioSource:)`, `ZoomShareAudioSource`): 16-bit interleaved stereo at 48 kHz (`OwnSharedSoundRules.int16Bytes`, clipped at full scale, even byte count). If Zoom rejects the share with an audio source, the share is started again without one and the share is silent.
- R11.4. To the recording's mix: the Mac's sound arrives on the mixer's `.share` lane (R10.4), full level, clipped with the rest. Gate: "Include the meeting's audio" is on (`OwnSharedSoundRules.wantsMix`); no participant-recording permission gate (it is the owner's own sound); also in Record mode, where there is no meeting and only the recording gets it.
- R11.5. As a layer: with separate voices wanted (R10.5) it is also its own file, `Shared sound - You.m4a`, listed `Shared sound: You`, exactly like R10.6. In Record mode (no meeting, no other people) the same file is written when "Include the meeting's audio" and "Save each person's voice separately" are both on (R11.10).
- R11.6. If audio capture cannot be added to the share's stream, one line is logged and the share carries on, silent.
- R11.7. Never doubled: the parked "Mac's sound" lane (`.system`) is not fed while the share's sound is (R11.2's capture goes to one place). The owner's own share is not read back from Zoom (R10.2).
- R11.8. Trivial states. Switching the share target mid-meeting: the capture restarts (R11.2), the share channel keeps running, the sound follows with a short gap. Record mode: only the recording gets it. Share paused (the recording's Pause): the take drops it (PauseClock) like every other sound; Zoom keeps getting it because the share is still live. The shared app quits or its window closes: the share goes off (existing), so the capture and the sound stop. Whiteboard or share off: nothing is captured. Meeting audio setting off: nothing in the take; Zoom still gets it. No meeting yet: the capture runs while sharing, nothing is sent to Zoom.
- R11.10. Record mode track. `OwnSharedSoundRules.takeTracks(meetingAudioWanted:recordOnly:includeMeetingAudio:saveEachVoice:)` decides what a take writes: in a meeting, the voices and the "You" share file go together (both need `saveEachVoice` + the meeting's audio); in Record mode only the "You" share file (`SessionRecorder.recordsOwnShareTrack`), never the owner's microphone file (`writesOwnerMicrophoneTrack`). Same file name, `voices.json` entry and session-page listing as in a meeting; the mix still gets the sound once (`.share` lane). Trivial states: a share without sound or no share at all gives no blocks, so the file is silent and deleted at the end (R3.4); the shared app quits: the share goes off, no more blocks, silence fills to the take's end; Pause drops blocks for mix and file alike; app to whole screen mid-take: the capture restarts, the same "You" track keeps getting blocks (one speaker key), so one file. Tested: `OwnSharedSoundTests`. Untried live.
- R11.9. Status: built, not tried live. A live meeting must confirm: the app-only and whole-screen sound reach the meeting; no echo (Greenroom and Zoom excluded); the take has it once; the "You" track lines up.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | spec commit |
| P2 | Pure rules, PCM conversion, clock, mixer third lane, with tests (R4, R5, R6, R8.3, R2.1) | built | pure commit |
| P3 | Feed, recorder, coordinator, setting, toggles (R1, R2, R3, R7, R8) | built, needs a live meeting | feature commit |
| P4 | Probes removed, codemaps (R9) | built | cleanup commit |
| P6 | My shared sound (R11): capture, Zoom share audio source, mix lane, track | built, not tried live | feat(audio) commit |
| P5 | Shared sound (R10): pure rules + tests, feed, mixer lane, take track, session list | built, not tried live | feat(audio) commit |

## One router for every sound

Every sound is routed by one module, `SoundRouter` (`App/Audio/SoundRouter.swift`). The decision is one pure table, `SoundRoutes.routes(facts)` (`App/Audio/SoundRoutes.swift`): sources (the Mac's sound, the owner's shared sound, the meeting's mix, a voice, others' shared sound) to sinks (Zoom's share audio, Zoom's microphone, the mix lanes, the take's own files), from the take's settings, the feed, the share's kind and delivery, and pause. It folds `SharedSoundRules`, `OwnSharedSoundRules` and `ShareDeliveryRules.soundDestination`; the capture and Zoom's feed deliver into it and never know a sink. Each sound reaches each sink on its route once; the owner's shared sound goes one way to Zoom; while paused the take's own files take nothing (the mix drops paused time downstream and Zoom hears on). The owner's microphone stays with the recorder (`MicrophoneTap`). Status: built, `SoundRoutesTests` (every combination) and `SoundRouterTests` (fake sinks); not tried live.

## What only a live meeting can confirm

Other people's voices are audible in the file and not doubled; our own voice is heard once; the "this meeting is being recorded" prompt is in the file; a non-host sees the host sentence; a host with local recording off sees the Zoom sentence; pause leaves no gap; the recording stops cleanly at End.
