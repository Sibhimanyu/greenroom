# Side panels: dock in the Meeting window, pop out into a window

Owner request, 2026-12-13: in the Meeting window every panel opens as a side panel; from the Bar they stay floating; every side panel can pop out into a normal, resizable window and come back.

## Terms

**Panel**: Chat, Participants, Studio or Notes. **Side panel**: the Meeting window's right column, one panel at a time (`MeetingSidePanel`). **Floating**: the Bar's form of a panel (the chat window, the People pop-out, the floating Studio, the notes bar). **Popped out**: a panel in a window of its own (`PoppedPanels`). **Bar**: the floating meeting toolbar.

## Requirements

### R1. The Meeting window uses the side panel
- R1.1. Chat, Participants, Studio and Notes buttons, menu items and shortcuts used while the Meeting window is showing open that panel in the side column. Pressed again, they close it.
- R1.2. Notes is a side panel (`.notes`): a note field stamped at the first keystroke, Return saves, and this session's notes listed newest first.
- R1.3. Nothing opens one of these four as a separate window from inside the Meeting window. (A layout's own Chat piece in an arranged session is a placed window, not this, and is unchanged.)
- R1.4. Only one side panel shows at a time. Opening another replaces it.

### R2. The Bar uses floating panels
- R2.1. Opened from the Bar (the Meeting window not showing), Chat is the chat window, Participants the pop-out beside the Bar, Studio the floating panel, Notes the floating notes bar. As before.

### R3. The Pop out button
- R3.1. Every side panel's header has a Pop out button, left of Close. Symbol `rectangle.portrait.and.arrow.right`, tooltip and accessibility label "Pop out".

### R4. A popped-out panel
- R4.1. Pop out moves the panel into its own window and closes the side panel. The window is titled, resizable, movable and miniaturizable, with a minimum size that fits the content (`SidePanelRules.minSize`), and opens on the Meeting window's screen at its right edge (offset when several are open), above it, also over a full-screen Meeting window.
- R4.2. Its frame is remembered for the run: popping out again opens it where it was left, if that is still on a screen.
- R4.3. The panel's state carries over: the chat draft and reply (`ChatComposerState`), the Studio's shot, tiles and choices (the coordinator and `RecordingPanelModel`), the notes draft and list (`SessionNotes`). Chat opens at the newest message.
- R4.4. Studio shot keys (1 to 9, S, Return, Delete) work in the popped-out Studio window under the same conditions as the side panel (it is the key window, no text field focused). The Studio keeps feeding its previews while it is popped out.
- R4.5. A popped-out panel and a different side panel can be open together.
- R4.6. Chat's unread count and Participants' list keep updating while popped out (the chat counts as open; the list is fed by the same tick).
- R4.7. Closing the window just closes it. Notes saves a draft when it closes.

### R5. Opening a popped-out panel
- R5.1. Its button, menu item or shortcut brings the window forward (to the desktop in view). It never opens a second copy, from the Meeting window or the Bar, and never closes someone's window.

### R6. Back to the side
- R6.1. A popped-out window has a "Back to the side" button in its title bar (tooltip and accessibility label the same).
- R6.2. It closes the window and shows the panel in the side column, replacing any other side panel. If the Meeting window is away, it comes back first.

### R7. The Meeting window closes
- R7.1. Popped-out windows stay open.
- R7.2. The side column goes with the window, but what it showed is remembered, and the next time the window opens (and no other panel was chosen, and that panel is not popped out) it shows it again. Nothing in it is lost: chat, Studio and notes state live outside the column.

### R8. The meeting ends
- R8.1. Popped-out Chat, Participants and Studio close.
- R8.2. Notes follows its own save: when the session ends the draft is written to `notes.jsonl`, then the window closes. Notes is never closed without saving.

### R9. Small screens and full screen
- R9.1. A popped-out window is never bigger than its screen's visible area less a margin, never smaller than its minimum, and always placed inside it.

### R10. Notes in a panel and the notes bar
- R10.1. Notes in the side column or a window is the same notes as the floating bar: one is shown at a time. Opening the panel hides the bar; closing the panel leaves Notes closed (the bar does not come back by itself).
- R10.2. The Meeting toolbar's Notes cell, the menu bar item and the Notes shortcut follow R1 and R2 by where the Meeting window is.

### R12. Text size (owner, 2026-12-24)
- R12.1. Chat, Participants, Hands up and Notes: click the panel, then Command-plus makes its text bigger, Command-minus smaller, Command-0 the normal size. Eight steps from 80% to 200%. Rows, buttons, pictures of people and the chat's typing box grow with the text.
- R12.2. Each panel has its own size, the same in the Meeting window's side column and in a window of its own, and it is remembered.
- R12.3. `App/UI/PanelTextSize.swift` (`.panelTextSize(kind)` on a panel's root, `.panelFont` and `.panelFrame` inside it), rules in `PanelTextSizeRules.swift`. The Recording panel, the Stage's Questions card and Cues are not in it.

### R11. Words and look
- R11.1. UI words are "meeting" and "everyone". Popped-out windows use the app's normal window chrome (title bar, Show on my share, frost) and the Meeting window's dark look. Floating surfaces keep `.greenroomGlass`. Colours are tokens.

## Pure rules and tests

`SidePanelRules` (`App/UI/PoppedPanels/SidePanelRules.swift`): `open`, `toggle`, `popOut`, `docked`, `windowClosed`, `windowReopened`, `closesWhenMeetingEnds`, `notesBarShows`, `title`, `windowTitle`, `defaultSize`, `minSize`, `popOutFrame`. Tests: `SidePanelRulesTests`, `MeetingWindowLayoutTests.testSidePanelParts`.

## Not tried live

The windows, the title-bar button, keyboard focus in the popped-out Studio, a full-screen Meeting window and the Bar hand-over have been built and unit-tested for their decisions only.
