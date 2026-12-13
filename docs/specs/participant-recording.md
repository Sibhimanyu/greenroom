# Other people recording the meeting on their computer

Owner approved 2026-11-29. Related: [meeting-audio.md](meeting-audio.md) (Greenroom's own recording), [zoom-recording-settings.md](zoom-recording-settings.md) (the account's Record to computer files).

## Terms

**Local recording**: a person saving the meeting to a file on their own computer, with Zoom's own Record button. Not Greenroom's recording of the Stage.

**Record request**: a person without permission asks the host to let them record.

## Problem

The owner's Zoom account lets internal and external people ask the host for permission to record, with no auto-approve. Greenroom draws its own meeting window, so Zoom shows no window for the request. The SDK sends it to the record controller's delegate, and Greenroom had none. Requests went unanswered, and nobody could see who was recording.

## Evidence (SDK header, ZoomSDKMeetingRecordController.h)

- `ZoomSDKMeetingRecordDelegate` has no optional methods. `onLocalRecordingPrivilegeRequested:` hands a `ZoomSDKRequestLocalRecordingPrivilegeHandler` (`requestId`, `requesterId`, `requesterName`, `grantLocalRecordingPrivilege`, `denyLocalRecordingPrivilege`).
- `onLocalRecordStatus:userID:` says when a person's local recording starts, pauses or stops.
- `allowLocalRecording:User:`, `isSupportLocalRecording:` and `canAllowDisallowRecording` are on the controller. `delegate` is an assigned (not retained) property.
- `ZoomMeetingAudioFeed` uses the same controller for `startRawRecording` and `stopRawRecording` only. It never sets the delegate, so the two do not collide.

## Requirements

### R1. Greenroom listens (App/Zoom)

- R1.1. One object, `ParticipantRecordingEvents`, is the record controller's delegate for the whole meeting. It is set when the action and waiting room delegates are set (video container adopted at Connecting).
- R1.2. It implements every method of the protocol. Only the local recording ones do anything.
- R1.3. `ZoomMeetingAudioFeed` is unchanged. If it ever needs record events they go through `ParticipantRecordingEvents`, never a second delegate.
- R1.4. Zoom types stay in App/Zoom. The UI gets names, ids, counts and booleans.

Status: built.

### R2. The request notice

- R2.1. When someone asks, the island shows "<Name> asks to record the meeting on their computer." with Allow and Deny. With no name it says "Someone".
- R2.2. The island is Greenroom's place for in-meeting prompts (the waiting room toast, End Meeting for All). It is a non-activating glass panel, so the notice never activates the app or takes keyboard focus.
- R2.3. Allow calls `grantLocalRecordingPrivilege`, Deny calls `denyLocalRecordingPrivilege`. The status log says what happened ("Allowed Ana to record", "Said no to Ana's request to record").
- R2.4. The notice is the same wherever the controls are (Meeting window or the shrunk Bar), because the island does not depend on either.
- R2.5. On a display without a notch the island is a floating pill and every state in it (starting, live, countdown, toast, prompt, a closed failure) has its row centred, equal room above and below, 16 pt at both ends, and its step ring sized to the text line (22 pt, not the notched island's 30). The notched island is unchanged. Rules: `NotchGeometry.rowInsets`, `ringDiameter(hasNotch:)` (tests `testPillCentresItsRowWithEqualTopAndBottom` and two more); look: `scripts/render/island.sh`.

Status: built.

### R3. Several requests

- R3.1. One notice at a time, oldest first.
- R3.2. While others wait, the notice's second line is "and 1 more" or "and 2 more". With none waiting it says "They record on their own computer."
- R3.3. When the first is answered, the next appears.
- R3.4. If the same person asks again while pending, the new request replaces the old one in its place (the newer handler is the live one). It is not counted twice.

Status: built.

### R4. Unanswered, left, ended

- R4.1. A request unanswered 60 seconds after it arrived counts as no: Greenroom calls `denyLocalRecordingPrivilege` and removes it. Why 60 s: Zoom documents no timeout for the handler, a waiting person should get an answer, and a prompt over a live meeting must not sit over the meeting indefinitely. Denying is the safe answer: it is the owner's "no auto-approve" rule.
- R4.2. The 60 s counts from arrival, not from when the notice reaches the front, so a queue never holds a person longer than a minute.
- R4.3. If Zoom has already dropped the handler the deny call fails. That is ignored (logged).
- R4.4. If the person leaves, their request is removed and nothing is sent.
- R4.5. At the end of the meeting every request is removed and nothing is sent. The island shows no stale notice.

Status: built.

### R5. Who is recording

- R5.1. `ParticipantRecordingEvents` keeps a set of user ids from `onLocalRecordStatus`. Start and Pause put a person in it. Stop, None, Fail, Disk full and Connecting take them out (Connecting is not yet recording).
- R5.2. A person who leaves is removed.
- R5.3. The set is cleared at the end of the meeting.
- R5.4. Greenroom's own recording never adds anyone. The owner is in the set only if Zoom reports the owner's local recording.

Status: built.

### R6. REC mark in People

- R6.1. A person in the set shows a small red "REC" mark beside the name in the People panel rows (the Meeting window panel, the pop-out and the Participants view window).
- R6.2. VoiceOver reads "recording" with the row.

Status: built.

### R7. REC mark on tiles

- R7.1. A tile's name strip shows the same mark after the name, for a person in the set.
- R7.2. It never hides the name or the muted mark. At narrow widths the name truncates first.

Status: built.

### R8. People menu: Allow to record

- R8.1. For another person, when we are host or co-host and Zoom says we can change recording permission, the "..." menu has "Allow to record" or, if they already can, "Stop allowing to record".
- R8.2. Not offered: for yourself, for the host, for a co-host (they record by their role), to an attendee viewer, or when Zoom does not support it (account setting off).
- R8.3. It sits after Rename, before the role changes.
- R8.4. No confirmation (it is undone by the opposite item).
- R8.5. Confirmation lines: "Allowed Ana to record" and "Stopped allowing Ana to record".
- R8.6. It calls `allowLocalRecording:User:`.

Status: built.

## Phases

| Phase | Delivers | Status |
| --- | --- | --- |
| P1 | Pure rules and tests: request queue, recorders set, menu rules and words (R3, R4 rules, R5, R8) | built |
| P2 | `ParticipantRecordingEvents`, `ZoomMeetingSDKClient+Recording`, roster mark (R1, R4, R5) | built |
| P3 | Island notice, People and tile marks, menu runner (R2, R6, R7, R8) | built |
| P4 | Off-screen renders, codemaps | built |

## What needs a live meeting with a second person

Nothing here is "verified live". To confirm: a second person asks to record and sees the notice, Allow lets their Record button work, Deny does not, 60 s unanswered denies, REC shows in People and on their tile while they record, "Allow to record" and "Stop allowing to record" change their Record button, and the delegate does not disturb Greenroom's own recording (meeting audio feed).
