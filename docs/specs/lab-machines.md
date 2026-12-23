# Greenroom Lab: machines, not devices

Design plan, written 2026-12-22. Build steps 1, 2 and 6 are built in the host app (see "Built so far"); 3, 4 and 5 need the agent. Replaces the host app's structure in [lab-ux.md](lab-ux.md) (the sidebar, Devices, the control room as a separate page). Tester-side cards (pairing, calibration, marks) stay as they are. Follows [DESIGN.md](../../DESIGN.md).

The idea: treat every lab laptop like a VM in a VM manager (the reference the user gave is Cua Spaces: a grid of desktops with live previews, each opening in its own window). A machine is "up" whenever it is on and the agent is running; you open it, watch it, take it over, tune it, power it, and reset it between testers. Recording is something you do *to* machines, not a separate mode.

## Structure

No sidebar. One main window, the **Machines** grid, with a slim top bar; every opened machine gets its own **machine window**; a **menu bar extra** shows the fleet when the main window is closed.

```
┌ Greenroom Lab ─────────── [ Machines | Sessions ]  ⌕ Search     ● Record all   + Add machine ┐
│                                                                                             │
│  ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐                         │
│  │ live preview │ │ live preview │ │  asleep  zZ  │ │   offline    │                         │
│  │              │ │              │ │              │ │  last seen…  │                         │
│  ├──────────────┤ ├──────────────┤ ├──────────────┤ ├──────────────┤                         │
│  │ ● Lab-01     │ │ ● Lab-02     │ │ ◐ Lab-03     │ │ ○ Lab-04     │                         │
│  │ MacBook Air  │ │ MacBook Pro  │ │ Wake         │ │              │                         │
│  │ 80% · 42 ms  │ │ 61% · 30 ms  │ │              │ │              │                         │
│  └──────────────┘ └──────────────┘ └──────────────┘ └──────────────┘                         │
└─────────────────────────────────────────────────────────────────────────────────────────────┘
```

## The Machines grid

- **Card per paired machine**: live preview (2–5 fps while the grid is visible, 0 when hidden), name, model, and a status line in mono: battery, Wi-Fi link quality and round trip.
- **States**, one word each, with a dot: **Running** (green), **In use by you** (green ring: open in a machine window), **Recording** (red, with the clock), **Locked** (screen locked or at the login window: preview shows the lock, controls that need a session are faded with the reason), **Asleep** (offers **Wake**), **Setting up** (permissions missing: names them, **Show setup on Lab-01**), **Update available**, **Offline** (last seen).
- **Hover** shows quick actions on the preview: Open, Control, Hold to talk, Mute. **⋯** has the rest (below).
- **Select several** (⌘-click, drag box, ⌘A): a bar appears with actions for all of them: Record, Talk to all, Volume, Brightness, Prepare for test, Lock, Restart.
- **Keyboard**: arrows move the selection (⇧ adds), Return opens, Space shows the screen large over the grid (Space or Esc closes).
- **Nothing to show** (offline, asleep, locked, setting up): a calm, dim card with an icon, one line and at most one primary button. Black is only behind a picture.
- **Add machine** (+): one sheet with the install command (copy button), the machines found on the network to **Pair**, and a link to the instructions page. The Nearby list from today's Devices page moves here; a new machine appearing on the network also shows a small "Lab-05 is ready to pair" banner on the grid.
- **Arrange**: sort by name / status / last used; group by room tag (optional, e.g. "Room A"); card size slider (S / M / L); drag to reorder (kept).
- **Empty state**: three steps (install, allow, pair) with the command, as today's Devices empty state.

## The machine window

Double-click a card or press **Open**. Each machine opens in its own window (several can be open, side by side or in Spaces). The screen fills the window; chrome is one toolbar and an optional inspector.

**Toolbar, left to right**: machine name and state · **View / Control** switch · Talk, Listen · Pointer, Draw · Record, Gaze · Apps (Keys and apps in control), Sound, Display, Power · Full screen, Inspector. Icons only, grouped by intent; one that is on is filled, one that cannot run is faded and says why on hover and on a press. Under 1000 pt the Apps to Power group is one Machine menu, so a 900 pt window has no overflow menu. The picture's own controls (Fit / Actual pixels, Heatmap) float at its bottom left.

**Over the picture**: the tester's screen is what is studied, so nothing stays on it. The controls show when the window opens, when the mouse moves over the picture, when something new is said (a notice or toast), and while their menu is open or the mouse rests on them. They fade after 3 s (Reduce Motion: they just go). While the tester has your keyboard and pointer they are hidden; with VoiceOver they stay. Hints and notices sit at the top, under the toolbar, never over the tester's Dock. A line naming P, D and ⌃⌘F shows for 8 s in each of the first three windows. A recording is said in the title ("Recording 4:12", "Paused 4:12") and by the red Stop button; on a card it is the footer's "Recording 4:12". Talking, Listening and a ready gaze are small marks by the card's name; only "Recalibrate" lies on its picture. In full screen, words appear under the top bar.

