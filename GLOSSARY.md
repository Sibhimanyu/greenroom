# Glossary

Words this codebase uses on purpose. Code lives in `App/SessionPhase.swift`.

## Session

The time Greenroom has its picture up: the cameras, the screen capture and the
composited picture. A session is either a **meeting** (the picture goes to a
Zoom meeting) or a **record** session (no meeting, only a take being made).
It is in one of four states:

- **Idle**: nothing is up.
- **Starting**: the start task is running (building the picture, joining the
  meeting, or counting down in Record). The picture may already be up.
- **Live**: the start task has finished and the picture is up.
- **Stopping**: Stop was asked for and the teardown has not finished. What was
  underneath (a start still in flight, the picture) stays until it does.

## Take

One recording file, made while a session is up. It is **none**, **rolling**,
**paused** (the file is not growing; resuming carries on in the same file) or
**saving** (stopped, the file is still being closed). A take is not part of
the session's state: a meeting can run with no take, and **saving can outlive
the session** (End Session stops the tape and closes the file in the background).

## Questions

**Question log** (`QuestionLogEvent`, stage-questions Q2): what happened to audience questions during a take (asked, shown, off screen and why, answered, reopened, replied, deleted, restored), one line per event on the take's own clock (seconds from the first frame, pauses removed), in `<take>.questions.jsonl` while recording and `<take>.questions.json` after. A log of facts, never a list of states; read by `QuestionTrack`. It never holds the words of a private reply. _Avoid_: "question history" and a second per-question state kept in the UI.

**Open / Answered** (stage-questions Q1): the two piles a question is in. Being on screen is a state of an open question, not a third pile. Service words: `new` = Open, `shown` = Open and on screen, `answered` = Answered, `hidden` = deleted. _Avoid_: "queue", "dismissed", "hidden" in UI text.

## Feedback

**Feedback** (owner, 2026-12-19): one section of a session that holds both halves of "how did it go". The **crew's feedback** is the timed remarks the host, operators and moderators type while the recording runs, each stamped on the take's clock, with reactions, one list. The **written feedback** is what Greenroom's analysis writes about the recording afterwards (Get feedback, its steps, the summary, the report, and **Feedback settings** for who writes it). On the Mac session page they are the Feedback tab (`SessionFeedbackPanel`, rules in `SessionFeedbackRules`); on the web session page the Feedback tab and the Feedback timeline lane show the crew's feedback (the written feedback lives on the Mac). A **Feedback ready** chip on a session means the written half exists. The crew page's Feedback nav item is where operators and moderators add theirs.

**Notes** is retired as a UI word: it is Feedback everywhere a person reads it (menu bar Show Feedback, the feedback bar, the Stage console's Feedback card, the crew page, the web session, the report's "Every piece of feedback"). The code keeps its old names on purpose (`SessionNotes`, `NotesRules`, `CrewNote`, `notes.jsonl`, the `/note` routes, `notesOn`, the `.note` kind); renaming them would break saved sessions and shared links. _Avoid_: "notes" in copy, and "App feedback" for either half: **App feedback** is only the Heresay Report button.

## Layers

One input of a take's picture saved on its own, beside the MP4, so a later edit
can move or change it: **the screen layer** (the shared screen and marks on the
dark backdrop, called the plate) and **the camera layer** (the owner's camera,
with the person cut out in its alpha channel when the look uses one), plus **the
layout timeline** (what the layout was doing at every moment). Off by default
("Save layers for editing"). The camera layer is empty while the camera is Only
me or Off. Spec: `docs/specs/recording-layers.md`.

## Looks (the recording studio)

**Scene** (UI word; code and older specs say *shot*, `Shot`, `ShotDesign`; studio-recording R38.1, R41): one arrangement of pictures that the recording draws, in a meeting. The owner reads *scene*: Settings > Recording > Scenes, the Recording panel's tiles, "Edit scenes...". The scene a recording begins on is **Starts here**. Scenes are for the recording only; the meeting gets the plain camera (R29, R49). In Record mode there are no scenes: the take is the arrangement of its pieces (below). _Avoid_: "shot" and "look" in UI text, and "Studio" for the recording's settings (the page and the panel are "Recording").

