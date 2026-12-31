# Several microphones at once

Branch: sibhimanyu/crew-v2-mics. Owner asked 2026-12-18: "we have multiple audio availability: MacBook mic, iPhone, Wi-Fi camera, external ones. I should be able to turn on multiple and have one as the main, and then those tracks can be switchable in the editing audio tracks." Builds on [recording-voices-and-chat.md](recording-voices-and-chat.md), [editor-voice-tracks.md](editor-voice-tracks.md) and the Wi-Fi phone's microphone (studio-recording R122), whose pattern it copies.

## Terms

**Main**: the one microphone that goes into the recording's mix and the meeting (today's single choice, `micDeviceUID`). **An extra microphone**: any other input turned on in Settings. It is recorded as its own track (a voice file) and never enters the mix or the meeting. **A track**: one voice file in the editor.

## Decisions taken without the owner (details were not answered)

- Any input macOS lists counts: built-in, the iPhone Continuity microphone, USB or other external. The Wi-Fi phone's microphone keeps its own path and appears beside them.
- Switching Main applies to the whole take. Switching part way through a take (regions) is out of scope.
- No drift correction in v1 (see R6).
- Settings changes apply to the next take; a take freezes its list when it starts.
- Extra microphones start muted in the editor (they hear the same room as Main), like the phone's microphone.

## Requirements

### Settings

- R1. Settings, Devices, Microphone shows the Main picker (labelled "Main" when more than one input exists) and, under it, one switch per other input, in a group captioned "Also record on their own tracks". The Main device is not listed there. The group is hidden when the Mac has one input.
- R2. The switches are a list kept in `SavedSettings.extraMicUIDs`, in the order turned on, saved on this Mac only (not exported).
- R3. Choosing a new Main takes that device out of the extras and puts the old Main in (it keeps recording, on its own track). "System default" as Main means whatever the system's input is, so that device is never recorded twice.

### Recording

- R4. A take starts one capture per extra microphone that is connected, not Main, not a repeat, at most 6 (`ExtraMicRules.picks`). Each capture is pinned to its device: one that is not there is never replaced by the system's input (`MicrophoneTap.start(strict:)`).
- R5. Each extra microphone is its own voice file `<device> mic.m4a` in the take's voices folder, listed in `voices.json` with `beside: true`, through the same `TakeVoices` writer as the phone's microphone (mono 48 kHz AAC, fragmented, padded, crash-safe). The take opens its voices for extras even in Record mode. `voices.json` is the one shape the editor reads for every extra track.
- R6. Alignment: every local microphone is stamped on the host clock, the same clock as the picture. `TakeVoices` places each block by it, so each file starts at the take's first frame (silence before its first sound) and the editor lines tracks up by file time. There is no drift correction in v1: two devices on different clocks can slide apart by a few milliseconds an hour.
- R7. Main is unchanged: same tap, same mix, same meeting, same fallback and logging when it disconnects.
- R8. An extra microphone that will not open (no permission, not connected, busy) is logged and tried again while the take runs; the take is not stopped. One that disconnects mid-take is logged and notified once; the take and the other tracks go on, that file is padded with silence, and the microphone is reopened by uid into the same file when it returns (studio-recording R131).
- R9. A track that stayed silent the whole take is deleted when the take closes (the existing rule for voices).

### Editor

- R10. When the take has at least one extra microphone (or the phone's), the inspector's Sound section shows "Main microphone", a menu of the choices (`MainMicRules.choices`): in a Record take "Recorded mix" then each extra; in a meeting take the owner's voice then each extra. Hidden when "Use separate voices" is off or there is nothing to choose.
- R11. Choosing a track makes it Main for the whole take (`MainMicRules.choosing`): it is turned on at its own volume; the old Main is turned off (the recording's own sound goes to volume 0 in a Record take, the owner's voice file is muted in a meeting take); other tracks keep their settings. Choosing the current Main, or an unknown track, changes nothing.
- R12. Each track can still be turned on or off (Mute) and given a volume in its lane, with Solo, as before. A solo on another lane silences the recording's own sound like every lane not soloed.
- R13. The preview and the export take the recording's own sound volume from one function (`EditComposition.audioMix(..., recordingVolume:)`), so they cannot disagree.
- R14. The Main choice is saved with the take's edit (`VoiceMixSettings.mainFile`); a file without it reads as the take's own Main; a track that is gone clears it.

## Not done (known limits)

- No switching Main by region within a take.
- A Record take's "Recorded mix" also carries the Mac's sound when that is on, so making another track Main silences it too.
- No drift correction (R6).
- Not tried with real devices (see the report that came with the branch).

## Phases

| Phase | Delivers | Status |
| --- | --- | --- |
| P1 | R1 to R14 | built, tests pass, untested with real devices |

Tests: `Tests/ExtraMicRulesTests.swift`. Off-screen render: `scripts/render/multiple-mics.sh`.
