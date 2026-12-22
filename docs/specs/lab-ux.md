# Greenroom Lab: the desktop experience

Design plan, written 2026-12-22. Applies to the host app (`Lab/App`) and to everything the agent shows on a tester's screen (`Lab/Agent/helper`). Follows [DESIGN.md](../../DESIGN.md) throughout: system font, mono only for machine facts, `Brand.green` from the asset catalog, lime only as a fill, Glass only for things that float, the window's own backdrop on pages, `.unavailable(because:)` on any faded button, `GreenroomSegmented` for switchers. Where this plan needs something DESIGN.md does not cover, it says so under "New to DESIGN.md".

> **The host app's structure here is superseded by [lab-machines.md](lab-machines.md) (2026-12-22):** no sidebar, no Devices page, no New Session sheet, no separate control room. The tester-screen and set-up window sections still apply. Superseded sections are marked and kept as history.

## Who and what

**The observer** sits at the host Mac for a whole session, often with a second observer beside them. They need four things at a glance: every tester's screen, who is talking, and whether recording is on. Everything else is one click away, never on screen by default.

**The tester** is using their own laptop and should forget Lab is there. Lab shows them nothing except, briefly, what needs them: a pairing code, a gaze calibration, the observer's marks, and a notice while the observer controls their Mac.

## Principles

- **LX1. One place for each job.** Devices pairs. A session runs in the control room. Sessions reviews. No screen does two of these.
- **LX2. The screens are the content.** In the control room the testers' screens get the space. Controls sit under each tile (DESIGN.md "Panel composition"), small and in a fixed order.
- **LX3. Status is always visible, never loud.** Recording, the take clock and each device's connection are on screen at all times in the toolbar and tile headers. A problem shows on the tile it belongs to, in amber, and names what to do.
- **LX4. The keyboard runs a session.** Every action in a running session has a shortcut, listed in the menu bar.
- **LX5. The tester's screen is borrowed.** One card at a time, centred, glass, non-activating, never taking keyboard focus, always left out of the screen recording, and gone the moment it is not needed.

## Host app structure

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

One window, `NavigationSplitView` with a system sidebar:

```
Sidebar                      Content
-------                      -------
● Live        (when a session is running: the control room)
  Sessions    (past sessions, newest first)
  Devices     (paired and nearby lab laptops)
```

- The toolbar's primary action is **New Session** (⌘N) on every page.
- The sidebar shows a red dot next to Live while recording, and a badge on Devices when a new device is nearby.
- A first run with no paired devices opens Devices with the setup guide (below).

## Devices

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

**Layout.** Two sections on the window backdrop:

1. **Paired.** Choice-style tiles (`.greenroomTile`), one per device, in a grid: a live thumbnail of the screen when connected (else the device's last screenshot, dimmed), the device name, and a status chip: Connected (green dot), Ready (grey dot: paired, agent running, no session), Not connected (hollow dot, "last seen 2 h ago"). A ⋯ menu holds Rename, Identify (flashes the device's name on its screen for 3 s) and Remove…
2. **Nearby.** Compact rows for agents found on the network that are not paired: name, model, and a **Pair** button. When none: "Lab laptops show up here when grlab is running on them." with a **How to install** link to the guide.

**Agent updates** (R45). A device whose agent is older than the newest release has a line under its name, inside the tile:

| State | Line |
|---|---|
| Available | "Update available (0.1.0 → 0.2.0)" and an **Update** button; also "Update to 0.2.0" in the ⋯ menu |
| Running | a small spinner, "Updating… Downloading", then Checking, Installing, Restarting |
| Done | a check, "Updated to 0.2.0" |
| Failed | an amber triangle, the reason in amber text, and **Try again** |

The button is faded, and says why when pressed, while the device is in a session ("Lab-1 is in a session. End the session, then update it.") or is not on the network. In the control room the same line sits under the tile's controls when nothing else is there (no marks or gaze caption).

**The setup guide** (first run, and from Help): three numbered steps in a narrow column.

1. Install on each lab laptop: the command in a mono field with a **Copy** button: `curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh`
2. Allow Screen Recording, Camera, Microphone and Accessibility for Greenroom Lab Helper on that laptop (with the four System Settings icons).
3. Come back here and press Pair.

