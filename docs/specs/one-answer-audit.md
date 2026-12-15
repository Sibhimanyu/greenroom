# One answer per question: audit (2026-12-15)

Done: sections 1 (R113), 2-4 (R114), 5-8 (R115), 9 (R116). Left: the Meeting window's "Your screen" tile with In my
video (R114 notes), "Meeting up" start phase vs Zoom joined (section 4), the Swift language mode.

Owner: "why are there so many architectural issues like this" → "A" (list first, then fix).

The bug shape: one question about the app's state is answered in two or more places with different logic, so one
surface says one thing while the app does another. Three read-only surveys (sharing and the meeting; the recording;
devices and settings) found 35 places; they collapse into the nine questions below. Each gets ONE owner that every
surface reads, and a test that the surfaces agree. Already fixed today: R106 (Home preview), R110 (starting scene),
R111 (my screen is on), R112 (panel window kinds).

"Verified" = confirmed by reading the code; the three marked ✔ were re-checked by hand. Nothing was run live.

## 1. Which camera is filming? (high)

- ✔ A camera picked mid-meeting (Home's Camera pop-out, Settings > Devices) is ticked and named at once, but Zoom and
  the recording keep the old one until the next Start (`applyCameraSetup`: "Other cameras ... wait for the next Start").
- Turning automatic camera switching off mid-meeting jumps the Stage to the built-in camera (`physicalCameraUID`),
  whatever Settings says is main.
- Home's camera chip names a different camera from the one filming when the first camera in the list is unplugged
  (`CameraInUseRules` vs `CameraSetup.main`).
- The meeting toolbar's camera menu ticks Zoom's own pick, and choosing a camera there changes nothing Greenroom films.
- Record mode's Camera pop-out ticks two cameras when the recording has one (the saved second, not the one in use).
- "Make main" in Settings > Devices silently forgets a second camera (the phone) that is away.
- "Is there a camera at all": Home counts an away phone, the Stage does not (a Mac mini shows no warning, preview stalls).

**One answer:** `CameraSetup` in use = main + effective second, applied live on every change (or, if a wait is wanted,
a visible "from the next Start" value). Every tick, chip, menu and the Stage read it; picks from every menu go through
`applyCameraSetup`.

## 2. Is my video on for the meeting? (high)

- ✔ In my video, sharing, camera Off: the app keeps sending the screen through the video, but camera Off tells Zoom to
  stop the video, so everyone loses the screen while the preview and panel say they see it.
- The bar button says "Start video" while the camera menu and the menu bar say "Stop video" (one reads camera Off,
  the others only Zoom's flag); clicking them starts the video.
- Only me (a saved or imported state) counts as off on Home but leaves Zoom's video on.
- Importing a colleague's settings file turns this Mac's camera state on (an old field always travels).

**One answer:** one rule for "Zoom's video should be on" that takes the share delivery into account, read by the video
sender, Stop video, every label and the import.

## 3. Am I sharing right now? (high)

- With In my video Zoom never reports a share: the toolbar shows green "Share", there is no Stop Share, no "Your screen"
  card, while the Share menu ticks the screen and offers "Also share a display", a second share.
- After Zoom refuses a share, switching to In my video leaves the menus saying "Share again", Draw hidden, and Stop
  Share does nothing while the screen stays in everyone's video.
- Zoom ends the share: Home still shows the screen chosen and the Meeting preview draws it; the menus say it ended.
- Home will not let you stop sharing with no webcam; the bar's Share menu will.
- The window "eye" and the saved display: when the chosen window or display is gone, the capture falls back to the whole
  main display while the eyes and the pop-out still describe the old choice.

**One answer:** one `ownShareStatus` (none, Greenroom share as a share or in my video, Zoom display share, ended by
Zoom, refused) that every control reads, built from the chosen target, the delivery, Zoom's reports and the resolved
capture.

## 4. What does the meeting's video carry? (medium)

- Six slightly different formulas (`channelPicture`, `wantsProgram`, `meetingSeesProgram`, `onAirLabel`,
  `cameraCaption`, `showsRow`). The panel can say "On air to everyone" while the meeting gets no video; with nothing
  shared but In my video on, the meeting gets your scene but the "How everyone sees it" row is hidden, so you cannot
  switch back. "Meeting up" is also two answers (the start phase vs Zoom joined).

**One answer:** `meetingVideo(state) -> plain camera | your scene | off`; labels, captions and the row derive from it.

## 5. What does the recording start on, and does it start by itself? (high)

- ✔ Scenes off + "Start recording with the meeting" on: the Recording tile says "Recording off" and is not lit, then
  Start records anyway.
- R110 left gaps: with Scenes off or in Record mode the panel header and the preview's words still name the saved
  scene; Settings > Recording's "Starts here" ignores the follow-my-share rule; the arranger copies the rule.
- The notch's "Recording" beat is its own copy of the start plan.

**One answer:** the director's start (id and name, with a fallback when no program is up) and one
`recordingStartsWithMeeting`, read by the tile, the panel, Settings, the notch and the start plan.

## 6. Meeting or Record? (medium)

- Three answers (Home's tab, the coordinator's session mode, the phase's). On the Record tab the Mic pop-out still
  shows the meeting-only "Include the meeting's audio" row; during a meeting the tab can flip to Record and the
  Recording tile becomes Record's layout pop-out while everything else stays Meeting; Home treats a Record session
  as "nothing live".

**One answer:** `coordinator.sessionMode` for all UI; the tab locked while a session runs; "live" = a session is up.

## 7. Where is the recording up to? (medium)

- During the 3-2-1 countdown the menu bar offers "Start Recording" (a click cancels it), the toolbar says "Record",
  the panel "Not recording". While the file saves the panel says "RECORDING NOW", "Saving..." and "Starts here" at once.

**One answer:** one recording phase (idle, counting down, recording, paused, saving) on the coordinator; every surface
words it from that.

## 8. How is my camera drawn? (medium)

- With Cutout or Circle chosen, Record mode's layout cards and Settings' Share + camera card draw a plain rounded
  camera while the recording draws the shape. In Record mode the scene tiles count chat as on while the program
  turns it off.

**One answer:** `ShotOutlineRules` decides which boxes are shaped for the recording and the cards alike; the director
gets the program's filtered chat and reactions.

## 9. Smaller ones (low)

- Shortcuts: the menu bar and the bar show a key that another app owns or a duplicate lost; it does nothing.
- Readiness: Home says "Finish setup" (e.g. Accessibility) while the menu bar shows no problem.
- Workspace in use: Home names one, Cues and the setup guide use another after a change mid-meeting.
- Microphone help says "from the next Start" but a change applies at once.

**One answer each:** `effectiveCombo`, one `readiness(mode:)`, one `workspaceInUse`, wording from the rule.

## Then: stop it coming back

- A test per question that the surfaces agree (the panel, the preview, the menus, the recording), not only that each
  rule is right on its own.
- Move the app to the newer Swift language mode in steps, so the compiler catches thread mistakes like this
  morning's crash.