**View mode** (default): watch only; clicks do nothing on the tester; Draw marks work.

**Draw in Control** (toolbar, full-screen bar or ⇧⌘D): control is kept, nothing of the mouse or keyboard is sent while Draw is on, the picture says "Drawing · control paused", and turning Draw off (or Esc, or ⇧⌘D) hands the keyboard straight back. Taking control with Draw on starts paused with the marks kept; ending control leaves Draw on.

**Control mode**:
- Click into the screen to capture the keyboard and pointer (like Cua: command chords go to the tester). **Press and release ⌃⌥** or click outside the screen to give the keyboard back to your Mac. ⌃⌘F stays yours (full screen).
- A one-line hint the first time: "Your keyboard goes to Lab-01. Press ⌃⌥ to get it back."
- Keys macOS keeps (⌘Tab, ⌘Space, Mission Control, screenshots) are in a **Send keys** menu: ⌘Tab, ⌘Space, ⌥⌘Esc (Force Quit), Mission Control, ⌃⌘Q (lock), ⌘⇧3/4.
- **Type text…** (pastes a string as keystrokes, for long URLs and test data) and **Send clipboard** / **Get clipboard** (one-shot, never synced automatically).

**Opening in full screen** is a choice, not forced:
- Settings → "Taking control opens: **Full screen** / **The machine window**" (default: full screen, as asked).
- Hold ⌥ while pressing Control to do the other one this time.
- In full screen: pointer at the top edge reveals the toolbar; ⌃⌘F leaves; it opens while viewing or in control, and taking or ending control stays in it; on a second display, full screen goes to the display the window was on. The bar is centred below the notch: machine and mode, Pointer, Draw, Take or End control, Exit, with their keys. Draw is there in both modes.

**Picture**: Fit (default) / Actual pixels (scrolls) · Quality Auto / Sharp (higher bitrate, lower fps) / Smooth · Display picker when the tester has more than one screen · the tester's real pointer is drawn even when you are not controlling.

**Inspector** (⌥⌘I, a right-hand panel): system (model, chip, memory, macOS, disk free), battery and charging, Wi-Fi name and quality, agent version (Update), permissions (each with a fix), apps running (Quit, Force quit), the session's notes for this machine. What was not reported is left out; all permissions allowed is one line; an older agent is one card with Update instead of an error per section; recent clicks are dots on a small dark map of the screen.

## Things you can control on a machine

Grouped as they appear in the toolbar's menus and the card's ⋯.

| Group | Controls | How (tester side) |
|---|---|---|
| Sound | Output volume, mute, output device picker, input volume | CoreAudio, helper |
| Display | Brightness (built-in), Night Shift on/off, True Tone, dark/light appearance | DisplayServices (private), CoreBrightness (private), AppleScript System Events for appearance |
| Focus | Do Not Disturb on for the session, hide notifications | Focus via Shortcuts (`shortcuts run`) — verify per macOS version |
| Power | Lock screen, Sleep display, Sleep, Restart, Log out, Shut down (each confirms; Restart/Shut down name the machine), Keep awake during session (caffeinate) | agent (root) for restart/shutdown, helper for lock/sleep display |
| Wake | Wake from sleep | Wake-on-LAN magic packet to the MAC the agent reported, plus Bonjour Sleep Proxy; works only where the Wi-Fi and the Mac's "Wake for network access" allow it — the card says "Wake may not work on this network" if it fails |
| Apps | Open app, Open URL, Quit app, Force quit, Hide others | NSWorkspace, helper |
| Input | Control, Send keys, Type text, clipboard send/get | existing injection |
| Identity | Identify (name on screen 3 s), Rename, room tag | existing |
| Agent | Update, Show setup, Restart agent, Remove | existing |

## "Spin up" and "reset": the VM part

Laptops are not VMs, so there are no snapshots; the closest honest equivalents:

- **Prepare for test** (one click, per machine or all selected): quit all apps (asks first if any have unsaved work — skips them and says which), close Finder windows, empty Downloads into a dated folder (opt-in), set volume and brightness to the preset, Bluetooth off or on if the preset says so (left alone by default), Do Not Disturb on, hide desktop icons, open the start app or URL, keep awake. Ends with the card saying **Ready for test**.
- **Presets**: named setups ("Mobile web test": Safari at a URL, volume 50%, brightness 80%). Applied by Prepare for test.
- **After test**: quit the test apps, clear the browser's test profile (only a Lab-made profile, never the tester's own), turn Do Not Disturb off.

## Recording

