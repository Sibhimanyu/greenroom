# Personal room settings

The owner asked for it: on Home's My Meetings row, with "Your personal room"
chosen, the Edit pencil opens a small "Personal room" sheet with one setting:
whether people join on their own or wait to be let in (Zoom's waiting room).
Nothing else about the personal room is editable here (no topic, time or
delete).

## What Zoom does (the rules this is built to)

- A personal room (PMI) is changed with the normal Update a meeting call:
  `PATCH /v2/meetings/{PMI number}` with `{"settings": {"waiting_room": true}}`.
  It is read with `GET /v2/meetings/{PMI number}`. There is no PMI field in the
  user-settings API, and the user-level `in_meeting.waiting_room` does not
  affect the personal room. ([Zoom staff answer](https://devforum.zoom.us/t/waiting-room-for-pmi-meetings/39523))
- Zoom's security rule: a meeting keeps at least one of a passcode, the
  waiting room, or "only authenticated users". If a request would leave none
  on, Zoom silently keeps the waiting room on and still answers 204. An
  account admin can also lock the waiting room on or off, and a locked setting
  ignores the request, also with 204.
  ([Zoom security enhancements](https://developers.zoom.us/docs/api/references/meeting-api-security-enhancements/))
- So a 204 proves nothing. After saving, the meeting is read back and compared.

> Extended 2026-11-29 by [meeting-edit-sheets.md](meeting-edit-sheets.md): the
> sheet now holds more settings and shares its design with the scheduled sheet.
> R3.3 (no passcode control) and R4.1 (body is only the waiting room) are
> superseded; the PATCH now carries only what changed (meeting-edit-sheets R6.1)
> and R5.2 no longer holds (a passcode can be shown, copied and set).

## Requirements

### R1. The pencil

- R1.1 Given the personal room is chosen and no meeting is live, the pencil is
  enabled and its help reads "Personal room settings".
- R1.2 Given a scheduled meeting is chosen and none is live, the pencil is
  enabled, help "Edit this meeting", and it opens the scheduled-meeting sheet
  exactly as before.
- R1.3 Given nothing is chosen, the pencil is disabled with help "Edit this
  meeting".
- R1.4 Given a meeting is live, the pencil is disabled whatever is chosen.
- R1.5 Given Zoom credentials are missing, the pencil is not shown (as today).

### R2. Loading the current value

- R2.1 Opening the sheet reads the room with GET before the choice is usable.
  While it runs the sheet shows a spinner and "Loading" and the choice is
  disabled.
- R2.2 The value is `settings.waiting_room` (a Bool). A missing key reads as
  off.
- R2.3 Given the read fails, the sheet shows the error sentence, keeps the
  choice disabled and Save disabled. A missing-scope failure names the scope
  and points at Zoom setup, like the existing personal-room read failure.

### R3. The choice

- R3.1 One control in the scheduled sheet's style (`GreenroomSegmented`,
  "Come straight in" / "Wait for me to let them in") under "When people join".
- R3.2 Under it, the same two lines as the scheduled sheet: "No waiting room.
  Anyone with the link joins at once." and "Zoom's waiting room is on. You
  admit each person from Participants."
- R3.3 There is no name, time, repeat, passcode or delete control.

### R4. Saving

- R4.1 The PATCH body is exactly `{"settings": {"waiting_room": <Bool>}}`. No
  other key is sent, so no other setting changes and no passcode is touched.
- R4.2 The call goes through both routes (`ZoomRESTAccess.signedIn` and
  `.ownApps`) the same way.
- R4.3 After the PATCH answers, the room is read again. The outcome is:
  - `saved`: the read-back `waiting_room` equals what was asked.
  - `keptOnNeedsPasscode`: off was asked, Zoom still says on, and the room has
    no passcode and "only authenticated users" is off.
  - `keptAsWas`: any other case where the read-back differs from what was asked.
- R4.4 `saved` closes the sheet and logs a line. The two kept outcomes keep the
  sheet open, set the switch back to what Zoom now says, and show one sentence:
  - keptOnNeedsPasscode: "Zoom kept the waiting room on: a room with no
    waiting room needs a passcode. Add one in Zoom (Personal Room settings),
    then try again."
  - keptAsWas: "Zoom kept this setting as it was. Your Zoom account may lock
    it; check with your Zoom admin."
- R4.5 If the read-back itself fails after a good PATCH, the sheet says it
  could not confirm the change (it does not claim success).
- R4.6 A failed PATCH shows Zoom's plain message in the sheet (the update scope
  is named when it is missing).

### R5. Words and safety

- R5.1 Words say "the meeting" or "everyone", never "class".
- R5.2 Greenroom never adds, changes or shows a passcode.
- R5.3 Scheduled-meeting editing is unchanged.

## Reading Zoom's answer

From `GET /meetings/{id}` (keys already parsed elsewhere in the app, plus two
from Zoom's reference):

| Meaning | Key |
| --- | --- |
| Waiting room | `settings.waiting_room` (Bool) |
| Passcode present | top-level `password` is a non-empty string (the app already reads this key on create), or `settings.passcode`; also `encrypted_password` |
| Only authenticated users | `settings.meeting_authentication` (Bool) |

When unsure, the generic "kept as it was" sentence is used.

## Phases

| Phase | Delivers | Status | Commit |
| --- | --- | --- | --- |
| P1 | Spec | built | this commit |
| P2 | Pure rules and tests: R1, R2.2, R4.1, R4.3, R4.4, Reading table | built | see git log |
| P3 | REST on both routes, coordinator, sheet, pencil: R1 to R5 | built | see git log |
| P4 | Check with a real Zoom account: waiting room on and off, a room with and without a passcode, an admin-locked setting | planned | |

All requirements are "built" at most until P4 is checked live.
