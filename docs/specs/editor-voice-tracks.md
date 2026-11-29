# Editor voice tracks: balance each person's voice while editing

Branch: sibhimanyu/editor-voice-tracks. Owner asked 2026-11-29: "I should be able to handle the separate sources and tracks when editing the file, in the edit mode in Greenroom." Builds on [recording-voices-and-chat.md](recording-voices-and-chat.md) (the files this edits) and the editor in `App/Editor/` (codemap/editor.md).

## Terms

**A voice**: one person's speech from a take, saved as its own audio file (see the recording spec). **A lane**: one voice's row in the editor's Voices section. **Use separate voices**: the switch that makes the edit play and export the voices instead of the recording's own mixed sound.

## Problem

A take with voices already has every person's sound on its own. The editor still plays only the MP4's mixed sound, so a quiet student cannot be raised, a noisy mic cannot be muted and one person's answer cannot be heard alone.

## What the editor does today

One composition (`EditComposition`) of the kept pieces of the original and joined clips, with the original's one audio track, plus an optional background music track whose volume and fades go through an `AVAudioMix`. The preview and the export build the composition with the same function.

## Requirements

### R1. The Voices section

> Since P1 of the editor redesign (editor-redesign.md R15 to R24) the section is no longer a card under the timeline: the lanes are in the lane timeline (collapsed to one Voices lane by default) and the switch with its fallback line is in the side panel. The rules below about what a lane does still hold.

- R1.1. When the opened take has a voices list and at least one of its files, the editor shows a "Voices" section under the timeline. A take with no voices list shows no section.
- R1.2. The section has a switch "Use separate voices", on by default when voices exist. Off means the recording's own mixed sound, exactly as before.
- R1.3. When on, one lane per person, the owner's first, the others in the order of `voices.json`. A lane shows the name, a small waveform, Mute, Solo and a volume slider from 0 to 200 percent, default 100 percent.
- R1.4. A lane's waveform is computed once per file, off the main thread, and kept in memory for the open take. Nothing is written to disk for it. While it computes, the lane shows a flat line.
- R1.5. The lanes follow DESIGN.md: system fonts, tokens only (`Brand.green` for the waveform fill, no hardcoded green), the editor card, spacing on the 4 point scale. When the switch is off the lanes fold away (animated) and only the switch row stays.
- R1.6. The words are "the meeting" and "everyone". The section says "Voices", never "tracks" or "class".

### R2. Mute, Solo and volume

- R2.1. A lane's volume is its slider value as a factor (0 to 2). A value outside 0 to 2 is clamped.
- R2.2. A muted lane is silent whatever its slider says.
- R2.3. When any lane is soloed, every lane that is not soloed is silent. Several lanes can be soloed at once and all of them are heard at their own volumes.
- R2.4. A lane that is both muted and soloed is silent (mute wins).
- R2.5. Setting Solo on a lane clears its Mute, and setting Mute on a lane clears its Solo, so the two never fight on screen.
- R2.6. With no lane muted or soloed, every lane plays at its slider value.
- R2.7. Sound from joined clips is not a voice. It always plays at full volume, whatever is muted or soloed.

### R3. One composition for preview and export

- R3.1. With separate voices on, `EditComposition.build` adds one audio track per voice file instead of the original's audio track. Kept pieces from joined clips still use those clips' own audio, on one extra track.
- R3.2. Every kept piece, cut, trim and speed change that applies to the video applies to every voice track identically: the same source range, inserted at the same place, and speed is baked in by `scaleTimeRange` on the whole composition, which scales every track.
- R3.3. Per-track volume goes through `AVAudioMix` input parameters. The preview's player item and the export's audio mix come from the one function `EditComposition.voiceMixParameters`, so they cannot disagree. The background music's parameters are added to the same mix.
- R3.4. Changing Mute, Solo or a volume does not rebuild the composition. It replaces the audio mix on the playing item, so playback goes on.
- R3.5. Switching "Use separate voices" rebuilds the preview item once and keeps the playhead and play state.
- R3.6. The background music keeps working on top: its track, volume, fades and loop are unchanged.

### R4. Alignment with the MP4

- R4.1. A voice file's time 0 is the take's first video frame. In the MP4 the first video sample can sit later than 0 on the asset's timeline (an edit list or a start offset). The video track's start time, read from the asset, is the offset: a kept piece that starts at asset time `s` reads the voice file from `s - videoStart`.
- R4.2. If that is below 0, the part before the voice file begins is silence, not a shifted voice.
- R4.3. A voice file shorter than the piece asks for plays what it has and is silent for the rest. A voice file longer than the video never makes the composition longer than the kept pieces.
- R4.4. When the video starts at 0 the mapping is the identity (the common case).

### R5. Saved with the take

- R5.1. The voice settings (switch, and per person mute, solo and volume) are saved in a small file inside the take's voices folder, `editor-mix.json`, and loaded when the take is opened in the editor, so reopening shows them. The file is written when a setting changes. It encodes and decodes to the same values.
- R5.2. A person in the saved file who is no longer in `voices.json` is ignored. A person in `voices.json` without saved settings gets the defaults.
- R5.3. An unreadable or corrupt settings file is treated as no file (defaults), never an error.
- R5.4. The recording, its voice files and `voices.json` are never changed. Only `editor-mix.json` is written. Moving a take to the Trash takes the folder, so the settings go with it.

### R6. Export

- R6.1. Export makes one normal video (same container, one stereo sound track) with the chosen balance. The voices are mixed by the audio mix, not saved as extra tracks.
- R6.2. The size estimate uses the same composition and mix as the export.
- R6.3. The originals are untouched, as for every edit.

### R7. Missing or partial voices

- R7.1. If `voices.json` lists a file that is gone, or a file cannot be read (no audio track, no length), the section shows one line saying so ("One voice file is missing, so the recording's own sound is used." and the plural, "N voice files are missing...", or "...cannot be read...") and the switch is off and disabled. The recording's own sound plays and exports.
- R7.2. A take whose voices folder or list is gone entirely shows no section (nothing says it ever had voices).
- R7.3. The check for unreadable files runs once when the take opens, off the main thread. Until it finishes the section shows its switch as on only if the files are all present.
- R7.4. The fallback is all or nothing: a mix that silently drops one person would be worse than the recording's own sound.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | f1a5a01 |
| P2 | Pure rules with tests (R2, R4, R5, R7, waveform buckets) | built | 0c3761e |
| P3 | Composition, mix, preview and export wiring (R3, R4, R6) | built, needs a real take | d3dc26c |
| P4 | The Voices section, saving, waveforms, render (R1, R5, R7) | built, needs a real take | a8cf497 |

## What only a real recording can confirm

That the voice files line up with the picture to the frame when a real take is edited (cut in the middle, then play); that a take whose MP4 starts after 0 still lines up; that the waveform matches what is heard; that Solo, Mute and volumes sound right in the preview and in the exported file; that a long take (an hour, 8 voices) plays without dropouts; that the section looks right inside the real editor window.