**Pairing.** Pressing Pair opens a sheet that leads with what to look at:

- A small illustration of a laptop with a card on its screen, and the title **"Type the code shown on Ana's MacBook"**.
- Six separate digit boxes (mono, 28pt), 3 + 3 with a gap. Typing moves along, paste fills all six, Delete moves back. The sixth digit submits; there is no Pair button to press.
- Under the boxes, one line that changes: "The code is on Ana's MacBook's screen for 4:52" (counting down), then on a wrong code "That code didn't match. 2 tries left." in amber, then "Pairing closed after 3 tries. Press Pair to start again."
- Success: the boxes turn into a check and "Paired with Ana's MacBook" for 1 s, then the sheet closes and the new tile appears in Paired with a 250 ms rise.
- Cancel closes the sheet and removes the card from the tester's screen.
- When the device has nobody signed in: the sheet says "Nobody is signed in on Ana's MacBook, so it can't show a code. On that laptop, run `sudo grlab pair` and type the code it prints." with the command in mono.

## New Session

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

A sheet, not a wizard: one scrolling column, three groups, and the primary button pinned at the bottom.

1. **Name.** Prefilled "Session, 22 Dec, 10:30".
2. **Testers.** The paired devices as small tiles; click to include (up to 4; a fifth says why it can't be picked). Each included device gets a tester label field ("Tester 1" by default) shown on its tile and in the recording.
3. **Options.** Record camera (on). Calibrate gaze at the start of each take (off), tagged **Experimental**.

**Start Session** opens the control room in its ready state. A device that is not connected is shown on its tile as waiting; the session can start without it.

## The control room

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

```
┌ Toolbar ──────────────────────────────────────────────────────────────────┐
│ Usability study · Session 3     ● REC 00:12:41   [ Pause ] [ Stop ]        │
├────────────────────────────────────────────────────────────────────────────┤
│ ┌ Tester 1 · Ana's MacBook ● ┐  ┌ Tester 2 · Lab-04 ● ┐                    │
│ │                            │  │                     │                    │
│ │       screen               │  │      screen         │                    │
│ │                  ┌──────┐  │  │            ┌──────┐ │                    │
│ │                  │ cam  │  │  │            │ cam  │ │                    │
│ └──────────────────┴──────┴──┘  └────────────┴──────┴─┘                    │
│  [Listen] [Talk] [Draw] [Control] [More]  [Listen] [Talk] [Draw] ...       │
│  ...                                                                       │
├────────────────────────────────────────────────────────────────────────────┤
│ ✎ Note at 12:41…                                                    ⌘L     │
└────────────────────────────────────────────────────────────────────────────┘
```

**Toolbar (always visible).**

- Session and study name as the subtitle.
- Recording state: before the first take a prominent **Record** (⌘R). While recording, a red dot, "REC" and the take clock in mono, with **Pause** (⌘P) and **Stop** (⌘.). Stop asks nothing; a take is saved, and the next Record starts Take 2.
- **Talk to all** (hold ⌥Space).

**The grid.** 1 device fills the area; 2 sit side by side; 3 or 4 make a 2 × 2. Every tile keeps the device's screen aspect, centred, with surplus as margin (DESIGN.md panel rules).

**A tile.**

- Header line above the picture: the tester label, then the device name in secondary, then the status dot. A speaking indicator (three small bars) lights beside the label when the tester's mic is above the speech threshold.
- The picture: the screen, with the tester's camera as a rounded inset in the bottom-right corner (drag it to another corner; double-click hides it for this tile).
- A problem covers the picture, dimmed, with one amber line and an action: "Lost connection. Reconnecting… (3 s)", "Screen Recording isn't allowed on this laptop. Allow it in System Settings there.", "Camera is in use by another app."
- Controls under the picture, glyph on top and an 11pt caption, in this order: **Listen** (hear this tester; on by default; off shows a slashed speaker), **Talk** (hold; or hold Space while the tile is focused), **Draw** (opens the drawing tools on this tile), **Control** (take control), **More** (Calibrate gaze, Identify, Hide camera, Device info).

**Focus.** Double-click a tile, or ⌘1 to ⌘4, to fill the area with it. An inspector on the right shows that tester's live feed: notes about them, and recent clicks. Esc or ⌘0 returns to the grid.

**Drawing.** Draw opens Greenroom's own annotation toolbar (`AnnotationToolbarView`) floating above the tile, in Glass: pen, highlighter, arrow, circle, rectangle, text, colours, eraser, Clear. Marks appear on the tester's screen as they are drawn. A small "Marks are on Ana's screen" caption sits under the tile while any are showing, with Clear. Esc closes the tools; marks stay until cleared.

**Taking control.** Control asks once per session: "Control Ana's MacBook? Your mouse and keyboard will move hers while the pointer is over her screen." with **Take Control**. While in control: a 2 pt green ring on the tile and a banner on it "You're controlling Ana's MacBook · Esc to stop". Only the observer ends it (Esc or the button again); the tester sees nothing on their screen (owner decision, 2026-12-22).

**Notes.** A bar along the bottom, always ready; ⌘L focuses it. The time is stamped at the first keystroke, so a note written slowly still lands where it happened. Return saves. While a tile is focused, the note is tagged to that tester; `@2` at the start tags Tester 2. Notes show in the focused tile's inspector and in the session's timeline.

**Gaze calibration (Experimental).** From a tile's More menu, or automatically at Record when the option is on. The tile shows "Calibrating gaze… 4 of 9" over a dimmed picture while it runs. When it finishes, the tile caption says "Gaze calibrated", or in amber "Gaze calibration was rough. Ask Ana to sit square to the camera and try again." when the error is over 15%.

## Sessions and the session page

> Sessions is now a tab beside Machines ([lab-machines.md](lab-machines.md)). The session page still applies.

**Sessions** is a browse grid (borderless tiles on the backdrop, keyboard focus ring, no lasting selection): each tile is a mosaic of the devices' first screens (a quiet block saying so when there are none), the session name, date, length, and testers. A toolbar search filters by name, tester or note text. Sorted newest first. Right-click → Rename edits the name in place. Record all and Add machine are not in this page's toolbar.

**The session page** is the watch page, on one backdrop with a hairline between the player and the side panel:

- **Left, the player.** A `GreenroomSegmented` switcher of the testers over the chosen device's screen with its camera inset. Below it, the transport: ±5 s, play, previous and next moment, the time, and menus for speed, Sound (which voices you hear) and Show (screen, camera, your pointer), then Save clip.
- **The timeline**, under the transport: a time ruler and lanes sharing one playhead. Moments are ticks coloured by group (note, control, talk, problem, other), Clicks are the tester's own clicks (a burst of them is where they struggled), Speech, Mac sound and your pointer are bars. Press or drag to move, hover for detail.
- **Keys** (not while a text field has the cursor): Space or K plays and pauses, J and L skip 5 s, ← and → jump to the previous and next moment, ⇧← and ⇧→ step 1 s, Esc or ⌘[ goes back.
- **Right, the panel**, with `GreenroomUnderlineTabs` (the watch page is the one place DESIGN.md allows them): **Moments** (chips for Notes, Control, Talk and Problems, a types menu, rows that jump; a row can copy its line or save a clip), **Transcript** (when each side spoke), **Heatmaps**. The toolbar search narrows Moments and the timeline by their words.
- **A clip** is 10 s before to 20 s after the moment, with the sounds that are on. Drawings and your pointer are not burned in.
- **Heatmaps tab.** Type (Clicks, Pointer, Gaze **Experimental**), over the whole take. The heatmap draws over the player's picture, frozen at the start of the take, so the player becomes the heatmap view. Gaze shows its calibration accuracy in a line under the controls. **Export PNG**.
- Toolbar: take menu, Rename (session or take; names only, no folder or file is renamed), Show in Finder, Export (clip, event log, or the session folder as a zip), Delete (to the Trash, with Undo).

## On the tester's screen

Everything here is drawn by the helper on its overlay panel. It is non-activating and never takes focus. It is left out of the screen capture (`excludingWindows`), so none of it appears in the recording. Only one card at a time; a newer card replaces an older one with a crossfade.

**The card** (shared by pairing, calibration and Identify): Glass, 14 pt radius (DESIGN.md `lg`), 32 pt padding, a maximum width of 420 pt, centred on the main display. At the top sits a small row: the Greenroom Lab icon at 20 pt and "Greenroom Lab" in secondary. It enters with a 200 ms fade and a rise from 98% scale, and leaves with a 150 ms fade. Reduce Motion: fades only.

**Pairing card.**

```
     [icon] Greenroom Lab

     Pairing with Lab Host (Sibhi's Mac)

          482  913

     The observer types this code in
     Greenroom Lab.                   ◔ 4:52
```

- The code is the hero: mono, 56 pt semibold, 3 + 3 digits with a wide gap, primary colour. It is never coloured or shown as dots.
- A thin countdown ring with the minutes left sits bottom-right.
- **Wrong code:** the card shakes once (Reduce Motion: no shake), and "That didn't match. 2 tries left." appears in amber.
- **Success:** the digits become a check and "Paired with Sibhi's Mac" for 1.5 s, then the card leaves.
- **Closed** (tries used up, timed out or cancelled): "Pairing closed" for 2 s, then the card leaves.

**Gaze calibration (Experimental).**

1. **Intro card**, 3 s: "Gaze calibration", then "Look at each dot until it moves. Keep your head still. Takes about 15 seconds." with a 3-2-1 count, and "Esc to skip" in secondary.
2. **Dots.** The whole screen dims (black at 70%, also left out of the capture) so the dot is the only thing to look at. A dot is a 28 pt lime fill with a 3 pt deep green ring, and a white centre point that shrinks over the dot's time on screen, to hold the eye. It moves to the next point with a 300 ms ease-in-out glide, never a jump. The order is centre, the four corners, then the four edge middles, each inset 8% from the screen edge. Small "4 of 9" text sits at the bottom centre.
3. **Done card**, 1.2 s: "Thanks, all done." The dim lifts in 200 ms.
4. **Esc skips:** the dim lifts, and the observer's tile says "Ana skipped calibration".

**Identify.** The card with the device's name in 34 pt semibold and its tester label under it, for 3 s, when the observer presses Identify. Used to find which laptop is which in the room.

**Being controlled.** Nothing is shown (owner decision, 2026-12-22). The tester cannot end control themselves; the observer does.

**Marks.** As Greenroom draws them today, from the same painter, so a circle on the tester's screen looks exactly like the circle the observer drew. They are never in the recording's screen track; the event log has them.

**Nothing else**, apart from the set-up window below. No menu bar icon, no Dock icon, and no indicator while idle or recording (the owner's rule). The operating system's own camera, microphone and screen-recording indicators stay, as the OS shows them.

## Setting up a tester Mac

> On the control room, pairing is now **+ Add machine**, then **Pair** ([lab-machines.md](lab-machines.md)). Where this section says Devices, a tile or New Session, read the Machines grid, a card and Record. The set-up window on the tester Mac has not been updated yet and still says Devices.

The one exception to "nothing on the tester's screen": a normal, focused window, only while there is something to set up, never during a session. A small header shows the three steps.

1. **Allow.** "Allow Greenroom Lab on this Mac", one sentence why, and a row per permission with its symbol, one line of why and its state: Allow, "Waiting for System Settings…", or a green "✓ Allowed". **Allow all** walks camera, microphone, screen, accessibility, input monitoring, opening the System Settings pane only where a switch is needed, with the hint "Switch on Greenroom Lab Helper in System Settings, then come back." Camera, microphone and screen are required; the other two are marked Optional and have **Skip for now**. The helper restarts itself when macOS needs it to.
2. **Pair.** "Now pair this Mac", naming the button to press in Greenroom Lab, a small picture of it, and "This Mac appears as: <name>" with Edit. The code is shown large in this window.
3. **Ready.** "This Mac is ready." It closes by itself after 5 s.

A Mac that is already allowed and paired never sees it. `grlab setup` and **Show setup on <device>** open it again.

The control room's half: the setup guide (install, click Allow all, press Pair, with a small picture of the tester's window); Nearby rows say "Setting up permissions…" or "Ready to pair"; a paired tile with something off says "Needs permission on this Mac: …" in amber with the Show setup button, faded with a reason during a session or when the Mac is away; for 30 s after pairing the tile says "Ready for a session" and "Start a session: New Session". Both Macs take their words from `HelperSetupRules.swift`.

## Keyboard

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

| Action | Keys |
|---|---|
| New session | ⌘N |
| Record / Pause / Stop | ⌘R / ⌘P / ⌘. |
| Focus tile 1 to 4 / back to the grid | ⌘1 to ⌘4 / ⌘0 or Esc |
| Talk to the focused tester / to all | hold Space / hold ⌥Space |
| Listen on or off, focused tester | M |
| Draw tools on the focused tile | D |
| Note | ⌘L |
| Take or release control | ⌘⇧C |

All of these are in the menu bar under **Session**, with their states.

## New to DESIGN.md

These need the owner's approval before they become DESIGN.md rules. Until then they live only in Lab:

- **Heatmap colour ramp:** transparent, then violet (#5B2A86), rose (#D6457A), coral (#FF8C5A), cream (#FFE2B2), no green and no amber (green reads as "local", amber as a warning), drawn over the picture. `LabHeatmapRules.stops` is the source. There is no data ramp in DESIGN.md today.
- **The tester-screen card and the calibration dot** as a separate small surface family, beside the island and the floating pills.
- **Digit boxes** for code entry.

## Build order

> UX1 and UX2 built the structure that [lab-machines.md](lab-machines.md) has since replaced.

1. **UX1: Structure and look (built 2026-12-22; renders in `.context/lab-ux-renders/`; untested on a live Mac: real window chrome, sidebar selection, drag, hold keys).** The sidebar, toolbar, Devices with Nearby, the setup guide, the pairing sheet with digit boxes and its states, New Session, and Sessions as a browse grid.
2. **UX2: The control room (built 2026-12-22; renders in `.context/lab-ux-renders/`; untested on a live Mac: real window chrome, sidebar selection, drag, hold keys).** Toolbar status, the grid and tiles, focus with the inspector, notes, the shortcuts and the Session menu.
3. **UX3: The session page (built 2026-12-22; renders in `.context/lab-ux-renders/`; untested on a live Mac: real window chrome, sidebar selection, drag, hold keys); the Transcript tab lists when each side spoke, because words are not transcribed.** Player, segmented testers, timeline lanes, the inspector tabs and the Heatmaps tab.
4. **UX4: The tester's screen (built 2026-12-22, helper + Net; renders in `.context/lab-ux-renders/tester-*.png`; untested on a live Mac: real Liquid Glass, animations, capture exclusion, Esc tap).** The shared card, pairing card states, calibration (intro, dim, dots, done, skip), the Identify card. This adds the messages it needs to `PROTOCOL.md` (pairing outcome to the helper, `identify`).
5. **UX5: Polish (host half built 2026-12-22: snappy 0.25 with Reduce Motion, VoiceOver labels and hints, light and dark renders via `.context/rr-lab/go.sh`).** Motion, Reduce Motion, VoiceOver labels and hints on every control, dark and light appearance, and an off-screen render of each page and each tester card to PNG for review (the Screenroom and Webcam render scripts are the pattern).

UX4 notes: `pairing.update`, `identify` and `gaze.skipped` are in `PROTOCOL.md` (6.9, 6.10, 9). For the control room: send `LabGazePlan.points` and wait `LabGazePlan.timeoutSeconds()`; call `LabIdentifying.identify(testerLabel:)` (More ▸ Identify); set `LabGazeSkipReporting.onGazeSkipped` to show "<tester> skipped calibration" on the tile (all in `Lab/App/Net/LabTesterScreen.swift`). UX5 tester-card renders: `Lab/Agent/helper/.../grlab-helper --render-cards DIR`.

## Decisions (owner, 2026-12-22)

- No notice on the tester's screen while the observer controls it.
- Only the observer ends take control; no Esc-twice on the tester side.
- Identify stays.

## Live view, full screen, volume (2026-12-22)

> **Superseded (2026-12-22)** by [lab-machines.md](lab-machines.md). Kept as history.

See docs/specs/lab.md R47 to R49. Devices: a click on an online laptop opens it live (the Live page; toolbar "Record" and "Close"); the tile header gains ×. A controlled tile shows **Full screen** (⌃⌘F) beside its green banner. **Volume and Brightness…** in a tile's More menu opens a small popover of sliders. There are no tasks anywhere.
