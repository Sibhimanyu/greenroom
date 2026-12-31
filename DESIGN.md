# Design System - Greenroom

Source of truth for every visual decision on both surfaces: the GitHub Pages
site (`docs/`) and the macOS app (`App/UI/`). Created by codifying what already
ships, not by inventing a new look.

## Product Context

- **What this is:** A macOS app that sets up a whole screen-shared class in one
  click: the screen-and-camera picture, Zoom meeting, and the windows of the
  layout you chose.
- **Who it's for:** Teachers running a daily class over Zoom. Built for the
  morning reading class at Zoho Schools.
- **Space:** macOS utilities / teaching tools. Free and open source.
- **Project type:** Two surfaces. A marketing site plus a technical
  transparency page (`docs/`), and a native SwiftUI app (`App/`).

## Aesthetic Direction

- **Direction:** Technical Clarity. Industrial/utilitarian crossed with
  editorial. Diagrams carry the argument and prose acts as captions.
- **Decoration level:** Minimal. No gradients, no texture, no ornament. The
  visual interest comes from diagrams and semantic colour.
- **Mood:** Precise and verifiable. The product asks for camera, microphone and
  system-wide window control, so every surface has to read as trustworthy
  rather than promotional.
- **Diagram grammar (load-bearing, keep consistent):**
  - Solid stroke = a process. Dashed stroke = data at rest or configuration.
  - Green arrow = stays on the machine. Amber arrow = crosses to the internet (diagrams on the site only; the app no longer marks what leaves the Mac, decisions log 2026-12-18).
  - Thick stroke = a continuous stream. Thin stroke = a one-shot message.

## Logo

The mark (chosen 2026-09-24) is one heavy G whose right side is a person: a lime
square head over a body the width of the stroke, and one arm raised into the
counter. The full rules are in
`Branding/greenroom-mark/greenroom-brand-guidelines.ai`; the masters and every
export are in `Branding/greenroom-mark/`. Start from the master, never redraw.

- **Unit:** x, the G's stroke. The head is x square, the body x wide, the arm
  0.6x. Keep x of clear space on every side.
- **Colour:** deep `#00401C` for the structure, lime `#78C000` for the head.
  Reversed: white structure, lime head. One colour: all deep or all white. On a
  lime ground use the deep-only version.
- **Name:** always written in full as "Greenroom", in the bold system face, in
  one colour: `--brand-deep` on light, white on dark. Never lime, never
  two-tone, and the mark never stands in for the name's G.
- **Lockup:** the gap to the name is x and the name's capitals are 0.55 of the
  mark's height. The site header is a 26px mark, 19px name, 6px gap.
- **App icon:** the reversed mark on a deep tile (824 on 1024, r 185), mark 520
  wide. At 16 and 32px the mark is drawn 620 wide so the head and arm stay open.
- **Minimum size:** 24px tall on screen, 8mm in print. Smaller than that, use
  the small-size app icon.
- **Files:** lockups `Branding/greenroom-logo{,-dark}.{png,svg}`, mark
  `Branding/greenroom-mark.{png,svg}`, site `docs/logo-mark.png`,
  `docs/favicon.png`, `docs/apple-touch-icon.png`, app
  `Branding/greenroom-mark/Greenroom.icns`.

## Typography

Two voices, on purpose. Prose is the human speaking, mono is the machine.

- **Display / Body / UI:** System stack.
  `-apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, Helvetica, Arial, sans-serif`
  Rationale: this is a Mac utility. SF on the site makes the site feel native to
  the platform the product ships on. This is a deliberate platform choice, not a
  default. Do not swap it for a webfont without revisiting that reasoning.
- **Mono (machine facts):** `ui-monospace, "SF Mono", Menlo, monospace`
  Use for: endpoints, file paths, API names, entitlements, ports, shortcuts,
  version strings. Anything the reader could paste into a terminal or verify.
  Never use mono for ordinary prose.
- **Section eyebrows:** mono, uppercase, letter-spacing `.08em`, 10-13.5px, in
  `--brand-green`. Format `01 · The whole system`. This is the closest thing the
  brand has to a typographic signature.
- **Scale (canonical; `docs/index.html` still uses a larger h2 and needs
  aligning):**

  | Role | Size | Weight | Tracking | Line height |
  |------|------|--------|----------|-------------|
  | h1 | `clamp(30px, 4.6vw, 46px)` | 800 | -0.025em | 1.1 |
  | h2 | `clamp(24px, 3.2vw, 32px)` | 800 | -0.02em | 1.15 |
  | h3 | 15.5-17px | 700 | 0 | 1.3 |
  | lede | 17.5px | 400 | 0 | 1.6 |
  | body | 16px | 400 | 0 | 1.6 |
  | caption | 14.5px | 400 | 0 | 1.5 |
  | micro | 12.5-13.5px | 500-700 | 0 | 1.4 |

## Color

**Approach:** Restrained and semantic. Colour is never decorative here. It
encodes where data goes, which is the entire argument of the transparency page.

### Brand greens (two roles, both anchored in `logo-mark.png`)

The logo uses a deep green plus a lime highlight. That pair is the system.
Before this document there were four unrelated greens across site and app.

| Token | Hex | Contrast on white | Role |
|-------|-----|-------------------|------|
| `--brand-deep` | `#00401C` | 12.00 | Logo structural green. Darkest step, link hover, high-emphasis marks. |
| `--brand-green` | `#2F6118` | 7.38 | Primary interactive: links, buttons, kickers, eyebrows, diagram "local" strokes. |
| `--accent-lime` | `#78C000` | 2.25 | Logo highlight. Fills, tints, shapes, macOS `AccentColor`. **Never text.** |

**Hard rule:** `--accent-lime` fails AA at every text size (2.25). It is a fill
colour only. Any green text or green icon-with-label uses `--brand-green`.

Retired: `#3D7A22` (site) and `#5FA83C` (app `AccentColor`). Neither appeared in
the logo.

### Semantic

| Token | Hex | Contrast | Meaning and limits |
|-------|-----|----------|--------------------|
| `--net` | `#B9770E` | 3.68 | Amber: warnings and network or connection trouble in the app; the site's diagrams still use it for "crosses to the internet". Graphics and text at 14px+ semibold only. |
| `--net-text` | `#96600A` | 5.28 | Same meaning, for small labels. Use this for any amber text under 14px, including SVG diagram labels. |
| `--danger` | `#B42318` | 5.94 | Reserved for the "what it never does" claims. Not for ordinary errors on the site. |

**Known issue to fix:** the SVG diagram labels in
`docs/how-it-works.html` set 9.5-11px text in `--net` (3.68). Those should move
to `--net-text`.

### Neutrals (cool grey, unchanged)

| Token | Hex | Use |
|-------|-----|-----|
| `--ink` | `#101828` | Headings, primary text |
| `--body` | `#475467` | Body copy, captions |
| `--faint` | `#98A2B3` | Labels, meta, dimension marks |
| `--line` | `#EAECF0` | Borders, rules, hairlines |
| `--bg-soft` | `#F9FAFB` | Alternating section bands |
| surface | `#FFFFFF` | Cards, diagram frames, page |

**Dark mode (site: the short-link pages only).** The pages at greenroom.catalystappsail.in
(home, audience, co-host, presenter) declare `color-scheme: light dark` on `:root`
in their CSS and follow the device setting with a redesigned surface set, never an
inversion. A page whose used colour scheme includes dark counts as dark-aware, so
Safari's adaptive dark mode no longer recolours it. Dark tokens override the same
custom properties inside `@media (prefers-color-scheme: dark)`, one identical
block per page. The marketing site in `docs/` is still light only. The app
inherits macOS appearance through system colours.

| Token | Dark | Contrast |
|-------|------|----------|
| page `--bg` | `#0F1115` | n/a |
| raised `--soft` / higher `--soft2` / band `--band` | `#171A20` / `#1F232B` / `#13161B` | n/a |
| `--line` / `--line-strong` | `#2A2F38` / `#3A404B` | borders only |
| `--ink` | `#F2F4F7` | 17.2 on the page |
| `--body` | `#C5CBD5` | 11.6 on the page, 10.7 on raised |
| `--faint` | `#98A2B3` | 7.3 on the page, 6.1 on higher |
| `--green` (lime FILL) | `#72B60C`, the logo lime 12% less saturated | text on it `#101828`, 7.1 |
| `--green-text` | `#8FD14F` | 10.3 on the page, 9.5 on raised, 8.2 on the green tint |
| `--danger` text / fill | `#F97066` / `#B42318` with white text | text 6.8 on the page, white on the fill 6.6 |
| `--warn-text`, `--net-text` | `#F0B24A` on `#2B2210` | 8.3 on the amber tint, 10.1 on the page |

Rules for the dark set:
- Lime stays a fill. Text on a lime fill is always `#101828`, never blue-grey and
  never white. Green text is the lighter `--green-text`. Switch tracks use the
  fill with a dark knob.
- Selected segments and "on" tiles are a light chip (`--sel-bg` `#F2F4F7`, text
  `#101828`), not the page ink as a fill. Toasts and undo bars are `#2A2F38`.
- Shadows are darker and backed by a 1px `--line-strong` ring, because a shadow
  alone disappears on a dark page. Scrims are black at 62 to 70%.
- QR codes stay black on a white tile (co-host Add a presenter, audience invite,
  the join card). Images, thumbnails and video are never recoloured.
- The logo and mark swap to `logo-dark.svg` and `mark-dark.svg` through
  `<picture><source media="(prefers-color-scheme: dark)">` in each `shell.html`.
  The mark's lime dot stays `#78C000`.
- The room-screen cards that `present/overlay.js` draws (question card, join
  card) are what the room and the recording see. They stay white with a black QR
  in both modes (`color-scheme: light` is pinned on them), and so does the stage.
- Each page's `index.html` is a year-cached bootstrap and is not edited. Its
  `<meta name="color-scheme" content="light">` is overridden by the CSS property
  (CSS wins over the meta), and its inline light ground is overridden by
  `html { background: var(--bg) }` in each stylesheet.

## Spacing

- **Base unit:** 4px.
- **Density:** comfortable on the site, compact inside the app.
- **Scale:** `4 · 8 · 12 · 16 · 20 · 24 · 32 · 48 · 64`
- **Section rhythm:** 56px vertical padding, 64px for the hero.
- **Current drift:** gaps of 6, 7, 10, 11, 18, 22 and 26px are in use. Round to
  the nearest scale step when touching that code.

## Layout

- **Approach:** Hybrid. Grid-disciplined text columns; diagrams allowed to break
  out into their own scrollable frame.
- **Max content width:** 1120px (`.wrap`), 760px for reading columns
  (`.narrow`), 940px for tables and appendices.
- **Diagram frames:** 1px `--line` border, `border-radius: 14px`, 18-20px
  padding, `overflow-x: auto`, and a `min-width` on the SVG so it scrolls
  instead of squashing on narrow screens.
- **Border radius (canonical; 11 distinct values are currently in use):**

  | Token | Value | Use |
  |-------|-------|-----|
  | `sm` | 6px | Inline code, small tags, mono chips |
  | `md` | 10px | Buttons, inputs, small cards, diagram boxes |
  | `lg` | 14px | Panels, diagram frames, feature cards |
  | `pill` | 999px | Eyebrows, chips, status badges |

### Panel composition (app)

Applies to any app panel that pairs a piece of media with its controls. The
participant rail is the one that exists today; anything similar follows it.

- **Controls sit below the media, never beside it.** One shape at every width.
  A panel that rearranges itself past a width threshold reads as a panel that
  ran out of ideas, and the wide case is usually the one the user meets first.
- **One content column, shared by everything in the panel.** Picture, caption,
  meter and control grid align to the same left and right edges. A control grid
  that stops short of the media above it is the loudest single tell that a
  layout was not composed.
- **Cap the column at the content's natural size, then centre it.** Measure the
  cap in controls, not points: at most seven 76pt cells across, snapped down to
  a whole number of cells so the last cell in a row lands exactly on the media's
  right edge.
- **Size the column for the media, not for the controls.** The media is the
  primary content, so a cap chosen to make the button grid comfortable makes the
  media pay for that comfort. Pick the cap where the *media* stops improving,
  then check the control grid still reads at that width. Check the group sizes
  too: a cap one cell under a group's size costs a whole extra row.
- **Fit the column to height as well as width.** A column sized on width alone
  makes the media as large as the panel is wide, which pushes whatever sits
  below the controls off the bottom on a short window. Take the widest column
  whose *whole* stack fits the panel height. When nothing fits, take the size
  that overflows least — not the narrowest, since narrower means more wrapped
  rows and a taller control column.
- **Surplus width becomes symmetric margin, not stretched content.** Centring is
  what makes leftover space read as margin instead of as content that failed to
  fill its container.
- **Size the container from the content, not from a fraction of the screen.** A
  fraction is the right way to describe a panel only while its contents stretch
  to fill whatever they are handed. Once the content is capped, a fraction just
  buys margin, and the number goes stale the moment the content changes. Derive
  the panel's ceiling from its widest content plus margin; keep the fraction, if
  at all, only to shrink the panel when something else needs the room.
- **Panels scroll rather than shrink.** When the stack does not fit, scroll it.
  Do not claw height back by clamping the media to a fraction of the panel
  height: that back-solves a media width that no longer matches the controls.
- **Controls are drawn the way Zoom draws them:** glyph on top, one short line
  of 11px caption under it, in Zoom's own words where Zoom has one ("Mute",
  "Stop Video", "React", "Host tools"). A cell is as wide as its caption plus
  10px each side, never under 60px, and a row is centred in the column rather
  than stretched across it. A count rides on the glyph, not in the caption.
  End is the last cell of Zoom's row, filled red.
- **In a control grid only two vertical gaps are decisions:** the break between
  one product's row and the next (8px) and the cell grid itself (4px). Groups
  are told apart by being separate rows, not by eyebrows over them. A gap that
  is neither is a bug, not a choice, however deliberate it looks on screen.
- **Measure and place in one pass.** A panel that reports its own height to a
  scroll view must run the identical arithmetic for both. Two copies drift, and
  the failure is quiet in the worst way: if both copies share a bug the heights
  agree, so nothing looks broken to the scroll view while the panel on screen
  falls apart.

Reference: `App/UI/MeetingWindow/MeetingRootView+Layout.swift`, `railColumn(available:)` and
`layoutRail()`.

## Motion

- **Approach:** Minimal-functional. Motion clarifies state; it never decorates.
- **Duration:** 150-250ms for hover and state changes. 250ms for layout moves
  (`snappy(0.25)` in SwiftUI).
- **Easing:** ease-out entering, ease-in leaving, ease-in-out for movement.
- **Allowed:** button hover lift (`translateY(-1px)`), arrow nudge on link
  hover, chat scroll-to-latest, shape-preview crossfade, the readiness bar
  easing to a new width (250ms, ease-out) and the platform spinner on the one
  active step.
- **Page change (Home <-> Sessions):** the one choreographed motion, owner-approved
  2026-11-12. Old page fades out 120ms ease-in, the window resizes 250ms
  ease-in-out over both pages held at their final sizes, the new page fades in
  200ms ease-out and rises 6pt. Reduce Motion or full screen: instant resize,
  150ms crossfade.
- **Not allowed:** scroll-driven animation, parallax, entrance choreography. Exception: the site's home page (`docs/index.html`) is one scroll-scrubbed product walkthrough, owner-approved 2026-12-11 (see the decisions log).

### Waiting states

- **Name the step, never just spin.** A bare spinner says "wait" and nothing
  more, so a start stuck on one step looks exactly like one about to finish. The
  wait costs the same either way; spend it saying what is happening and roughly
  how much is left. A determinate list of named steps plus a progress bar is
  the pattern; the platform spinner marks the single active step.
- **Fill in progressively.** Where the pieces come up at different times, show
  each one the moment it is real rather than holding everything back for a
  single reveal. Greenroom's picture is live seconds before the meeting
  connects, so the self view appears seconds before the roster does.
