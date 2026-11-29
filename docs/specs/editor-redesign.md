# Editor redesign

The owner approved the redesign of the editor on 2026-11-29. The design, the
critique and the mockups are kept outside the repo (`.context/editor-design/`:
`design.md`, `critique.md`, `mockups/`). This spec holds what gets built, one
phase at a time. Words: "the meeting" and "everyone", never "class". No em
dashes in UI text.

## Phases

| Phase | Delivers | Requirements | Status |
| --- | --- | --- | --- |
| P0 | Undo on the keyboard, music and voice changes in undo, a block under the picture that takes its natural height, no clicks-and-keys card for meeting takes, and the Watch page's one "Takes and clips" list with renaming | R1 to R14 | built, tests green, not checked live (see Status of P0) |
| P1 | Lane timeline: voices, music and video on one clock; voices collapsed to one lane by default (owner amendment 2026-11-29) | R15 to R30 | built, tests green, rendered off screen, not checked live (see Status of P1) |
| P2 | Inspector by selection and the new page layout | | planned |
| P3 | Keys: split, J/K/L, X, arrows between edits, shortcut sheet, Save sheet "For" | | planned |
| P4 | Stage 3 data and range edits | | planned |
| P5 | Direct manipulation of the camera and blur in the viewer | | planned |
| P6 | Takes and clips inside the editor (take switcher, "Add a take..." with the session's takes first) | | planned |

Requirements for P2 to P6 are written when each phase starts.

## P0: undo, room, and the Watch list

### Undo

**R1. The keyboard undoes edits.** In Edit mode, with the editor page in front:
- Command-Z undoes the last edit and Shift-Command-Z redoes it, the same as the toolbar's Undo and Redo.
- When a text field or text view has the keyboard (the transcript editor, a name field, the export name), the key is left to it.
- When a sheet is up, the key is left alone.
- Outside Edit mode the key does nothing here.

**R2. Music and voices are in undo.** One undo step restores:
- the background music (file, start, slice, fades, repeat, volume, placement);
- every voice's Mute, Solo and volume, and the "use separate voices" switch.

Given a voice was muted, when Undo, then it is not muted, the saved
`editor-mix.json` says so, and the playing mix follows. Redo reverses it.
A drag or a slider pushes one step at its start, not one per tick.

### The block under the picture

**R3. Natural height.** In Edit mode the block under the picture is as tall as
its content, never taller than 40% of the page's height and never shorter than
150 pt (it was a fixed 250 pt). Voices, Layers and Music are drawn in the block,
not hidden in an inner scroll. When the content is taller than the cap, the
block scrolls as a whole.

**R4. A divider sets it by hand.** A drag handle sits between the picture and
the block. Dragging it up makes the block taller, down shorter, within 150 pt
and the 40% cap (and what the picture still needs: at least 120 pt). The
chosen height is kept on this Mac (`editorBlockHeight`). Double-clicking the
handle goes back to the natural height. The handle can be used from the
keyboard (arrow keys while it has focus) and has an accessibility value.

**R5. Watch mode is unchanged.** The block in Watch mode stays 60 pt.

### Clicks and keys

**R6. No card where it does not apply.** The "Only screen recordings have clicks
and keys" note is not shown for a take with no recorded clicks or keys, which
is every meeting take. When a screen recording has events, the three switches
show as today.

### The Watch page's one list

**R7. One list.** The Watch page's side panel has one tab, "Takes and clips",
in place of Takes and Clips. It shows when the session has more than one
video: two or more takes, or any clip.

**R8. Order and nesting.**
- Takes are in time order (when they were recorded).
- Under a take, in time order, are the clips made from its marks.
- A take saved from the editor sits right after its source take and that take's clips.
- A clip with no take (cut from the clip buffer), and an edit whose source is
  gone, stand on their own among the takes, by their time.

**R9. Which take a clip belongs to.** A clip file belongs to the first take, in
time order, whose marks export to that file name
(`SessionClipExporter.exportURL(for:from:)`). A clip file no take claims has no take.

**R10. Same actions, one place.** Each row can: play (a click), rename, show in
Finder, move to the Trash (with the existing question), and for a take with
marks, export its marked clips. They are in the row's context menu. The row
playing is marked. Up and Down arrows move the selection and play it; Return
renames the selected row.

**R11. Rename in place.** Every take and every clip can be renamed: double-click
the name, press Return on the selected row, or "Rename..." in the context
menu. Return saves, Esc cancels, losing focus saves.
- The name is trimmed, line breaks become spaces, and it is cut at 80 characters.
- An empty name goes back to the default ("Take 1", "Clip · 12:34").
- Two rows may share a name.

**R12. Where names live.** A name is kept in the session folder's
`session.json` (`names`, file name to name). No file is renamed on disk, so
voices, layers, chat and marks stay in step by never moving. Deleting a take
removes its name.

**R13. Names show in the places a take or clip is named.** The list, the
header's meta line (the playing take's typed name, after the kind) and the
editor's default save name ("<name> (edited)") use the same name. The editor's
join list still shows the session's own names (it is rebuilt in P6).

