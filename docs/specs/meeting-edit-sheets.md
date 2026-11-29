# Meeting edit sheets

Owner feedback on the Personal room sheet and the scheduled-meeting sheet:
"these edit interfaces should be more comprehensive, look better, a few more
controls, and even copy link". On the New sheet: Cancel read as green text, the
two switchers had different widths, there was no way to schedule one meeting at
a date and time, and the name hint used class wording. Both sheets are one
design now. Builds on [personal-room-settings.md](personal-room-settings.md).

## Requirements

### R1. One design

- R1.1 The Personal room sheet, Edit meeting and New scheduled meeting use the
  same component (`MeetingEditContent`): a header, a scrolling body of titled
  sections on rounded cards, and a pinned footer. Width 520pt. The body
  scrolls past 520pt.
- R1.2 Every segmented control in both sheets fills the section width, with
  equal segments.
- R1.3 Cancel is a plain bordered button in primary text. The action (Create or
  Save) is the primary button in `Brand.buttonFill`, dimmed while disabled.
- R1.4 Words say "the meeting" or "everyone", never "class". The name hint is
  "e.g. Weekly team sync".
- R1.5 Each panel opens in a window of its own, centred on Home and kept
  inside the screen, like the setup guide. Home never moves and the panel
  never runs past the Dock. One panel at a time; opening another brings the
  open one forward. Cancel, Esc, the close button and a finished Save close
  it (owner, 2026-11-29, pointing at the setup window).

### R2. Reading Zoom's answer

- R2.1 From GET /meetings/{id}: join link `join_url`, passcode `password` (or
  `settings.passcode`), `settings.waiting_room`, `join_before_host`,
  `mute_upon_entry`, `host_video`, `participant_video`,
  `meeting_authentication`.
- R2.2 A missing setting reads as off, a missing passcode as none. The passcode
  field starts empty.

### R3. Schedule (scheduled sheet only)

- R3.1 Repeats offers Once, Weekly, No fixed time. New starts on No fixed time.
- R3.2 Once has a date, a time and a duration. Create sends type 2 with
  `start_time` (local, no zone suffix), `timezone` and `duration`, as the
  weekly path does. Weekly (type 8) and No fixed time (type 3) are unchanged.
- R3.3 Edit loads a type 2 meeting into Once, type 8 into Weekly, anything
  else into No fixed time.

### R4. Sections and controls

- R4.1 Header: the title and, for an existing meeting, its number with a copy
  button that says "Copied" for 1.5 seconds.
- R4.2 Invite (personal room and Edit, not New): the join link (middle
  truncated, selectable) with "Copy link"; the passcode as dots with a Show /
  Hide button and a copy button; "No passcode" when none. The Show / Hide
  button is a word, not an eye: the eye means "everyone sees it" (VisibilitySymbols).
- R4.3 "When people join": the come straight in / wait choice (same words as
  before); with "Come straight in" only, "Open the meeting before you start"
  (`join_before_host`), captioned "Early arrivals wait until you start." when
  off and "Early arrivals can join and talk before you arrive." when on; with
  the waiting room it folds away (owner, 2026-11-29); then "Mute people when they join"
  (`mute_upon_entry`).
- R4.4 "Video when the meeting starts": "Everyone's video on" (`participant_video`)
  only. There is no "Your video on": Greenroom always sends your picture, and
  sets `host_video` true itself before a start (docs/specs/meeting-video-size.md R6).
- R4.5 Join before host is sent as off whenever the waiting room is on.

### R5. Creating

- R5.1 Create sends today's `waiting_room` and `join_before_host` always
  (join before host false unless set). `mute_upon_entry`, `host_video`,
  `participant_video` and `password` are sent only when the person set them,
  so Zoom's account defaults stand otherwise.

### R6. Saving an edit

- R6.1 PATCH /meetings/{id} carries only what changed against what GET
  returned, on both routes (`ZoomRESTAccess.patchMeeting`). Settings go under
  `settings`, the passcode as top-level `password`. Nothing changed: Save is
  off.
- R6.2 The schedule (topic, type, time) goes whole when any part of it changed
  and is left out otherwise (personal room: never).
- R6.3 After the PATCH the meeting is read again. A setting Zoom did not keep is
  named in one sentence: "Zoom kept 'X' as it was..." or "Zoom kept these as
  they were: X, Y...". The waiting room refused for want of a passcode keeps
  its own sentence. The sheet stays open showing what Zoom now says.
- R6.4 A failed read-back says it could not confirm (never claims success).

### R7. Passcode

- R7.1 The field takes up to 10 characters: letters, numbers and @ - _ *.
  Anything else shows "A passcode is up to 10 letters, numbers or @ - _ *
  only." and Save is off. Empty means keep as is (Edit) or Zoom's default (New).
- R7.2 Given an existing meeting with no passcode and no "only signed-in users",
  when the waiting room is off and no passcode is typed, the sheet shows
  "Zoom needs a passcode or the waiting room. Add a passcode below." under the
  choice and Save is off. New meetings have no such rule.
- R7.3 A passcode is never logged and never sent to analytics.

### R8. Not changed

- R8.1 Delete meeting stays on the Edit sheet, with its confirmation.

## Phases

| Phase | Delivers | Status |
| --- | --- | --- |
| P1 | Pure rules and tests: R2, R3, R4.3 to R4.5, R5, R6.1 to R6.3, R7.1, R7.2 | built |
| P2 | Sheets, REST, coordinator, renders: R1, R4, R6.4, R8 | built |
| P3 | Check with a real Zoom account: a personal room, a Once meeting, passcode set, each toggle read back | planned |

Unconfirmed for a personal room (PMI) until P3: whether Zoom accepts
`join_before_host`, `mute_upon_entry`, `host_video`, `participant_video` and
a new `password` on a PMI through PATCH, and whether GET returns the plain
`password` for it. The read-back names anything Zoom does not keep.