- **A control that is not ready says so.** Dim it rather than hiding it: the
  teacher can see what is coming, and nothing looks live while silently doing
  nothing. A dimmed button that can be pressed says what is missing (below).
- **A failure belongs on the surface the user was already watching**, named
  against the step it happened on — not in a log on another display.
- **Pick the carrier by what the display can spare, and only ever one.** A
  surface that owns a whole screen can hold the full waiting state. A surface
  sharing one screen with the workspace cannot: it is either off, or it is an
  ordinary window about to be buried by the layout pass it is reporting on.
  There, use a small floating card instead — above the layout, too small to
  fight it, gone when it has nothing left to say. Never show both; two accounts
  of one wait is one too many.
- **Centre a transient progress card, do not tuck it in a corner.** A corner
  looks like the polite choice and is not: a layout may place a piece flush to
  any edge, and a starter puts the meeting and chat in the right-hand column, so
  bottom-right lands on one. Centre favours no placed piece over another, and
  nothing on that display is usable during those seconds anyway.
- **A progress surface may assert itself; a control surface may not.**

### A faded button says what is missing

Owner rule, 2026-12-15: "When a button is disabled and the user tries to press
it, the user should be informed what they are missing."

- **One way:** `.unavailable(because: String?)` (App/UI/Unavailable.swift). nil
  is a normal button. A reason fades it to 45%, stops its action, and a press
  (click, Return or Space on it, or its own shortcut, passed as `shortcut:`)
  opens the house popover (`greenroomPopover`, one 230pt line of `.callout`)
  under it. It leaves after 4 seconds or on the next click.
- **Never a bare `.disabled(` on a button a person could press and wonder
  about.** It swallows the click and says nothing. `SourceScanTests` fails a
  new one unless it is allow-listed with why.
- **One function answers both questions.** The reason comes from the same pure
  function that guards the action (`ButtonReasons`, `SessionPhase.startBlockReason`);
  nil means it may run. Never a second copy of the condition for the words.
- **The words:** short, plain, say what to do next ("Pick a meeting first: New
  meeting, your personal room or a scheduled one."). Meeting or everyone, never
  class. The same sentence is the hover tooltip and the VoiceOver hint, and the
  press is announced.
- **Leave `.disabled(` alone for:** a moment of visible progress, a dependent
  control that folds away with its toggle, a menu item (a disabled menu item
  gets no click; give it `.help(reason)` where cheap), a field or slider, and
  a button whose reason is already written beside it. Never turn a destructive
  confirmation into something that runs.

### Affordances

- **An interaction belongs to the setting, not to one way of drawing it.** Where
  a control has two representations — a schematic and a live preview, an empty
  state and a loaded one — the affordance goes on a layer both wear. Build it
  into one of them and it disappears when the other takes over, usually the
  richer one, because the richer one wins by default.
- **If a caption says "drag this", something on screen must be draggable in
  every state that caption is visible.** An instruction that outlives its
  control is worse than no instruction: the user concludes the app is broken,
  and they are right.
- **Never nest an interactive layer inside content that refreshes on a timer.**
  A live preview that republishes its image rebuilds everything under it, taking
  the `@State` and any in-flight gesture with it. At Greenroom's 150ms preview
  poll that capped a drag at about seven frames, so it read as a control that
  did nothing at all. Put the interaction alongside the picture as a sibling,
  where its identity survives the refresh, and give it the picture's rect rather
  than living inside it.
- **Focus goes under the controls, not around them.** `.focusable()` takes focus
  on click, and on a container that is the same click a drag needs. Put it on a
  layer beneath: clicking bare canvas arms the keyboard, clicking the control
  works it, and the gesture sets focus itself so keys are live straight after.
- **Attach a gesture before `.position`, not after.** `.position` wraps a view
  in a container that fills its parent, so a gesture added afterwards responds
  across the whole canvas rather than on the thing being dragged. Pair it with
  an explicit `contentShape` so the hit area is the control, no more and no
  less. Ordering
  a control panel to the front on a timer is a tug-of-war with the person using
  the Mac. A small, non-interactive card that leaves on its own is not, and
  staying above a tiling pass is the whole reason it exists.

## macOS App Mapping

The app is the other half of this system. Keep it aligned.

- **Accent:** `App/Assets.xcassets/AccentColor.colorset` holds the single source
  for the app tint, `#5FA83C`, referenced only through `Brand.green`
  (`App/GreenroomApp.swift`). Not the logo's lime: as a control tint it lit up
  every button and field (decisions log, 2026-09-24).
- **Never hardcode brand colour in Swift.** `ContentView.brandGreen` still
  duplicates a raw RGB value and should use `Brand.green`. (Settings' old
  `personGreen` is split as of 2026-11-05: the drag layer's guides use
  `Brand.green`, and the sketch's green screen is `chromaGreen`, a different
  thing that happens to share the number.)
- **Amber tokens (app):** `Brand.net` (`--net`, glyphs and strokes) and
  `Brand.netText` (`--net-text` on light, `--net` on dark) in `App/GreenroomApp.swift`.
  Use them, never a raw value; three Settings tabs briefly carried their own copies.
- **No "leaves this Mac" marking (owner decision 2026-12-18):** the app no longer
  tints, tags or words anything for leaving the Mac or going through a hosted
  service. Action buttons (Upload to YouTube, Share, Save to cloud) are ordinary
  buttons in the accent. Amber stays for warnings and network or connection trouble.
- **System colours for chrome:** keep `Color(nsColor: .controlBackgroundColor)`
  and friends for surfaces so the app tracks macOS appearance.
- **No painted window background:** Greenroom surfaces (Home, Sessions, a
  session, the report, Settings, Chat, the Record view) paint no background of
  their own. They show the window's own backdrop, which macOS tints from the
  wallpaper, so the title bar, tab bar and content always match. Never add
  `.background(Color(nsColor: .windowBackgroundColor))` over a page: an opaque
  fill loses the tint and shows as a flat grey. Forms, lists and scroll views
  keep `.scrollContentBackground(.hidden)` so their default fill stays off.
  A system sidebar or inspector draws its own material, and that counts as
  the window's backdrop, not a painted fill. Browse tiles (Sessions) are
  borderless and sit straight on the backdrop; choice tiles use `.quinary`
  at rest, and grouped-form boxes keep `controlBackgroundColor`.
  Exceptions: the meeting window's video stage (black behind video), the
  floating pills and banners, which use Glass (next rule), not a hand-picked
  material (control pill, toasts, upload prompt, banners), the notes bar pill and the Cues rail preview (both
  keep `windowBackgroundColor` as a self-contained shape), and the
  participants panel's `underPageBackground`.
- **Messages (the island) and the Status pill:** every message Greenroom shows
  lives in ONE black pill that grows out of the notch, flush with the top of
  the screen and centred on it (top-centre capsule, 6pt under the menu bar,
  without a notch). There are no top-centre cards. The island is pure black with
  no second-colour band; a failure speaks through an amber icon, amber text
  (`Brand.netText`) and amber buttons (`Brand.net`). It shows one thing at a
  time, by priority: a failure (preempts everything), the recording countdown,
  the start's status (getting ready, then "Live"), then a FIFO queue of upload
  prompts and toasts, each shown after the last retracts (a 0.45s gap).
  Nothing stacks or overlaps. Sizes (body below the notch line): status 360x44,
  failure 460x44, countdown 320x56, "Recording" 220x44, toast 360x44 (58 with a
  second line), upload prompt 540x76; sizes morph with a spring, Reduce Motion
  fades. Upload prompt: amber YouTube glyph, title and ONE detail line, "Not
  now" and an amber "Upload"; the longer explanation is hover help; unanswered
  for 120s counts as Not now. End question (the bar's End, the menu, the
  shortcut): the same row as the upload prompt, red phone glyph, the prompt's
  title and a detail of up to two lines, "Cancel" and a red "End Meeting for
  All" (or "Leave Meeting"); it takes the floor at once, ahead of the queue,
  and unanswered for 15s counts as Cancel. It replaced the alert, which showed
  on the main window's Space rather than where End was pressed. Toast: icon plus one line (and an optional short
  second line), 2.5s; a failure 4s, or until clicked if it has an action; a held
  "working" toast is replaced by its result. Countdown: a 34pt rounded number
  ticking 3, 2, 1 with a spring scale-in, "Recording starts" and a small Cancel
  (Esc cancels); on go it morphs to "Recording" for 1s and retracts. Never
  inside a Greenroom window. Non-activating, over the menu bar, on all Spaces.
  The upload prompt's glyph and button are the app green (no marker for what leaves the Mac, 2026-12-18).
  Rules and sizes: `IslandQueue`, `IslandRules`, `NotchGeometry` in
  `App/UI/NotchStatusRules.swift`; drawing in `App/UI/NotchPillView.swift`.
- **The island with a room open (2026-12-31):** black in both appearances
  (`Brand.island`), the rooms' own faces, white words, the second line
  `Brand.islandMuted`, an icon in a round chip. Honey asks for attention; red is
  only recording and destructive presses. Buttons are pills: white fill with ink
  words for the main one, `Brand.islandButton` for the rest. It grows out of the
  notch, flush top centred; without a notch it is a black capsule 6pt under the
  menu bar, gone when there is nothing to say. Everything that happens by itself
  is said here and nowhere else, one at a time: news about 3s with no OK button
  (longer while pointed at or read aloud), a question until it is answered, an
  urgent problem before everything. Choices grow downward, at most three rows,
  the last "More". A second line at 360pt wide; more opens on a press. The count
  down is here only: red dot, "Recording in", 3 2 1, Cancel, and when the take's
  picture differs a 420pt card with that picture and "This will be recorded".
  Never takes keyboard focus, never on a display the people see, left out of
  captures, same springs, Reduce Motion fades. What the person opened themselves
  (menus, Share choices, "End?" questions) does not move here. Code:
  `App/UI/RoomsIslandView.swift`, `IslandCardRules.swift`, `IslandShape.swift`.
- **Glass:** floating controls, HUDs, banners, toasts and pills (anything that
  floats over content) use `.greenroomGlass(in:interactive:)` from
  `App/UI/Glass.swift`: real Liquid Glass (`glassEffect`) on macOS 26, a
  regular material with a hairline before that. AppKit panels use
  `GreenroomGlassAppKit.makeBacking` (`NSGlassEffectView` on 26, the HUD
  visual-effect view before) on a non-opaque, clear-background window.
  We never apply glass to content (pages, cards, lists, docked bars). System
  sidebars, inspectors and toolbars draw their own; in-content control bars
  (the Record view, transport) may use `.greenroomGlassButton(prominent:)`.
  Never hand-pick a material (`.regularMaterial`, `NSVisualEffectView`
  and friends) for a floating control. Text on glass uses semantic styles
  (`.primary`, `.secondary`), never hardcoded greys, so vibrancy works.
