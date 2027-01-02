# Greenroom Lab: the desktop experience

Design plan, written 2026-12-22. Applies to the host app (`Lab/App`) and to everything the agent shows on a tester's screen (`Lab/Agent/helper`). Follows [DESIGN.md](../../DESIGN.md) throughout: system font, mono only for machine facts, `Brand.green` from the asset catalog, lime only as a fill, Glass only for things that float, the window's own backdrop on pages, `.unavailable(because:)` on any faded button, `GreenroomSegmented` for switchers. Where this plan needs something DESIGN.md does not cover, it says so under "New to DESIGN.md".

> **The host app's structure is in [lab-machines.md](lab-machines.md):** no sidebar, no Devices page, no New Session sheet, no separate control room. The sections that described those were removed from this file; git has them.

## Who and what

**The observer** sits at the host Mac for a whole session, often with a second observer beside them. They need four things at a glance: every tester's screen, who is talking, and whether recording is on. Everything else is one click away, never on screen by default.

**The tester** is using their own laptop and should forget Lab is there. Lab shows them nothing except, briefly, what needs them: a pairing code, a gaze calibration, the observer's marks, and a notice while the observer controls their Mac.

## Principles

- **LX1. One place for each job.** **Laptops** books and starts, the session window runs it, **Recordings** reviews, **Admin** adds laptops and people.
- **LX2. The screens are the content.** The testers' screens get the space: card previews in the grid, the whole of a machine's window. Controls are small and in a fixed order.
- **LX3. Status is always visible, never loud.** Recording, the take clock and each device's connection are on screen at all times in the toolbar and tile headers. A problem shows on the tile it belongs to, in amber, and names what to do.
- **LX4. The keyboard runs a session.** Every action in a running session has a shortcut, listed in the menu bar.
- **LX5. The tester's screen is borrowed.** One card at a time, centred, glass, non-activating, never taking keyboard focus, always left out of the screen recording, and gone the moment it is not needed.

## The host app today

One main window with three places, a switcher in its top bar: **Laptops**, **Recordings** and **Admin** (a lab's owner and admins only), and one session window ([lab-web.md](lab-web.md) LW10).

**Main bar:** the lab (switch, create, settings, leave); the three places; the recording's clock, **Pause** and **Stop** while one runs; search on Recordings; the account.

**Laptops:** your booking on top with **Start session**, the lab's laptops as free, in use or offline (never who), **Book a laptop**, **My bookings**, and the laptops paired with this Mac and This Mac. A free laptop shows no picture. Without access the same page asks for it.

**Session window:** one laptop at a time, two switched at the top. The bar has **View / Control**, the recording's clock, the camera and notes panel, Full screen, **End session**. Under the screen: sections, then Talk, Listen, Draw, Point, **More** and Record (**Stop** while recording; it asks first). **More** has gaze, Newbie (Beta), keys, apps, sound, display, Wi-Fi, power, picture and the laptop's details. Five minutes before a booking ends a notice offers more time.

**Sections** (lab-web.md LW9): while the laptop records, a row under the toolbar has **Add section** (⌘↩), the current section's name and time (press the name to rename) and, once there is something in it, its menu. It is a row of its own so that the name has room and the recording clock stays whole in a narrow window. In full screen the same row floats under the picture. The name is typed in a card: Return or a press outside saves, Esc leaves it as it was.

**Full screen** works while only viewing too. The bar at the top edge has Pointer, Draw, Talk and Listen, and Take control, or in control End control. While viewing, holding Space talks and M listens, as in the machine window; in control the keyboard is the tester's, so only the bar's buttons do (right ⌥ stays off). **Draw in control** (the toolbar, the bar or ⇧⌘D) keeps the session and pauses what is sent: the mouse draws, the keys stay on your Mac, Esc ends the drawing and the picture says "Drawing · control paused". While a talk runs and the bar is away, the "Talking to …" pill shows at the top. Taking control stays in full screen; ending it (End control, holding Esc, or ⌃⌥) leaves it. Exit full screen and ⌃⌘F leave with control still on.

**Talk.** Hold the Talk button, or hold the **right ⌥** key; a quick click on the button keeps talk on until the next click. Right ⌥ talks only once it has been held alone for 0.4 seconds, and never while a text field has the cursor or a tester has the keyboard (in control, give the keyboard back first with ⌃⌥): any other key or a click makes it an ordinary chord, so special characters can still be typed, and nothing is swallowed.

**Gaze calibration (Experimental).** Started per machine from the eye button or the card's menu, never by Record. One calibration covers every recording until it is turned off (inspector ▸ Turn off, or the card's menu) or Lab quits.