**R14. Words and looks.** The list uses `RailCardStyle`, Brand tokens, monospaced digits
for lengths, and no em dashes. It is checked off screen, light and dark, with
a rename state (`scripts/render/editor-p0.sh`).

### Status of P0

Built with tests (`EditUndoRulesTests`, `TakesAndClipsRulesTests`,
`SessionDetailRulesTests`): R1 (key), R2, R3 (rules and layout), R4, R6, R7 to
R13. Rendered off screen: the list, light and dark, with a rename state
(`scripts/render/editor-p0.sh`). Not checked in the running app: Command-Z in
a real editing session, the divider drag, double-click and Return renaming
(the keys and gestures need a real window). The app saves an edit as its own
new session, so an "edited version listed after its take" appears in the list
only when a session holds one (the rules order it; nothing in P0 writes that link).
R5 (Watch block stays 60 pt) is unchanged code.

## P1: the lane timeline

The timeline is the one place time lives. Under the picture sit a lane header column on
the left and, on one clock, these lanes: Clips, Video, On screen (blur, text, arrows),
Voices and Music. Design: `.context/editor-design/design.md` sections 1, 2, 9, 10 and the
owner amendment of 2026-11-29. Rules: `App/Editor/TimelineLaneRules.swift`
(`Tests/TimelineLaneRulesTests.swift`); drawing and gestures: `TimelineLanesView.swift`.

**R15. Voices are one lane by default.** The Voices lane header reads "Voices", then the head
count, with a disclosure arrow. Its lane draws one combined waveform: per moment the loudest
voice as it is heard (peak times volume, muted adds nothing). Opened, one lane per person
appears under it. The combined lane stays visible open or closed (it is the meeting's mixed
sound). **Open or closed is kept per take** (not globally): `editor-view.json` in the take's
voices folder, default closed, a corrupt file is the default. It is a view setting, not an
edit, so it is not in undo.

**R16. A summary when closed.** Under the name the header says what is not default, in one
line: "2 muted · Priya soloed · Arun −6 dB" (names for one, a count for more; volumes in dB with
a true minus; "N volumes changed" past two). Nothing changed: "Everyone as recorded". With the
separate-voices switch off the lane says "Recording's own sound", is dimmed and cannot open.

**R17. Many people scroll alone.** Opened, the per-person list is at most five lanes tall and
scrolls inside itself. Video, Music and the other lanes never move for the head count.

**R18. One clock.** One `TimelineAxis` (`x(for:)` and `time(at:)`) serves every lane, band,
handle and the one gesture layer; the header column is its origin.

**R19. Lanes and sizes.** Header column 184 pt (140 under 1000 pt of timeline width, names
truncate with the full name on hover). Heights: ruler 24, Clips 20 (only when the take has marks),
Video 56, On screen 20 per row (up to 3, only when it has bars), Voices 28 plus its list,
Music 28, 2 pt gaps. Text inside a bar shows from 70 pt wide. Music is always a lane
("Add music..." when empty). The header column stays on the left while a zoomed timeline scrolls.

**R20. Bands go through every lane.** Removed stretches are red hatch from the ruler to the
bottom of the lanes, labelled "Removed 4:00" when wide enough (colour is never the only signal).
Trimmed-away ends of the video shade every lane. The pick is a green band through every lane. The
playhead too. The speed badge (hare or tortoise and "2×") sits on the Video lane over the stretch it
changes; its body moves it, its ends resize it, a click picks it.