- **Chrome is the system's:** navigation and window actions live in the window
  toolbar: Back (⌘[ / Esc), the page title as the subtitle
  (`.navigationSubtitle`, never `.navigationTitle` until the main window is
  found by identifier), search (`.searchable`), sort and filter menus, and
  page actions. Collections with filters use `NavigationSplitView` with a
  `.sidebar` List, `Section` headers and `.badge` counts; a page's secondary
  work goes in an `.inspector`. Never hand-draw a back button, search field,
  sidebar row, segmented tab bar or window toolbar. On macOS 26 the system
  gives these glass; we add none of our own.
- **Segmented switchers:** one shared `GreenroomSegmented`
  (`App/UI/Segmented.swift`); the selected segment is Brand green with a white
  semibold label; the selection slides (a `matchedGeometryEffect` spring on every macOS
  version; no glass inside the row, it blurred the labels); Reduce Motion crossfades; never a native tinted `Picker` that
  jumps, and never a hand-built second switcher. A row of picture choices is
  not a segmented control; it follows the tile rule below. **One exception:**
  the watch page's side panel (Moments / Transcript / Links) uses the shared
  `GreenroomUnderlineTabs` (same file): plain labels, a sliding 2pt Brand green
  underline, a hairline under the row. Nowhere else.
- **Cards and tiles:** one style (`App/UI/Tiles.swift`,
  `.greenroomTile(role:radius:)`), and every clickable tile has a hover lift.
  Browse grids (Sessions) have no lasting selection, only a keyboard focus
  ring. Choice tiles (Settings, onboarding) rest on `.quinary` and show
  "chosen" with a 2pt accent ring and a checkmark, never a green wash.
- **Type:** system font throughout. Mono (`.system(.body, design: .monospaced)`)
  for the same machine-fact content as the site.

### Settings density

Keep Settings visual without making each choice another two-row card. Put a
small illustration or glyph beside its name, with a minimum 40pt click target.
Keep labels at the normal system size. Group related controls in one section;
use hover help for explanations and disclosures for advanced tools. Summary
flows should be compact enough to leave the controls visible. The Webcam
preview starts at 224pt high and can expand to 360pt for fine adjustments;
its size and placement controls stay below it and share the canvas width.
Pair compact, related settings side by side when their labels and controls fit
comfortably: angle readout beside switching controls, upload behavior beside
visibility. Device selection belongs in a native dropdown rather than a grid of
cards. Keep device names, disconnected selections and refresh actions available.

## Greenroom Rooms (the new interface, `rooms.newInterface`)

The web app's look (`server/short-link/site/app/app.css`), approved 2026-12-24 (`plans/rooms/look/`). It
replaces `plans/rooms/mockups.html`; behaviour stays with `plans/rooms/PLAN.md`. Only the rooms window: the
everyday interface keeps everything above. Where this section differs from the rest of this file, it wins here.

- **Font:** Mona Sans everywhere (`Kit/RoomsAssets.swift`, licence in `App/UI/Rooms/Resources/`). Words 450,
  medium 520, headings 600, tight (-0.03em). Sizes 52, 34, 30, 24, 22, 18, 16, 15.5, 14 (`RoomsTextSize`).
- **Colour** (tokens in `enum Brand`, never in a view): white page; sand `#F5F2EC`; honey `#EBC183` for the one
  inviting card; ink `#0E2416`, body `#2B3A2F`, faint `#5A6A5E`, line `#E8E1D5`; deep green `#00401C` for main
  buttons and the chosen tab; `#2F6118` for green text; lime only as a fill; red `#B42318` for Stop.
- **Light only**, also when macOS is dark. Controls on video are white and read on any picture.
- **Shape:** cards 32 (hero, picture, panels) and 24 (room cards); pill buttons 44 high; a quiet button is sand,
  white on a card. A 68-point top bar. No grey strips, no olive tint, no small framed boxes.
- **Photos:** five, from the site. The opening uses the hall; each room keeps one, picked from its id.
- **Motion:** at app start only, the photo fills the window, the greeting rises, and it settles into its card
  while the rest rises (2.8 s; any click or key skips it). Back from a room: a short rise. Into a room: the
  card's photo grows to the picture, blurs and clears into the camera (`Kit/RoomsOpening.swift`). Curves:
  out `(.16,1,.3,1)`, in and out `(.7,0,.15,1)`. Reduce Motion: fades only.
- **The room page** (2026-12-24, wins over the drawings): nothing of ours covers what is recorded. The control
  pill keeps one place at the foot of the page; while recording the picture ends 12 points above it, so Stop
  never moves. It does not fade. "Recording 5:12" and the other pills sit in the middle of the title bar (icons
  only when there is no room for words). The picture keeps its 16 by 9 shape with its own corners, no dark
  bands; only your camera alone, not recording, fills and crops. A problem or a short message is one compact
  white pill above the picture, never a strip over it.
- **Where the picture sits** (`RoomPictureFrame`): as large as fits, centred between the title bar and the
  control pill. Anything but your camera alone ends above the pill, so no face or name is ever under it. Your
  camera alone is never cropped beyond 4:3 or 2.2:1. The card keeps the full height. The countdown dims the
  picture only.
- **More** is one kind of row, icon and words, at most eight. Pause and Save a clip are on the recording card
  and the Record menu. Every bar menu's arrow has its own thin space beside the icon.
- **A button that must wait** keeps its colour, a little quieter, and says why in words ("Saving").
- **The Everyone grid in a room** centres its last row, so three people leave no hole.

- **Cards beside the picture:** one header (`Kit/RoomsCardHeader`): title or tabs on the left, close on the same
  line, Back above. Words are left-aligned. A code to type is large on white with Copy (`Kit/RoomsCode`), and a
  link on its way shows soft squares in the code's place. Faces are round.
- **One dialog** (`RoomsDialog`) for every question, buttons together at the left.
- **Sizes:** rows 15.5, second lines and small buttons 14, nothing under 13. Times read 2:31, 48:20, 1:10:10. No
  fixed-width figures (their zero is slashed): a running clock uses `RoomsDigits.steady`.
- **People:** a row says Guest, Helping you, This Mac or Phone, and what they do now ("Showing their screen").
- **Settings:** with no picture, the room's sand placeholder; a room's picture fills the frame.

## Who-sees icons

One language everywhere (title bars, the Layouts canvas, the bar, Home, menus), from `App/UI/VisibilitySymbols.swift`.
Never spell these SF Symbol names elsewhere.

- Eye: `eye` in amber (`Brand.netText`, `MeetingTheme.netNS` in the meeting) means everyone sees it; `eye.slash`, neutral, means only you. It means nothing else.
- Starts hidden on my screen: a dashed outline (same dashes as the camera's Only everyone), never an icon.
- Camera: `video.fill` on, `video.slash` off (quiet tint, never red), Only me wears an `eye.slash` badge, no device is `video` with a `?` badge.
- Stop video (Zoom's full video off, not a camera state): `video.slash.fill` in Zoom's red (`MeetingTheme.red`). Red means the meeting gets nothing from you, like a muted mic.
- Share `rectangle.on.rectangle`, Show on screen `rectangle.dashed`, Blur `aqi.medium`, hide meeting window `rectangle.slash`.
- Can't see you (the camera finds nobody) `person.fill.questionmark`, two displays `display.2`, an empty layout `rectangle.dashed` (same dashed rectangle as Show on screen: a placeholder, "Nothing moves").
- Words: "Everyone sees this", "Only you", "Starts hidden on your screen". Never "class".

## Open drift to fix

Ranked by user-visible impact. None of these block anything today.

1. App accent `#5FA83C` is retired in favour of the logo pair. Update the
   colorset and `ContentView.brandGreen`. **Partly done 2026-09-18:** `Brand`
   now carries `text` (`--brand-green` #2F6118, dynamic - the lime in dark
   mode, where it passes) and `fill` (`--accent-lime` #78C000), and Screenroom
   uses them. The colorset itself is still `#5FA83C`; changing it re-tints
   every control in the app and wants its own pass. (Site side done 2026-09-03: every
   page's `--green` is `#2F6118`, `--green-hover` is `#00401C`, and the
   how-it-works diagram strokes no longer hardcode `#3D7A22`.) Superseded
   2026-09-24: the app accent STAYS `#5FA83C` (see the decisions log). The new
   mark's app side is the app icon, `LogoMark` (with a dark variant) and a
   one-colour name in the window header.
2. The DMG background (`Branding/dmg-background.tiff`, drawn by
   `scripts/dmg-background.py`) still sets the retired two-tone lime name.
   Redraw it for the new mark before the next DMG.
3. ~~Amber diagram labels under 14px move from `--net` to `--net-text`.~~
   Done: every amber text rule on the site uses `--net-text`; `--net` remains
   only as a border or fill.
4. `docs/index.html` h2 scale differs from `docs/how-it-works.html`. Adopt the
   canonical scale above.
5. Border radii collapse to the four tokens.
6. Off-scale gaps round to the 4px scale.
7. ~~`docs/index.html` brand logo links to `href="#"`.~~ Done: every page's
   brand link points at `index.html`.

## Decisions Log

| Date | Decision | Rationale |
|------|----------|-----------|
| 2026-11-26 | Stop video gets Zoom's red filled video.slash; camera state Off becomes the quiet outline | Off was red video.slash, the same look Zoom uses for stopped video, yet Off still sends the shared screen. Stop video (spec R49) needed Zoom's own mark, so Off took the neutral tint its icon language already gave it. The two now differ in shape and in colour, so colour never carries the meaning alone. |
| 2026-08-18 | Codified the shipped system instead of proposing a new one | Two live pages and a shipped app already share a coherent language. A rebrand would orphan all three with no budget to redo them. |
| 2026-08-18 | Brand greens become a two-role pair from the logo | Four unrelated greens existed across site, app and logo. The logo already pairs a deep green with a lime highlight, and splitting by role also fixes link contrast. |
| 2026-08-18 | `--accent-lime` barred from text | Measured 2.25 contrast on white, failing AA at every size. Safe as a fill and as the macOS tint. |
| 2026-08-18 | Added `--net-text` `#96600A` | The existing amber measures 3.68 and is used for 9.5-11px diagram labels. This is the nearest value that passes AA body text. |
| 2026-08-18 | Kept the system font stack | This is a Mac utility, so SF on the site reads as platform-native rather than as a skipped typography decision. Revisit only if the product moves beyond macOS. |
| 2026-08-23 | The participant panel opens on the first frame of a start, showing named steps | The reference display was blank from Start until the meeting connected — several seconds of OBS, virtual camera, meeting creation and SDK auth. Every step already wrote a line to `statusLines`, but that log is collapsed by default in a window on another display, so the work was visible to the app and not to the person waiting. Named steps rather than a spinner because a start that hangs should hang visibly, on a step you can point at. |
| 2026-08-23 | A panel never ends in dead space: the rail's tail carries a priority block | The bottom of the rail was 126pt of nothing. Rather than grow the picture into it, the space now shows whatever most needs the teacher — people waiting, then hands up in raise order, then the session card. Strict priority because only one thing can be most urgent, and never blank because a block that empties out has moved the hole rather than filled it. |
| 2026-08-23 | Self view sized for the media, capped at seven cells and fitted to height | Five-across was chosen for the button grid, so the picture paid for the buttons' comfort, and 60pt margins bought nothing once the column was capped. Seven cells with 24pt margins nearly doubles the picture area for an 88pt wider rail, and it clears Zoom's six-button group in one row where five forced a wrap. Height now bounds it too, so the priority block stays above the fold. |
| 2026-08-23 | Rail width derives from its content, not from a fraction of the display | Once the column was capped, the old 0.62 empty-room fraction only bought margin: a 926pt rail wrapping a 396pt column in 265pt of nothing each side, on the screen a teacher opens into before every class. The ceiling is now the widest column plus margin (540pt); the fractions survive only to shrink the rail as the class fills. |
| 2026-08-23 | Participant rail is one stacked, capped, centred column at every width | The rail had a second shape above 672pt that put the controls beside the self view. That width is the empty room, so it was the first thing a teacher saw every single class. Stacking alone was not enough: a bare stack at 1190pt drew a 669pt slab of video with the buttons wrapping fourteen across, so the stack needed a column capped in cells and centred. |
| 2026-08-18 | Promoted mono to an identity role in section eyebrows | Gives the brand a typographic signature without abandoning the platform font, and reinforces the technical-honesty posture of the transparency page. |
| 2026-08-24 | The participant view exists whether or not a second display does | With Zoom's own UI on a single screen it opened nothing at all, because the toggle conflated two questions: whether the gallery WINDOW exists (Zoom's dual-screen mode) and which DISPLAY it goes to. The window is worth having either way, so it now opens behind the workspace and stays one Mission Control away, instead of being withheld for lack of somewhere pretty to put it. |
| 2026-08-24 | Full screen on the reference display means covering the menu bar and Dock, not a Space | Both participant views already filled the display's bounds, but at `.normal` level the menu bar and Dock still drew on top, so it read as not-quite-full-screen. Raised to `.statusBar` rather than calling `toggleFullScreen`: a window in a Space cannot be re-framed, which is the exact reason the Zoom-UI placer has to eject its gallery from fullscreen every time it finds it there. |
| 2026-08-24 | A background window is pushed back only when it surfaces unfocused | The SDK raises its own windows on state changes, so one `orderBack` does not hold. Re-asserting every tick would fight a teacher who deliberately opened the roster, so the correction is limited to the case that is unambiguously not them: frontmost, but never focused. |
| 2026-08-24 | No pop-out window for the live speaker; ⌥⌘Z toggles featured layout instead | Zoom's custom-UI capability matrix is explicit — "Multiple windows: No (regions in 1 container)"; SDK-rendered video cannot leave the container's window, and the re-parenting experiment drew black in a visible, correctly sized window. A pop-out would need the raw-data pipeline, which is a separate feature, not a layout choice. **Corrected 2026-11-11:** the premise was wrong. The speaker window rendered through the same container as the panel (one element's view in a second window; commit 028a189 shows it drawing), and the black screen of this date came from moving a view that was already rendering into another window, not from using a second one. Video can sit in more than one window: it is a design choice, not a rule of the SDK, though it leans on the deprecated `createVideoElement:` and Zoom does not document it. The speaker window itself is gone (see 2026-11-11, the meeting window), so the ⌥⌘Z outcome stands but for a different reason. |
| 2026-08-24 | The full-display participant panel runs at normal window level (supersedes the .statusBar cover) | Covering the menu bar and Dock also covered every other window on that display — the reference monitor became single-purpose, reported live. Filling the display at normal level keeps it usable; the menu bar over the top sliver is the accepted price. |
| 2026-09-03 | The transparency page names the built-in browser's traffic as its own channels, not as "the main app's" | Greenroom Browser moves page loads into Greenroom's process, and the search-suggestion switch sends keystrokes to Google. Both are new facts about what leaves the Mac; the page's whole argument is that the list is complete, so they get their own cards, the system map gets a fourth amber link, and the hero says which two things leave without being asked. |
| 2026-09-04 | The main window grows only downward from an anchored top edge; the status log is hidden by default behind one toggle, Manual controls a pull-down | Two disclosures resized the window, and AppKit keeps the bottom-left corner on a content-size change, so every expansion sent the window climbing the screen while the rows above reflowed. Now the frame is set with the top edge held: the controls stay under the cursor and only the bottom edge travels, animated. The log stays closed by default (the teacher's call: it is diagnostic detail) but its line count sits on the toggle so "something happened" is visible without opening it. Three manual buttons used a few times a term become a menu that opens over the content instead of pushing it. |
| 2026-09-04 | Settings tabs share one grammar: grouped form, title + one-line subtitle left, control right | Layout used the grouped form while the other tabs used the column form with paragraph captions, so the tabs zigzagged and read as walls of text. A switch earns one sentence; the paragraphs live on the Guide and Privacy pages. |
| 2026-09-04 | The class transcript is saved into the class folder, and every "never written" claim was rewritten to match | Asked for directly: the teacher wants the record of what was said, beside the recording. The old promise ("the text stays in memory", "never written") appeared in the privacy page, the pipeline diagram, the capability table, the settings copy and two log lines, so all of them changed in the same commit rather than leaving the docs asserting something untrue. The claim that survives, and is still true, is the one that matters: the audio and the transcript never leave the Mac. Written per sentence as it lands, so a crash keeps what was said, and a switch turns it off. |
| 2026-09-04 | Cues ships with word patterns, not the model, and the model is a labelled opt-in | Both were scored against a recorded 45-minute class. Word patterns: 16 lookups, 90% recall, 56% precision. Apple's on-device model: 100% recall but 264 lookups and ~254 wrong cards at 3% precision, and no filter fixed it - confidence is uniformly 1.0 for right and wrong alike, and every phrase-shape filter tried moved precision by 2-3 points. A wrong card is an interruption on the reference display mid-lesson, so the precise detector is the default and the model is a switch that says plainly it finds more and interrupts more. |
| 2026-09-04 | A named product's own homepage is a card, fetched by guessing the domain and checking the title | The recording showed the teacher searching a product and opening its site within seconds; no free API returns an official website (Google Custom Search shuts down 2027, Brave dropped its free tier, DuckDuckGo only echoes Wikipedia). Guessing the domain from the name and verifying it is the honest version: it visits the product's own page, the same one the teacher would, never a search engine, and reads only as far as the title. A parked domain fails the title check. |
| 2026-09-04 | "No AI" becomes "No cloud AI" across the transparency page | Cues runs Apple's speech and language models on the Mac, so the old chip and the "orchestrator (no AI)" label would have been false the day it shipped. The claim that survives, and is drawn, is where the models run and what crosses: the microphone stream into Greenroom is a thick green line because it never leaves; the lookups are a thin amber line because a few words do. Off by default, and the page says so at every mention. |
| 2026-09-04 | Cues's cards are a rail block under the needs block, and a menu-bar popover otherwise | The reference display is the teacher-only surface the panel already owns, and the rail's discipline (fixed pool, in-place updates, one measuring/placing walk) is exactly what a poll-driven card list needs. With no panel, an AppKit status item and popover because a SwiftUI menu-bar extra with a window style activates the app, and a card must never pull Greenroom in front of the page being read. Exactly one waveform in the menu bar at a time: on GR while the rail is the surface, on its own item otherwise. |
| 2026-09-18 | Screenroom takes its picture from a local camera, not from the meeting | The Meeting SDK renders into one container and its video cannot leave that container's window (see 2026-08-24), so an evaluator's view of a remote student can only be built inside the participants panel and can only be tested by running a real class with a real second person in it. A local camera opens with no session, no OBS and no credentials, so the note box — which the plan calls the binding constraint — can actually be worked on. It is also the in-room case, which is half the product. **Corrected 2026-11-11:** "its video cannot leave that container's window" is not true; a remote student's video can be drawn in a window of its own with its own element from the same container. The choice of a local camera still stands, for the reason that remains: it opens with no session, no credentials and no second person, so the note box can be worked on. |
| 2026-09-18 | A Screenroom note is stamped from its first keystroke, not from Return | The moment worth marking is the moment the evaluator noticed something, and that is when their hands moved. Everything after is them finding the words. A long note is exactly the kind worth writing, so stamping on Return would push the most considered notes the furthest from the thing they describe — fifteen seconds of typing is fifteen seconds of drift on the note that mattered most. |
| 2026-09-18 | The Screenroom window borrows the Classroom Console's shape: media primary, a fixed 320pt column beside it | Two windows in one app should not disagree about what a side column is. The console settled on 320pt fixed precisely so arriving content cannot move the thing being watched, and a note list grows constantly — it is the same problem Cues cards posed to the rail. The composer sits at the foot of the notes column rather than under the picture, because a note is written into the run of notes. |
| 2026-09-18 | Screenroom' second pass reads the notes, not the video, and runs on-device | The plan costed a video pass and a notes pass; the notes pass is a few hundred words of text where the video pass is a batch job with a bill. It is also the one with the higher ceiling, because the notes hold the thing no footage analysis recovers — a human in the room deciding what mattered. On-device through the same FoundationModels framework Cues uses, so there is no key, no bill, and nothing about a student's performance leaves the Mac. |
| 2026-09-18 | When Apple Intelligence is unavailable the pass still runs, and says which engine wrote it | Apple Intelligence is off on most Macs and absent from all of them before macOS 26, so a report that failed there would make the feature conditional on a setting the teacher may not control. The counted engine claims nothing it cannot show — how many notes, across how long, where the longest silence was. An analysis written by a model and one counted from timestamps are different kinds of claim, so the file records which it was and report.md prints it. |
| 2026-09-18 | Cohort consistency is arithmetic and is kept away from the model | It is the one output whose entire purpose is to be shown to a student arguing about a grade. A model asked "were these marked consistently?" answers confidently either way and cannot show its working. Means, spreads and one correlation can. |
| 2026-09-18 | The speaker's report and the marker's report are different documents | The cohort findings are about the marker, not the student: "marks drifted downward through the session" is a fact about an afternoon, and putting it in the student's copy invites an argument about somebody else's grade. The teacher's copy carries them, because when a grade is questioned the person answering should already have looked. |
| 2026-09-18 | A remote presenter is captured from the window they appear in, not from the meeting SDK | The SDK renders into one container and the video cannot leave that container's window (2026-08-24), and a second container is ruled out by the capability matrix, so Screenroom cannot ask it for a student's video. Pointing at the window works with the participants panel, the native Zoom app, Meet in a browser and a recording being played back — and unlike anything through the SDK it can be tested with no meeting and no second person. System audio, not the microphone: a window on screen is heard through the machine playing it. **Corrected 2026-11-11:** the SDK does not limit video to one window, so a second container is not what rules the SDK out here (and Screenroom still cannot ask it for a student's video without a real class). Capturing the window a presenter appears in stands on its other merits: it works with Greenroom's own meeting window, the native Zoom app, Meet in a browser and a recording played back, and can be tested with no meeting and no second person. |
| 2026-09-18 | Screenroom' second evaluator arrives as a file, not a connection | Notes are already files, so a second evaluator is a second notes.jsonl and merging is a union by id. A transport buys a server, a pairing flow, a mid-presentation failure mode and an answer to "what if the TA's laptop sleeps", all to save an email. It can be added under the same merge later without changing anything above it. |
| 2026-09-18 | The speaker-facing note view is opt-in per presentation and is never remembered | Live notes make it coaching; notes afterwards make it evaluation. A stored preference would mean a teacher who once coached a rehearsal is silently still coaching in an exam three weeks later, and the student would be the one to find out. Screenroom opens as an evaluation tool every launch. |
| 2026-09-18 | Greenroom's "no screen-capture code" claim was rewritten the moment it stopped being true | The transparency page's whole argument is that its list is complete, and it said in as many words that Greenroom contains no screen-capture code. Screenroom' screen engine made that false. README, guide and the page were corrected in the same commit: the code exists, the feature is held back, macOS never asks in this release, and when Screenroom ships this becomes a fourth permission. Same rule as the 2026-09-04 transcript rewrite. |
| 2026-09-18 | Screenroom exports the presentation with the notes drawn into it, and a subtitle file beside it | A document the student reads separately makes them cross-reference a scrubber against a page. Watching yourself lose the thread while the sentence appears is the same information with the work taken out. Two forms because they are good at different things: burned in is one file that plays anywhere and cannot lose its notes but costs a re-encode; a .srt is instant, lossless, toggleable and taken by YouTube, but is a second file a student may never open. A card leads its note by two seconds, because a note is stamped at its first keystroke and the moment is already under way. |
| 2026-09-18 | Screenroom hands presentations to the agent you already run, rather than adding an API key | A teacher paying for Claude Code or Codex already has a large model and a shell; Greenroom asking for a second key to reach a worse one is a tax on both of us. So there is no account, no key and no model setting: Screenroom writes a brief and runs your command in your login shell. The cost is that this is the only feature whose destination Greenroom cannot describe, which is said plainly in the window, the README, the guide and the transparency page rather than buried. Off by default. |
| 2026-09-18 | The agent is given stills and a transcript, and is told in the brief what it therefore cannot judge | No coding agent watches an .mov, so one handed a video file answers confidently about a file it never opened. Stills every twenty seconds support posture, reading off a screen and what is on the slide; they do not support gesture, pace or eye contact, and the brief says so outright. A confident sentence about something unobserved is worse than no sentence, because the teacher reads it to a student. |
| 2026-09-18 | Screenroom refuses to transcribe rather than let SFSpeechRecognizer fall back to Apple's servers | The API returns results either way and says nothing about which happened, so a missing on-device model would quietly send a recording of a named student off the Mac. supportsOnDeviceRecognition is checked first and the Mac is told why it cannot. |
| 2026-09-18 | Screenroom transcribes with whisper, not with Apple's recogniser | Apple's is built for dictation and smooths disfluencies away before returning the text, which is correct there and fatal here: ScreenroomSpeechMetrics exists to count exactly the words it removes, so a filler count taken from it measures how well Apple deleted the evidence and reads as a confident zero beside a student's name. Measured on identical audio: whisper kept every "um", "uh", "like" and "you know", each with a millisecond offset. Apple's stays as a fallback for a Mac without whisper, with the filler count switched off and a sentence saying why. |
| 2026-09-18 | speech.json records which engine transcribed it, and fillerCount returns zero when it was not verbatim | A number that cannot be trusted and does not say so is worse than no number. The guard is on the count itself rather than on each reader remembering to check, because the readers are a report, a window and a brief handed to somebody else's model. |
| 2026-09-18 | Marks is renamed Screenroom | Two reasons, neither of them taste. "Marks" already meant something else in this app — ⌥⌘1/2/5 marks the last few minutes as a clip, and the Sessions window says "Marks appear here afterwards" — so one word covered two unrelated things. And it named the smallest part of the feature: the scores are one tab, while the notes, recording, transcript, clips, report and agent pass are the rest. Screenroom is the room where a recorded performance is watched back and assessed, it is one word of the same shape as the app it lives in, and the pairing states the whole product: Greenroom is where you wait before, Screenroom is where you watch it back. |
| 2026-09-18 | Screenroom drops per-note clip cutting and multi-evaluator note import | Both were built, verified, and cut the same day. Clip-per-note predated the annotated video export and was redundant once it existed: a student watching presentation-with-notes.mp4 sees every note in place without opening twenty files. Import answered a case nobody had raised, and without a transport it amounted to "have your TA email you a file" — while being the only door to two hundred lines of agreement analysis that could otherwise never run. The shared lesson: each was a reasonable idea, implemented well, and of no use to the person the tool is for. The question that catches this is not "is this good" but "who asked". |
| 2026-09-18 | The report gets its own window, and every chart in it is one series | It was living in the 320pt notes column, where the summary wrapped to nine lines and the speech figures were four sentences carrying numbers a chart answers at a glance. One series throughout is not a limitation, it is the subject: this is one student's presentation, so a categorical palette would be colouring rows by their position in a list. One series means one hue, no legend (the heading names it), and grey for everything that is context. Nothing needs a colourblind pass because nothing asks a reader to tell two colours apart. |
| 2026-09-18 | Three things in the report are deliberately not charts | The four headline numbers are stat tiles, because a one-bar bar chart is the classic way to turn a number into a worse number. A rubric line is a ratio against a limit, so it is a meter, not a bar on a shared axis — five maxima on one axis compares things that are not comparable. The notes are marks on a time axis: they have position, not magnitude. |
| 2026-09-18 | No amber in the report, even for "worth checking" | Amber means "leaves your Mac" in this app and red is reserved for the "what it never does" claims, so neither is available as a warning colour. The consistency findings carry an icon and a label instead — which is what a status mark is supposed to do anyway, since colour alone never encodes state. |
| 2026-09-18 | Export asks where the file goes | Writing report.md into the presentation's folder is right for a file the app owns and wrong for a document about to be sent to a student: it lands somewhere they did not choose under a name they did not pick. PDF is rendered from the dashboard itself rather than laid out a second time — a second layout is a second thing to keep in step, and the point of the PDF is that it is what is on screen. |
| 2026-09-18 | Screenroom's analysis becomes one button; setup moves to Settings | It had grown six controls for one outcome — transcriber, prepare, agent on/off, which agent, its command, and a separate read-the-notes — which are six ways of asking "make me a report". None of them is a decision a teacher makes per student; they are decisions about the Mac, made once. Setup is a setting, running is a button. The transcriber stops being a choice entirely: Apple's deletes the disfluencies the speech analysis exists to count, so nobody would choose it and offering the choice only invited somebody to get it wrong. |
| 2026-09-18 | The engine ladder is walked automatically and named in the report | Agent when one is set up, Apple's on-device model when not, arithmetic when neither. Every stage is best-effort and the next still runs, so a missing CLI costs the extra detail rather than the report — and because the report prints which engine wrote each part, a degraded run is visible rather than silent. |
| 2026-09-18 | Sessions and Past Presentations become one window | Two lists of ~/Documents/Greenroom is one too many, and the split was an accident of build order rather than a distinction a teacher would draw. It also left the analysis unreachable for what Greenroom mostly records: a class has a video, a microphone track and a teacher who was in the room — everything the analysis needs — and was invisible only because the library looked for notes.jsonl. The notes are what a presentation has EXTRA, not what makes a folder worth opening. Merged INTO Sessions, which already had the player, clips, YouTube links, delete and rename; porting those into the newer window would have risked shipped features to save writing one pane. |
| 2026-09-18 | Screenroom's tabs flatten into the Sessions tab bar instead of nesting | Reported from a screenshot: an "Analysis" tab that itself held a segmented control of Analysis / Notes / Rubric put two pickers one directly under the other with the same word in both, which reads as a bug rather than as a hierarchy. Five flat tabs is one decision instead of two and the word appears once. Measured at 352pt against a pane that is never narrower than 460, and sized to its own labels rather than to a number that goes stale when a tab is renamed. |
| 2026-09-18 | The detail pane has one left edge | The tab picker was centred while everything under it was leading-aligned, so the detail had three different left edges — picker, buttons, body — and no reason for any of them. |
| 2026-09-18 | An empty pane is centred, with its action in it | "Not analysed yet" plus a grey paragraph at the top of a thousand points of nothing reads as a page that failed to load. Centred, with the button that fills it, reads as a page waiting for you. Same shape for every empty state in the pane. |
| 2026-09-18 | The rubric stops being a form and becomes an output of the analysis | Five criteria and a row of buttons asked a teacher to do data entry for a judgement the same pass was already in a position to make, having read the notes, the transcript, the stills and the counted speech. Every mark now carries its reason next to the number, because a score with nothing behind it is an assertion rather than feedback — survivable while a teacher typed both and could remember their reasoning, not survivable when something else marks and the student asks why. rubric.json records markedBy: a mark from a model reading a transcript and one from a teacher who was in the room are different claims. |
| 2026-09-18 | The marking-drift finding is removed, because it can no longer be true | It existed for premise 3 — you grade twelve students on a Friday afternoon and your standards drift where you cannot see it. An engine marking each student in a separate run has no afternoon and no fatigue, so the order-effect correlation could only ever report noise. Deleted rather than left in. The plainer comparison survives: where this student sits against the group, and whether any single line is out of step. |
| 2026-09-18 | A step that cannot report progress gets a spinner, not a bar at zero | Reported from a screenshot: the agent stage held a determinate bar at 0% for two minutes, because an agent reports nothing until it answers. A bar that does not move is not a progress bar, it is a picture of a hang, and that is how it was read. Determinate where something can fill it, indeterminate where nothing can — and three things true either way: which step of how many, elapsed time, and the last complete line the tool printed. |
| 2026-09-18 | A running pass shows the tool's stderr, never its stdout | The waiting state was streaming the agent's stdout, which is the ANSWER — so the report's own sentences appeared a character at a time, truncated mid-word, presented as if they were progress. Progress goes to stderr in both whisper and the agent CLIs. The display also keeps whole lines rather than the last N characters, for the same reason. |
| 2026-09-18 | Stop kills the child process as well as cancelling the task | A cancelled Swift Task leaves the CLI running — whisper burning a core, an agent still spending tokens on an answer nobody will read — because a child process knows nothing about Swift concurrency. Verified: a cancelled Task leaves it alive, terminate() ends it, and the stderr reader finishes rather than hanging when it does. |
| 2026-09-18 | The agent step says what the agent is doing, read from its event stream | Everything before it takes seconds and it takes minutes, so a spinner and a step counter were barely better than the stuck bar they replaced. Both CLIs stream structured events on request; the window now shows "Reading transcript.txt", "Looking for frames/*.jpg", "Thinking… (turn 3)". The answer arrives inside the same stream, so stdout is read rather than displayed — which was the original problem. |
| 2026-09-18 | Notes can be added while watching the recording back | A class recorded through Start has none at all, and a presentation usually ends with fewer than intended, because typing while somebody is speaking is the hardest part of the job. A note added afterwards is stamped at the PLAYER's position rather than at the first keystroke: the live window corrects for the evaluator being behind the moment, but here the recording was scrubbed to the moment deliberately, so the playhead is already the answer. |
| 2026-09-18 | In Sessions the recording is not a tab; the work is | The player lived inside a Recording tab and the notes inside a Notes tab, so writing about something at 3:12 meant leaving the video to do it. Reported as "I am having to add notes without even being able to watch the video live". It was also a correctness bug: the playhead kept running while you switched and typed, so the note landed wherever the video got to. The picture and its scrubber are now permanent; the tabs below switch only Clips, Transcript, Analysis and Notes. It also fixes a category error — Recording and Transcript are views of the material, Analysis and Notes are work on it, and four peers in one row said otherwise. |
| 2026-09-18 | A note added while watching back is stamped at its first keystroke | Read at Return it drifted by however long the sentence took: 3:12 became 3:31. Frozen at the first keystroke it is right either way — paused, the same number; playing, the moment you reacted. The live window always did this; the two paths now follow one rule for the same reason. |
| 2026-09-18 | The Analysis tab is a glance; the report is the document | It printed the whole summary at 15pt into a pane a few hundred points tall, so a five-line paragraph became a fourteen-line wall you scroll. Reported as exactly that. The pane now carries four small numbers, at most three one-line things to change, and the door to the report. A paragraph is the report's job. The same four numbers appear there at four times the size, which is the difference between a glance and a document. |
| 2026-09-18 | Sidebar widths come from the row label, not from a guess | Sessions reserved 240pt minimum for a row whose longest label measured 149pt, so the video paid ~90pt for nothing. Dropping the seconds from the timestamp — the file size already disambiguates two recordings in one minute — takes the label to 132pt and the floor to 180, measured with room to be wrong in. The weekday stays: a teacher looks for Friday's class. |
| 2026-09-18 | Sessions is two lists behind one toggle, not one list of both | Classes and presentations are both sessions and are not the same thing, and mixing them is what made the sidebar unreadable: a row called "Test1" is a class or a student depending on which half of the app you were in. The kind is told from the FILES — Screenroom writes presentation.mov, a class is whatever OBS wrote — so a folder copied from another Mac, or one made before the distinction existed, still classifies correctly. The counts sit on the toggle so an empty list is explained by the tab rather than reading as lost work. |
| 2026-09-19 | Sessions filters on All / Greens / Screens, and unnamed folders use the same words | "Classes" and "Presentations" are words this app does not otherwise use, and naming its two halves after their contents throws away the vocabulary everything else is built on. Greenroom makes Greens, Screenroom makes Screens. An unnamed session is "Green - <when>" or "Screen - <when>" so a folder carries the same word as the tab it appears under. The exception is report.md's heading, which still says "Presentation": that document goes to a student who has never seen Greenroom, and the app's private vocabulary would mean nothing to them. |
| 2026-09-19 | Screenroom's camera is not mirrored, in the preview or the file | macOS mirrors a front-facing camera automatically because the usual job is a self-view, and a self-view should behave like a mirror. This camera is pointed at somebody PRESENTING: a mirrored record puts their right hand on the wrong side and any writing behind them backwards. Set explicitly on both connections rather than left to a default — and the preview matches the file, because a mirrored preview over an unmirrored recording is worse than either, since you frame the shot against one picture and get the other. The Zoom path already did this (enableMirrorEffect(false)); Screenroom was the one relying on the default. |
| 2026-09-23 | An analysis says roughly how much is left, or says nothing | The pass named its step, its place in the run and its elapsed time, but not the remaining half of the waiting-state rule. A step with a moving bar now extrapolates from its own rate; any other step uses what it took on this Mac before, scaled by recording length where the work is per second of video. With neither known — a first run, or a step already past what it took last time — no estimate is shown, because a guess printed as a number is worse than the clock alone. Rounded to the minute so it does not tick or jitter. |
| 2026-09-23 | The report's readings say where they sit, in words, once (supersedes the dials) | Reported from a screenshot as unreadable. The four dials had 8pt captions colliding with the ring and nothing saying whether 137 was fine, and "How it landed" then drew the same three numbers again as bars. Now one card per reading: the number and its unit, a meter with the range shaded, and a sentence ("In the comfortable range", "Faster than the comfortable range") with a check or arrow so the side is carried by shape as well as colour. The sentence describes the position against the band and stops there; judging it is still the teacher's call. Across the page the type floor is 10pt and anything meant to be read is secondary, not tertiary, which all but vanished on a dark window. The map's pace ribbon is drawn on a fixed scale with the band behind it, because scaled to its own peak a steady talk drew as one solid green slab. Sentence length is hidden under three breaths, where it is only the length of the clip. The written takeaways move up to sit under the map. |
| 2026-09-23 | The report's readings become rows sorted into "What to work on" and "What went well" (supersedes the reading cards) | Modelled on Yoodli's results panel, studied from its own published screenshots: each metric is one row, its name on the left and its value in words on the right ("4 fillers, 2%", "No pauses"); opened, it reads tip, evidence, a way to hear it, and where the talk sits against the others in the library. The same row moves between groups with the result, so the teacher sees where everything landed before opening anything. The grammar is borrowed, not the look: no purple, no emoji, no drop shadows. Values are green only under "went well" — a green "No pauses" under "work on" read as praise. Pace keeps a half-dial because pace is read against slow and fast, with its three words outside the arc, and its line breaks over silences. The eight detail sections below the map are folded into the rows. |
| 2026-09-03 | The timeline page uses one series and a step line, with releases as markers | The only honest quantity available for every release is the size of the code; a step line says "this is what shipped, until the next one shipped" rather than implying growth between releases. Single series, so brand green carries it and no legend is needed; three direct labels tell the story, the table carries the rest. The build that never launched is a hollow amber marker, never red: danger is reserved for the "what it never does" claims. |
| 2026-09-24 | A new mark: one G with the teacher in it, and the name in one deep green | The old mark was a gradient cascade of panes into a device, which broke this document's own "no gradients" rule. The new one is flat, built on a single unit (the G's stroke), survives at 16px with its own small-size artwork, and reads as a letter and a person without forming a second letter ("Ei", "Gi" and "Gj" were all tried and rejected). The name drops the lime "Green" because lime fails as text at every size. |
| 2026-09-24 | The app accent stays `#5FA83C`, not the logo's lime | Tried in the app: `#78C000` as the AccentColor turned the segmented control, Start Meeting, the focus ring and every link bright lime, which read as highlighter rather than brand. The lime stays in the mark (the head) and as a fill; the controls keep the quieter green they shipped with. |
| 2026-09-27 | The rail's controls take Zoom's shape and a third of the height | Reported from a screenshot: labels sat above the icons and the cells were mostly padding. The label-on-top was a bug - NSButton is flipped and the cell was drawn as if it were not. The padding was a choice: cells stretched to divide the column, so five icons spread across 700pt, and two caption lines were reserved in every cell for long labels that wrapped. Short Zoom labels, one line, natural-width cells centred in the column, no group eyebrows, End as a red cell, and the SESSION block deleted - its meeting number and recording state repeated the top bar, and its shortcuts moved into the bar and the tooltips. 386pt of controls became 108 on the reference display, and the room goes to Cues. |
| 2026-11-11 | Sessions, a session's page and its report are pages of the main window, and toasts, the upload question and the start card draw inside it while it is in view. Supersedes 2026-09-18 "The report gets its own window" | The owner wants one window and a low profile: Sessions was a window, the report a second, and each toast or card a floating panel over whatever the teacher was doing. Now Home → Sessions grid → one session → its report, each with a Back (⌘[, Esc), and the window grows from its anchored top edge to 1180×760 for them and returns to Home's size on Back. A session is one page rather than grid plus a 400pt inspector, so the picture can have the width a picture wants. The floating panels stay for when the window is closed, minimised or covered - the class itself, where Zoom and Chrome sit over everything and a hotkey toast must still land on the screen being watched. Settings and the live-class windows are unchanged. |
| 2026-11-11 | A class start arranges nothing by default; a floating control bar instead | The owner wants Greenroom low-profile: it should not open, move or resize windows unless asked. "Arrange windows when a class starts" is now a setting, off by default and on every Mac, and with it on today's behaviour is unchanged. With it off Zoom shows its own meeting window wherever it opens, because custom-UI video can only render inside our own panel and that panel is the arranging. A small pill at the bottom centre carries mute, camera, record, chat, people, the clock and End. It is non-activating like the readiness card, so a click works the meeting without pulling Greenroom in front of the teacher's slides. The notes bar and toasts sit above it. Amended the same day: custom meeting UI works without a layout too, so a class that arranges nothing is not forced onto Zoom's own window. With custom UI on, Zoom opens no windows and nothing opens by itself; the bar gains Speaker and People buttons that open the speaker window (a plain movable window, centred on the main display the first time) and the participants panel (full-screen on the reference display if there is one, otherwise a movable window on the main display). Both show open or closed like Chat and Notes. With custom UI off the bar has no such buttons and Zoom's own window is the picture. |
| 2026-11-11 | Greenroom's own meeting window runs every meeting, and Custom meeting UI is on by default | The owner wants one calm place for a class: video in the middle, a toolbar along the foot, Gallery or Speaker above, one side panel on the right. It is the familiar shape of a meeting app and none of its look: the type, colours, radii and motion are this document's, and the brand green appears only through `Brand.green`. It is the participants panel grown a meeting form, not a rewrite. The rail is gone from this form: you are the corner preview, and Cues and the needs block head the People panel. Speaker view has its own stage element, so it works in a 1:1, and says "Waiting for others" when you are alone. One controls model, owned by the coordinator, feeds the toolbar and the floating pill; the pill is shown only while the window is closed, minimised or fully covered (0.5s debounce), and its Speaker and People buttons became one Meeting window toggle. Placement: with no layout it opens once at Start, autosaved as `MeetingWindow`, filling the reference display or else centred (never borderless); arranged with a reference display it is today's full-display panel and the chat holds the column; arranged on one display it takes Zoom's slot in Speaker view, the toolbar appearing on hover, with the chat underneath. End asks again in place rather than raising a modal, because a modal activates the app and brings the main window over what is being taught. Supersedes the live-speaker window and the 2026-08-24 "no pop-out" reasoning (corrected above). Custom UI defaults to on, with a one-time migration key `customUIMode.migratedV2`; Zoom's own window stays as the fallback until its removal. |
| 2026-11-12 | Layout templates replace the fixed main-pane + side-column split; None is the default | The owner asked for a creator: teachers drag the windows they want onto a picture of their display, and name the layout. The old split could only say "one app, then the meeting over the chat, on the left or right", so a second app, a chat-less class or a reference display each needed another switch. Now a template is named pieces (Meeting, Chat, up to four apps) placed on a 12-by-12 grid, with an optional two-display version that replaces the "show participants on a second display" switch. None, the first card, is the default and arranges nothing (it replaces "Arrange windows when a class starts"); two starters and, for a Mac that had changed the old settings, "Your previous layout" are ordinary editable templates. The choice is made in Settings, in onboarding (the same cards), and in a quiet "Layout" line under Start and a menu-bar submenu, which are greyed while a class is live because a class keeps the layout it started with. The old keys are read once and by a settings import, never written or exported again. |
| 2026-11-12 | Surfaces show the window's own wallpaper-tinted background, not a painted one | `Brand.windowBackground` painted `windowBackgroundColor` as an opaque SwiftUI fill, which macOS does not wallpaper-tint, so Settings' title bar and tab bar (the real backdrop) were bluish over flat grey content. The token is deleted; pages paint nothing and keep `.scrollContentBackground(.hidden)`, as Home always did. Cards keep `controlBackgroundColor`. |
| 2026-11-12 | Every control on the meeting window's toolbar is one shape: a glyph over a caption, 64pt wide; menus are popped NSMenus; what does not fit goes into More | The first toolbar mixed icon-over-caption cells with SwiftUI `Menu` buttons, which macOS flattens to a small inline label, so Share, React and Host tools looked like a different toolbar. A menu cell is now a plain cell with a transparent overlay that pops a hand-built NSMenu upward (`MeetingMenuAppKit.swift`), which also keeps the non-activating panel's focus rules. Width is computed, not broken into sizes: `MeetingToolbarLayout` drops the least important control first (Notes, Record, React, the clock, Security, Chat, People, Share, Stop Video) and More lists them. Host tools is gone: Security holds the rules, the People panel holds Mute all and Ask all to unmute, and the waiting room's answers. |
| 2026-11-12 | Greenroom's own meeting window looks like Zoom's meeting window, dark whatever the system. Supersedes the "none of its look" line of 2026-11-11 and the 64pt cell of the entry above, for the meeting window only | The owner wants teachers and students to feel at home the moment the window opens: if it looks like the Zoom they already know, nobody has to learn where Mute, Participants or Share are. So this window now follows Zoom's macOS meeting window: #1A1A1A, tiles #232323 at 8pt radius and 4pt apart, a slim top bar in the title-bar area (green shield for meeting info, View menu with Speaker, Gallery and Fullscreen), a name capsule bottom left on each tile with a red slashed microphone when muted, a 2pt green ring on whoever is speaking, a yellow hand badge top left, the name large and centred when the camera is off, "Name (me)" on your own tile, Speaker view with its strip of small tiles along the TOP, Gallery paged by arrows at the sides, a 64pt toolbar with a hairline (Mute and Start Video with carets at the left, Security, Participants, Chat, React, Share in green, Record, Notes, More in the middle, a red End at the right, a lighter rounded wash on hover), and dark Participants (search, waiting room, initials rows, Invite and Mute All) and Chat (a rounded "Type message here..." input) panels. **The one hard line:** nothing is Zoom's logo, the word "Zoom" as branding inside the window, or Zoom's icon artwork; every glyph is an SF Symbol that reads the same. Every value lives in `MeetingTheme` (App/UI/MeetingTheme.swift), which says why, so no hex is scattered. Zoom's own meeting window is dark in any appearance, so this window forces dark aqua. The app accent stays `Brand.green` everywhere else; the greens here (shield, Share, speaking ring) are Zoom-familiar cues for this window only. Not changed: the reference display's full-display panel, the floating pill, Settings. Side-by-side view is not offered because it is not built. |
| 2026-11-12 | One click shrinks the meeting window into the floating bar and one click grows it back, as a morph | A teacher who wants the slides back should not have to close the window and wait for the pill to appear. A snapshot of the window travels to where the bar will sit and fades while the bar fades in (and the reverse), 0.35s ease in and out, or a plain crossfade under Reduce Motion. The window is hidden, not closed, so its video elements stay attached and coming back is instant. The bar's show-when-covered rule is suspended while it runs, and a second click turns the morph round from wherever it has got to. The controls: "Minimize to controls" in the top bar, More, the pill's Meeting window button, the puck's "Expand to meeting window", and an unbound shortcut. |
| 2026-11-13 | Floating surfaces use real macOS 26 Liquid Glass through one shared style; content never does | The owner saw the "Getting ready" banner over the dark main window as a flat grey slab with weak text, and said the HUD "is only good looking when the bg is the wallpaper and it gives the glass look. We have to stick with this macOS glass look throughout the app." Every floating control (banners, toasts, upload prompt, control pill, recording bar and countdown, readiness HUD, the editor's floating panels) now goes through `.greenroomGlass` / `GreenroomGlassAppKit` (`App/UI/Glass.swift`): `glassEffect` on macOS 26, material plus hairline on 14 and 15. Pages, cards, lists, side panels and docked bars stay plain, because glass belongs to the control layer. Banner text moved to semantic `.secondary` so it reads in light and dark. |
| 2026-11-13 | A session is a page whose work tabs sit in a 300-480pt inspector beside the player. Partly reverses 2026-11-11 "a session is one page rather than grid plus a 400pt inspector" | The one-centred-column page left dead space at both sides and hid the notes below the fold. The page stays a page with its own Back; only the work moves beside the picture, as an `.inspector` that folds away, and the player uses system inline controls. Kept: 2026-09-18 picture and scrubber always on screen, flat tabs, and an empty pane centred with its action. |
| 2026-11-13 | Browse grids drop the `controlBackgroundColor` card: the thumbnail is the card, with a hover lift. Reverses 2026-11-12 "Cards keep `controlBackgroundColor`" for browse grids only | The owner wanted a clear hover on every clickable card and a quieter selection. Photos and Music grids have no box, so Sessions follows. Choice tiles and grouped-form boxes keep their fills (choice tiles `.quinary`). Browse tiles show no lasting selection (a click opens, so it only read as a default after Back); only a keyboard focus ring. |
| 2026-11-13 | Sessions uses a system sidebar, search, sort and filter in the toolbar. Replaces the RasanAI-style Sessions sidebar of commit 5d744db (44pt rows, 15pt labels, custom fill; never logged) | The owner said the page felt unrelated to the rest of the UI and that the whole app should align with the macOS glass feel. A hand-drawn column gets no glass on 26; `NavigationSplitView` with a `.sidebar` List does, and the 180pt floor of 2026-09-18 stays. The status filter becomes a toolbar menu, since a single-selection List cannot combine it with Show. |
| 2026-11-13 | Glass rule amended: we never apply glass to content; system sidebars, inspectors and toolbars draw their own. Changes the "side panels never use glass" line of the entry above | A system inspector or sidebar gets its material from macOS, so allowing it adds no glass of ours, while the rule still bars glass on pages, cards and lists. In-content control bars may use `.greenroomGlassButton(prominent:)`. |
| 2026-11-13 | Segmented selections are no longer brand green | The scene-root `.tint(Brand.green)` made every segmented control fill its selection green. `GreenroomSegmented` clears the tint on the picker only, so the system draws the selection (a sliding glass piece on 26); Start, links and toggles stay green. A hand-built segmented control is barred. |
| 2026-11-13 | Segmented selections are brand green again, and they slide. Reverses the row above | The owner: "New Meeting should still be green like we had earlier, it's just that the menu shifting should animate well." The native Picker could be neutral and jump, or green and jump; `GreenroomSegmented` is now a custom row of buttons with one selection capsule (Brand green, white label) that slides: tinted Liquid Glass with `glassEffectID` on 26, `matchedGeometryEffect` before; Reduce Motion crossfades in 150ms. Same API, VoiceOver still hears a segmented Picker. |
| 2026-11-13 | Amber "leaves this Mac" moves off the buttons onto the glyph, a first-time confirm and the status strip | The Upload tile carried an amber subtitle; toolbar buttons have no room for one, and hover help alone would weaken the rule that anything reaching the network reads amber. The Upload and agent-analysis glyphs are tinted `Brand.net`, the first upload asks once per Mac ("This sends the recording to YouTube. It leaves this Mac."), and the status strip under the player keeps `Brand.netText` ("On YouTube - Unlisted"). |
| 2026-11-13 | Record what Sessions filters actually are: Everything / Classes / Recordings / Presentations plus a Status group | Out of step with the log: 2026-09-19 says All / Greens / Screens and 2026-09-18 says two lists behind one toggle, but the code ships the four Show options and a Status filter (None / Not uploaded / On YouTube / Analysed). This entry records what ships; the Show options become sidebar rows with counts and Status a toolbar menu. |
| 2026-11-13 | Segmented selection is a plain green capsule on every macOS, no Liquid Glass morph. Amends the two rows above | The glass track and glass selection inside a `GlassEffectContainer` rendered as a blurred grey blob with unreadable labels in Home, the Editor and Webcam. A crisp, readable control beats the morph; the capsule still slides with a spring and sits behind the label. |
| 2026-11-13 | Glass retried as a lone selection capsule over a plain track, labels outside the container: still no. Confirms the row above | One `.glassEffect(.regular.tint(Brand.green))` capsule, frame sliding, labels in a separate layer: labels stayed crisp, but in the real UI (background window) the selection rendered grey, not green, so the rule "Brand green selection" failed. Reverted to the plain green capsule. DebugTour gained `cmd=homeMode mode=create|join|record` for mid-slide shots. |
| 2026-11-13 | Home is "Direction A: Picture first": a 16:9 picture card on the left, name, setup chips, readiness pills and one mode-following button on the right; the New / Join / Record switcher moves to the toolbar centre and the big logo header goes. Chosen by the owner from HTML mockups | The old Home was a tall centred stack of text with no picture of what the class would see. The card draws the current look from the Webcam page's own numbers (shape, share kind, bubble position and size), so the camera is NOT on just because Home is open: the live preview is opt-in ("Show live" asks for the same preview the Webcam page and the Record view share), and it turns off again when Home is left or a start begins. Setup is five chips (look, behind you, camera, microphone, layout), each a menu wired to the setting the Webcam page writes, with "More…" into Settings; the mic chip draws a level only while a session already has the microphone open. Readiness is pills built from what a start checks (Zoom credentials, camera, microphone, Screen Recording): green check, or amber with the problem and a click that goes to the fix. The Status log stays one click away under "Details". End Session and Record are drawn only while a session is live, not dimmed before; the "Manual controls" menu moves under the button's chevron. Return in the name field starts. Options column on the left (mark and name, name field, equal Look / Share / Camera / Microphone / Layout tiles, one button that is Brand green in every mode, Record marked by a red dot only), picture card and ready pills on the right, level with each other; default window 984pt wide, 900pt minimum. The toolbar switcher has a track-less `toolbar` style with a solid green selection. |
| 2026-11-13 | Messages live top-right, never inside a window | The upload prompt appeared sometimes inside the main window, where on the short Home window it covered Start Meeting, and sometimes as a panel centred on screen. All messages now share one glass panel at the top-right of the working screen, where macOS puts its notifications; the in-window and centred paths are deleted. The upload glyph and Upload button are amber because the upload leaves this Mac. |
| 2026-11-13 | The meeting window's shrink action is labelled "Control bar", the yellow light and Command-M run it while a meeting is live, and a one-time glass tip points at it | The owner: people open the window and cannot tell that the small unlabelled arrows icon beside View shrinks it into the floating bar. The top-bar item is now icon plus "Control bar", styled as View (hover help: "Shrink the meeting to the control bar so you can get back to your slides (⌘M)"; the bar's expand button reads "Expand back to the meeting window"). "Control bar" names where it goes; "Shrink" alone would not. While a meeting is live the window's minimise (yellow light, Window menu, Command-M) runs the same morph instead of going to the Dock, by overriding `miniaturize` on the window (NSWindowDelegate has no should-miniaturize); with no live meeting it minimises as normal. "Shrink meeting to control bar" is a customisable shortcut, default Command-M, scoped to the meeting window (`ShortcutScope.meetingWindow`: never registered system-wide, so no other app loses the key; exempt from the reserved-key check, which exists for global hotkeys). The first meeting window on a Mac shows a small glass callout under the label with a close x, remembered in UserDefaults `meetingShrinkTip.done`, set by a shrink or by closing it; it is a small subview, so clicks elsewhere pass through. DEBUG: DebugTour `cmd=resetMeetingTip` (or `defaults delete <bundle id> meetingShrinkTip.done`) shows it again. Rules in `App/MeetingShrinkRules.swift`. The window stays forced dark (2026-11-12); the tip is a floating control, so it uses `GreenroomGlassAppKit` (2026-11-13 Glass). |
| 2026-11-13 | The menu bar menu follows state (Direction A): a native NSMenu whose first line is a status header, with items shown or hidden by state, never greyed | Idle: "Greenroom · Ready" (check) or "Needs attention" (amber) with the problems right under it, each clickable to its fix like Home's pills; then New Meeting, Join Meeting…, Record… (Home's three modes; Join and Record open Home in that mode, nothing records silently), Layout, Sessions…, "Last: title · length", Show Greenroom, Settings…, updates, privacy, Quit. Live: "● Live · class · elapsed" and "● Recording time" ("· Paused"), Pause/Resume, Stop/Start Recording, Notes, Snap Back, Speaker Tile, Draw, End Session… (destructive, near the bottom), Show Greenroom, Quit. Layout is hidden while live because a live class keeps its layout. Shortcuts come from the customisable bindings; SF Symbols on every action. The list is a pure function in `App/UI/MenuBarModel.swift`, unit-tested; `MenuBarView` only draws it. The menu bar icon already flips to a record glyph + REC while recording (extras render monochrome, so a red dot is not possible). |
| 2026-11-13 | The Sessions sidebar is the window's own root sidebar column, as in Finder, and Command-B toggles it. Replaces the nested split view and the `topInset` workaround of commit 3616f38; takes the named fallback of `docs/glass-redesign-plan.md` section 5 | The owner's side-by-side shots: in Finder the floating glass sidebar runs from the very top with the traffic lights inside it and the toolbar sits over the detail only; ours hung under a full-width toolbar band. A split view nested in a page layer cannot get that on macOS 26, so `ContentView`'s root is now a `NavigationSplitView`. The sidebar column (Show rows with badges, storage footer: `SessionsSidebar.swift`) exists for the Sessions grid, a session and its report; Home and Record collapse it (`.detailOnly`, `.toolbar(removing: .sidebarToggle)`) and look as before. Toolbar items sit in the detail column. The column appears and goes at the fade-out point of the Home / Sessions motion, while Home is invisible; the pinned page layers subtract the sidebar's width. Command-B is the View menu's single Show/Hide Sidebar item (it replaces the system one, so the menu shows one; Control-Command-S stays as a hidden key equivalent), does nothing on Home, and is saved; it is reserved from global hotkeys. Rules in `App/UI/SidebarRules.swift`. |
| 2026-11-13 | Messages move to top-centre and cards get smaller | The owner moved messages to top-centre and asked for smaller cards. The panel is centred on the working screen's `visibleFrame`, 12pt below the menu bar; cards 340pt wide (was 380) with tighter type and padding; the entrance drops down instead of sliding from the right. Supersedes the top-right placement row above. |
| 2026-11-13 | Home is calmer: setup is one summary line with Edit, readiness is one "Ready" chip, fewer words, one primary shape. Window opens 940 wide, 278 tall (no footer). Amends the Direction A row | The owner wanted less cognitive load. Setup collapses to "Cutout · Whole screen · MacBook Pro · MacBook Pro · Meeting and chat" with Edit unfolding the five tiles in place (250ms `snappy`, instant under Reduce Motion; Done folds; per launch, collapsed by default); a missing camera or a gone share target is amber in the line. The Ready chip is the details: a click shows the status log; with a problem only the amber problem pills show, each a click to its fix, and the Details link is gone. Removed: the NAME label (the placeholder stays, the field is labelled for VoiceOver), the mode subtitle (the switcher says it), the picture caption. Show live is an icon-only glass button with hover help. The chevron menu is a segment inside the Start button's one capsule (Brand green, red dot in Record). Window height is arithmetic from fixed parts (`HomeView.columnHeight`); the card fits beside the column, level top and bottom. Pure parts in `HomeCalmRules.swift`. |
| 2026-11-13 | A page grows from Home's top-left corner and Back restores Home's saved frame exactly. Amends 2026-09-04 "grows around the middle" | The window drifted upward across a Home -> Sessions -> Home round trip. The page frame is now Home's top-left, shifted only by the overflow past the screen it is on (`WindowFrameRules.pageFrame`); "moved on the page" compares the frame the window really settled at, not the target; Back restores the saved frame and size while Home's state is unchanged. |
| 2026-11-13 | While a class is live, closing the meeting window asks; quitting asks with the role's own words; the Dock, Show Greenroom and the menu bar's live header always bring it back | The owner closed the meeting window and the class kept running with nothing to return to. Close shows a sheet on the window: host "End Meeting for All", participant "Leave Meeting", "Shrink to Control Bar", Cancel (default and Escape), plus "Recording will stop and be saved." when recording. Quit offers End Meeting & Quit / Leave & Quit / Stop Recording & Quit with Cancel; logout, shutdown and restart end cleanly without asking. A Dock click brings back the meeting window, or the control bar if shrunk; the live header line in the menu bar is clickable. The yellow light still shrinks. Rules in `App/LiveExitRules.swift`; table in `docs/dead-ends-audit.md`. |
| 2026-11-13 | The floating meeting bar says what its buttons do: 14 items become 11, one timer, End is the only red control | The owner: "some of the buttons don't even make sense". The bar was grip, a shrink glyph that actually opened the meeting window, mic, camera, REC with a clock, pause, a red stop square, a pen that read as a compass, chat, notes, a two-windows icon, a people count, an unlabelled meeting clock and a red End: two timers nobody could tell apart, two red buttons side by side. Now: grip, `Meeting` (expand glyph plus the word; morphs back to the meeting window), mic, camera, the REC pill, Pause, `Draw` (`pencil.tip` plus the word), chat with its unread badge, the people count, `⋯` and End, grouped by hairlines. The pill shows ONE timer, the class time; its hover help gives the recording's length ("Recording 1:29 · class 1:38"); not recording it reads "Not recording" in secondary text. Its menu holds Start or Stop Recording and Pause or Resume; stop is not confirmed, as before (it ends nothing for anybody). The REC dot pulses red while recording (still under Reduce Motion) and is the recording signal, not a control; End is the only red control (the muted mic and stopped camera keep their red state glyphs). End asks in the close prompt's words, "End Meeting for All" or "Leave Meeting". `⋯` holds Notes, Meeting Views, Layout (the live class's layouts, Apply now) and Collapse to Small Button, so nothing was lost. Every hover help is the name plus the user's own bound key from ShortcutModel, never a hardcoded one. The Record view's bar follows the same rules: one timer, Draw has a word, the one red control is a labelled Stop. Widths come from `MeetingBarLayout` (584pt, or 620 with the meeting window, become 557 and 651; the Record view's bar 272 to 314 for the word Draw and a labelled Stop), asserted in `Tests/MeetingBarModelTests.swift`. |
| 2026-11-29 | The REC pill shows the recording's length, not the meeting's time | The owner: the seconds beside REC did not match the recording, whether Record was pressed late or recording started with the meeting. The pill counted the meeting from Start, ahead of the file by the late press, the join and the countdown. While recording or paused it now shows the recording's own length, read from the file's clock (first frame written, minus pauses); the meeting time moves to the hover help ("Recording 1:29 · meeting 1:38"). Still one timer on the bar. Supersedes the 2026-11-13 "one timer, the class time". |
| 2026-11-13 | Home's Start button is a standard 32pt large control; Show live says so; Edit swaps the summary for a Setup caption; the sidebar toggle is Sessions-only. Amends the calmer-Home row | The owner found the 44pt capsule fat and its chevron invisible, the camera icon unexplained, every value drawn twice while Edit was open, and a sidebar toggle on Home that did nothing. The chevron glyph is drawn under a clear Menu; Show live / Stop live is a glass capsule; the summary row and the "Setup / Done" row fade into each other at the same height. `.toolbar(removing: .sidebarToggle)` never reached the toggle SwiftUI's split view owns, so `ContentView.syncSidebarToggle` hides that AppKit toolbar item off Sessions pages. DebugTour gained `homeSetup expanded=`. |
| 2026-11-13/14 | Home is tried as one vertical column and Sessions moves to the toolbar's right. Amends the Direction A and calmer-Home rows | The owner asked to try vertical and to move Sessions right. Logo, a 16:9 picture card (Show live top-right), Ready chip, name, setup line with Edit, then a full-width primary button (content-sized looked ragged against the card and field edges), then the footer. 544pt column, 24pt side margins, window 592 wide by 636 tall, 52 more only when the footer shows, Edit grows it downward from the anchored top edge. 560 wide folded Help and Settings into an overflow chevron in light mode, so the default is 592 and the switcher words are New / Join / Record. The toolbar is the switcher centred, then Sessions (icon and label), a fixed spacer, then Help and Settings; the footer's trailing link reads All sessions (N). Home to Sessions and back returns the identical frame |
| 2026-11-14 | The meeting window gains Multi-speaker, Side-by-side share layouts and two tile filters. Reverses "Side-by-side view is not offered" in 2026-11-12 | The owner compared the window with Zoom's desktop app and approved these. Multi-speaker is a third view beside Speaker and Gallery: the 2-4 most recent speakers large, everyone else in a strip below, your preview at the strip's end; people keep a tile at least 3 s, and with fewer than three people it is Speaker, as Zoom's is. While someone shares, View offers Standard (the share fills the stage) and Side-by-side: Speaker, Gallery or Multi-speaker (share left, a draggable divider, default 70/30, clamped 50/85, double-click resets). The layout, the split, Hide self view and Hide participants with video off are remembered per Mac; a share's end returns to the view the person had. Hiding your self view changes only what this window draws. The segmented control is Speaker / Gallery / Multi-speaker and the shortcut is "Cycle meeting view". Still forced dark, same tiles, gaps and chrome; the divider's handle is a 4pt white pill at 28% (70% on hover). Logic lives in `MeetingViewRules.swift`, with tests. |
| 2026-11-14 | While a class or recording is live, the main window steps aside (hidden, not closed) and returns on Home when it ends | The meeting window or the recording bar is the surface while live, and Home underneath was clutter on the teacher's screen. Hidden only once actually live, so a failed start shows its error in place. Dock, Show Greenroom and the live header bring back the meeting, not Home; the menu bar's Open Greenroom Window, Sessions and Last bring Home back on purpose and it stays until the next session. Restores at its old frame without taking focus from a full-screen app; a deliberate quit does not reshow it. Rows in `docs/dead-ends-audit.md`. |
| 2026-11-14 | Status pill: getting ready, live and failure show in one black pill that grows out of the notch (Dynamic Island style), top-centre on displays without one; one step at a time with a progress ring, "● Live" then back into the notch, failures stay with an amber icon and one fix button | The owner found the old GETTING READY card (all five steps listed, parked under the menu bar) neither glass-like nor well placed: "either it should feel like it's coming from the notch or dead centre". The notch keeps it off the slides. Other messages stay top-centre and stack below the pill. |
| 2026-11-14 | Every message moves into the island: the upload prompt, toasts and the recording countdown share the notch pill with the status; the top-centre glass cards, `WindowBanner` and `BannerLayout` go, and so does the centred countdown overlay. Supersedes the "Other messages stay top-centre" line of the Status pill row and the 2026-11-13 top-centre Messages rows | The owner approved one island for everything. Priority: failure, countdown, status, then upload prompts and toasts in a FIFO, one at a time, retracting between. Failures are amber icon, text and buttons on the same black island. The upload prompt keeps its timeout and actions, with one detail line and the rest as hover help; toasts last 2.5s (failure 4s). |
| 2026-11-14 | The Record studio ("Get Ready") screen is gone: Start Recording on Home counts down on the notch island, then records, and the floating bar controls it. Amends the Record-view rows of earlier entries | The owner disliked the intermediate screen: Home already holds the name, setup, readiness chip and Preview, so it was a second Record press with truncated tiles. One flow now: the picture opens (island: Opening your picture), the countdown (Off, 3, 5 or 10) on the island, the tape rolls, the main window steps aside. Esc or Cancel returns to Home unchanged; a failure keeps its message on the island with Try again and Close and Home stays. The same flow serves the Start or stop recording shortcut when idle. The recording bar gains a labelled Notes button (same notes bar as the menu's Show Notes), width 314 to 390; stopping a take now also puts the picture away and Home returns. Nothing else lived in the studio: Look, Behind you, Screen and name are Home's Edit tiles and Settings, Webcam. |
| 2026-11-14 | The Start button loses its chevron; "Open This Layout's Apps" moves into the Layout chip's menu, shown only when the layout has apps. Sessions ↔ Home changes in steps: mount the incoming page, fade out, swap sidebar and toolbar while still, then grow with the page fading in over its end | The chevron's menu held one item, often disabled, under a "Manual controls" heading that read as a second way to start (owner, 2026-11-14). The page change froze and then snapped: the Sessions scan ran on the main thread and the sidebar and toolbar swap forced a full window layout mid-grow. Filmed with the DEBUG `film` command; the scan now runs in the background with the last result shown first. |
| 2026-11-14 | A live meeting has three sizes: the Meeting window, the Mini (320x180 floating window of whoever is talking) and the Control bar; exactly one control surface is on screen at a time. Top bar button is "Mini". "Show on my share" puts one of our windows into a whole-display share, marked by an amber border (amber means it leaves the Mac) | Collapse had one stop, the bar, which hid the faces the teacher still wanted while presenting. Steps: window, Mini, bar; the way back is the same steps, Option-click goes straight to the window. Layouts: a placed full-size Meeting collapses to the Mini and its neighbour takes the room; a Meeting slot or a layout already showing a speaker view skips the Mini. Show on my share works for display shares only. Rules in `MeetingCollapseRules.swift`, with tests. A layout showing only a gallery (no speaker view) still gets the Mini: it is the one place that shows who is talking (owner, 2026-11-15). |
| 2026-11-15 | "Present" lives in the live controls: a Share cell on the control bar (next to Draw, glyph and word, hover "What the class sees, your look and the layout"), the top of the meeting window's Share menu, and a Share submenu in the menu bar. One menu, three doors: What the class sees (Whole screen with its displays, One app, One window, Whiteboard, Just my camera), Look, then Layout while a layout is live. The layout switch leaves the bar's More menu so it appears once. The record-only bar gets the same Share cell | The owner, mid-class: "from the control bar I should be able to change what I am presenting, a window or the whole screen, and the layout." These were only on Home, and during a class the teacher is in the bar or the meeting window. Choosing sets the share target and rebuilds the picture live, exactly as Home's chips do; nothing needs Zoom's own share. In the meeting window the Zoom display share is kept below as "Also share a display on its own", clearly the second, separate option, and the Present part stays enabled when Zoom sharing is not possible. Lists of apps and windows are read when the menu opens. Controls are not amber: choosing a window changes what leaves the Mac, but the menu itself does not. Spec in `PresentMenuSpec.swift`, with tests. |
| 2026-11-15 | The watch page has one timeline and one Moments list | The picture used to carry AVKit's scrubber with a separate marks lane under it, and clips and notes lived in different tabs, so the same moment could appear in three places that did not agree. Now a single thin timeline sits under the picture (play, time, track, length, speed) and the marks are drawn on it: clips as green blocks, notes as tall teal ticks, fillers as faint ticks. The Moments tab lists clips and notes together in the order they happened, and the dot before each row is the colour of its mark on the timeline. Clip green is a fill, never text. Teal is a system colour on purpose, so notes stay apart from the brand green. |
| 2026-11-16 | Home's Edit and Show preview grow the window about its centre, not from the top-left. Amends 2026-09-04 and 2026-11-13/14 for these two | The owner asked that a Home placed in the middle of the screen stay in the middle when Edit unfolds the setup tiles and when the preview card opens. Edit grows equally up and down; the preview equally left and right; the frame moves only by what would leave the screen. Done shrinks back about the same centre, and Hide preview returns the exact frame it had unless the window was dragged meanwhile. The status log, the footer and the New/Join switch still grow from the anchored top edge. |
| 2026-11-16 | Home's footer drops "All sessions (N)". Amends 2026-11-13/14 | Three controls led to past recordings: the toolbar's Sessions button, the footer's Open (the last session) and All sessions, which repeated the toolbar. The footer keeps "Last session: … · Open", the one that goes somewhere different. |
| 2026-11-16 | Edit gains a Record tile beside Layout | The setup line said "Records with the meeting" but nothing in Edit could change it. The tile is a switch (Settings → Webcam's "Record automatically with the meeting"); it shares the Layout row so Edit's height is unchanged, and Record mode has no tile. |
| 2026-11-16 | Greenroom's own text field (`.textFieldStyle(.greenroom)`, App/UI/Fields.swift) replaces `.roundedBorder` everywhere | Owner asked for custom fields, not the macOS bezel. Rests on `.quinary` with a 0.5pt hairline (like a choice tile), radius 10 at large size and 8 at regular; hover deepens to `.quaternary`; focus is a 1.5pt `Brand.green` ring, not the system halo. A click on anything that is not text takes the focus out of the field (`FieldFocusRelease`, every window). Settings' grouped-form rows keep the system inline field. |
| 2026-11-16 | Home's setup is a dock: one row of icon buttons (Look, Share, Camera, Microphone, Layout, Record) between the name and Start. Replaces the summary line, Edit and its tiles; amends the two rows above | Owner: "I don't want two steps." Each button is a 36×34 orb (radius 11, `.quaternary`) with its value under it in 10.5pt secondary; one click opens its picker (a menu, or a popover of swatches for Look and two choice tiles for Record). A problem adds a 9pt `Brand.net` dot on the orb and turns the value `Brand.netText`; recording with the meeting fills the Record orb `Brand.green`. The plate is radius 16 on faint `.quinary` with a hairline. Ready and Preview share one status line: a green dot and "Ready to start" on the left, Preview on the right. The window no longer grows. Layout's "Show on screen" moves into its menu. Record mode has no Record button. |
| 2026-11-16 | Home's preview card has two faces, Picture and Screen, and a preview outlines what is in the picture | Owner: "once I press show preview I should be able to preview the layout and all." A small glass switch at the card's top right picks the face. Picture is the class's view as before. Screen draws the chosen layout at the display's shape (`LayoutThumbnail`, never a capture), with its name and "Show on screen", or says there is no layout. Changing Layout shows Screen; changing Look or Share shows Picture. The dashed on-screen preview outline that came with this was removed the same day (see below). |
| 2026-11-16 | The launch: the main window opens centred and frosted, and the mark plays once (App/UI/LaunchSplash.swift) | Owner asked for a logo animation with RasanAI's blur. Greenroom's own version tells the mark's meaning: the G pulls into focus out of a 22pt blur and a 1.14 scale, the lime head drops into its mouth with a spring (the teacher stepping in), then "Greenroom" (28pt bold, `Brand.name`; white in dark) rises out of a blur. It holds to about 1.75s, the mark blurs and fades out, and the frost (`.underWindowBackground`) dissolves over 0.55s to show Home. Once per launch, all Core Animation. Reduce Motion: fades only. The window opens at the true middle of the visible screen every time. |
| 2026-11-16 | Home's dock buttons show a hover card with a small picture in place of the plain tooltip (App/UI/DockHint.swift) | Owner: "the explanation could be better with a small visual." A 248pt glass card (`GreenroomGlassAppKit` backing, radius 14) over the button: a 104pt drawing on the dark stage, then the name (12pt semibold), the current value (11pt secondary, `Brand.netText` on a problem) and one line. Drawings, never captures: Look shows you in the chosen shape over a slide; Share outlines the shared thing with the dashed `Brand.green` preview outline; Camera, camera to you; Microphone, voice to the class and the recording; Layout, the real layout's `LayoutThumbnail`; Record, the recording lane against the meeting. Waits 0.45s like a tooltip, swaps at once along the dock, goes on leave, click or key. Reduce Motion: no fade. |
| 2026-11-16 | A meeting started with nobody else in it opens straight to the Control bar; the Meeting window comes up when the first person joins (App/CoordinatorController.swift) | Owner: the start "shows the zoom window and then suddenly disappears into the control bar". The empty-room check now runs before the window opens, so the window never flashes up only to morph away. The follow loop still runs with no window, which is what spots the first join. Started with people already there, the window opens as before. |
| 2026-11-16 | The Control bar's Meeting button goes straight back to the Meeting window; a chevron beside it offers the Meeting window or the Mini by name (App/UI/MeetingBarContent.swift) | Owner: going from the bar to the full window took two steps, through the Mini. Zoom's minimised video has one button that goes straight back to the full meeting, so a click on Meeting now does that, and Option-click asks for the Mini. The chevron (9pt bold, secondary) opens a two-item menu, each item with a line saying what it is; the Mini is greyed out with the reason where the layout skips it. The button and chevron share the old 92pt cell (78 + 14), so the bar keeps under its 720pt cap. |
| 2026-11-16 | Other desktops: the meeting comes to you, and the chat is in one place at a time (App/UI/ParticipantGridWindow.swift, App/UI/MeetingControls.swift) | Owner: on another desktop, the bar's Chat and People opened on the main desktop, and coming back showed the chat twice (pop-out and window). Now Meeting and People from the bar bring the Meeting window to the desktop in view, never switching desktops. Chat from the bar opens the pop-out there, so the bar stays the bar. Once the Meeting window is in view again (back on its desktop, or brought here), the pop-out folds into the window's Chat panel. A pop-out left on another desktop also comes here. A layout's chat is a placed piece and is never folded. |
| 2026-11-16 | Everything the Control bar opens lands on the desktop you are on, a full-screen app's included (App/UI/MeetingVideo/MeetingViewWindow.swift `comeToThisDesktop`, ChatWindow.swift, ParticipantGridWindow.swift). Amends the row above | Owner: "They all open in the main desktop where they originated from and not on my screen here. The active speaker opens here, but those open in the main window... They should open where I am." The Meeting window (and the view windows) were `.managed`, pinned to their own desktop, and for one on another desktop the open made it key and activated Greenroom, which switched desktops. Now an explicit open from the bar takes the window off its desktop, gives it `[.moveToActiveSpace, .fullScreenAuxiliary]`, orders it front without activating, then settles it back to `[.managed, .fullScreenAuxiliary]` so it stays put. The Chat pop-out gained `.fullScreenAuxiliary` (`.moveToActiveSpace` alone cannot show over a full-screen app, so macOS jumped away). People pop-out already was on all desktops. Layout re-placement never moves a window. |
| 2026-11-16 | The dashed preview outline and the recording outline sit just above the shared window in the window stack, not over everything | Owner: the outline drew over windows that sat above the shared window (Greenroom itself, for one). It floated at status-bar level; now it is a normal window ordered just above the shared one and re-placed every few frames, so whatever covers the shared window covers its outline too. Sharing a whole display keeps the outline on top. It still stays out of screenshots and the class picture (sharingType none). |
| 2026-11-16 | No outline on the real screen while only previewing; the solid recording outline is the only one | Owner: "That dotted line before we actually start the meeting is unnecessary. I don't like it." The dashed 2pt outline that marked the shared window or display whenever a preview was open (Home, Webcam page) is gone. The solid 3pt `Brand.green` outline still says "this is being recorded". The Share hover card's drawing keeps its dashed outline: it is a picture, not the screen. |
| 2026-11-17 | While recording, the bar's REC pill is Stop itself: one press turns it into Confirm (red, white ring, the callout above), the second stops and saves. No menu; Pause stays beside it. The Participants window's rows sit on the window's frost | Owner: "instead of two clicks for the recording stopping (other than confirmation which is required) it should not need a menu", and "why is the participant view not transparent yet?" (`MeetingPeopleView` painted `MeetingTheme.window` over the frost). The countdown keeps its Cancel menu. |
| 2026-11-17 | The Control bar is grouped by what each control is about: the meeting's windows (Collapse, Meeting, Views) \| you (mic, camera) \| the recording \| teaching (Share, Draw, Notes) \| the class (chat, people) \| End. Every frosted window uses one material (`.underWindowBackground`), and the title bar is part of the frost | Owner: "the collapse to small button should be near the meeting expand view... make sure the order and segmentation is meaningful", and "go with a uniform transparency". The bar's width is unchanged. The view windows had used `.hudWindow`, which read far clearer than the chat's frost; the main window's and the chat's title bars painted an opaque band. |
| 2026-11-16 | The island shows status and steps only, never buttons; End and Stop ask in place | Owner: "we should only use a Dynamic Island to show status and steps", and the confirmation should appear "in the same place" as End. The first press of End (floating bar, Mini, Home, menu, shortcut) or the Record bar's Stop turns that button into **Confirm** (same red, a 1.5pt white inner ring; Home's reads "Confirm: End Meeting for All"). The second press ends. Esc, 15 seconds, or a click anywhere else (another button, another app) puts it back (owner, 2026-11-17). A popover right above the armed button asks the question in words only ("End the meeting for everyone?" / "Press Confirm to end it. Esc keeps it going.", 13pt semibold over 12pt secondary). The island shows nothing for it: the first version put the question there, and the owner's eyes went between the top of the screen and the bar ("I should be asked in the same place I'm supposed to press"). The meeting window's toolbar already asked in place and is unchanged. Clicking the island may still go somewhere (a toast with an action). |
| 2026-11-16 | After a class or a take: a "Saved" card over the main window; Home's "Last session" line is gone | Owner liked the editor's Saved card. Once nothing is live and the recording is saved, the same card (72pt green seal, title3 "Saved “name”", one callout line, glass, radius 18, dimmed backdrop) offers Watch, Edit, Upload to YouTube (amber `Brand.netText`, it leaves the Mac; "Connect & Upload" with no account), Finder and Done (green, default; Esc too). Upload shows when YouTube asks, or is off but connected; Automatic says it is uploading instead. A recording stopped mid-class waits for the class to end. It replaces the island's upload question. |
| 2026-11-16 | A failure in the island shows a short first line with a chevron; clicking it opens the island downward to the whole message, and clicking again folds it (App/UI/NotchStatusController.swift) | Owner: "how can i see the full msg? i cant see the rest of the error". The island has room for one line beside Try again, and some errors run to four sentences; the full text was only in a hover tooltip nobody knew about. The first line is the first sentence cut at its first clause break; opened, the island grows to 140pt and the whole message (and any detail) reads below in 12pt, scrolling if long. Opening is a spring (a fade with Reduce Motion). The picture error now leads with "Your picture didn't reach the meeting". |
| 2026-11-16 | The Control bar's People count opens the Participants list as a small window beside the bar, not the whole Meeting window (App/UI/PeoplePopOut.swift) | Owner: clicking People on the bar "can also bring it as a popup instead of triggering the entire zoom window". The pop-out is the same Participants panel (waiting room, hands, everyone, Mute all), 320 by 440, dark like the meeting, under the bar's right end (above it when the bar is low), kept on the screen. A second click closes it; on another desktop it comes to this one. A row opens the Meeting window on that person, since their actions live in its inspector. Once the Meeting window is in view it folds into the window's People panel, like the chat pop-out. |
| 2026-11-16 | Home opens with the preview card open and live; Hide preview folds it for that run. Amends 2026-11-13/14 ("collapsed on every launch", "never on a launch") | Owner: "this should be the default view: the preview should be expanded." The window opens at the expanded width, and the camera starts when Home appears with the card open, again when Home returns from a page or a class ends, and stops as before when Home is left or a start begins. The choice to hide is not remembered: every launch opens with the card. |
| 2026-11-16 | Home's preview card has one face: the live picture, with the active layout outlined on the screen in it (green 1.5pt outline, 12% green fill, name on a black label). Replaces the Picture / Screen switch from earlier today. The dock gains a seventh button, More (ellipsis), which opens Settings; the Record button becomes a record.circle glyph saying "Auto-rec" or "Manual rec" on the tile ("Auto-record" did not fit and "Auto" alone did not say what it was; the hover card still says Auto-record). Dock labels may shrink to 85% before they truncate | Owner: "dont have two modes: just have the screen preview like this in the preview itself", "add one more with three dots taking us to the settings", and the Record icon and wording should change. Outlines draw only while the picture is live and shows a display (Whole screen or One app), since only then do the layout's places line up with the picture; the shared display is `screenCaptureDisplayUUID`, else the main one. |
| 2026-11-16 | Edit's tools get their own row above the timeline, in Recorditor's order: Trim, Cut \| Crop, Effects \| Join Videos…, Add Audio…. Nothing hides under More. Amends the Watch/Edit page of commit 6bdcff9 | The owner compared the Edit page with the Recorditor editor and asked for its hierarchy: the tools sat squeezed into the play line, with Text, Arrow, Crop, Speed, Join and the audio under one More menu. Now the timeline tools come first (Trim's menu; Cut, which becomes Put Back while a removed stretch is picked), then what changes the picture (Crop / Done Cropping, Clear Crop once there is one; Effects, a popover with Blur, Text, Arrow and the speed controls), then what adds to the video (Join Videos…; Add Audio…, which becomes a chip with the file's name, options and an x once added). A `ViewThatFits` tightens the spacing at 12, 8, then 5 with small controls; labels always stay words. Undo, Redo and Save stay in the window toolbar. "Open Another Video…" is dropped: a session page edits that session. Dragging a trim handle, an extra clip's trim handle or a removed stretch's edge now moves the picture to that frame and pauses. |
| 2026-11-16 | The watch page's picture takes the column; How it went becomes an Analyse toolbar button; the right side is one panel that ⌥⌘I hides. Amends 2026-11-15 "one timeline" and the session-page rows of 2026-11-13 | The owner: the video "has so much more space to spread out". Watch reserved Edit's 210pt timeline block under the picture so the picture never changed size between modes, which left a band of nothing and shrank the picture by about a third. Now Watch reserves 60pt (its play row and the moments lane) and Edit 250pt (tools row, filmstrip, lanes); switching modes resizes the picture, animated. The How it went card was a second card above Moments for one button; it is now a toolbar button before Share: Analyse (sparkles, the glyph `Brand.net` when the work leaves this Mac; the first press opens the analysis setup, the one-time ask), a spinner and "Analysing" while it runs (click for the step and Stop), then Report. The analysis's sentence sits at the top of the Moments tab and opens the report. The side panel (Moments, Transcript, Links; Your edits in Edit) has a toolbar toggle, remembered, and hidden it gives the picture the page's width. |
| 2026-11-16 | The Home switcher reads New / Scheduled / Record. Scheduled's one input row is a full-width picker of the Zoom account's scheduled meetings (same height and field look as the name field), with "New scheduled meeting…" first and a greyed footer saying other people's meetings open in the Zoom app; the button is "Start Meeting" with the play icon. The new-meeting sheet holds Name, No fixed time / Weekly (days, time and duration fold away when off) and "When students join" (Come straight in / Wait for me to let them in), a segmented choice like Repeats with a caption that follows it. Amends the 2026-11-13 rows | Teachers run classes on recurring static links on their own account, and the Meeting SDK cannot join another account's meetings without an on-behalf token, so Join became "start my class as host". Owner kept Home's structure; only the middle tab changed. |
| 2026-11-16 | While a meeting is live and nothing is recording, the Control bar's record cell is a plain one-click Record button (red dot and "Record"), not a "Not recording" label with a menu (App/UI/MeetingBarContent.swift) | Owner: "instead of me being able to quickly just start recording again, I don't understand why it's saying not recording. That's totally unnecessary for me." One click starts at once (same action as the shortcut). While recording the REC pill, time, Pause and the menu (Stop) are unchanged; Starting and Saving keep their states. Same cell width, so the bar stays under its cap. Share and Draw on both the meeting bar and the record-only bar (App/UI/RecordingChrome.swift) are icon-only, 32pt like mic and camera (Draw uses pencil.and.scribble as in the reference recorder, lit with the brand tint while on); owner: "the icon should be enough". Help text and VoiceOver names are unchanged, and the bars get narrower. |
| 2026-11-16 | (Amber edge and toast superseded 2026-11-25: see that row.) Windows say who sees them: frosted background = only you; solid background + amber edge + "Class sees this" = the class sees it (App/ShareVisibilityRules.swift, App/UI/WindowFrost.swift, MeetingMini.swift) | Owner: "it's kind of confusing for new users" which windows the class can see; then "the content should stay opaque. Only the background of the window is semi-transparent, like some ChatGPT windows: text, images, video show properly, but the window's background is see-through." Private windows are never dimmed or faded: the background is a behind-window `NSVisualEffectView` (a window background, not a floating control, so the "never hand-pick a material" line does not apply), content is drawn opaque on top, `alphaValue` is never used. Materials: `.underWindowBackground` for the main window and the chat pop-out (system appearance, same as the launch frost); `.hudWindow` for the dark Meeting window, People pop-out and view/Mini windows (they are always dark aqua with white text, as Zoom's is). A window let into a whole-display share (Show on my share) fades to a solid `MeetingTheme.windowNS` sheet over 0.2s (instant with Reduce Motion) and gains the existing amber edge; switching off fades back. Amber because it means "leaves this Mac" and the class sees it; the label on the edge and the switch read "Class sees this" / "Only you" with eye / eye.slash. The first time on a Mac a window changes either way the island says so once ("The class sees this window." / "Hidden from the class. Only you see this window."). Reduce Transparency makes the frost solid by itself; the edge still carries the signal. Notes bar, control bar, island and pills stay `.greenroomGlass`. |
| 2026-11-17 | The Meeting window's toolbar has no fill of its own (the window's frost shows through, with the hairline kept), is grouped like the Control bar (you: mic, camera | the class: security, participants, chat, react | teaching: share, draw, notes | recording: record, pause | More | clock, End), and has Draw (App/UI/MeetingToolbar.swift, MeetingToolbarLayout.swift, ParticipantGridWindow.swift) | Owner: "The meeting view toolbar is not transparent like the others." "The spacing between the tool buttons is so weird." "We would also need to add the draw feature to that screen as well. All controls on the control bar should be on the zoom window." A hudWindow blur behind the toolbar was the opaque band; it now sits there only in the slot form, where the toolbar lies over live video. One run centred on the window: 4pt between controls, 25pt (hairline in the middle) between groups, no loose spacers. Draw is icon + caption like the rest and does what the bar's does. Views and Mini were already in the top bar (View, Mini) and More, so they are not repeated. |
| 2026-11-17 | The setup guide opens in a window of its own, centred on the main window and clamped to the screen, not as a sheet (App/UI/OnboardingWindow.swift). Same size, title bar and look as before, frosted like the other private windows, hidden from screen capture | Owner: "When the window is initially in the center and I open help, it weirdly moves it up and opens like this. Can we make it visually more centered instead of this weird popup pushing down." The main window is short and wide and the guide is taller, so the sheet made macOS shove the main window up and hang down to the Dock. Now the main window never moves. `coordinator.showOnboarding` is still the one switch; Close setup, Esc and the red button all close it. |
| 2026-11-17 | (The amber edge and "Class sees this" label below are superseded 2026-11-25; the eye switch stays.) Every Greenroom window can be shown to the class, and is hidden by default: a small eye / eye.slash in the title bar's trailing side (App/UI/WindowShareController.swift; rules in ShareVisibilityRules.swift `ShareableWindow`, `ShareSwitchState`). Extends 2026-11-16 "Windows say who sees them" | Owner: "we have a small hide button which enables and disables whether or not the people can see. When we click that, the transparency of that window should change... that hide/unhide option should be across the board for all the Greenroom windows we're hiding. It could be subtle, but it should be there, because say they want to show how they're presenting and show the Greenroom window, they should be able to. The default should be hidden, but they should have an option." On: the window joins `ShareVisibleWindows` (the capture excepts it), goes solid, gets the amber edge and "Class sees this". Off, and every launch: frosted, no edge. Help text only on hover. Disabled unless a whole display is shared. Main window, Settings, Meeting Chat, Participants, Meeting window, view windows and Mini carry it. Never on the setup guide (credentials), the Control bar, island, recording and drawing chrome (tools), the whiteboard (its own share) or the browser (tab strip fills the title bar) |
| 2026-11-25 | The amber edge, its "Everyone sees this" label and the one-time island explanation are removed. Supersedes the edge and toast parts of 2026-11-16 and 2026-11-17. Windows a layout places (Meeting window, Chat, meeting views) now default to shown to everyone; Settings, notes, prompter, control bar, Home, setup guide and tools stay hidden. Frosted (only you) vs solid (everyone) backdrops stay; the "Show on my share" eye / eye.slash switch stays | Owner's decision: everything in a layout is visible by default, and the indication was not wanted. Existing saved layouts were flipped to visible once, a one-time migration; after that, a choice saved on a layout piece is kept (`LayoutPiece.showsToEveryone`) |
| 2026-11-20 | Session panel tabs are underline tabs, not the green segmented pill | The owner did not like the pill in the panel; a document-like tab row suits a reading pane. `GreenroomUnderlineTabs` (`App/UI/Segmented.swift`, same call shape as `GreenroomSegmented`): plain labels in equal shares of the panel's width, the selected one primary and semibold, a 2pt `Brand.green` underline that slides between tabs (`matchedGeometryEffect`, 250ms ease-in-out; Reduce Motion crossfades in 150ms), a hairline under the row, hover lifts a label to primary, VoiceOver hears a segmented Picker. Used only for the watch page's Moments / Transcript / Links; every other switcher stays `GreenroomSegmented`. Amends the Segmented switchers rule. Same day, one word for one action: Get feedback / Getting feedback / Stopping / Report replace Analyse / Analysing in every user-facing string (identifiers, files and Settings keys keep their names); the Transcript tab's empty state also offers Transcribe (transcription step only, no report). |
| 2026-11-20 | Scrolled content ends at the bottom edge of the Settings tab bar; it never shows through the tab labels | The owner saw the Webcam preview and its LIVE badge slide under the transparent toolbar. The 2026-11-12 rule stands (no painted background on the toolbar or pages, wallpaper-tinted frost kept), so the fix paints nothing: each page is masked to the area below the top safe area by one shared modifier, `pageScrollClip()` (`App/UI/PageChrome.swift`, every OS), plus the system's hard top scroll edge effect on macOS 26 (`pageScrollEdge()` on the page's own ScrollView). Every scrolling page uses it: each Settings tab (`settingsPageClip()` is a thin alias), and the main window's Sessions grid, session watch page and report (applied once to `RecordingsView`'s layers). A new scrolling page gets `.pageScrollClip()`. The setup guide is a standard titled window with no content under its title bar, so it needs none; the full-screen player is a separate window and is untouched. |
| 2026-11-26 | A horizontal strip that scrolls fades at the edge that has more (28pt, a mask, 150ms, none under Reduce Motion), only while there is more that way, and keeps the chosen item in view. First user: the Layouts card strip. The add-second-display strip is 120 to 140pt with a +, "Second display" and one secondary line, so it reads as an invitation. | The owner could not tell the strip scrolled: the last card was cut off with no sign of more. A fade is a mask, not a painted colour, so it follows light and dark and needs no token. |
| 2026-12-12 | A fixed deep-green fill, `Brand.labelFill` (`--brand-green` #2F6118), for surfaces that carry a white label (the Studio panel's "is sharing · Cut to it" button) | The button was `Brand.green` (#5FA83C) with white text, about 2.9 contrast, which this document forbids for text on lime-family fills. `buttonFill` is only about 4.1; `Brand.text` turns lime in dark mode, which white cannot sit on. #2F6118 measures 7.38 against white in both modes. The chat and reactions overlays on the recording (R21) use white text on a black 70% plate and no green at all. |
| 2026-12-14 | Every Meeting side panel (Chat, Participants, Studio, Notes) draws on one surface, `MeetingSidePanelSurface`, in every host (the Meeting window's column, a popped-out window, the Bar's floating Chat and Participants windows). The panel paints nothing: what is behind it is the window's own backdrop, the frost while only you see the window and the solid #1A1A1A sheet while the class does (2026-11-17/25), the same as behind the top bar and the toolbar. Not glass: side panels are content (Glass rules above), so no material is added either. Inner controls (search, message box, rows on hover) are `MeetingTheme.raised` / `hover`, white at 9 to 10%. Amends 2026-11-12 (Zoom-like meeting window): the window is no longer an opaque dark slab | Owner, in a live meeting: the Chat column was an opaque near-black slab while the top bar and toolbar around it were the transparent look, and Participants "sometimes opens" as a whole dark grey window. Causes: Chat laid `MeetingTheme.window` over the frost (the `meetingZoomChat` flag, set only for the docked and popped-out chat); the column itself was a `.hudWindow` material view; and each host set its own appearance and solid colour (the Bar's Chat window was system light/dark with a system-grey sheet; its Participants window and the popped-out ones were dark with #1A1A1A). The dark grey Participants window is the solid sheet: a window marked "show to everyone" (the default for what a layout places) while a whole display is shared goes solid by design, so the class sees a legible window. One rule now (`SidePanelSurfaceRules`, tested), one window setup (`MeetingSidePanelWindow.install`), so hosts differ only in what they hold. |
| 2026-12-15 | The site home page is a scroll-driven walkthrough of one meeting: a centred hero with faded, floating pieces of real Greenroom UI and the Home window peeking from the bottom; then one pinned MacBook stage where a virtual camera zooms to each step while a cursor operates the app (Start, setup with Raj San Mode tiling, one picture, looks, drawing, Record, slide show, Cues, End), with focus-dim and anchored callout cards. Off-white, system fonts, GSAP ScrollTrigger, transform/opacity only, static stills under reduced motion. No photos of people: one drawn presenter. | Owner asked to rebuild the whole page: a traditional flow, every animation showing what the app really does, no green gradients, no meaningless ornaments, and a story that starts and ends a meeting. The app's motion rules are unchanged. |
| 2026-12-17 | The four short-link pages (home, audience, co-host, presenter) follow the device's light or dark setting with their own dark design; the room-screen cards stay light | Owner: Safari's adaptive dark mode garbled the pages (the Continue button turned lime with blue-grey text, the logo mark turned mint) because they declared no colour scheme. Each stylesheet now sets `color-scheme: light dark` and a redesigned dark token set (see Colour > Dark mode), so Safari treats the page as dark-aware and leaves it alone. Lime stays a fill with dark text, green text uses the lighter `#8FD14F`, QR codes stay black on white. The question and join cards the room and recording see are unchanged. Supersedes "dark mode not planned" for the short-link site; the marketing site in `docs/` is still light only. |
| 2026-12-18 | The app stops marking what leaves the Mac; sharing gets one modal and solid cards | Owner: the amber "Leaves this Mac" lines, tags and hosted-service badges were noise and unreadable on glass over a video. Removed everywhere in the app (Share chooser, Share modal, YouTube sheet, Stage console, Questions, Screenroom settings); the island's upload prompt is green. Amber remains for warnings and connection trouble. The Share chooser, Share modal and confirmations sit on solid window-background surfaces with full-contrast text, never glass over a picture. Supersedes the "amber = leaves your Mac" rule and the 2026-11-13 and 2026-09-18 rows that rely on it. | 
| 2026-12-22 | Background progress lives in the toolbar's Activity button, in words ("Uploading 69%"); nothing floats over the page | The owner found the bottom bar blocking (it covered Move to Trash and Deselect) and the up-and-down arrows unclear; they are also our Sort icon |
| 2026-12-24 | Greenroom Rooms takes the web app's look: Mona Sans, white and sand, one honey card, deep-green pills, photo cards, light only, with an opening that settles the hall photo into its card ("Greenroom Rooms") | The owner disliked the olive, small-boxed design and approved `plans/rooms/look/` |
| 2026-12-31 | With a room open, everything that happens by itself is said on a black island at the top of the screen (a pill without a notch), and nowhere else: notices, the door, the display question, the recording count down. Supersedes the white rooms card under the menu bar | The user's decision: notices out of the toolbar got lost; "i like that style better ... dynamic island type", and "background should still be black" |
| 2026-12-31 | In a room, End and Stop recording confirm where they were pressed: the whole toolbar (or the header row for Back, or the menu bar card’s row) becomes the question, the red confirm lies under the pointer and its red drains right to left over 6 s (`Brand.redFull` over `Brand.redDrained`, white words on both). No dialog | The user: "as soon as we press it, that same button turns into a countdown as a confirmation", as in the old app, rather than moving the mouse to a separate dialog. Running out, Esc, "Keep going" or a press elsewhere puts the row back; nothing ever ends by itself. A press in the first 0.4 s is ignored; Return never confirms; the same shortcut again does. 20 s with VoiceOver; with Reduce Motion the red steps each second. Window close, Command-Q and the other questions are unchanged |

### Web app redesign (approved mockups, 2026-12-21)

The web app, crew console, presenter setup, hop setup and audience questions use Mona Sans, a white and warm sand palette, pill
buttons and larger rounded cards. The web app uses horizontal navigation; the
crew console keeps its sidebar and phone tabs. The presenter keeps its guided setup and black audience surface. These replace their earlier
system-font, cool-grey treatments; other surfaces retain their own appearance. Brand green remains the token for green
text and lime remains a fill. The approved web mockups use a light appearance.