- **Record** on a card, in a machine window, or **Record all** in the top bar. A recording of one or more machines is a session (as today); recording machines show the red state and clock everywhere.
- Notes and marks attach to the machine they were made on; the note field lives in the machine window (and a fleet note field in the main window while anything records).
- Moment tags: while a take runs, 1 Confused, 2 Bug, 3 Quote, 4 Delight and 0 (no tag; ⌘M stays Minimize, M stays Listen) mark the moment without typing: the focused machine window's machine; in the grid the selected ones, or every recorded one. Not while a text field has the cursor or the tester has the keyboard. A pill says what was marked, with Undo for 5 seconds. The Tag menu beside the note fields does the same and takes words. The observer can rename the four tags in Settings; a take keeps the names it was marked with. The session page filters by tag, the report groups notes by tag and counts them, Export log has a `tag` column.
- **Sessions** tab: a grid of past sessions, same card style, opening the existing player.

## Menu bar extra

Greenroom Lab mark; menu lists machines with state dots; per machine: Open, Control, Record; plus Record all, Add machine, Open Greenroom Lab. Shows a red dot while anything records.

## Edge cases and how each behaves

- **Machine sleeps or locks mid-control**: control pauses, the window shows "Lab-01 locked its screen" with Wake / Stop control; resumes on unlock.
- **Link drops**: last frame frozen and dimmed, "Reconnecting…", control and talk resume by themselves; recording keeps the gap marked.
- **Tester moves their mouse during control**: both inputs work (macOS merges them); the card shows "Tester is also using the mouse". Only the observer ends control (decided earlier).
- **Two observers** (two host Macs): one controller at a time; the second sees "Controlled by Sibhi's Mac" and can watch.
- **Secure input** (password fields, some games): typing is blocked by macOS; the window says so instead of silently failing.
- **Retina, scaling, multiple displays**: pointer mapping uses the display's point size; the display picker switches the stream; full screen letterboxes.
- **Keyboard layouts**: keys are sent as key codes; Type text sends characters, so layout differences do not garble text.
- **Permission revoked mid-session**: the card turns Setting up and names the permission.
- **Agent too old** for a control: the control is faded with "Needs agent 0.1.4 — Update".
- **Your Mac sleeps**: machines keep running; recordings stop cleanly and are saved.
- **Destructive power actions** always confirm with the machine's name; never available on a machine that is recording without a second confirm.

## Build order

1. Shell: top bar, Machines grid with cards and states, Add machine sheet, Sessions tab; remove the sidebar. Host only.
2. Machine window: View/Control, toolbar, full-screen choice, ⌃⌥ release, Send keys, Type text, clipboard. Host only.
3. Inspector and system info. Agent + host.
4. Controls: power, apps, display extras, focus, wake. Agent + helper + host.
5. Prepare for test and presets.
6. Menu bar extra, multi-select actions.

## Decisions (2026-12-22)

- Greenroom's own style, Cua Spaces' model (the mockup in `.context/artifacts/lab-machines-mockup`).
- All power actions are available; each confirms with the machine's name; Log out, Restart and Shut down need a second confirm on a machine that is recording.
- Prepare for test may quit apps on any paired machine, but never force-quits: apps with unsaved work are skipped and named.

## Built so far (2026-12-22, host only)

Steps 1, 2 and 6. Not yet tried on a real machine. Where the app differs from the plan above:

- **Previews** are a small session of their own (screen only, 3 fps, 640 px), restarted as a full one when a machine is opened or recorded, because the protocol cannot change a running session.
- **Recording** takes at most 4 machines, as before; Record all is faded when more are connected.
- **Type text** presses the keys of a US keyboard (the protocol carries key names, not characters); a character it has no key for blocks Send and is named.
- **The New Session sheet is gone.** A tester's label is the machine's name; "Record the camera" is in Settings; gaze is calibrated per machine.
- **Faded, "Needs agent 0.1.4"**: Wake, every Power action, Prepare for test, Do Not Disturb, Night Shift, True Tone, appearance, output device, input volume, app actions, clipboard send and get, Restart agent, and the inspector's system, battery, Wi-Fi and apps rows. Cards leave out model, battery and Wi-Fi.
- **Hooks only** (no agent report yet): locked, asleep, controlled by another Mac.
- **In the window, not fed yet**: Quality Auto / Sharp / Smooth is saved per machine but not sent; the display picker, "Tester is also using the mouse" and the secure-input notice wait for the agent to report them.
- **Not built**: drag-box selection.

**Machine window wired to agent 0.1.4** (2026-12-22, not yet tried on a real machine): Power, Apps, Night Shift, appearance, display picker, output device, input volume, Do Not Disturb, Type text (characters), clipboard, Wake in the locked notice, Quality, and the inspector's system, battery, Wi-Fi, disk, displays and apps. Restart, Log out, Shut down and Force quit ask first; the first three need a ticked box while the machine records, and stop the recording. Apps has its own toolbar menu; Do Not Disturb is in the Volume popover; Night Shift, appearance and display are in the Brightness popover. A quality change waits while the machine records or is controlled. Still not there: True Tone, Restart agent, "Tester is also using the mouse" (the agent reports none of these). The lines above about faded controls and unsent quality now apply to the grid only.