**R21. Gestures.** A press on the ruler scrubs. A press on any lane starts a pick (a click
seeks, or picks the removed stretch under it). Trim handles, joined-clip handles and removed-stretch
edges are caught only on the Video lane, the closest within 12 pt. Edges snap within 6 pt to the
playhead, trims, removed edges, joins and marked clips; holding ⌥ turns snapping off. Clicking a
marked clip on the Clips lane picks its stretch.

**R22. Zoom.** A slider (logarithmic, 1× to 16×), minus and plus, Fit, in the transport row;
⌘= and ⌘- as before. Fit is 1×. Following the playhead while zoomed is as before.

**R23. Voices opened.** One lane per person with the name, M and S in the lane header and the
volume as a number when it is not 100%; a click on the name opens a slider (0 to 200%, reset). Mute
and Solo go through the mix rules, so they never both stay on.

**R24. The two cards are gone.** The Voices and Layers cards under the picture are removed. "Use
separate voices" (with its fallback line) and "Edit from layers" (with its reason line) are in the
side panel's Edits tab. When voices cannot be used, one quiet line says why under the timeline.

**R25. Undo.** Every drag on a lane (trims, removed edges, speed, blur/text/arrow bars, music) goes
through the P0 history, one step per drag (`pushUndo` once at its start; music and voice settings
through their existing coalescing). Voice M, S and volume are the voice mix's own undo (R2).

**R26. Existing behaviour is kept.** Trimming, cuts, speed, blur/text/arrows, joined clips and
their trims, music (move, slice), voice mix, the Remove / Speed / Blur pill over a pick (until P2
replaces it) and the playhead follow all work as before.

**R27. Keyboard and VoiceOver paths.** Everything a drag does has a path without one: trim
handles, speed, on-screen bars and the music clip adjust by 1 s (VoiceOver adjustable action, one
undo step each); a voice header adjusts its volume by 10%, with Mute and Solo as named actions;
the disclosure and M, S are buttons with labels; the zoom slider is labelled with its value.

**R28. Looks.** Tokens only: `Brand.green` fills, `Brand.text` for green words, the red
`EditorTheme.danger` for removed, quinary lane rows, monospaced digits on the ruler. No hardcoded
green. Light and dark are rendered (`scripts/render/editor-p1.sh`).

**R29. Words.** Lane headers are accessibility elements ("Video lane, 2 removed stretches, 1
speed change"; "Voices lane, 8 people" with value "Collapsed. 2 muted"). Each bar is a button
with its times as the value ("26:00 to 30:00"). When a pick ends it is announced: "Picked 13:40 to
16:50, 3 minutes 10 seconds".

**R30. Hit areas.** Bar and handle edges hit 24 pt wide (8 pt drawn), M and S 20 pt (drawn)
inside a 26 pt lane.

### Status of P1

Built with tests (`TimelineLaneRulesTests`): R15 to R23, R29 and R30 as pure rules (axis, zoom,
lane plan and cap, hit decisions, snapping, summary, combined waveform, saved choice, words). Built
and compiling, drawn off screen but not unit tested: the views for R19, R20, R24, R25, R27, R28
(`scripts/render/editor-p1.sh`: collapsed, expanded with 8 people (scrolls), expanded with 4, a
plain take, a narrow page, switch off, and the side switch, light and dark). Not checked in the
running app: every drag and click (the gesture layer needs a real window), the sticky header
column while a zoomed timeline scrolls (it follows the scroll offset by one frame), the voice
list's own scrolling inside the horizontal scroll, VoiceOver, the real cost of drawing the
combined waveform for 60 minutes with 8 voices, and the Clips lane with a real marks file.

Differences from the design: the Screen and Camera lanes are P4; the Clips lane picks a stretch
but "Mark as a clip" is P6; take join rules and chips are P6 (joined clips keep their numbered
segments); the zoom controls sit in the transport row, not a separate strip; Fit has no key yet
(P3); the Remove / Speed / Blur pill still floats above the ruler (P2). A pick's length is announced
and not yet drawn on the ruler.
