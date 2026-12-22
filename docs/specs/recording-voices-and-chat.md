# Recording voices and chat: one file per person, and the chat, lined up with the video

Branch: sibhimanyu/recording-voices-and-chat. Owner approved 2026-11-29. Builds on [meeting-audio.md](meeting-audio.md) (the MP4 and its mixed meeting audio do not change) and [saved-settings.md](saved-settings.md).

## Terms

**A voice** (new): one person's speech from a take, saved as its own audio file. The words in the app are "voices" and "Save each person's voice separately".

**A take** is one recording, one MP4. A session folder can hold several takes, so everything a take adds is named after its MP4.

## Problem

The MP4 mixes everyone into one sound. A teacher cannot send one student's answer to a marker, cannot fix one quiet voice, and cannot read what was typed in the chat while the video plays.

## Evidence (live probe, 2026-11-29)

With Zoom's raw recording running, `onOneWayAudioRawDataReceived(_:userID:)` arrives per user id every 10 ms, 48 kHz stereo, 16-bit interleaved PCM (the same converter, `MeetingAudioPCM.floats`). The local user also has a one-way stream (own voice). The mixed stream excludes the local user.

## What a take leaves on disk

For a take `2026-11-29 10-00-00.mp4` in its session folder:

- `2026-11-29 10-00-00 voices/` holding `Priya.m4a`, `Priya (2).m4a`, `Sam (you).m4a` and `voices.json`.
- `2026-11-29 10-00-00.chat.txt` (readable), `2026-11-29 10-00-00.chat.json` (for the app).
- While the take runs: `2026-11-29 10-00-00.chat.jsonl`, one message per line, so a crash loses nothing. It is removed once the `.json` is written.

Why a folder for voices and sidecars for chat: a take can have up to 16 voices; chat is two small files, like `.clips.json`.

## Requirements

### R1. The settings

- R1.1. "Save each person's voice separately" is a saved setting, key `saveEachVoice`, default on, declared once in `SavedSettings`, listed in `SavedSettings.all`, and travels in the settings file.
- R1.2. "Save the chat" is a saved setting, key `saveChatWithRecording`, default on, same rules.
- R1.3. Settings, Devices, Recording and Home's Microphone panel have both toggles, beside "Include the meeting's audio". Captions: "One audio file for each person, lined up with the recording." and "A readable chat file next to the recording, and the chat beside the video in Recordings."
- R1.4. The voices toggle shows only while "Include the meeting's audio" is on, and folds away (animated) when it is off. Separate voices run only when both are on. The chat toggle never folds.

### R2. When voices run

