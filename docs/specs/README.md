# Specs

Durable, committed specs for Greenroom work. Scratch plans in `.context/` are
gitignored and get lost; once a plan is agreed, its spec lives here.

Every piece of work follows Matt Pocock's engineering skills: the words come
from the domain model, tests come first (TDD), and code review checks the
change against its spec. A spec is what makes the last two possible.

## How a spec is written

- **One file per feature or per batch of fixes.** Name it after the feature
  (`layouts-builder.md`) or the date and source (`2026-11-25-owner-bug-list.md`).
- **Numbered requirements.** R1, R2, R3 and so on. A number is never reused or
  renumbered, even if the requirement is dropped (mark it dropped and say why).
- **Acceptance criteria as testable statements.** Each requirement lists what
  must be true, written so a test or a person can say yes or no to it. Write
  "Given X, when Y, then Z" or a plain "Z is true", never "should feel".
- **Cite them.** A test that proves a criterion names it in a comment
  (`// Spec: layouts-builder R4.2`). The code-review "Spec" axis checks each
  changed behaviour against the R numbers it touches, and TDD starts from the
  criteria: write the failing test for R4.2, then the code.
- **Phases link to requirements.** A phase (P1, P2...) lists the R numbers it
  delivers, its status and its commit.
- **Words from the glossary.** Use the terms in [GLOSSARY.md](../../GLOSSARY.md)
  exactly. Say "the meeting" or "everyone", never "class". When a term is new
  or changes, update the glossary first.
- **Decisions that are hard to reverse** go into an ADR in
  [docs/adr/](../adr/) and the spec links to it.
- **Plain words.** Short sentences, no em dashes.

## Status

Each requirement carries one status, and it is kept current in the same commit
that changes it:

| Status | Means |
| --- | --- |
| planned | Agreed, not built. |
| built | Merged with its tests green. Not yet checked in a real meeting. |
| verified live | The owner (or an agent with the owner watching) checked it in a real Zoom meeting, and the spec says when. |

A phase may also be "in progress" while an agent is building it. A
requirement is never "verified live" because a test passed: tests prove
"built". Only a live check moves it on.

## Index

| Spec | What it covers | Requirements |
| --- | --- | --- |
| [2026-11-25-owner-bug-list.md](2026-11-25-owner-bug-list.md) | The owner's bug list of 2026-11-25 and the fixes that followed it the same day | R1 to R13 |
| [layouts-builder.md](layouts-builder.md) | The merged Layouts tab: layouts own the camera piece and what's shared, one rule for who sees what | R1 to R24 |
| [meeting-setup.md](meeting-setup.md) | One owner for the layout's camera state, camera piece and share: saved before a meeting, for this meeting during one | R1 to R6 |
| [camera-look.md](camera-look.md) | One owner for the camera look (background, picture, removal, mirror): same keys, one value, one rule for what reaches the Stage | R1 to R5 |
| [meeting-edit-sheets.md](meeting-edit-sheets.md) | One design for the Personal room sheet and the scheduled-meeting sheet (New and Edit): grouped sections, invite with copy, join and video settings, passcode, a Once schedule; PATCH with only what changed | R1 to R8 |
| [saved-settings.md](saved-settings.md) | One owner for the 34 settings the app keeps in UserDefaults: one declaration of key, type and default, loaded and saved through one tested module | R1 to R6 |
| [shape-preview.md](shape-preview.md) | One owner for the live shape preview: who looks, when the picture runs and stops, what is published | R1 to R9 |
| [display-changes.md](display-changes.md) | What happens when a display is plugged in or pulled out: the log line, defer or act, re-tile or leave windows | R1 to R4 |
| [meeting-window-layout.md](meeting-window-layout.md) | The Meeting window's own arithmetic (page sizes, regions, side panel, your preview, drawers, arrows) as pure rules, quirks kept | R1 to R17 |
| [recording-voices-and-chat.md](recording-voices-and-chat.md) | A recording also leaves one audio file per person and the chat, lined up with the video; chat and voices panels in Recordings | R1 to R10 |
| [editor-voice-tracks.md](editor-voice-tracks.md) | The editor can use a take's separate voices: a Voices section with Mute, Solo and volume per person, one composition and mix for preview and export, saved with the take | R1 to R7 |
| [recording-layers.md](recording-layers.md) | A take can also save its screen, its camera (with the person cut out in alpha) and a layout timeline, lined up with the MP4, for the editor to re-composite later | R1 to R14 |
| [editor-layers.md](editor-layers.md) | The editor re-composites a take from its layers (switch "Edit from layers", default off) and the picture matches the MP4; stage 3 per-layer edits outlined | R1 to R9 |
| [editor-redesign.md](editor-redesign.md) | The approved editor redesign, phase by phase (P0 to P6): undo on the keyboard, a natural-height block with a divider, the Watch page's one Takes and clips list with renaming | R1 to R17 |
| [shelved.md](shelved.md) | Features the owner has parked (code kept, not shipped): Record the Mac's own sound, with how to test it | S1 to S4 |
| [video-subscriptions.md](video-subscriptions.md) | Plan, not built: one owner for all remote video. Zoom's real rules (evidence), the live probe, the design and its replay tests | R1 to R11 |
| [personal-room-settings.md](personal-room-settings.md) | The personal room's one setting on Home: join on their own or wait in Zoom's waiting room, read back after saving because Zoom can silently refuse | R1 to R5 |
| [meeting-audio.md](meeting-audio.md) | Everyone's voices in a meeting recording: Zoom's raw mixed audio fed to the recorder beside the microphone, one setting, plain refusal sentences, how pause works | R1 to R9 |
| [zoom-recording-settings.md](zoom-recording-settings.md) | Change the Zoom account's Record to computer files and voice prompt from Settings, Devices, with the scopes, permission states and read-back | R1 to R7 |
| [participant-recording.md](participant-recording.md) | Other people recording the meeting on their own computer: answer their requests (Allow or Deny on the island, queued, 60 s means no), a REC mark in People and on tiles, Allow to record in the People menu | R1 to R8 |
| [crash-safe-recording.md](crash-safe-recording.md) | A crash, force-quit or power cut loses at most the last 2 s of any file a take writes: fragmented voice files, a marker for a running take, live files for the small finals, and a launch-time recovery pass, with a kill -9 test | R1 to R12 |
| [meeting-video-size.md](meeting-video-size.md) | The picture sent to Zoom starts at the last size Zoom lowered it to, so a missing size change cannot leave a full-HD picture that Zoom shows cropped | R1 to R2 |
| [crash-reports.md](crash-reports.md) | After a crash, the next launch offers once to report it through Heresay with the version, how it crashed, what was live and the last log lines, names and links removed; the person sees it all and decides | R1 to R6 |
| [waiting-room-admit.md](waiting-room-admit.md) | Admit all in every waiting list and on the island, and Admit shows it was clicked (Admitting, row leaves on Zoom's confirm, plain line on failure or after 5 s) | R1 to R3 |

## Related

- [GLOSSARY.md](../../GLOSSARY.md): the domain words.
- [docs/adr/](../adr/): decisions and why. Start with
  [0001: Layouts own the camera piece and what's shared](../adr/0001-layouts-own-camera-and-share.md).
- [AGENTS.md](../../AGENTS.md) and `codemap/*.md`: where the code lives.