**Cast** (`ShotCast`, studio-recording R73): "this role is filled by this person id". A `Shot` is a scene's design plus an optional cast, and that is the only shape a scene takes on air. One person is the Active speaker scene cast with one person; Side by side is that scene cast with two; Share + Ana is Share + camera with the Sharer's camera box cast to Ana. A cast role shows that person even with their camera off (a name card); the Sharer's camera still shows only while a screen is shared. An edit of the scene applies to its cast variants. _Avoid_: a second mapping from scene ids to "named" shots.

**Main camera** and **second camera** (UI words for the camera slots; code `camera1`, `camera2`): the main camera is the one the meeting sees by default. UI text names a camera by its device ("MacBook camera"), or says main / second; it never says "Camera 1" or "Camera 2".

**Shot**: the code word for what is on the recording right now: a scene, or in Record mode the arrangement design (`Shot`). Decided in one place, the **Program director** (`ProgramDirector`, studio-recording R65); chosen in the Recording panel or with a number key. The recording, not the meeting: Zoom gets the plain camera and a separate share (R29). Not a workspace (where windows go on the owner's screens) and not a layout.

**Role**: what a box in a shot shows, by what it does in the meeting, never by who: *Main camera*, *Active speaker*, *Second speaker* (the last other person who spoke), *Sharer's camera*, *Shared screen* (yours or theirs), *My stage*, *Everyone* (a grid), *Chat*, *Reactions*. Whoever fills a role changes during the meeting; a role nobody fills is empty and its box is not drawn. _Avoid_: calling a role a person, a source or a slot in UI text.

**Camera source**: anything that gives Greenroom a camera picture: the Mac's own camera, an iPhone through Continuity Camera, a USB camera, Desk View, and later a phone over Wi-Fi (`CameraSource`, studio-recording R36). One list; the Wi-Fi kind stays hidden until it exists.

**Meeting camera**: what everyone in the meeting sees as the owner's video (`meetingCameraDesignID`, studio-recording R36.2): **the main camera alone** (the default) or a camera-only arrangement, a shot design whose boxes are only Camera 1 and Camera 2. Never the screen: that is always the separate Zoom share. Falls back to the main camera alone, with one line, when the second camera is off or gone. UI: "The meeting sees" (R38.7).

**Record mode** (`SessionMode.record`, studio-recording R36.3, R61, R65.1): a session with no meeting. One value, `sessionMode`, owned by the coordinator: it follows Home's mode switch while nothing runs and is held through the session and its takes. The recording is the **arrangement**: up to three pieces (Camera 1, Camera 2, Screen), each with a saved place per combination, drawn as one design (`RecordArrangementRules`). Scenes, the Scenes switch, number-key cuts, Auto, chat and reactions do not apply. _Avoid_: a second "is it Record" flag; read `sessionMode`.

**Program director** (`ProgramDirector`, studio-recording R65, R123): the one pure module that decides which shot is on the recording. It reads one snapshot of **Program inputs** (`update(_:now:)`: it compares the new one with the last itself) and is told only of a program started or stopped, a starting scene picked, a cut asked for, a take started and a tick of the clock; it applies nothing itself, the coordinator applies the one Decision it returns. It also holds the switcher (Next, Back, Auto, notices), so automatic switching works with the panel closed.

**Room** (`Room`, studio-recording R123): THE answer to who is here, who is speaking and who shares, as one plain value built once per 0.5 s tick from Zoom's roster, the share viewer and my own share (`ownShareStatus`, R114.3). Read by the director, the program's configuration and the program's drawing; nothing else works out who is in the room. Not the Room screen (the Projector window) and not a Zoom waiting room.

**Program inputs** (`ProgramInputs`, studio-recording R123): the one snapshot of everything the Program director follows: mode, meeting live, Scenes on, starting scene, library, Record mode's arrangement and combination, the host's own slide, In my video, and the Room. The coordinator builds it in one place, on the tick and at once when any input changes.

**Camera picture** (studio-recording R49): what the owner's camera draws as one picture, One camera, Two cameras or Auto-switch; the same picture is what Zoom gets and what "My camera" draws in a scene or a piece.

**Camera slot**: where a camera source is used: **Camera 1** (the main camera) or **Camera 2** (`CameraSlot`). Any source can fill either slot; one source never fills both. The slots are used by the meeting camera and by shots (the roles Camera 1 and Camera 2). _Avoid_: "Camera 1" and "Camera 2" in UI text (R38.1); say main camera, second camera or the device's name.

**Shot design**: a shot made of boxes on a 16:9 canvas, each box naming a role (`ShotDesign`, studio-recording R33). Made and edited in Settings > Studio > Looks (a click on a look card opens the editor). A **built-in** design is locked: editing it saves an edited copy that replaces it in the list, and Reset to default undoes that; it cannot be deleted. Because designs name roles only, every design works in any meeting. With no picture left (every picture role empty) a design shows My stage.

## Settings file

The one JSON file Settings -> Transfer exports and imports (`App/Settings/`).
Each persisted setting either **travels** in it (export writes it, import
applies it), is **import-only** (an old file may carry it, nothing writes it),
or is **excluded** with a written reason (consent, tokens, window positions,
tips seen). `SettingsCatalog` lists them all; a test fails when a persisted key
is in none of the three. Import **sanitizes** first: anything invalid or not
available on this Mac (a microphone not plugged in, a custom background picture
that is a file on the other Mac) is dropped, and the person is told when it
matters.

## Questions about the phase

Callers ask `coordinator.phase.<question>` (a read-only value on `SessionPhase`)
instead of combining the eight flags by hand. The flags stay `@Published` for
`$` sinks and `.onChange(of:)`; a view that reads a question re-renders because
every change to a question is a change to a flag, and the coordinator is its
`@EnvironmentObject`. One line per question, in `SessionPhase.swift`:

- `isInMeeting`: `isRunning || stageLive`. True while a Record session is
  starting too (`isRunning`), false for a Record session between takes.
- `sceneInUse`: `stageLive || recordOnlyActive`, the picture is built (either kind).
- `isCameraBusy`: `sceneInUse || isRunning`, also written `stageLive ||
  recordOnlyActive || isRunning`. Nothing may take the camera or stage while true.
- `canStart`: `!isRunning && !sceneInUse && !isStopping`; Start (meeting or
  Record), the Record shortcut and `startActionDisabled` ask it. The
  toggle-recording check "nothing live, nothing starting" is the other variant:
  it ignores `isStopping` and counts a take, so it reads `!hasSessionOrTakeOnScreen`.
- `isRecordMode`: `recordOnlyActive || startingRecordOnly` (the old
  `recordOnlyActive || (isRunning && startingRecordOnly)` is the same value).
  Picks the Record stop over the meeting stop, and the Record exit prompt.
- `isMeetingFullyLive`: `stageLive && !isRunning`, a meeting's picture is up and
  its start task is done. `isSceneFullyLive` is the same for either kind
  (`sceneInUse && !isRunning`).
- `isStarting`: `isRunning && !stageLive`. True during a Record session's start
  too; the menu bar shows "Starting" for both.
- Anything live, in three honest forms (they differ):
  `hasSessionOrTakeOnScreen` (`isRunning || stageLive || recordOnlyActive ||
  isRecording`: Notes bar, automatic update gate), `isSessionUp` (the same
  without the take: the YouTube "session ended?" check, equal to `isCameraBusy`
  today), and `isLiveAndNotStopping` (the first, unless stopping: `hasLiveSession`,
  the End / Quit confirmations).
- `isRecordSessionSettled`: `recordOnlyActive && !isRunning`.
  `isStartOrStopInFlight`: `isRunning || isStopping` (Try again waits on it; Start
  warm-up skips while it is true). `hasNoLiveMeetingOrTake`: `!stageLive &&
  !isRecording` (Home's Record button is disabled with it, or while saving).

## Meeting surfaces

While a meeting is live, the controls are in exactly one place. Code:
`App/Meeting/MeetingSurface.swift` (the pure model), `MeetingSurfaceOwner.swift`
(the one value, the settle, the safety hooks). Spec: `docs/specs/meeting-surface.md`.

- **Meeting window**: the one titled Greenroom window that shows the meeting and
  carries its own controls (`ParticipantGridWindowController`).
- **Bar**: the floating control bar (`MeetingControlBarController`) that holds
  all the controls when the Meeting window is not up. It can fold to a puck; that
  is not a surface change. A meeting starts on the Bar unless its layout places
  a Meeting window piece.
- **Surface**: one of those two. A live meeting always has exactly one that is
  the answer to "where are the controls" (`MeetingSurface.surface`), never none.
  Both are on screen only during a settle or a morph.
- **Settle**: the 0.5 s wait after a cover or desktop change before the surface
  switches. A new change while it waits starts the wait again.
- **Morph**: the shrink or expand animation between Meeting window and Bar.

## Personal room

The Zoom account's own fixed meeting room: its Personal Meeting ID (PMI) and
personal link, always the same. Say **personal room** in code and UI ("Your
personal room"), never "PMI" in UI text. Code: `App/Zoom/ZoomPersonalRoom.swift`.

- It is read from `GET /users/me` (`pmi`, `personal_meeting_url`), because Zoom's
  scheduled-meetings list never includes it. Own apps need `user:read:user:admin`;
  the sign-in's `user:read:user` already covers it.
- Home's My Meetings list pins it first (**Scheduled entry**: the personal room or
  one scheduled meeting, `ScheduledEntry`). It starts like any scheduled meeting:
  its number with a fresh host key. It is never edited or deleted from Greenroom.
- No scope or no PMI means no entry, never an error on Home.

## Zoom window

Greenroom's own window onto Zoom App Marketplace, opened large and centred on the
setup guide's screen by "Set up for me" or "Guide me instead" (`App/UI/ZoomMarketplaceWindow.swift`). It keeps
the Zoom sign-in in Greenroom, apart from Safari ("Sign out of Zoom" clears it).
A bar at its top (the **Greenroom bar**, `ZoomBarView`) says "Step n of 8 · title" and shows the step's one button, or the Set up for me line with Stop.
The **coach** draws a dim layer, a ringed spotlight and a one-line card on Zoom's page. It
only draws what the current step says. Greenroom clicks on Zoom's pages only through a plan
the person started (see **Plan**). Say **Zoom window**, not "browser".
Specs: `docs/specs/zoom-setup-flow.md` (current), `docs/specs/zoom-setup-assist.md` (what Zoom's pages taught us).

## Zoom setup

One flow sets up the two Zoom apps Greenroom needs. Code: `App/Zoom/ZoomSetupFlow.swift` and its
neighbours. Spec: `docs/specs/zoom-setup-flow.md`. Decision: `docs/adr/0003-one-setup-flow.md`.

- **Set up for me**: the main button of the Connect Zoom step. Greenroom does the steps itself,
  one after another (`SetupForMe.run()`), after one small form (name, email, company, and per app
  "Use my existing app" or "Build a new one"). The bar shows the step and a **Stop** button the whole time.
  "Guide me instead" is the fallback: the same steps, one press each. The guided "Do this step"
  is one turn (`advance()`) of the same loop, so both use the same steps, plans and safety.
- **Step** (`SetupStep`): everything a surface shows about where setup stands: number (of 8),
  title, why, where, a status line and exactly one call to action. The guide, the bar and the coach
  only render it. It is the first step of the fixed table whose evidence is missing
  (`ZoomSetupFlow.step(for:)`). Sign-in and the final check have no number.
- **Call to action** (`CallToAction`): the one thing a step asks for: take me there (`goTo`), do this
  step (`doThisStep`), the person presses a control (`press`), the person types (`fill`), wait,
  check again, back to Greenroom. There is no way to write a step with none.
- **Evidence** (`Evidence`): what Greenroom has seen proved about the person's apps (an app's ID, Meeting SDK on,
  Information filled, scopes present, activated, when keys were copied). It only grows, unless a page
  or the check shows it is no longer true. It has a logical clock (`lastChange`, `keysAt`): keys copied
  before the app's last change count as stale, and a check older than a change is ignored.
- **Plan** (`ActionPlan`): the list of presses, typings and verified waits for one step, naming
  controls by `ZoomControl` ID, never by label. `ZoomActor.run(plan)` is the only thing that acts on Zoom's pages.
  Its allow-list is the plan's own controls minus the person's (sign-in, passkey, closing someone else's
  window); the **deny-list** (regenerate, delete, remove, deactivate, disable, submit, publish, agree,
  accept, terms, sign out, log out, uninstall) is checked on the element's text at press time and always wins.
  A plan's `unless` condition skips a press when the page already shows the right state, so Greenroom never
  toggles what is already right.
- **ZoomPage seam**: what the flow needs from a Zoom page, as four verbs (`ZoomPage`: `read`,
  `perform`, `takeCopiedKey`, `draw`). Two adapters: `ZoomMarketplaceWindow` (the real WKWebView) and
  `FixturePage` (a scripted Zoom in tests).
- **FixturePage** (`Tests/FixturePage.swift`): a small hand-written model of Marketplace that behaves the way the
  live run showed Zoom behaving. It answers `ZoomPage` so Set up for me can be tested from a fresh account to done.
- **Hand over**: Greenroom stops doing steps and the guided step takes the person from there, saying where
  it stopped and why. It happens on sign-in, a control only the person can press, a plan that stops, a
  check Greenroom cannot run, or a step that still fails after 3 tries. Not the same as **Stop**
  (the person's button): Stop also hands over, after the current action.
- **Blocker**: a step with nothing Greenroom can do, because Zoom itself says no. The one today: the hosting
  app's Information fields are all disabled, so the Zoom account may not edit it. The step then says to ask the
  Zoom admin for "Server-to-Server OAuth app: Edit" and offers Check again.
- **Keys copied last**: each app's keys are copied only after the app's settings are done, because Zoom can change
  the keys when settings change. The secret arrives through the window's copy hook (in memory), never the clipboard.

## Layouts

**Layout**: (in the code and these docs; the app says **workspace**, owner decision 2026-12-13, so every word a person reads says "workspace(s)": the Home tile "Workspace", Settings > Workspaces, shortcut names, toasts, the setup guide. The public website docs/ still say layout. Swift types and files keep `Layout...`.) A main-display arrangement, plus optionally a second-display arrangement used only when that display is connected: where each window goes and where the owner's camera sits. What the owner arranges is what everyone in the meeting sees, except windows hidden from everyone. The camera is the one piece that can be in everyone's picture without being on the owner's screen. Exactly one layout is active at a time.

**Piece**: one thing placed in a layout: an app, the Meeting window, Chat, a meeting view, the Audience screen, or the camera.

**Camera piece**: the owner's camera as a piece. Its spot, size and shape belong to the layout it sits in.

**Camera state**: who sees the owner's camera, saved per layout, one of four: *Everyone & me*, *Only the meeting* (hidden on the owner's screen), *Only me* (a mirror; the meeting does not see the owner), *Off*. The same four everywhere in the app. *Off* takes only the camera out of the picture: everyone still gets the shared screen. Each state's one line (`CameraState.detail`, the camera menus and tooltips) says first what the meeting gets: "The meeting gets your screen and your camera" for the two "on" states, "The meeting gets your screen without your camera" for *Only me* (with the mirror) and *Off*. During a meeting *Off* and *Stop video* are one thing (StopVideo R30.1): choosing Off stops the owner's video in Zoom, and Zoom stopping it shows Off.

**Share off**: the Share switch off, shown as "Not sharing" (`ShareTarget.kind == .nothing`; "Just me" is retired): nothing is shared and the camera fills the picture. The Meeting window stays (never the Bar). Turning it back on restores the last share choice. Not *Stop video* and not the camera state *Off*. _Avoid_: "Just me" and "Just my camera" as labels or choices.

**Stop video**: the owner's video stopped in Zoom, like Zoom's button: the camera picture is not sent and everyone sees the owner's name or avatar. A separate screen share keeps going. During a meeting it is the camera state *Off*: choosing Off stops the video, and when Zoom reports the video stopped (by the owner, a co-host or Zoom) the camera state follows to Off for this meeting. *Start video* brings the camera back. The local stage, the recording and the Room screen keep going. Shown by Zoom's red, filled video.slash. Zoom's own state is the truth.

**Stopped by host**: *Stop video* caused by a host or co-host, not the owner. Every place that shows the camera state says "Stopped by host" until the video starts again. Spec: meeting-output R3.

**Host asks to start video**: a host asking the owner to turn their video back on. Greenroom shows a small prompt with *Start video* and *Not now*; it never starts the video by itself. Spec: meeting-output R4.

**Meeting output**: what everyone in the meeting gets from the owner right now: whether the video is stopped (and why) and the owner's own share and its delivery. One module answers it from the Meeting setup's in-use values and Zoom's reports, and is the only path that asks Zoom to start or stop the owner's video or share. Every surface reads its one status. Not the Meeting setup, which holds what the owner wants. ADR 0006, spec meeting-output.

**Camera look**: the owner's background (Normal, Blur or a picture), background removal for Cutout and Presenter, and Mirror my camera. One camera look for all layouts. It affects the recording only: Zoom always gets the plain camera (studio-recording R29). Not the camera devices, and not the camera piece (spot, size, shape), which is per layout.

**Phone over wifi**: a camera source sent by a phone's browser over the local network (studio-recording R39). "Add a phone" on Settings > Studio shows a QR code, the phone opens the page and sends video; once connected it is a camera card, usable as the second camera only (never the main camera), recording only like any second camera. Not Continuity Camera (a Mac camera device the system lists).

**Look**: the one value that holds the camera look (`CameraLook`). The coordinator keeps one; every screen reads it and every change goes through it (docs/specs/camera-look.md).

**Saved setting**: one value the app remembers between launches in UserDefaults, declared once in `SavedSettings` with its key, type, default and what the settings file does with it (docs/specs/saved-settings.md); the catalog, the file's export and import and the coordinator's saving all come from that declaration. The camera look, the meeting window's choices and the Keychain secrets are not in that list.

**Built-in layout**: a layout Greenroom ships with. Three, in this order: Leave my windows alone (the default active one), Raj San Mode and Room + laptop (owner decision, 2026-11-26). Teach from a browser, Talk to the meeting and Present are not built in any more; on an install that had them they are the owner's own layouts. Editable like any other; Reset brings the originals back.

**Leave my windows alone**: the built-in layout that does not move the owner's windows and only places the camera. Replaces "None". Since 2026-12-13 it is the model for **Arrange my windows: off** (Home's Workspace pop-out switch; the dock tile reads "Off" with a slashed icon). It is never a tile where a workspace is picked; the menu bar picker and onboarding show it as "Off". Turning the switch on restores `LayoutLibrary.lastRealID`, else the first saved workspace, else opens Settings to make one (R26).

**Everyone sees**: what the meeting gets: the shared display (or window, or whiteboard) with hidden windows left out. "Hidden" here means hidden from everyone, not from the owner. Shown everywhere in the app by the eye (open: everyone sees it; struck: only you); the eye means nothing else. Greenroom's own windows start hidden, except the Annotations whiteboard, which opens visible to everyone.

**Opens hidden / shown (to everyone)**: a Greenroom window's saved choice in the workspace editor, beside its \u{22EF} menu: whether it opens hidden from, or shown to, everyone while a whole display is shared (`LayoutPiece.opensHiddenFromShare`, `ShareOpening`). Not **Starts hidden**, which is about the owner's own screen. A live click on the window's eye overrides it for that window only; Start and choosing a workspace push the saved value to open windows, Snap Back does not. Spec: layouts-builder R50.3.

**Snap Back**: the owner asking the workspace to place every window again (the Snap shortcut, the menu bar's Snap Windows Back). With Start and choosing a workspace it is one of the three passes that place windows; in between nothing moves a window ("Snap back is a re-initialization", owner 2026-12-15). A display coming or going is not one: it only opens the pieces that are not open yet. Spec: `docs/specs/layouts-builder.md` R45.

**Starts hidden**: a window placed by a layout that does not appear on the owner's screen at Start (an app opens minimised). Shown by a dashed outline, never by the eye.

**Shared display**: the display a layout gives to everyone (Main unless the layout says otherwise). Each layout has its own.

**Restore original**: puts one built-in layout back as Greenroom shipped it, leaving every other layout alone. _Avoid_: reset (that brings back every built-in at once).

**Audience screen** (was "Room screen", "big screen"; the Mac window is the Projector in code): a piece for a second display that people in the room watch. It shows what everyone sees.

**Show my camera** (Audience screen): whether the owner's own webcam is drawn on the Audience screen. On by default. Off, the room sees what everyone sees without the owner's camera. Saved per layout.

**Layouts tab**: the one place to build layouts, camera included. Replaces the separate Webcam and Layout tabs.

**Camera device**: the physical camera (and second camera, auto-switching) the owner uses. Chosen on Home or in the Devices tab, never per layout.

**Devices tab**: the Settings tab for camera devices, the microphone and recording options. It holds nothing about where things go.

**What's shared**: what a layout gives everyone: the screen, an app, a window, the whiteboard, or nothing (just the camera). Saved per layout; a change on Home during a meeting is for this meeting.

**Camera setup**: which cameras are in use: the camera-switch list and auto-switch, the second camera and how two cameras sit in the picture, as one saved value. It answers main, second and the picture now from the connected cameras, and every change (Home, Settings, a Wi-Fi phone, the settings file) goes through it, so one device never fills both slots. `CameraSetup`, studio-recording R74.

**Meeting setup**: the active layout's camera state, camera piece and what's shared, each with its saved value and any for-this-meeting change. What every screen reads and every change goes through.

**Saved**: a setting's value as kept across launches: in the active layout (camera state, camera piece, what's shared) or for the whole app. Before a meeting, every place that changes it, Home included, changes the saved value, and Home names the layout it changes. _Avoid_: default, global (when it lives in a layout).

**For this meeting**: a change made while a meeting is live that sets a value for the rest of that meeting only and leaves the saved value alone. It ends when the meeting ends. Every place that shows the setting shows the value in use, and a place that edits the saved value says when a for-this-meeting change is in effect. _Avoid_: override, live value, temporary setting.

## Video subscriptions

Words for how Greenroom asks Zoom for other people's video. Spec:
`docs/specs/video-subscriptions.md`; decision: ADR 0005.

- **Video place**: one spot that shows one person's video: the Meeting window's
  stage, a tile, a slot in a meeting view window, a self view. A place has at most
  one element. _Avoid_: tile (a tile is one kind of place).
- **Element**: Zoom's render object for one place (`ZoomSDKNormalVideoElement`).
  Only the video owner makes and cleans them.
- **Request**: anything that asks Zoom to subscribe again: setting the user,
  setting the resolution, subscribing or unsubscribing, cleaning an element, and a
  resize that changes the tier. Zoom refuses a request that comes too soon after
  another on the same element ("too frequent", code 7).
- **Tier**: the resolution a place is given (90p, 180p, 360p, 720p). Its **size
  tier** is the highest the place's height allows; a place never asks above it.
- **Drawing**: our own window shows the place's picture changing. Only the drawing
  check says it. Zoom's data type (Video or Avatar) is not drawing: it follows the
  person's camera.
- **Refused**: Zoom answered a request with a subscribe failure. **Dark**: no
  refusal, but the drawing check failed. Both lead to the same recovery.
- **Video owner**: `VideoSubscriptions`, the one module every surface asks.

## YouTube

Code lives in `App/YouTube/`.

**Sign in with Google**: the one way to connect a YouTube channel from Greenroom. Any Google account, chosen in Google's account chooser in the browser. _Avoid_: Connect Google account, Disconnect (say **Sign out**).

**Greenroom's Google app**: the one shared Google OAuth client the Greenroom server connects YouTube through (`GOOGLE_CLIENT_ID` on the server). Unverified by Google on purpose, so Google warns "Google hasn't verified this app" and allows 100 people in total.

**Your own Google app**: a Google Cloud OAuth client the person made and pasted into the setup guide's YouTube step (saved to their Greenroom account), for when Greenroom's Google app is full. The server uses it when the account has one (`app.own`).

**Upload sheet**: the sheet where a recording is sent to YouTube: title, description, visibility, **Made for kids**, YouTube's terms line, and the Upload button. Every upload from Greenroom starts here, except Upload automatically.

**Made for kids**: YouTube's audience question, Yes or No, asked before every upload from the sheet and needed for Upload automatically. Sent as `status.selfDeclaredMadeForKids`.

**Upload in YouTube Studio**: the way that needs no sign-in. Opens YouTube's upload page, shows the recording in Finder and copies the title and description. _Avoid_: manual upload, fallback (in UI text).

**Hop device** (`HopRules`, stage-hop H1): a laptop at the audience screen that shows the audience screen over the Wi-Fi when the cable does not reach the host Mac. One per session; the audience screen is on this Mac or on a hop device, never both. It opens `/hop/`, knocks, and the host lets it in like a presenter. _Avoid_: second projector, remote projector, mirror.

## Section

A named stretch of one **take**, usually one presenter's turn (sections.md SC1). Started by the Mac when the on-air presenter changes, or by the host or an operator ("New section"); adjusted afterwards by the owner and people who can edit. It is a version-by-version record on the session ledger (`section.start`, `section.edit`, `section.assign`), never a file. Feedback, questions and reactions belong to the section that holds their take time. The owner can share a Can view person **only some sections**: "Whole video, their feedback" (the whole video plays, the feedback is only theirs) or "Only their part" (they get a **section clip**, a passthrough cut of that stretch, and nothing else). _Avoid_: "chapter", "segment", "part" for the thing itself (a person sees "their part" only in the share choice).

**Scheduled session** (`CrewPlan`, crew-invites.md): a session a person set up ahead of time with a title, a date, an optional **Host** and an invite list; the Mac starts it and invited crew join by link. In code it is a "plan" (`CrewPlan`, `/api/plans`, `/app/planned/`); on screen it is always "scheduled". _Avoid_: "plan", "booking", "event" (in UI text).

## One session (one-session.md)

**Session** (library sense, `LibSession`): one row from the moment it is scheduled or started, to its purge. Invites, crew access, sharing, recordings and YouTube hang off it. Its state is worked out from the row's times, never stored. (The Mac's "Session" above is the time the picture is up; this is the whole record.) _Avoid_: "plan", a second record for the same session.

**Scheduled**: a session with a planned time that has not started and is not past 7 days. It shows on Upcoming. Starting it on the Mac turns the same row live, same id and same invites. Replaces the "Scheduled session" entry above once built.

**Visit**: one run of a room, which is one session row. A room can be run many times; each visit is its own row, and an invite on one visit never admits anyone to the next.

**Missed**: a scheduled session that never started within 7 days of its planned time. Its pending invites read Missed.

**Didn't join**: an invite nobody used, read once the session is over (ended or ended unexpectedly). The owner can still **Share recording** with that person. _Avoid_: "Pending", "Expired" for an invite after the end.

**Not recorded**: the session ran but no take was made, so there is nothing to open. Shown instead of "Ended".
