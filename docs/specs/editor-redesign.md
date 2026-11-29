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
| P1 | Lane timeline: voices, music and video on one clock; voices collapsed to one lane by default (owner amendment 2026-11-29) | R15 to R17 | planned |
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

## Later (planned, from the owner amendment of 2026-11-29)

**R15. Voices are one lane by default.** The lane reads "Voices, N people" with
one combined waveform and a disclosure arrow. Opened, it shows one lane per
person. Open or closed is kept per take.

**R16. A summary when closed.** A closed Voices lane says what is not default
("2 muted, Priya solo").

**R17. Many people scroll alone.** Opened with many people, the voices area has
its own capped height and scrolls, so Video, Screen, Camera and Music stay visible.