- R2.1. Voices run only when a take starts in a live meeting, not Record-only, with "Include the meeting's audio" on, "Save each person's voice separately" on, and the meeting audio feed running (Zoom's recording notice is already showing). If Zoom refuses the feed, there are no voices and the existing one-sentence refusal stands. A feed lost after it has delivered sound keeps the meeting's voice files and closes them with the take; a voice whose writer fails keeps its file (studio-recording R129).
- R2.2. Nothing changes for others in the meeting. No extra Zoom call is made beyond the feed's own: the one-way streams arrive on the subscription the feed already holds.
- R2.3. The MP4 is unchanged: picture, microphone and Zoom's mixed audio.

### R3. Who gets a file

- R3.1. Every other person's one-way stream gets a file at first sight.
- R3.2. The local user's one-way stream is ignored. The owner's file, `<owner name> (you).m4a`, is made from Greenroom's microphone samples (the same voice as in the mix, from a cleaner source). It is made at the first microphone sample.
- R3.3. At most 16 voice files per take, the owner's included. Any person after that is logged once ("Not saving a separate voice for N: 16 voices is the most.") and still heard in the MP4.
- R3.4. A voice with no sound above silence (peak under 0.001, about -60 dBFS) for the whole take is deleted at the end and left out of `voices.json`.
- R3.5. A person who leaves and returns under a new Zoom user id gets a second file ("Priya (2).m4a"). Their file for the first id is not extended.

### R4. Names

- R4.1. A file is named after the display name Zoom gives for the user id at first sight. The owner's is the owner's Zoom name, then " (you)". Without a name, "Guest" (or "Me" for the owner).
- R4.2. The name is made safe: `/`, `:`, `\` and control characters become `-`, runs of spaces collapse, leading and trailing spaces and dots go, at most 40 characters. Empty after that is "Guest".
- R4.3. Names are unique within the take, ignoring case: "Priya.m4a", "Priya (2).m4a", "Priya (3).m4a". The suffix is added before the extension. The owner's " (you)" counts as part of the name.

### R5. Alignment

- R5.1. Every voice file starts at the take's first video frame and runs to the take's end, so any voice file laid under the MP4 in an editor lines up.
- R5.2. Each block of audio is stamped on the host clock like the mixed feed (R5 of meeting-audio, `MeetingAudioClock`, one clock per user id), then moved by the take's pauses (`PauseClock`) exactly like the MP4's audio. Its place in the file is that time minus the first frame's time, in 48 kHz frames.
- R5.3. Silence fills before a person's first audio, while they are away or muted, and after they leave. A voice written up to frame W and next block placed at frame T: T above W (more than 1 ms) writes T - W frames of silence first.
- R5.4. A block placed before the end of what was written (more than 1 ms) has its overlapping start cut off. A difference of 1 ms or less is the same instant and is ignored (rounding).
- R5.5. Audio before the first video frame is cut off, as the MP4's own audio is.
- R5.6. Audio inside a pause is dropped. After a pause the file carries on with no gap, like the MP4.
- R5.7. At the end, each voice is padded with silence to the take's length (the MP4's video length).
- R5.8. Audio that arrives before the first frame has been written is held (at most 500 blocks) and placed once it is known.

### R6. Format

- R6.1. AAC in an `.m4a`, mono, 48 kHz, 64 kbps. Why mono: one person's mic is one channel (Zoom's own stereo is a copy of it); half the size of stereo for the same quality. Why 48 kHz: it is what Zoom delivers, so no resampling. About 29 MB an hour per person.
- R6.2. A voice is written on the recorder's own queue. A Zoom callback copies the samples and returns; it never waits for the writer.
- R6.3. If a voice's writer fails, that voice stops and is logged; the take and the other voices carry on.

### R7. The voices list (`voices.json`)

- R7.1. Beside the files, in the voices folder: a list of `{ name, userID, file, firstHeardMs, secondsHeard }`. `name` is the display name, `file` the file name, `firstHeardMs` the position in the take of the first sound above silence, `secondsHeard` the seconds of sound above silence (blocks above the silence level, counted by length). The owner's `userID` is the owner's Zoom user id, or 0.
- R7.2. It is written at the end and decodes back to the same values.

### R8. The chat

- R8.1. During a take every chat message, in and out, is kept: sender, who it went to (everyone, or privately to a name), text, the names of any attached files (the files are not downloaded for this), the wall time, and the position in the take in milliseconds.
- R8.2. Position is milliseconds from the first video frame minus pauses. A message that arrives during a pause gets the position where the pause began. A message before the first frame has position 0.
- R8.3. Messages already in the chat when the take starts are not kept. Edits after a message was kept do not change it.
- R8.4. Each message is appended to the `.chat.jsonl` as it arrives (one JSON object per line). At the end `.chat.json` (a list) and `.chat.txt` are written and the `.chat.jsonl` removed. A take with no messages leaves no chat files.
- R8.5. A line of the text file is `<position>  <who>: <text>`. The position is `m:ss` (`h:mm:ss` from one hour). Everyone: `12:34  Priya: can you share the slides?`. Private to you: `12:34  Priya (to you, privately): ...`. You to everyone: `12:34  You: ...`. You, privately: `12:34  You (privately to Priya): ...`. A file: `12:34  Priya sent a file: slides.pdf`, with the message's text after it when there is one (`...: slides.pdf. Here you go`). More lines of one message are indented to line up under its first word.
- R8.6. `.chat.json` decodes back to the same messages. A line that does not decode in the `.jsonl` is skipped.

### R9. Recordings

- R9.1. A take's page shows a "Chat" tab in the side panel when that take has a chat file, and a "Voices" tab when it has voices. A take with neither shows neither.
- R9.2. Chat lists messages in order, each with its position, sender (and "privately" where it applies) and text. Clicking one seeks the player to its position. The message being played is marked.
- R9.3. Voices lists each person, the length they were heard, and a Show in Finder button for the file. Opening the list does not play audio.
- R9.4. Moving a take to the Trash also moves its voices folder and chat files.

### R10. Housekeeping

- R10.1. Voice files and the chat files never count as a reason to keep an otherwise empty session folder deleted: a folder that holds a take keeps them as before, and a take without a video was already removed.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | This spec | built | fc611ee |
| P2 | Pure rules with tests (R1.4, R4, R5, R7, R8.2, R8.5, R8.6, R9.1) | built | pure commit |
| P3 | Settings, voice writer, chat log, recorder and coordinator wiring (R1, R2, R3, R6, R8) | built, needs a live meeting | wiring commit |
| P4 | Recordings panels, trash, render (R9) | built | panels commit |

## Notes from building

- Names: the recorder asks the coordinator (`voiceNameLookup`, main thread, `participantName(userID:)`) the first time it hears a user id; blocks wait for the answer, then are written in order. No name means "Guest".
- A file is written by AVAssetWriter with the real-time flag. A block the writer cannot take (not ready) is dropped and the next block refills the gap with silence, so the file never drifts.
- Checked off screen with a harness (owner and two voices, one silent): both kept files were exactly the take's length, the silent one was deleted, first heard 2000 ms as fed.

## What only a live meeting can confirm

Zoom's one-way callbacks for every other person while the feed runs, with the right display names; the owner's file matches the owner's voice and lines up with the MP4 to the frame; a person who joins late or leaves early has silence around them; pause leaves no gap in any voice; muted people produce silent (and deleted) files; the chat file matches what was typed, with private messages marked; no extra Zoom prompt appears for the meeting.
