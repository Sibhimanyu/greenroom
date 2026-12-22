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
| P6 | Takes and clips inside the editor (take switcher, "Add a take..." with the session's takes first, join chips, per-take lanes, the Clips row, the edited save's link back to its take) | R77 to R90 | built, tests green, rendered off screen, not checked live (see Status of P6) |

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


## P2: the page and the inspector

The Edit page fills the screen: a viewer top left (with the mark pill over it and a transport under it), an
inspector on the right, the lane timeline across the full width. What is selected decides what the inspector
shows. It replaces "Your edits", the Effects popover, the floating Remove / Speed / Blur pill and both music
popovers. Design: `.context/editor-design/design.md` sections 1, 3, 4, 9, 10 and the owner's full-screen report
of 2026-11-29 (a 350 pt hole beside a 850 pt column). Rules: `App/Editor/EditorPageRules.swift`
(`Tests/EditorPageRulesTests.swift`) and `App/Editor/InspectorRules.swift` (`Tests/InspectorRulesTests.swift`);
views: `EditorPage.swift`, `EditorInspector.swift`.

**R31. A fluid page, no gap.** The viewer column is the page width minus 16 padding each side, minus the
inspector and a 16 gap. Nothing has a fixed maximum width: at 1512, 1920 and 2560 wide the gap between the viewer
column and the inspector is the 16 gap (never over 24). The black viewer panel fills its column; the picture
(16:9 or the take's own shape) is the largest that fits and sits centred in it, so surplus width is black
viewer, not a hole.

**R32. The timeline spans the full width.** Under the viewer and inspector, from the left padding to the right
padding. Its height is its natural height (measured), at least 150 and at most 40% of the page, set by the
divider by hand when dragged (kept per Mac, double click resets), and never so tall that the viewer falls under 120.
Past the cap the lanes scroll.

**R33. The inspector's width.** 320 from 1400 wide, 280 from 1100, and under 1100 it floats over the viewer
column (the side-panel toggle shows and hides it). Under 960 the page is the stacked, scrolling layout built from
the same parts. The inspector's height is the viewer's plus transport.

**R34. What is selected decides the inspector.** Nothing (This video), a picked stretch, a removed stretch, a
speed change, a blur, text or arrow, the music, a voice, a joined video. A clicked object wins over a picked
stretch. The title is the subject; the mono subtitle is its times or length. Clicking the music clip or a voice's
name selects it.

**R35. A picked stretch lists what can be done to it,** grouped by what it touches. The whole video: Remove (⌫),
Speed (the dial, inline, with Apply and Whole video). On the picture: Blur (B), Add text, Add an arrow (each arms a
box to drag). Esc lets go. Nothing the pill and the Effects popover did is lost. The pick's times and length are
also drawn on the ruler.

**R36. Nothing selected is "This video".** A list of the edits, each row one click to select it (trim, removed
stretches, speed, marks on the picture, crop, music, joined videos; trim and crop have a reset); or, when nothing is
edited, the four hints. Sound: "Use separate voices" with its line (or "No separate voices: the meeting's own sound
is used."). Picture: "Edit from layers" with its reason line, and, only for a recording that has recorded events,
Click ripples, Keystrokes and Auto zoom. A footer is pinned: Original, Saves as, "Saving makes a new recording.
This one stays as it is." An Edits / Transcript switch keeps the transcript reachable.

**R37. Times are fields.** A removed stretch, a speed change and a blur, text or arrow show Starts and Ends as
fields ("13:40", "1:02:09", seconds); Return or leaving the field applies it, a bad time puts the old one back, the
other end gives way to keep the minimum length; each commit is one undo step.

**R38. The settings pages.** Removed stretch: times, Put it back. Speed: the dial (0.25 to 8, one undo step per
drag), times, For the whole video, Remove speed (red). Blur: what it covers, times, Delete (red). Text: the words,
colour, times. Arrow: colour, times. Music: which part, fade, repeat, volume, where it starts, Take the music out
(red). Voice: Mute, Solo, volume 0 to 200% with reset, Only this person. Joined video: length, move earlier or
later, take it out (red). Destructive actions are red and last.

**R39. The mark pill.** On the viewer, top left, glass, always dark: Select, Blur, Text, Arrow, a divider, Crop. The
active tool is filled (Crop while cropping, the armed mark while a box waits, else Select). Crop's overlay and the
placement overlays are as before.

**R40. The transport.** Under the viewer: back 5 s, play, forward 5 s, the time, "Saves as" when edited, then
Remove (or Put back for a picked removed stretch), Speed (picks 10 s from the playhead when nothing is picked, then
opens the dial), Add music... (or Music: its page), Add a take... (the join list), and the zoom controls. Under 960
pt of column the words drop to icons with their keys. The tool row, its Trim menu (the ends and [ ] stay) and the
audio chip are gone.

**R41. Undo.** Every inspector edit goes through the P0 history: one step per commit (times, delete, remove),
one per burst for sliders and typing (the same coalescing as the music and the voice mix).

**R42. Looks and words.** Tokens only (`Brand.green`, `Brand.buttonFill` behind white words, `Brand.text` for green
words, `EditorTheme.danger`); eyebrows are `EditorPanelHeader`; times in monospaced digits; no em dashes. Rendered
off screen, light and dark (`scripts/render/editor-p2.sh`).

### Status of P2

Built with tests (`EditorPageRulesTests`, `InspectorRulesTests`): R31 to R33 (layout at 1180, 1512, 1920, 2560,
gap at most 24, full-width timeline, heights, fold), R34 to R36, R39, R40 (labels rule) and R37 (time parsing) as
pure rules. Built and compiling, drawn off screen but not unit tested: every inspector page and the page itself
(`scripts/render/editor-p2.sh`: nothing selected, a range, a blur, the music at 1512 and 1180 light and dark; a
voice, a removed stretch, a speed change, the speed dial open; 1920 and 2560 wide). Not checked in the running app:
clicking the music clip or a voice name, typing in the time fields, the divider drag, the toolbar title (it moved
into the toolbar's navigation slot), the floating inspector under 1100, the narrow stacked layout, glass on the mark
pill (the render has no glass), real playback in the viewer, and Esc and Delete with the inspector open.

Differences from the design: the camera group, Mark as a clip and the Take page are P4 and P6 (absent); the
transport has no Split (B), P3; the viewer's black panel fills its column instead of leaving a margin, so no width is
wasted; the Edits / Transcript switch sits at the top of the inspector (the design has no home for the transcript);
"Add a take..." still opens today's join list (P6 reshapes it); the inspector has no Save sheet change (P3). The old
`SessionDetailRules.editBlock*` rules stay with their P0 tests though the page now uses `EditorPageRules`.


## P3: keys and the Save sheet

Design: `.context/editor-design/design.md` sections 7 and 8, row P3. Rules: `App/Editor/EditorKeyRules.swift`
(`Tests/EditorKeyRulesTests.swift`) and `App/Editor/SaveSheetRules.swift` (`Tests/SaveSheetRulesTests.swift`,
`Tests/ExportScalerTests.swift`); views: `EditorView.swift` (`EditorKeyMonitor`, `ExportOptionsSheet`),
`EditorShortcutSheet.swift`.

**R43. The keys.** B splits at the playhead; Shift-B arms the blur box (B was Blur); X picks the piece under the
playhead; H hides the camera (bound, does nothing until P4); J, K, L; Up and Down; Shift-Z fits the timeline; Left and
Right step 5 s, Shift 1 s, Option one frame; I, O, [, ], Space and Delete as before. Every edit a key makes (split,
remove, trim, undo) goes through the undo history.

**R44. Command keys.** Command-Z and Shift-Command-Z, Command-= and Command-- as before; Command-S opens the Save
sheet when there is something to save, the same as the toolbar's Save. Nothing else in the main window uses
Command-S (the sidebar key is Control-Command-S, which the editor leaves alone). No key is bound twice.

**R45. Esc.** Esc lets go of the selection, a pending box or the crop; with none of those it does nothing. It never
leaves the page: Back is the button and Command-[.

**R46. The shortcut sheet.** ? (or Shift-/) or the transport's keyboard button opens a sheet listing every key, from
the same table the tests read. Esc or Return closes it.

**R47. When keys are ignored.** While a text field has the keyboard, while a sheet is up, when no video is loaded or
the editor is not showing. Control makes another key; Option too, except on the arrows.

**R48. J, K, L.** L plays forward and doubles on each press up to 4x (it multiplies a speed change); J does the same
backwards; K stops. When the item cannot play in reverse (`canPlayReverse` false), J stops and steps back 5 s.
Reverse playback stops at the start and does not skip removed stretches.

**R49. Up and Down.** The playhead goes to the previous or next edit point: split, removed stretch edge, speed
change edge, mark on the picture edge, join, trimmed end, marked clip edge. Points within 0.05 s count once.

**R50. Split and X.** A split is a mark on the Video lane (white rule), kept in timeline time, in undo, not an edit
that changes the saved video. It cannot go in a trimmed-away stretch, within 0.2 s of a stretch's end (a join) or of
another split. X picks the piece between the splits and the stretch's ends, and Delete removes it. The lane's
accessibility label counts the splits.

**R51. The Save sheet's "For".** Sharing (default: up to 1080p, H.264), Best quality (the recorded size, H.264), Small
file (up to 720p, HEVC), as a segmented choice. "Format and size" is a disclosure holding the format (MP4 (H.264), MP4
(HEVC, smaller), MOV) and size (Recorded size, 1080p, 720p); a hand-made combination leaves the choice unselected.

**R52. Words.** "Save the edited video", Length, Name (default "<title> (edited)"), "It becomes a new recording next
to this one. This one stays as it is.", and under the choice what it gives and "About 1.1 GB". No em dashes. Return
saves, Esc cancels.

**R53. The choice is real.** The shorter side of the saved picture is brought down to the limit, never up, both sides
even (`SaveSizing.outputSize`); frames are scaled on the way to the hardware writer (`FrameScaler`). The encoder's
bitrate is `SaveSizing.bitrate`: 0.8 bits per pixel with a 3 Mbit/s floor for H.264, 60% of that with a 1.5 Mbit/s floor
for HEVC.

**R54. The estimate.** Bitrate plus 128 kbit/s audio, over the saved length, in plain words. It replaces the old
`AVAssetExportSession` estimate, which described a different encoder.

### Status of P3

Built with tests: R43 to R45, R47 to R50 (key mapping, shuttle, edit points, split and piece rules), R46 (the table
names every key, no duplicates), R51 to R54 (choices, size, bitrate, estimate, words), and the frame scaler on a real
pixel buffer. Drawn off screen, not unit tested: the shortcut sheet, the Save sheet in every state and the page with
splits (`scripts/render/editor-p3.sh`, light and dark).

Not checked in the running app: any key press (the monitor needs a real window), J / K / L on a real long-GOP take
(reverse, and `canPlayReverse` false), Up and Down against a real marks file, Command-S through the real menu
(Heresay's menu commands were not read for a clash), the sheets inside a real window (Return and Esc, the
disclosure), a real save at 1080p and 720p (scaling, bitrate, HEVC, with crop, effects and layers), and VoiceOver on
the new controls.

Differences from the design: clicking between two splits does not pick the piece (X does; the lane has one click
action for all lanes); H does nothing (as planned); Option-Left/Right is one frame (the accessibility text's
Option-arrow clip move is not built); Small file says "up to 720p" and HEVC uses a lower bitrate rather than a fixed
size target; the segmented control is the app's one control, shorter than the mock; the old three-way "Original /
1080p / 720p" is now "Recorded size / 1080p / 720p" and now really changes the file (before, only the estimate did).


## P4: layer edits in the lanes and the inspector

Design: `.context/editor-design/design.md` sections 2, 3, 5, 9, row P4. The engine is `docs/specs/editor-layers.md` R10 to
R17 (`LayerEdits.swift`, not changed). Rules: `App/Editor/LayerEditUIRules.swift` (`Tests/LayerEditUIRulesTests.swift`);
editor state `App/Editor/EditorLayerEdits.swift`; views `EditorLayerEditViews.swift`, `TimelineLanesView.swift`,
`EditorInspector.swift`. Off-screen render: `scripts/render/editor-p4.sh`.

**R55. Two clocks.** The lanes, cuts and picks are in timeline time; a layer edit is in recording time. For the take they
differ by the MP4's first picture time (`EditorLayers.videoStart`). A stretch is cut to the take; a stretch wholly in a
joined video has no recording time and cannot take a layer edit. An edit is never shorter than 0.15 s.

**R56. Access.** `LayerAccess`: no layers, not usable (the one `LayerSourceRules` line), or usable with Edit from layers
on or off. The Screen and Camera lanes show only when usable and on. A take that has saved layer edits opens with the
switch on (the engine's R2.1 default stays off for takes without edits). Using any layer action while it is off turns it on
(the first layer edit needs it).

**R57. Actions on a picked stretch.** Under "The screen": Blur part of the screen. Under "The camera": Hide the camera (H),
Change the shape (Circle, Rounded, Square, Cutout, Presenter: every shape the engine draws) and Camera background
(Original, Blur, Picture with a menu of the bundled pictures). Each makes one `LayerEdit` for the stretch and selects its
block. An action the take cannot do is shown disabled with the reason: no layers or unusable layers (the line), a stretch
in a joined video, or "This take had no person cut-out here." for Cutout, Presenter, a Blur or Picture background over a
stretch with no mask (`LayerEditSupport.unavailableSpans`). A stretch with a mask only in part stays enabled and says how
many seconds stay as recorded.

**R58. Blur on the screen.** Its box is drawn with today's placement overlay (a new `pendingLayerBlur` flag decides that
the box goes to the screen layer, not to the finished picture). The region is stored as fractions of the picture as the
viewer sees it; the engine maps it onto the screen plate (R14), so the camera stays sharp. Strength Soft, Strong (the
default) or Solid (0.35, 0.7, 1). Shift-B starts it when the layers can be edited (on or off), else part of the picture as
before; the mark pill's Blur follows the same rule. "Draw the box again" on its page replaces the region.

**R59. The lanes.** Screen (blur, zoom) and Camera (hide, shape, background, placement) sit under the video. A block is
at least 10 pt wide, shows its label from 70 pt, can be moved by its body and resized by its ends (one undo step per
drag, 6 pt snapping is the notes lane's, not added), overlapping blocks get their own row (up to three). Faint ticks on the
Camera lane mark where the recording itself changed the look. Edits written by the engine's kinds the UI has no controls
for (placement, zoom) show as blocks too, with a page that says so and can delete them.

**R60. A block's words.** Label ("Hidden", the shape's name, "Blurred background", "Blur", "Moved", "Zoom"), value its
times, plus "off", "removed from the video" and "partly not possible" when true. A block whose range is partly without a
mask carries a warning icon; one wholly cut out of the video (removed stretch or trimmed away) is drawn faint.

**R61. Cut away.** A block with no kept stretch under it says "This stretch is removed from the video, so it shows
nothing." It stays in the list for undo and a later put-back (engine R16.1).

**R62. Accessibility.** Lane headers say "Camera lane, 3 edits, 1 hidden stretch"; each block is a button with its times
as the value; the move is reachable by the adjustable action (1 s) and the inspector's time fields.

**R63. Overlap.** Of two overlapping enabled edits of one kind (blurs excepted) the later in the list shows, and the
inspector page of either says which.

**R64. When there are no lanes.** One quiet line under the timeline: no layers ("No screen and camera layers with this
take, so the picture is edited as recorded."), the unusable line, or, when usable but off, a hint to pick a stretch.

**R65. A block's page.** The inspector shows the title of its kind, the times (editable fields, one undo step each), its
settings (the shape tiles, the background choice, the strength, "Draw the box again") and Delete (also Delete key).

**R66. Undo and saving.** `LayerEditSet` is a value in the undo `Snapshot`; each change is one step (a slider or tile
burst coalesces). Every change is saved through `LayerEditStore` as `layers-edit.json`, which `EditorLayers.setEdits` does.
An enabled edit counts as an unsaved edit, so Save lights up.

### Status of P4

Built with tests (28 in `LayerEditUIRulesTests`): R55 (clocks, cut to the take, clamp), R56 (access), R57 (every action,
reasons, partial note, edits made), R58 (blur level, Shift-B target), R59 (lane plan, lane of each kind, recorded ticks),
R60 (blocks, labels, partial), R61 (cut away), R62 (lane words, rows), R63 (overlap), R64 (lines), R65 (subject and
title). Drawn off screen, not unit tested: the Screen and Camera lanes with a hide-camera block, a blur, a shape and a
background, the picked-stretch inspector (enabled and with Cutout off), a selected hide, blur and partial shape page, the
no-layers, unusable and layers-off explanations, light and dark (`scripts/render/editor-p4.sh`; the layer state is staged
with `EditorLayers.stageForRender`, the picture is a staged stand-in).

Engine check on a real rendered frame: `scripts/rebuild-layers.sh` on its synthetic test take (real encoders) lays the
sample edit set over it. The hide-camera frame (18 s) has no camera and the screen fills the picture; the blur frames (2.5,
3.5, 6 s) have the screen blurred and the camera sharp over it; frames no edit reaches are identical to the plain rebuild.
That tool uses the engine's `LayerEditSet.sample`, not edits made by the editor's controls.

Not checked in the running app: any click on the lanes or the inspector, a drag of a block, Shift-B and H as key presses,
the placement overlay drawing a screen blur, the preview rebuild when the first layer edit turns Edit from layers on, undo
and redo with the preview, a real take's mask and Cutout availability, a saved video with a layer edit, and VoiceOver.

Differences from the design: the blur box has no handles on the picture (P5): "Draw the box again" replaces it; no
"Go to the next one" or camera Place/Size/Glide page (P5); no eye toggle on the lane headers; a blur box drawn while a crop
is on is stored against the uncropped picture only if the overlay reports it so (not verified); the editor decides cut-away
from the removed stretches and trims, not from the engine's `LayerTimeMap`; saving the edit file happens on every drag
step (a small atomic write).

## P5: the camera and blur boxes moved in the viewer

Design: `.context/editor-design/design.md` sections 4, 5, 7, 10, row P5; mockups m3 and m4. Engine: `docs/specs/editor-layers.md`
(placement with keyframes, `NormRect`, `LayerOverrides.resolve`). Rules: `App/Editor/ViewerDirectRules.swift`
(`Tests/ViewerDirectRulesTests.swift`); editor state `App/Editor/EditorViewerDirect.swift`; views
`App/Editor/EditorViewerDirectViews.swift`. Off-screen render: `scripts/render/editor-p5.sh`.

**R67. One map from viewer to canvas.** `ViewerSpace` places the picture centred in the viewer, letterboxed or
pillarboxed, and maps viewer points to canvas fractions and back at any viewer size. With a crop on, the viewer shows only
the kept part and a point or box maps back to the whole canvas. An empty viewer maps nothing.

**R68. The camera box.** The viewer knows the camera's box, bounds and aspect from the resolved scene at the playhead.
Moving keeps it inside the screen; resizing keeps its aspect and the opposite corner and stops at the shape's limits and
the screen's edge. A Cutout is sized by its height with its bottom pinned. Presenter and the full-frame head are not
draggable.

**R69. Snapping.** The layout's spots are its four corners inset by its margins. Within 12 pt a drag snaps to a spot
and shows guides; one axis can snap to a margin alone; beyond 12 pt nothing snaps; Option turns snapping off. A Cutout
snaps to the bottom corners by side only.

**R70. A change at the playhead.** Letting go makes a camera change at the playhead: Jump is one keyframe, Glide two
(old box to new over its duration, smooth in between). A change lasts until the next one or the end of the take. Jump or
Glide and the duration (clamped) are set on its page. Removing a change lets the previous one run on. Other edits stay
untouched and in order; the file round-trips.

**R71. Near an existing change.** A drag at a playhead close to an existing change replaces that change's box instead of
adding one.

**R72. Lane and inspector.** A camera change is a diamond on the Camera lane, not a block, with words for the lane and
the inspector ("Camera moved, At 20:00, Glide 0.8 s"). Its page has Place tiles on the layout's spots, a Size slider that
resizes about the centre inside the screen, Jump or Glide with Takes, and Remove this change.

**R73. The blur box.** A selected screen blur shows its box in the viewer with eight handles. It moves and resizes,
each handle moving only its own edges; it cannot flip or leave the canvas; a drag in a cropped viewer lands in canvas
fractions.

**R74. Nudging.** With the viewer focused, the arrow keys move a selected camera or blur box 1 pt, Shift 10 pt, stopping
at the bounds; a Cutout does not move vertically. Esc lets go.

**R75. Words for a place.** A camera position is named by thirds ("top left", "middle right") for the size label and
VoiceOver; the camera and the blur box are adjustable elements with their position and size as values.

**R76. The mark pill stays legible.** Over a light picture the viewer's mark pill (Select, Blur, Text, Arrow, Crop) keeps a
dark tint under its glass so its white labels read.

Every drag, nudge and page change is one undo step.

### Status of P5

Built with tests (`ViewerDirectRulesTests`, plus nudging in `EditorKeyRulesTests`): R67 to R75. Drawn off screen, light and
dark (`scripts/render/editor-p5.sh`): a camera change with Glide and with Jump and its diamonds on the Camera lane, a blur
box with its handles, the mark pill over a white slide, a camera and a blur on a cropped picture. The "camera mid-drag"
render shows the staged camera but no snap guides (the staged drag is not reaching the box in the render); the guides are
covered by R69's tests only.

Not checked: any drag, resize, nudge or Option-drag in the running app; Glide smoothness in the real preview and in a saved
video (the rules test the in-between boxes; the engine frame tool was not run with a Glide edit); the camera's hit area over
a real layers rebuild at full-screen size; the mark pill covering the top-left of the picture, where a camera placed there
sits under it (move the camera from the inspector's Place tiles if the pill is in the way); VoiceOver.

## P6: takes and clips inside the editor

Design: `.context/editor-design/design.md` section 6 (Takes and clips), section 8, row P6; mockups m9 and m10. Rules:
`App/Editor/TakeJoinRules.swift` (`Tests/TakeJoinRulesTests.swift`) and `EditSource` / `EditedVersions` in
`App/UI/TakesAndClipsRules.swift` (`Tests/TakesAndClipsRulesTests.swift`); glue `App/Editor/EditorTakes.swift`; views
`App/Editor/EditorTakesViews.swift`. Off-screen render: `scripts/render/editor-p6.sh`.

**R77. The line under the title.** While editing, the toolbar's line under the session's title says which take is open
and how long the timeline is: "Take 1 · 48:50" for a session of one take, "Take 1 of 2 · 48:50" with more
("Warm-up, 1 of 2" for a typed name), "Take 1 and Take 2 · 55:02" with one take joined, "Take 1 and 2 more" with more.

**R78. The take switcher.** With more than one take the line is a button; it opens, below it, the session's takes in time
order with their names, time and length, the open one ticked. Picking the open take does nothing; picking another opens it
at once when there are no edits, else asks "Edit another take?" (Keep Editing, Discard and Switch, Save...), as Back does.
Watch follows to the take being edited.

**R79. Add a take.** The transport's "Add a take..." lists this session's takes and clips first, in the Watch page's order
and with its names (clips under their take), then other recordings newest first (a file of this session is listed once),
then "Browse files...". The take being edited reads "Editing" and joined ones "In this edit"; neither can be picked again.

**R80. Add all takes in order.** With two or more of this session's other takes not yet joined, "Add all takes in order"
heads the list and joins them in the order they were recorded, as one undo step.

**R81. Join chips.** Each joined take is a chip on the Clips row ("Take 2 · 10:34 AM", its typed name when it has one),
ending at its join point, never wider than the piece before it, with a 3 pt rule through every lane. A click selects it: the
inspector's page is titled with its name, says "10:34 AM · 6:12 · after Take 1", and lists "In this edit".

**R82. Order and taking out.** A join moves a place earlier or later from its chip's menu or its page, or by dragging rows of
"In this edit". The edited take is first and never moves; nothing moves above it. "Take out of this edit" (chip menu, page,
or Delete with it selected) removes it from the edit and never deletes the file. Each is one undo step.

**R83. Layers per take.** Over a joined take the Screen and Camera lanes are hatched; the Screen lane says "No layers" (it
saved none) or "As recorded" (it saved layers, which a join does not rebuild). The joined take plays its picture as recorded.
Layer edits and camera changes belong to the edited take: they are drawn and kept only inside its stretch and stop at the join.

**R84. Voices per take.** Over a joined take the Voices lane shows one "Meeting sound" stretch (its own mixed sound, outside
the voice mix) and each person's lane is hatched, empty. Mute, Solo and volume act on the edited take's voices only. The
joined take's page says in plain words whether it has layers and voices.

**R85. The Clips row across takes.** Every piece's marked clips (`<take>.clips.json`) sit on the Clips row at their place,
cut to their take, named by their clip file's typed name, else "Clip · 2:10".

**R86. A marked clip's page.** Clicking a marked clip picks its stretch and shows its page: "Save as its own video" (the
existing lossless exporter, next to the take; "Show in Finder" once saved) and "Remove this stretch".

**R87. Mark as a clip.** A picked stretch's page offers "Mark as a clip" when the stretch is at least a second, inside one
piece, and that piece is a take; otherwise it says why ("It runs over a join: pick inside one take."). It writes a mark to
that take's `<take>.clips.json`, dated as the hotkey's marks are (the take's start plus the mark's end). It is a note on the
take, not part of undo.

**R88. The edited save's link.** Saving an edit writes the source take's identity into the new session's `session.json`
(`editedFrom`: the source folder's name and the take's file name) when the take sits in a session folder. The source
session's Watch list shows that edit right after its take and its clips ("Take 1, edited", "Saved 11:20 AM", scissors);
picking it opens the edit's own session. An edit whose take is gone stands on its own.

**R89. Names.** The switcher, the Add a take list, the chips, the joined take's page and the Clips row use the names typed
on the Watch page (`session.json` `names`), the same defaults ("Take 2") and the same order.

**R90. Undo.** Joining, Add all, moving, dragging, taking out and the joins' trims each go through the P0 history as one
step. Switching takes clears the history with the edits (after the question). Mark as a clip and Save as its own video are
not edits and are not undone.

### Status of P6

Built with tests (31 new: `TakeJoinRulesTests` 25 + 2 inspector, `TakesAndClipsRulesTests` 4): R77, R78 (rows and the
ask/switch decision), R79, R80, R81 (labels, page line), R82 (move and drag rules), R83 and R84 (stretches, labels, words),
R85, R86 (subject and words), R87 (check, reasons, date), R88 (the link, its JSON, the list order). R89 and R90 follow from
the code (names come from the same `TakesAndClips.rows`; every join change calls `pushUndo` once) and are not unit tested.

Drawn off screen, light and dark (`scripts/render/editor-p6.sh`, a staged session: the synthetic 48-minute take plus two
short slide takes made with ffmpeg; never a real recording): the Add a take list on one take and with two joined, three
takes on one timeline with chips, the hatched "No layers" stretch, the "Meeting sound" stretch and empty voice lanes, a
joined take's page, the switcher open, a marked clip's page, Mark as a clip offered and refused over a join, the Watch list
with "Take 1, edited" after Take 1. Popovers are drawn in place (the real ones are AppKit panels).

Not checked in the running app: the switcher popover from the real toolbar and switching takes (including the question and
Watch following), any click or drag on chips, the "In this edit" drag, Delete on a join, Add all, Save as its own video,
Mark as a clip writing a file, a real save writing `editedFrom` and the source session then listing it, VoiceOver.

Differences from the design:
- A joined take does not use its own layers or separate voices: it plays its picture as recorded and its mixed sound on
  one track (the engine change to rebuild layers and mix per-take voices across joins is not built). The lanes say so
  ("As recorded", "Meeting sound", empty person lanes) rather than matching people across takes by `userID`.
- "Edit only this clip" (a trim to the mark) is not on the marked clip's page.
- Chat ticks on the Clips row are not drawn (the design calls them later).
- Moving a join does not move the cuts, speed changes or annotations that sit over it (they are kept in timeline time, as
  before P6).
- `scripts/render/editor-p1.sh` and `editor-layers.sh` did not compile before P6 (they miss files the lanes and layers need
  since P4 and P5); they were left as they were.


## P7: a save runs on while you do something else

Owner report: a 46 minute Stage take (screen, two cameras, Follow person) took tens of minutes to save and held the owner in
the editor the whole time (Back did nothing). Pure decisions: `App/Editor/EditorSaveRules.swift`, `StayAwakeRules`
(`Tests/EditorSaveRulesTests.swift`).

- R91 Done: Leaving the editor is never blocked by a save. Back, the Edit/Watch switch and every other road out work; the
  save keeps running and keeps its edits (they are in its recipe, and the take's edit file is written when it begins and when
  the video closes). When the take being saved is the one open, Back closes it without the "unsaved edits" question.
  Only a second save is refused, with "A save is already running."
- R92 Done: When a save ends it closes the open video only if that is still the take it saved. If another video was opened
  meanwhile it is left alone and a toast says "Saved <take>". With nothing open, the saved card is set and shows the next
  time the editor page is up.
- R93 Done: While a save runs and the editor is not showing that take, its progress and Cancel are in Activity (toolbar button
  "Exporting 37%" and the menu bar, background-jobs J6). Opened in the editor again, the take shows its own progress as before.
  (Was a small card at the window's bottom right; removed 2026-12-22, it covered the page.)
- R94 Done: A running save holds the Mac awake (idle system and display sleep), reason "Greenroom is saving an edit",
  released on success, failure and cancel (`EditorViewModel.isExporting` drives it).
- R95 Done: Quitting while a save runs asks "A save is still running. Quit and stop it?" (Quit and Stop / Keep Saving); a
  system logout or restart does not ask. Quit and Stop cancels the save and removes its half-made folder.
- R96 Done: A save that ends while the owner is elsewhere (another page, or Greenroom behind another app) posts a macOS
  banner "Saved <take>" (or "Could not save <take>" with the reason), through `Notifier.post` (asks for permission the way
  the rest of the app does). A failure also sets the editor's error message.

Not checked in the running app: all of the above (build and unit tests only).

## P8. Versions instead of edited sessions (R137 to R150)

Owner: for a smooth over-the-cloud experience an edit is stored as versions with a history, not as a new session; Watch shows
the latest version; saving is instant and a video file is made only to export. This prepares sharing a session folder through
Zoho WorkDrive (synced file by file, edited from more than one Mac). Pure parts: `App/Recording/TakeVersionRules.swift`; disk:
`TakeVersionStore.swift`; drawing a version: `App/Editor/VersionRender.swift`; screens: `App/Editor/VersionViews.swift`;
tests: `Tests/TakeVersionRulesTests.swift`.

- R137 A version is a frozen copy of the take's edit document (`TakeEditDocument`: trim, cuts, splits, speed, crop, joins, text and
  arrows, music, effects, voice mix, the arrangement with its timed edits, the Timeline removals). It lives in
  `<take>.versions/`, one file per version, written once and never changed: `<id>.version.json` with `format`, `id`,
  `created`, `author` (the Mac user's full name), `parent` (the version it was made from), `summary` (length after the edits,
  counts) and `edit`. `<id>` is `20261218T101500Z-a1b2c3d4` (creation time and eight random hex characters), so two Macs
  saving at once never write the same file. Names use only [0-9TZ-a-f.-_] and never depend on case.
- R138 Version numbers (Version 1, 2, 3) are display only: the position by creation time, deleted versions counted so a number
  never moves. There is NO index file. The list is always built by reading the folder, so there is nothing shared to conflict.
- R139 A name and note are `<id>.meta.json` (small, replaced whole, the newest `updated` wins when copies exist). Delete writes
  `<id>.deleted` (a tombstone); nothing is unlinked. Undo removes the tombstone. A version deleted more than 30 days ago goes to
  the Mac's Trash (never unlinked), when the take is next opened. The recording and its layers are never deleted by any of it.
- R140 Save (toolbar, ⌘S, and the Save choices in the leave dialogs) keeps the working draft as the next version: instant,
  nothing is rendered, the toast says "Saved as Version 3". The working draft stays `<take>.edit.json` (autosave, atomic as
  before). "Unsaved changes" means the draft differs from the latest version (with no version yet: any edit). Saving again with
  nothing new says "Nothing new to save."
- R141 Watch plays the latest saved version by default, composed live from the layers and the edit (the export's own
  composition and drawing, `VersionRender.playerItem`), not the unsaved draft. A take with no versions plays as before.
  A version that arrives from another Mac becomes "Latest" while Watch is open. A version that cannot be drawn falls back to
  the plain recording.
- R142 Watch has a version picker above the timeline: "Version 3 · Latest" with the list (number, name, date) and
  "Original recording". "Export Video…" sits beside it for the shown version.
- R143 The editor toolbar has "Versions" (history sheet) and "Export…". The history lists newest first: number, name, a
  "Latest" mark, date, author, length and counts, the note, and Watch, Restore as Draft and More (Rename…, Delete…).
  Restore as Draft makes the version the working draft and reopens the take on it; with unsaved changes it asks first ("Replace
  your unsaved changes?"). Delete asks ("Delete Version 3?"); the only version may be deleted (Watch then plays the original).
  "Recently deleted" lists tombstoned versions with Undo Delete.
- R144 Reading is tolerant. A damaged, cut-short or newer-format file is listed as "This version can't be opened" and never stops
  the others; unknown fields are ignored. A copy made by a sync tool ("x (1).json", "x 2.json", "conflicted copy") is read as
  the version it holds and ignored when that version is already there. `format` is 1; a newer file is skipped, and a future
  format 2 reader upgrades by reading format 1 as it is.
- R145 A video file is made only by Export: the Save panel (starting in Documents/Greenroom/Exports, a file name of letters,
  digits, dot, dash), format and size as before, in the background with Activity, the notification and the keep-awake of R91
  to R96 (those now say "Exporting", "Exported"). The editor exports the working draft; Watch exports the shown version
  (`VersionRender.recipe`, the same recipe the editor builds). No session folder is made, no `editedFrom` link is written.
- R146 Files are written through `NSFileCoordinator`, atomically (temp file in the same folder, renamed), and `VersionList`
  presents the session folder (`NSFilePresenter`) so the history and "Latest" refresh when files arrive, and when the app comes
  to the front.
- R147 Paths in a version: a joined take or music file inside the session folder, or in a sibling folder, is stored relative to
  the session folder (`relativePath`, at most one `..`), with the absolute path kept as the fallback; both are read, the
  relative one first when the file exists. Files elsewhere stay absolute (reported below).
- R148 Old "– Edited" sessions stay as they are: normal sessions, shown after their source (R88). New saves never make one.
  `EditOrigin` still opens an old saved video on its original.
- R149 Everything the old render applied is in the document (checked against `currentRecipe`): trim, cuts, speed, crop, joins,
  text/arrow/blur marks, background music, effects (clicks, keys, auto-zoom), the voice mix, the arrangement and its timed edits
  (Follow person is stored as camera edits), the Timeline removals. Not in it, and so not in a version: the export format and
  size (chosen at Export), the "Edit from layers" switch (a version always draws from the layers when the take has them).
- R150 Not checked in the running app: all of the above (build and unit tests only).

## Preview matches export

The export is right; the editor follows it. From the 2026-12-22 audit.

- PV1 Blur, text and arrows are drawn and placed through the same auto zoom as the export. `ZoomWindow`
  (`App/Editor/ZoomRules.swift`) is the one function for the zoom window, used by `EffectsRenderer` and the viewer; the
  overlay takes its keyframes from the effects the player's picture was built with. Placing, dragging and resizing during
  a zoom store the position on the un-zoomed picture. A blur on a layer and the camera boxes are zoomed by the export too,
  so `ViewerSpace` includes the zoom. Cropping never shows the zoom, so the crop box is unchanged.
- PV2 Music position, length, loops and fades in the editor are in final time, after cuts and speed (`MusicPlacement`,
  `App/Editor/MusicRules.swift`): the preview player, the Music lane, its trim handles and "Starts in the video at".
  With "preview edits" off the take plays at 1x, and the music is placed for that.
- PV3 Playback speed comes from `EditTimeline.speedRanges`, so overlapping speed blocks play as they export.

Tests: `ZoomRulesTests` (there and back, edges, no zoom, the export's pixels against the old lines), `MusicRulesTests`
(30 s of music over a 60 s stretch at 2x plays whole, overlapping speeds, loops and fades, and against the export's
own audio mix with cuts and speed). Not checked in the running app.

## Export safety

From the 2026-12-22 audit. Code: `App/Editor/ExportRules.swift`, `SafeOutput.swift`, `ExportRunner.swift`,
`ExportRecipeBuilder.swift`, `FastExportEngine.swift`. Tests: `Tests/ExportSafetyTests.swift`.

- EX1 An immutable `ExportRequest` is taken at the press of Export: the draft's recipe (or the version's edit), take, output,
  format, size, length, versionId, whether to send to the session, title. Queued, retried and restarted exports use only it.
  Whether a draft equals the latest version is decided then.
- EX2 A video is made in a temporary folder on the destination's volume and swapped into place only when complete; the time map
  is written after the swap. A failure, a cancel or a quit removes only the temporary file. A file already there survives.
- EX3 An output that is any file of the edit (take, joined takes, music, voices, layer files) is refused before anything
  starts: "Choose another name. That file is part of this video." Symlinks and letter case count.
- EX4 Cancel stops the reader and writer and throws `CancellationError`, also while the recipe is being built and for a queued
  job. Nothing says Exported and nothing is sent. A failed write stops at once.
- EX5 A version or draft whose joined take, music, voice or needed editing file is missing is not rendered without it; the
  reason names the file and is shown by Watch and Export. A voice is needed when separate voices are on and it is not muted. A
  blur or zoom needs the screen's layer, a camera move that camera's. "Remove the editing files" says which saved versions and
  blurs will stop working first.
- EX6 One builder (`ExportRecipeBuilder.build`: edit document and resolved files to recipe) for the editor and saved versions.
  "Edit from layers" off stays a draft-only switch (R149).
- EX7 A version uses its own comment removals, not today's.
- EX8 Joined clips keep their own chat and reactions when the main take has layers, in the preview, exports and versions.
- EX9 Time maps number takes as the session does (`LiveTruthRules.openTakeNo` over session.json; dates only as the fallback).
- Not checked in the running app: all of the above (build and unit tests only).

## P9. Edits are never lost (R151 to R162)

Whatever goes wrong (a damaged file, a missing drive, a full disk, fast switching, quitting), the edit is still on disk or still
open, and the person is told in one plain sentence. Pure rules: `TakeOpenRules.swift`, `TakeVersionRules.swift`, `TakeFolder`.

- R151 One owner for the open take. A load reads everything about the take being opened before it changes anything, then applies
  it in one step. If it cannot be opened, the take before stays open and keeps saving, and the error is shown. Opening the take
  that is already open changes nothing.
- R152 Only the newest load applies. A joined take, an overlay audio length, a Follow result or a section list that arrives after
  the take has changed is dropped.
- R153 What cannot be shown is kept: music and voices whose files are gone, marks and camera or screen edits of a kind this
  version does not know, and layer edits whose layer files are gone. They are written back unchanged, carried into saved versions,
  not counted as unsaved changes and not dropped by Undo. One line in the editor names what is missing. They come back when the
  file does. Choosing new music replaces the kept music.
- R154 A missing or unreadable JOINED take is different, because everything after it is timed on the joined timeline. The edit is
  not applied or autosaved; a card names the file with "Locate…" (the file must hold the stored trim end), "Remove It" (the join
  goes; later cuts, speed, splits, marks and music move back; what is wholly inside it goes) and "Close". The draft on disk is
  unchanged until the person chooses, and Watch still plays the take. A join records its file's length for this.
- R155 Reading a draft has three answers: missing, readable, unreadable (damaged, or a newer format). An unreadable file is never
  written over: it is moved to `<take>.edit.unreadable-<stamp>.json` before the first write, and the person is told when the take
  is opened. The same for the older edit files. These copies go to the Trash with their take and are not uploaded when it is shared.
- R156 A draft write reports failure, including an empty document whose old file could not be removed. Leaving, switching, Save as
  a Version, restore and discard then stay where they are. The message stays until a write works. "Restored" is said only after
  it was.
- R157 A draft knows the version it started from (`baseVersion`, optional, not an edit). Saving when the latest version is someone
  else's and the draft did not start from it asks first, with "Save Anyway" and "Keep Editing". A version's `parent` is that base.
  Your own newer versions, and drafts from before this, do not ask.
- R158 Quit and logout write the draft at once. If that fails on a quit (not a logout), the person is asked.
- R159 Watch reads the hidden comments from disk before it changes them, and again on leaving Edit.
- R160 Click ripples, keystrokes and auto zoom are in Undo.
- R161 A take trashed or moved while open closes the editor without writing (a drive that is not there does not), and no later
  save makes its session folder again.
- R162 Not in this work: export and render code, and sharing.