**Keyboard:** every key is in [Keys](#keys), below.

## When something goes missing

- **No camera** (none, off or not allowed): Record does not wait for it. The take starts when the screen is there, and the log says the camera was missing.
- **Not responding** (silent 5 to 15 s) or **Reconnecting**: clicks, keys, scrolling, pointer moves and talk for that machine are dropped, not saved up, and the observer is told once ("Lab-01 isn't responding; input paused"). A key or button already held down is still let go. Input made in the first 5 s of silence, before the machine counts as not responding, is already on its way.
- **Record with such a machine:** the take starts with the machines that are answering. The silent one is part of the take and its tracks begin when it is back (link lost at 0:00 and link back are logged). A take cannot be made of silent machines only.
- **Talk when the link drops:** talk (held or latched) stays on for 3 s after the machine is found not answering. After that it is off, the microphone closes, and it does not start again by itself: press Talk again. A shorter drop changes nothing. In a talk to several, only the silent one leaves.

## Sessions and the session page

> Sessions is a tab beside Machines ([lab-machines.md](lab-machines.md)).

**Sessions** is a browse grid (borderless tiles on the backdrop, keyboard focus ring, no lasting selection): each tile is a mosaic of the devices' first screens (a quiet block saying so when there are none), the session name, date, length, and testers. A toolbar search filters by name, tester or note text. Sorted newest first. Right-click → Rename edits the name in place. Record all and Add machine are not in this page's toolbar.

**The session page** is the watch page, on one backdrop with a hairline between the player and the side panel:

- **Left, the player.** A `GreenroomSegmented` switcher of the testers (⌘1 to ⌘9, named in each segment's tooltip; the arrows are the moments') over the chosen device's screen with its camera inset. Below it, the transport: ±5 s, play, previous and next moment, the time, and menus for speed, Sound (which voices you hear) and Show (screen, camera, your pointer), then Save clip.
- **The timeline**, under the transport: a time ruler and lanes sharing one playhead. Moments are ticks coloured by group (note, control, talk, problem, other), Clicks are the tester's own clicks (a burst of them is where they struggled), Speech, Mac sound and your pointer are bars. Press or drag to move, hover for detail.
- **Keys** (not while a text field has the cursor): see [Keys](#keys), Session player.
- **Right, the panel**, with `GreenroomUnderlineTabs` (the watch page is the one place DESIGN.md allows them): **Moments** (chips for Notes, Control, Talk and Problems, a types menu, rows that jump; a row can copy its line or save a clip), **Transcript** (when each side spoke), **Heatmaps**. The toolbar search narrows Moments and the timeline by their words.
- **A clip** is 10 s before to 20 s after the moment, with the sounds that are on. Drawings and your pointer are not burned in.
- **Heatmaps tab.** Type (Clicks, Pointer, Gaze **Experimental**), over the whole take. The heatmap draws over the player's picture, frozen at the start of the take, so the player becomes the heatmap view. Gaze shows its calibration accuracy in a line under the controls. **Export PNG**.
- Toolbar: take menu, Rename (session or take; names only, no folder or file is renamed), Show in Finder, Export (clip, event log, or the session folder as a zip), Delete (to the Trash, with Undo).

## Keys

The single list of Lab's keys. It is generated from `Lab/App/LabShortcuts.swift`, which also feeds the menu bar and **Help ▸ Keyboard Shortcuts**; `LabShortcutsTests` fails when this differs. Change the code, then paste `LabShortcuts.markdown()` here.

Rules: one key has one meaning in any one place. Lab never takes ⌘Q, ⌘W, ⌘M, ⌘H or ⌥⌘H. M is Listen, so a moment with no tag is 0. No key marks, listens or draws while a text field has the cursor. While the tester has the keyboard, menu keys go to the tester too. ⌘. typed into a dialog does not stop the recording (close the dialog with Esc).

### Everywhere

Right ⌥ does not talk while you type or a laptop has your keyboard.

| Keys | What it does |
|---|---|
| ⌘/ | Keyboard shortcuts |
| ⌘N | Book a laptop |
| ⌘F | Search, in the main window |
| Hold right ⌥ | Talk to the connected laptops |
| ⌘, | Settings |

### Recording

Tags work while a take runs and you are not typing.

| Keys | What it does |
|---|---|
| ⌘R | Record all laptops |
| ⌘. | Stop |
| ⌘↩ | Add a section to the recording |
| 1 2 3 4 | Tag this moment: Confused, Bug, Quote, Delight |
| 0 | Mark a moment with no tag |

### Session window

While you control a laptop, your keys go to it.

| Keys | What it does |
|---|---|
| Hold Space | Talk to this laptop |
| M | Listen, or stop listening |
| D | Draw on its screen |
| L or P | Point at its screen |
| F | Full screen, while viewing |
| ⌃⌘F | Full screen, in and out |
| ⌥⌘I | Show or hide the laptop's details |
| ⌃⌥ | In control: take your keyboard back |
| ⇧⌘D | In control: draw on its screen, or stop |

### While drawing

| Keys | What it does |
|---|---|
| P H A E | Pen, highlighter, arrow, eraser |
| V | Put the pen down |
| ⌘Z | Undo |
| Esc | Finish and clear the marks |

### Full screen

While you control a laptop, use Talk and Listen in the bar at the top.

| Keys | What it does |
|---|---|
| Hold Esc | Leave full screen; in control, end control too (so does ⌃⌥) |
| Hold Space | Talk to this laptop, while viewing |
| M | Listen, or stop listening, while viewing |
| L or P | Point at its screen, while viewing |
| D | Draw on its screen, while viewing |

### Session player

| Keys | What it does |
|---|---|
| Space or K | Play or pause |
| J | Back 5 seconds |
| L | Forward 5 seconds |
| ← | Previous moment |
| → | Next moment |
| ⇧← or ⇧→ | Step 1 second |
| ⌘1 to ⌘9 | Show that tester, in the switcher's order |
| ⌘[ or Esc | Back to Recordings |

## On the tester's screen

Everything here is drawn by the helper on its overlay panel. It is non-activating and never takes focus. It is left out of the screen capture (`excludingWindows`), so none of it appears in the recording. Only one card at a time; a newer card replaces an older one with a crossfade.

**The card** (shared by pairing, calibration and Identify): Glass, 14 pt radius (DESIGN.md `lg`), 32 pt padding, a maximum width of 420 pt, centred on the main display, everything on one centred column, with a dark wash (black at 42%) inside the glass so white text reads over a white window. At the top sits a small row: the Greenroom Lab icon at 20 pt and "Greenroom Lab" in secondary. It enters with a 200 ms fade and a rise from 98% scale, and leaves with a 150 ms fade. Reduce Motion: fades only.

**Pairing card.**

```
     [icon] Greenroom Lab

       Your observer wants to pair
  Tell them this code to pair with Ada's Mac.

                482  913

     Not expecting this? Do nothing.   ◔ 4:52
```

- The code is the hero: mono, 72 pt semibold (read aloud from a chair), 3 + 3 digits with a wide gap, primary colour. It is never coloured or shown as dots.
- A thin countdown ring with the minutes left sits bottom-right.
- **Wrong code:** the card shakes once (Reduce Motion: no shake), and "That didn't match. Read it again. 2 tries left." appears in amber.
- **Success:** the digits become a check and "Paired with Ada's Mac", "You're all set." for 2 s, then the card leaves.
- **Closed** (tries used up, timed out or cancelled): "Pairing closed", "Your observer can start again." for 3 s, then the card leaves.

**Gaze calibration (Experimental).**

1. **Intro card**, 3 s: "Follow the dot", then "So your observer can see where you look. Look at each dot until it moves. Keep your head still. It takes about 15 seconds." with a 3-2-1 count, and "Esc to skip" in secondary.
2. **Dots.** The whole screen dims (black at 70%, also left out of the capture) so the dot is the only thing to look at. A dot is a 28 pt lime fill with a 3 pt deep green ring, and a white centre point that shrinks over the dot's time on screen, to hold the eye. It moves to the next point with a 300 ms ease-in-out glide, never a jump. The order is centre, the four corners, then the four edge middles, each inset 8% from the screen edge. Small "4 of 9" text sits at the bottom centre ("Look at the dot" before the first one counts).
3. **Done card**, 1.2 s: "Thanks, all done." The dim lifts in 200 ms.
4. **Esc skips:** the dim lifts, and the observer's tile says "Ana skipped calibration".

**Identify.** The card with the device's name in 44 pt bold, its tester label and "Your observer is finding this Mac." under it, for 3 s, when the observer presses Identify. Used to find which laptop is which in the room.

**Being controlled.** Nothing is shown (owner decision, 2026-12-22). The tester cannot end control themselves; the observer does.

**Permission card.** When a test needs a permission that is missing: the Lab icon, "Greenroom Lab needs your camera", one line of why, what to switch on, **Not now** / **Open Settings**. It never takes focus, and like every helper window it is left out of the capture.

**Pointer.** A lime dot with a white edge and a thin dark one, a short trail, a ring where the observer clicks.

**Marks.** As Greenroom draws them today, from the same painter, so a circle on the tester's screen looks exactly like the circle the observer drew. They are never in the recording's screen track; the event log has them.

**Nothing else**, apart from the set-up window below. No menu bar icon, no Dock icon, and no indicator while idle or recording (the owner's rule). The operating system's own camera, microphone and screen-recording indicators stay, as the OS shows them.

## Setting up a tester Mac

The one exception to "nothing on the tester's screen": a normal window, never during a session. A small header shows the four steps: **Name, Allow, Lab, Ready** (screens approved, lab-web.md LW10).

1. **Name.** What the lab sees this laptop as.
2. **Allow.** One page per permission: camera, microphone, screen recording, Accessibility, Input Monitoring, each with one line of why and five small marks for where you are. The first two are macOS's own box; the others are a switch in System Settings. Camera, microphone and screen are required; the last two can be skipped. A refused permission gets its own page. The helper restarts itself when macOS needs it to and carries on where it was.
3. **Lab.** Get a code, give it to the lab's admin, then "Join <lab>?" with what its admins will be able to do. **Yes, join** needs an administrator's password, asked by macOS. **Later** and **No** leave "Not in a lab yet". Offline retries by itself; a code that ran out offers a new one.
4. **Ready.**

Opened again (Greenroom Lab in Applications): the name, the lab and the permissions, with Rename and **Leave lab…** (asks first, then the administrator's password). A permission lost later opens one page about that one. A laptop already joined or paired is not taken through the steps again.

The tester no longer starts pairing from this window; a pairing code still shows on the overlay card.

The control room's half: the setup guide (install, allow, press Pair, with a small picture of the tester's window) and **+ Add machine**, whose nearby rows say "Setting up permissions…" or "Ready to pair"; a paired machine with something off says so on its card, with **Show setup** (faded with a reason during a recording or when the Mac is away) and **Ask on <machine>** for the one permission. Both Macs take their words from `HelperSetupRules.swift`.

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
