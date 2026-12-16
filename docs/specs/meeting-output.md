# Meeting output

What everyone in the meeting gets from the owner: is my video stopped (and why), am I sharing, and how the share is delivered. One module answers it and is the only path to Zoom for the owner's video and share. Decision: [ADR 0006](../adr/0006-one-owner-for-meeting-output.md). Words: GLOSSARY "Meeting output", "Stop video", "Stopped by host", "Host asks to start video".

Owner decisions (2026-12-16, architecture review candidate 01): one answer for video and share together; today's behaviour stays (Zoom stopping the video shows camera Off); add "Stopped by host"; show a prompt when the host asks to start video; a share stop mid-meeting stays for this meeting; a silent comparison runs through one real meeting before the switch. Nothing else visible changes.

## Requirements

**R1 One status.** One value answers, for every surface: video stopped or not, and why (by me, by host, refused, not in a meeting); whether I am sharing (today's `OwnShareStatus`); the share delivery state (today's `shareDeliveryState`). `videoIsStopped`, `selfViewLook`, `ownShareStatus` and `shareDeliveryState` are read from it.
- R1.1 Given any event sequence, the toolbar camera button, the Bar, the Home camera tile and the menu bar get the same video answer (test from one status value).

**R2 Camera follows Zoom (unchanged, StopVideo R30.1).** When Zoom reports my video stopped, the camera state becomes Off for this meeting; choosing Off asks Zoom to stop. Zoom's own report never goes back to Zoom as a new request (today's `syncingCameraFromVideo` guard, now a property of the reducer).
- R2.1 Given Zoom reports stopped, then the reducer emits "camera state Off for this meeting" and no Zoom request.
- R2.2 Given a host stopped the video, when the share or delivery changes but the wanted video did not flip, then no start request is sent (today's `syncVideoIfWantedChanged`).
- R2.3 Join with video off, join with video on, and auto-start keep today's `StopVideoRules.joinAction` results.

**R3 Stopped by host.** When Zoom reports the video stopped by a host (`.stoppedByHost`), every place that shows the camera state says "Stopped by host" until the video starts again: Home camera tile, the Bar, the meeting toolbar camera button, the menu bar. No pop-up.
- R3.1 The status carries the reason; a start (by anyone) clears it; meeting end clears it.

**R4 Host asks to start video.** Zoom's host request (`onHostAskStartVideo`, a no-op today) shows a small prompt, "The host asks you to start your video", with *Start video* and *Not now*, on `.greenroomGlass`, using the existing banner look. *Start video* asks Zoom to start (and the camera state follows as in R2); *Not now* sends nothing. The prompt goes away when the video starts any other way or the meeting ends. Greenroom never starts the video by itself.

**R5 Share stop is for this meeting (unchanged).** Stopping my share mid-meeting (Bar, Meeting window, Zoom's own control) changes what's shared for this meeting only, through the Meeting setup. A stop I asked for never shows "Zoom ended your screen share" (R90); a stop by Zoom does, with Share again.

**R6 One path to Zoom.** Every request to start or stop my video, start or stop the share channel, or stop my share goes through the Meeting output driver. `SourceScanTests` checks no other file calls `setMyVideo`, `startShareChannel`, `stopShareChannel` or `stopShare`.

**R7 Replay tests.** The reducer is Foundation-only, in `GreenroomTests.sources`, and tested with event sequences named after their bugs: R30.1 (Off is a real stop), R90 (own stop is not "Zoom ended"), R114 (In my video + screen shared + Off keeps the screen), join with video off, a host stops my video, host asks to start, Zoom refuses a start, share ended by Zoom vs by me. Existing tests of `StopVideoRules`, `ShareDeliveryRules`, `ChannelRules`, `OwnShareStopLedger` keep passing.

**R8 Silent comparison (DEBUG only).** Before the switch, the coordinator also feeds every event to the reducer and compares its commands and status with what the old path did. A difference writes one line `meeting-output shadow: <event> old=<…> new=<…>` to `~/Library/Logs/Greenroom-video.log`. Nothing visible changes and release builds contain none of it.

**R9 Old state removed.** After the switch the loose coordinator fields listed in ADR 0006 and the `syncingCameraFromVideo` guard are gone; unused `StopVideoRules.shouldAutoStart` is removed.

## Phases

- **P1** R1 (reducer and status), R2, R5, R7, R8. Old path still in charge. Status: built, awaiting check (reducer and replay tests written; shadow wired in DEBUG; not yet built or run in a meeting).
- **P2** Owner holds one real meeting on the P1 Debug build; the shadow lines are read. Disagreements are fixed in the reducer (each gets a replay test).
- **P3** R1 surfaces, R6, R9: the driver takes over, old fields deleted.
- **P4** R3, R4: "Stopped by host" and the host request prompt. Owner tries P3+P4 in a meeting before release.
