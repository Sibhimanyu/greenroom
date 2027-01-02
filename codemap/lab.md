# Greenroom Lab (`Lab/`)

A second macOS app in the same repo, separate from Greenroom: the host (control room) for UX-testing lab devices. Spec: `docs/specs/lab.md`. Nothing under `App/`, `Tests/`, `server/` or the root project changes for Lab.

## Build

- `Lab/project.yml` → generates `Lab/GreenroomLab.xcodeproj` (gitignored). Own targets `GreenroomLab` and `GreenroomLabTests`, bundle id `com.sibhimanyu.greenroom.lab`, no Swift packages.
- `Lab/scripts/check.sh`: everything of Lab: the app, the agent, the helper and the web app (`--app`: only the app); derived data in `.build/LabDerivedData`. Greenroom's own check is `scripts/check.sh`.
- `Lab/scripts/shared-drift.sh`: what changed in Greenroom since its files were copied to `Lab/Shared` (`Lab/Shared/COPIED_AT`). `.github/workflows/lab-server.yml` runs Lab's server tests when Greenroom's server changes, because Lab copies modules from it.
- Lab builds from `Lab/` alone. The files that began in Greenroom are Lab's own copies in `Lab/Shared/` (same subfolders as `App/`), listed in `Lab/project.yml` as `Shared/...`; Greenroom's changes do not reach them. To add one: copy it there, add its path under the right group, build with `Lab/scripts/check.sh`, and if it drags in Zoom, WebRTC, Sparkle or the coordinator, write a shim instead.
- A writer can raise an Objective-C exception, which ends the app: call it inside `GRCatch` (`Shared/Recording/ObjCCatch.h`, through `Shared/LabShared-Bridging-Header.h`, which also includes the app's header). A writing file is never cancelled: finish it and keep it (`Tests/LabRecordingSafetyTests.swift`).
- Not compiled into Lab: `App/Zoom`, `App/Presentation`, `App/Questions`, `App/Cues` (except `Transcriber.swift`, `ModelAssets.swift` and `MicStream.swift`, for the transcript), `CoordinatorController`, `GreenroomApp`, `SessionRecorder`.

## Look

Lab's own kit, `Lab/App/Style/`, in the Greenroom Rooms design system (copied and renamed `Lab…`, nothing shared with Rooms). Light only (`LabAppDelegate` sets aqua); full screen and the area around a tester's screen are dark. No hex colour outside `LabTokens.swift` (tag, heatmap and annotation data aside); lime is a fill, never text.

| File (`Lab/App/Style/`) | Role |
|---|---|
| `LabTokens.swift`, `LabType.swift`, `Resources/` | colours, radii, spacing; Mona Sans (bundled, OFL licence beside it) with its sizes, headings and `labLink` |
| `LabButtons.swift`, `LabSegmented.swift`, `LabFields.swift` | pill buttons; the one segmented control; fields, switch, tick box |
| `LabSurfaces.swift`, `LabUnavailable.swift` | cards, floating things, dialogs, toasts; `.unavailable(because:)` and its note card |
| `LabMenu.swift`, `LabMenuCard.swift`, `LabMenuRules.swift` | the one menu inside a Lab window, a white card, never a macOS menu or popover: `LabMenuButton`, `LabPickButton`, `.labContextMenu`, `.labCardPopover` (any view in the card); `LabMenus.shared` lays it over the window, takes the keyboard (nothing reaches a tester, capture resumes after; `isOpen(in:)` for key monitors); rows are data (`LabMenuRow`, read again while open); placement, keys and grouping in the rules (tested; `LabNoNativeMenuTests` fails if a native `Menu`, `.contextMenu`, `.popover` or menu `Picker` comes back) |
| `LabTopBar.swift`, `LabBrandMark.swift` | the 68 pt bar that replaces the system toolbar (scenes use `.hiddenTitleBar`; `labWindowChrome()` places the traffic lights), the mark |

`GreenroomLabTests` compiles `App/Style` too, because its views use it.

## Files (`Lab/App/`)

| File | Role |
|---|---|
| `LabShortcuts.swift`, `LabShortcutsView.swift` | every key in one table (menu key equivalents, the ⌘/ window, the "Keys" section of `docs/specs/lab-ux.md`) and the conflict rule; add a key here first |
| `LabAnnounce.swift` | VoiceOver announcements: marks, recording changes, a machine not responding |
| `GreenroomLabApp.swift`, `LabCommands.swift`, `LabSettingsView.swift` | `@main`: the main window, one window per machine (`WindowGroup(for: String)`, the machine's id), Settings (Taking control opens, preview quality, presets, record the camera), menu bar extra; ⌘N Add Machine, Recording menu (⌘R ⌘P ⌘.), Help: Keyboard Shortcuts (⌘/) and Lab Setup Guide |
| `LabTranscriptRules.swift`, `LabTranscriber.swift`, `LabTranscriptQueue.swift`, `LabTranscriptPanel.swift` | the take's words, on this Mac only (Apple SpeechAnalyzer, macOS 26): testers' mics and the control room (never "<Device> sound"), queued after a take is saved (`onTakeSaved`) or from the Transcript tab, one take at a time at low priority, saved as `Take N.transcript.json`; the tab follows the playhead, the session search filters it and adds its lines under Moments; copy, .txt, .srt. The speech model is downloaded only when the person presses the button |
| `LabRootView.swift` | main window shell: mark, the lab menu (switch, settings, leave; nothing in the app creates a lab, LA11, held by `Tests/LabNoCreateLabTests.swift`), Laptops / Recordings / Admin (Admin for a lab's owner and admins, with the waiting count), the recording's clock, Pause and Stop, search on Recordings, account; Trash undo bar. `LabModel.sheet` (`LabAppSheet`) is shown here |
| `Laptops/` | Today (LA13, LA14): `LabLaptopsRules` (which screen, today's cards, my bookings, who booked today, the words; pure), `LabLabsStore` (labs and my bookings from the server), `LabLaptopsPage` (drawn values), `LabLaptopsView` (binds them; the booking, cancel and start sheets via `LabAppSheetView`) |
| `LabLabsClient.swift`, `LabLabsModels.swift` | typed client for `/api/labs` (server/lab/API-labs.md): signed-in requests, the server's own error words. Admin adds its calls in files of its own |
| `Admin/LabAdminView.swift` | the Admin place |
| `LabSharedParts.swift` | recording pill, note field with tag list, small capsule button |
| `LabMenuItems.swift` | the rows of the machine ⋯ menu (`LabMachineMenu.rows`: a machine that is not connected says why once and lists only what works) and the Power / Apps / Input / Wi-Fi / website rows the machine window shares (`LabCommandTarget`) |
| `LabActions.swift`, `LabActionRules.swift` | what the ⋯ menu and action bar run (`hub.run`): confirm questions, result toast, Wake, Ready for test, Prepare runs, app and output lists; `LabModel.actions`; rules tested |
| `LabPresets.swift`, `LabPrepareSheet.swift` | Prepare for test presets (`presets.json` in Lab's support folder, `LabPresetStore.shared`), the Prepare and Type text sheets, the preset editor |
| `LabMachineWindow.swift` | the one session window: the shown laptop (`LabModel.shownMachine`), two switched at the top, View/Control, recording clock, notes panel, Full screen, End session; the screen with its notices, sections row, Talk/Listen/Draw/Point/More/Record, the five-minute notice; connecting, failed and ended states. More holds everything else (gaze, Newbie, keys, apps, sound, display, Wi-Fi, power, picture, details) |
| `Session/LabEndingNotice.swift` | "Lab-01's booking ends in …", over the session window and in full screen |
| `Session/LabSessionParts.swift` | the drawn parts of the session window: header (back, name, "lab · hosted by"), clock, the bottom row with Record and its options, Crew notes, connecting and failed, ending notice |
| `Session/LabSidePanel.swift`, `Session/LabPanelRules.swift` | the side panel (CR47): Crew, Test, Heatmap, Laptop, and the Laptop card over the full-screen picture. Rules: the segments, what the heatmap shows (Clicks, Pointer, Gaze, from when), a note before a recording; tested in `Tests/LabPanelRulesTests.swift` |
| `LabSectionRules.swift`, `LabSectionViews.swift` | sections (lab-web.md LW9), on this Mac only; nothing is prepared. Rules, pure (`Tests/LabSectionRulesTests.swift`): each recorded laptop's sections in seconds from take zero (`LabSectionRun`: add / end / rename / remove / spans), saved at every change to `Take N.<Device>.tasks.json` (the stored names are older: key `tasks`, `name`, `n`, `from`, `to`). Views: the one row (Add section with ⌘↩ unless the tester has the keyboard, the current name and time, the menu), under the machine window's bar and floating under the picture in full screen; the name is typed in a Lab card, which takes the keyboard from the tester and gives it back. The room's side is `LabControlRoomModel` "Sections (LW9)"; the player draws a Sections lane and Moments from the file; the upload writes `devices[].tasks` in `lab-web.json` |
| `LabOverlayRules.swift` | what may lie on a tester's picture: when the machine window's floating controls show (`LabOverlayVisibility`, 3 s idle), how often the key hint is offered, and the recording words used in the window title and card footer in place of a pill |
| `LabMachineInfoInspector.swift` | the inspector (⌥⌘I) and the recent-clicks map; unreported facts are left out; an older agent is one card with Update (`LabInspectorRules`) |
| `LabBarParts.swift` | what floats and what sits in the bars: `LabPill` / `labPill()` / `labPillBar()` (white capsule; notices, toasts, hints, bars), the floating bar's button label and divider, the player's chip label, the top bar's tool glyph and group |
| `LabMachineControls.swift`, `LabMachineMenus.swift`, `LabMachineControlRules.swift` | the window's machine controls: send, confirm, apps and outputs, toast; Sound and Display cards, confirm and Open app / URL sheets; pure confirm, `device.info` wording, display and send rules |
| `LabNetworkRules.swift`, `LabNetworkViews.swift` | the observer and a machine's Wi-Fi (PROTOCOL.md 6.22): report, requests and words; the inspector section, ⋯ > Wi-Fi items and the switch confirm |
| `LabResumeRules.swift` | words for a capture the tester's Mac is starting again, and a Wi-Fi it turned back on or switched back (notice and take log) |
| `LabMachineNotices.swift`, `LabMachineNoticeRules.swift`, `LabStreamQuality.swift` | the notices strip over the picture (Wake, Stop control) and when Reconnecting replaces it; Picture menu rows; Quality Auto / Sharp / Smooth per machine (sent as fps and size of a full session) and the tester's displays |
| `LabMenuBar.swift` | menu bar extra: machines with Open, Control, Record; red dot while recording |
| `LabMachineActions.swift`, `LabMachineParts.swift`, `LabWindowReader.swift`, `LabSpeakingBars.swift` | shared by grid, window and menu (state of a machine, open a window, faded item); the status word (`LabStatusWord`), setup and update notices, setup guide, rename sheet; the hosting `NSWindow`; meter bars |
| `LabUXComponents.swift`, `LabThumbnailStore.swift`, `LabSessionDetails.swift` | status dot/chip, mono field with Copy, floating bar; cached last screens for machine cards; first frames and length for Sessions cards |
| `Recordings/LabRecordingsRules.swift`, `LabRecordingsStore.swift`, `LabRecordingsClient.swift` | the Recordings place (lab-web.md LW10): the server's list and this Mac's sessions as one list (a recording in both is one row), states and words (pure); the cloud half held in memory (list, pictures, Recently deleted, rename, delete); its calls |
| `Recordings/LabRecordingsView.swift`, `LabRecordingsActions.swift`, `LabRecordingPage.swift`, `LabMosaic.swift` | the list, Recently deleted and the card menus; what `LabModel` does with a row; the shared player header, the waiting stage and the page of a recording that is only in WorkDrive |
| `Recordings/LabStream.swift`, `LabCloudTake.swift`, `LabRecordingActivity.swift` | playing from WorkDrive without a download: ranges from the signed route through an `AVAssetResourceLoader` (`labstream://` addresses, nothing on disk); one take's data files and heat, in memory; the Activity tab's rows and "Most clicked" (never asked for by a view-only person) |
| `LabMachineRules.swift`, `LabControlModeRules.swift` | pure rules: card state, preview/full stream level, sort, group, order, selection, arrow keys (`LabGridKeyRules`), record limit; keyboard capture and release, full-screen choice, Send keys chords, Type text key presses |
| `LabDeviceLabelRules.swift` | pure rules: OS family and the short model label ("MacBook Air · M3", "Windows 11 · Intel i7") from `hello`/`device.info`; `hub.deviceLabel(for:)` falls back to what `devices.json` last heard; the glyph is `LabOSGlyph` (`LabMachineParts`) |
| `LabPlatformCopy.swift` | pure rules of what depends on the tester's OS: permission words (Windows: only camera and microphone), "PC sound", the "⌘ works as Ctrl" hint, which menu items a PC hides (only what it advertises shows), the prepare preset it is sent. `LabSendKey.keys(for:)` is the chord list per OS (`LabControlModeRules`) |
| `LabTagRules.swift`, `LabTags.swift` | moment tags: while a take runs, 1 to 4 and 0 mark the moment (the focused window's machine; in the grid the selected, else every recorded one), not while typing or while the tester has the keyboard. A mark is a note in `notes.jsonl` with `tag` and `tagName` (`LabNotesFile`; `ScreenroomNote` readers skip the extra keys), plus its `note` event. Pill with 5 s Undo, the Tag menu beside the note fields, names in Settings (`labTagNames`); tested in `Tests/LabTagRulesTests.swift` |
| `LabDigitBoxRules`, `LabLayoutRules`, `LabNoteTagRules`, `LabDeviceViewRules`, `LabLaneRules`, `LabSessionBrowseRules`, `LabTileStateRules` | UX pure rules, each tested in `Lab/Tests/` |
| `LabControlRoomModel.swift` | the fleet (`LabModel.fleet`): one `LabTile` per paired machine, links open while reachable, stream level per machine, recording lifecycle (a session exists only while recording), notes, talk, mute, marks, volume, brightness and Bluetooth, storage; `LabMediaRouter` is the sink agents write into |
| `LabTake.swift` | the recording on this Mac, for code-paired laptops and This Mac: session folder, recorder, clock, sections, notes and marks, Stop. Owned by the room (`LabControlRoomModel.take`), which passes its calls and state through |
| `Session/LabLiveSession.swift` | the one owner of a session's life: the open laptop, name and website, starting, trying again, leaving, ending. Connections behind `LabSessionConnections` (`Tests/LabLiveSessionTests.swift`) |
| `LabRecorder.swift`, `LabClock.swift` | one take's writers (layers per device, voices, events, marker, disk watchdog) on the host take clock; Record refuses to start under 2 GB free (`LabControlRoomModel` takes `freeBytes`, tests pass their own) |
| `LabTakeEndRules.swift` | a laptop that leaves during a recording (lab-merge.md M8): why, what became of the take, and the sentence shown. The room's side is `LabControlRoomModel.laptopLeaving` (the take keeps its own list, `LabRecorder.leave` closes one device's files), told by `LabLaptopSessions.onLeaving` before the laptop goes; the banner is `LabTakeEndedBanner`. Tests `Tests/LabTakeLeaveTests.swift` |
| `LabCrashRecovery.swift` | launch-time recovery of Lab's own folder |
| `LabSound.swift` | the tester Mac's own sound (stream `sound`, stereo): Opus decode and alignment, the take's "<Device> sound" writer (TakeVoices' clock and padding rules), lane spans |
| `LabAgentConnection.swift` | `LabAgent` and `LabAgentConnection` protocols, `LabAgentFeed`, `LabTalkEncoder`, `LabHostCommand`, `LabControlInput` |
| `LabUpdateRules.swift` | agent updates (R45): versions, newest release, when Update can be pressed, progress states and words |
| `AppUpdate/` | the Lab app updating ITSELF (LW13): `LabAppUpdateRules` (which copies look, when the card waits, its words), `LabAppUpdateModel` + `LabAppUpdateCard` (the card in the main window), `LabAppUpdater` (Sparkle's user driver and delegate; app target only; `.labAppUpdate` and `LabAppUpdateCommands`). Feed `docs/lab/appcast.xml` and key in `Info.plist` (empty key = never looks); release: `Lab/scripts/release-app.sh` (asks before each step). Server refusal of an old app: `server/lab/appsail/lab-version.js` (`MIN_LAB_APP_VERSION`). Tests `Tests/LabAppUpdateTests.swift` |
| `LabMicCapture.swift` | the microphone for talk-back |
| `LabAudioIO.swift`, `LabPictureView.swift` | monitor mix (per-device mute; live sound catches up, CR50), talk mic; picture port for frames |
| `LabSoundDelayRules.swift`, `LabSoundOutput.swift` | CR50: the live queue (silence left out first, then shortened), the delay numbers logged, Bluetooth and output latency from CoreAudio |
| `LabTime.swift` | every time of day a person reads: 12-hour, "midnight" for a day's end |
| `LabNoticeRules.swift` | how long a one-line notice stays; late network notices; a laptop low on disk |
| `../scripts/joint.sh` | the joint test, by hand only: `Tests/LabJointSessionTests.swift` runs a whole session with the app’s own code, `server/lab` in memory (`server/lab/test/mac-session-server.js`), the real agent and helper, and a headless browser crew member. `bash Lab/scripts/joint.sh` |
| `LabWords.swift` | the words both apps use (`docs/specs/lab-words.md`); `LabWordsTests` holds the Mac to every row |
| `LabTalk.swift` | `LabTalkSender`: a press sends `talk.on`, encodes the mic and sends the packets, a release sends `talk.off` |
| `LabTalkControl.swift` | the one talk control (card hover bar, selection bar, window toolbar; an `NSView` press) and the "Talking to …" pill |
| `LabTalkKey.swift` | the press rules (a click under 0.3 s latches, a hold is push to talk) and the right ⌥ monitor: each window registers whom it talks to; it talks only after being held alone for 400 ms (`LabTalkHold`), never while a text field or a captured tester has the keyboard, any other key makes it an ordinary chord, and nothing is swallowed |
| `LabLog.swift` | diagnostics: `~/Library/Application Support/Greenroom Lab/lab.log` (1 MB, one old file): talk, Listen, sessions, media streams, device notices; `LabTally` writes packet counts once a second |
| `LabAnnotationCanvas.swift`, `LabDrawBar.swift`, `LabDrawRules.swift` | hosts Greenroom's pen canvas over a tile with Lab's own draw bar (no whiteboard); turning Draw off, closing the window or losing the link clears the marks on both screens. Draw works in Control too (toolbar, full-screen bar, ⇧⌘D): the session stays, nothing is sent while it is on (`LabDrawControlRules`), and taking or ending control leaves it on |
| `LabSessionPage.swift` (a session on this Mac: header with search, Share, Rename, export, delete), `LabPlayerView.swift` (`LabWatchView`: picture, transport), `LabTimelineView.swift` (Sections, Marks and Voices lanes, the keys), `LabMomentsPanel.swift` (the Notes, Activity, Transcript, Heatmap panel), `LabLaneRules.swift` (speech bars, moment groups, seeking, keys, clip range; tested), `LabPlayerModel.swift`, `LabPlayerComposition.swift` (the AVPlayer composition; holds a late first picture from time zero; leaves hidden layers out; `LabClipExport` saves a stretch as .mp4), `LabTakeLoader.swift`, `LabSpeechAnalyzer.swift` | session page, multi-track player, take reader, post-take speech |
| `LabWebCopying.swift` (protocol), `LabWebCopies.swift` (the run: plan, skip unchanged, temp then rename, `lab-web.json` last, thumbnail), `LabWebCopyEncoder.swift` (HEVC layer to H.264 at 30 fps on the take's clock, machine sound muxed; hardware), `LabWebCopyRules.swift` (pure: sizes, bitrates, safe names, the manifest; tested) | web copies of a session before upload (docs/specs/lab-web.md LW4); `LabWebCopies.pathsNotToUpload` |
| `LabEventRules.swift`, `LabEventStore.swift`, `LabTakeFiles.swift`, `LabMarkRules.swift`, `LabConsoleRules.swift`, `LabSpeechRules.swift`, `LabTimelineRules.swift` | M2 pure rules, tested
| `LabReportRules.swift`, `LabReportHTML.swift`, `LabReportCollect.swift` | Export → Report: one self-contained HTML file (summary, notes with screen stills, click and pointer maps, moments, transcript if `Take N.transcript.json` exists). Values, counts and the transcript reader; the escaped HTML with site tokens and A4 print CSS; reading the session folder (never `events.json` keys; hidden screens stay out). Menu and save panel in `LabSessionPage.swift`; `Tests/LabReportTests.swift` (`TEST_RUNNER_LAB_REPORT_SAMPLE=<dir>` keeps a sample) |
| `LabActionLog.swift` | every action in the take's log: `LabCommand` to event (never typed or clipboard text, only an address's host), categories for the Moments filter, command words |
| `LabLogExport.swift` | "Export log…" on the session page: every take's events as CSV or JSON with take and wall time |
| `LabAskRules.swift`, `LabAskButtons.swift` | "Ask on <machine>" (`permissions.ask`): words, which permission a refused command lacked, the button |
| `LabPointerRules.swift` | pointer sidecar (R42): 10 Hz sampling rule, `LabPointerSampler`, `.pointer.jsonl` lines and the final arrays, `LabPointerStore` (append, finish, load) |
| `LabWebTypes.swift`, `LabWebRules.swift` | website tests (R52, PROTOCOL.md 6.23, 6.24): what a take keeps; the link rule, states and words, the lenient reader of `web.event`/`activity.event`, capabilities `web` and `activity` (strings, not `LabCapability` cases: they are not commands) |
| `LabWebSession.swift`, `LabWebSheet.swift` | `fleet.web`: one link on several machines with one salt per recording session (`session.json` `webSalt`), state per machine, close, opening again after a lost link or session; the menu rows (grid ⋯, selection bar, machine window Apps) and the sheet |
| `LabWebLog.swift`, `LabWebCheck.swift` | the logs on their own queue: live `.web.jsonl`/`.activity.jsonl`, final `.web.json`/`.activity.json`, what is carried into a take, `LabWebStore` (append, finish, load); the after-take check (gaps, order, web clicks against `pointer.json`), counts only, to `lab.log`. Tests: `LabWebDataTests`, `LabWebSessionTests` |
| `LabNewbieTypes.swift`, `LabNewbieRules.swift`, `LabNewbieViewState.swift`, `LabNewbieSheet.swift`, `LabNewbieCard.swift`, `LabCloseGuard.swift` | Newbie's screens (R53): shared shapes; pure words, start reasons and card placement; `LabNewbieViewState` (what a run shows), `LabNewbieEngine` and `LabNewbie.shared` (**the engine is wired in with `connect(_:)`, answers with `publish` and `setModels`**); the set-up sheet; the thinking card, rail, results and the aim ring (`LabStage`, `aim:`). Full screen shows `LabNewbieStrip` and the ring. Closing the machine window during a run asks first (`LabCloseGuard`), and any close stops it. Entry: a card's ⋯ row and the machine window's picture controls. Tests: `Tests/LabNewbieRulesTests.swift` |
| `LabNewbieThisMac.swift`, `LabNewbieSafety.swift`, `LabNewbieDesktop.swift`, `LabNewbieFloat.swift` | Newbie on This Mac (R54). `LabNewbieThisMacMachine` wraps the tile machine (hide Lab, app to the front, check every action, pause on the person's mouse or key, put it all back in `finished()`); Safety: the pure rules (window at the point, keys that leave the app, the mouse nudge; `injectedMarker` must match the helper's); Desktop: everything asked of macOS, behind a protocol; Float: the card and ring panels and where the card goes. Control passes on This Mac only through `newbieHolding`; `newbieRunning` keeps it on with a full stream. Tests (pretend desktop and panels): `LabNewbieSafetyTests`, `LabNewbieThisMacTests` |
| `LabNewbieBrain.swift`, `LabNewbieModels.swift`, `LabNewbieKey.swift`, `LabNewbieRunner.swift`, `LabNewbieLab.swift` | Newbie's engine (R53). Brain: the prompt (persona, task, own history, pictures and nothing else), actions, decoding, repeat notes, key names, limits, screen changed. Models: Claude Haiku (tools) and Ollama (JSON held to a schema, then a second look at a click in a zoomed crop of the full-size screen) over URLSession (`positionGrid`: Gemma and Qwen point on 0...1000). Key: the Keychain. Runner: one machine's run against `LabNewbieMachine`; writes `Take N.<Device>.newbie.json` whole at each step. Lab: `LabNewbieTileMachine` over the control room, and `LabNewbieService`, the screens' engine (connected in `LabModel`). While a run holds control, `controlInput` and the picture view's `onStepIn` pause it instead of sending the observer's input. Minimising the machine window pauses a run. Tests: `LabNewbieBrainTests`, `LabNewbieModelTests` (URLProtocol stubs), `LabNewbieRunnerTests` |
| `LabObserverPointerRules.swift`, `LabObserverPointer.swift` | the Pointer tool (PROTOCOL.md 6.18): picture to 0..1 mapping, 30 Hz coalescing, the take's `.observer.pointer` log (10 Hz and clicks); the mouse-taking view, the toolbar button (P), the control room's actions, the player's redraw. The fade rule is the helper's `Rules/HelperPointerRules.swift`, compiled into both |
| `LabHeatmapRules.swift`, `LabHeatmapRender.swift`, `LabPlayerView.swift` (heatmap bar) | heatmaps (R43): modes, binning, blur, dwell weights, colour ramp, export names; the still (`AVAssetImageGenerator`), composing, PNG, `LabHeatmapData` per device |
| `LabGazeRules.swift` | EXPERIMENTAL gaze (R44): the dots and their events, `gaze.json`, and the basic method's features, ridge model and smoothing |
| `LabGazeGeometry.swift`, `LabGazeFit.swift`, `LabGazeCalibration.swift` | the appearance method, pure: six-point head pose, normalised 224 px crop and warp, gaze ray to screen; per-person kernel ridge, leave-one-dot-out error, camera delay, fixation filters; what a frame saw and what a calibration makes of it |
| `LabGazeNet.swift` | the UniGaze Core ML models (B16 live, H14 after a take), loaded from `Application Support/Greenroom Lab/Models` (`GREENROOM_LAB_MODELS_DIR`); non-commercial weights, installed by `Lab/scripts/install-gaze-models.sh`, never in the repo |
| `LabCoreMLGuard.h/.m` | Core ML load and predict that turn an Objective-C exception into an error (Swift cannot catch it) |
| `LabGazeAnalyzer.swift`, `LabGazeQueue.swift` | Vision on one picture; the pass over a saved take's camera file, in the background (held while recording, cancellable, progress on the Heatmaps tab) |
| `LabGazeSessionRules.swift`, `LabLiveGaze.swift` | one-click gaze: the per-machine state machine (`LabGazeFlow`), quality words, card chip, camera/face loss; the live camera watcher (newest picture only; keeps what calibration saw, fits, then predicts) |
| `LabHeatLiveRules.swift`, `LabHeatOverlay.swift` | heatmaps that move: per-second buckets (player Live "So far" / "Last N s", and Whole take), the live buffer (the last two hours), the overlay with each live kind's own colour and key, and the player's menu (Off, Live, Whole take; Clicks, Pointer, Gaze) |
| `LabHeatDataRules.swift` | whether clicks and pointer can be read (Input Monitoring), the take's `input.state`, why a map is empty, the line over the picture, point placement; tested in `Tests/LabHeatDataRulesTests.swift` (also: recorder writes a fake device's input, player at several playhead times) |
| `LabScreenTypes.swift`, `LabScreenRules.swift`, `LabClickRules.swift`, `LabScreenAnalyzer.swift` | screens per take (R51): the `screens.json` types; pure cutting into screens and visits (`LabScreenBuilder`: tile compare, settling, scroll shift and `scrollOf`, videos left out, moving screen, cap) and whether a click changed anything (`LabClickWatcher`); the AVAssetReader pass (`analyze`, cancellable, low priority) and `LabScreenStore` |
| `LabTroubleRules.swift` | trouble spots (R51), derived when read: repeated and unanswered clicks, long pauses, back and forth between pages, what control and talk-back leave out, and their words |
| `LabWebTypes.swift`, `LabWebPageRules.swift` | website tests (R52): the `.web.json` and `.activity.json` types; `LabWebTimeline` (visits, the one page in front, other apps, idle), `LabWebAddress`, `LabWebPageRules.group` (same page across testers by address and content, each decision with its reason) |
| `LabWebJourneyRules.swift`, `LabWebJourneyReachRules.swift`, `LabWebJourneyClickRules.swift` | `LabWebAnalysis.analyze(takes, goal:)`, the way in: paths, exits by kind with what came before (people counts; an ended recording is not leaving), goal; what was in view and for how long, lined up by element (fixed bars, inner boxes, unknown time counted); clicks per element (unmatched counted), form fields. Pure; `Tests/LabWeb*RulesTests.swift`, `LabWebAccuracyTests.swift` against made-up studies (`LabWebSynth.swift`) |
| `LabWebStitchRules.swift`, `LabWebStitcher.swift` | the page picture: still stretches from `view`, log-to-video clock offset, bars drawn once, fields covered; `LabWebStitcher.picture(screen:take:visits:)` reads the screen file twice (AVAssetReader, low priority, cancellable, at most 40 M pixels); `Tests/LabWebStitcherTests.swift` films a known page and measures the error |
| `LabScreensModel.swift`, `LabScreenShowRules.swift`, `LabPlayerScreens.swift`, `LabScreenStrip.swift` | screens and trouble spots in the player (R51): the saved file or a background analysis (one at a time, never while recording, dropped when the tester or page changes); map of the screen under the playhead (events cut at visit ends, cached per screen) or all screens; the strip of cards in the Heatmaps tab; trouble spots as timeline lines (never events). Tests: `LabScreenShowTests`, `LabScreensModelTests` |
| `LabThisMac.swift`, `LabThisMacHost.swift` | This Mac (R54): the pure rules (its id, what it does not offer, the command allow list, what Record all skips, when it must run), and the launcher of the bundled `grlab` and helper |
| `LabModel.swift`, `LabDeviceHub.swift` | app state (tab, selection, arrangement, the fleet); every agent, paired machines, pairing |
| `LabStores.swift` | `devices.json` and the session folders on disk |
| `LabIdentity.swift` | names and folders (R4) |
| `LabPairingRules.swift`, `LabDeviceRules.swift`, `LabSessionRules.swift` | pure decisions, tested in `Lab/Tests/` |
| `Net/` | M4 real agents: see "Net" below |
| `LabControlViews.swift` | take-control capture view (mouse, scroll, keys over a machine's screen; click captures, ⌃⌥ or a click outside releases); `paused` while drawing: no hit, nothing sent, Esc ends the drawing, ⇧⌘D toggles it |
| `LabCursorRules.swift` | the local cursor per mode (hidden while control has the keyboard, dot for Pointer, arrow or hand over host controls; `labHandCursor`/`labArrowCursor`) and `LabPresentationState` (menu bar and Dock hidden while full screen is key) |
| `LabFullScreen.swift` | full screen, viewing or in control (R48): borderless window, letterboxed picture, pen canvas and top bar (Pointer, Draw, control, Talk, Listen, Exit) below the notch, the talk pill while the bar is away. `LabFullScreenMode` (view, asking, control; `LabLiveRules.swift`) follows the tile and never closes it. Viewing: keys are taken at the window (`viewKey`), nothing is input; Space held talks and M listens. Leaves on ⌃⌘F or a 1.5 s Esc hold (`LabEscapeHold`), in control also ⌃⌥. The sections row floats under the picture, which makes room for it; while a card is open or a name is typed the bar stays and the view keys are off, and a card taking the keyboard in control does not leave full screen |
| `LabStage.swift` | the machine window's picture and its layers (heat, camera, pens, control capture, pointer view, draw bar); hosted off screen by `Tests/LabPointerViewTests.swift` |
| `LabLiveRules.swift`, `LabLevelRules.swift`, `LabLevelsView.swift` | full-screen rules; volume, brightness and Bluetooth values and card (R49) |
| `Info.plist`, `LabBridging-Header.h` | Bonjour service name; exposes `labpairing.h` (the Rust pairing library) to Swift |
| `Admin/` | the Admin part for a lab’s owner and admins, over the same routes as the web panel (`docs/specs/lab-admin.md`). Entry `LabAdminView(lab:client:events:)` (`LabAdminEvents`: request count, renamed, gone); `LabAdminModel` holds what is read and does every press; `LabAdminRules` is the pure half (a port of the web’s `lab-rules.js`); `LabAdminAPI` and `LabAdminModels` are the admin calls on `LabLabsClient`; Requests, Calendar, Laptops, one laptop, People, History, Add laptop and the sheets each have a file. Tests `Tests/LabAdmin*` against a stub; `TEST_RUNNER_LAB_ADMIN_RENDERS=<folder>` renders every screen off screen |
| `Shims/` | `Brand`, `SecretStore`, `MeetingAudioClock`, `SessionPhase`: Greenroom types Lab cannot link (each file says why) |
| `Assets.xcassets` | Lab's own `AccentColor` (copy of Greenroom's) |

## Account, upload and sharing (docs/specs/lab-web.md LW2, LW3, LW6)

| File | What |
|---|---|
| `App/LabCloud.swift` | the three stores wired together, `perform(action…)` (the one place every upload and share press goes), the sheet and confirm requests; `LabModel.cloud` (`.live()`), started after crash recovery |
| `App/LabService.swift` | the two addresses, routed by exact path (`origin(for:)`): `accountOrigin` (Greenroom: `/api/workdrive/`, `/api/account/connections`; Debug = Development) and `labOrigin` (`/api/lab/`, `/api/labs/`, `<labOrigin>/session/?id=`, and sign-in: the `/api/account/link` routes, `me`, revoking this Mac). While `labOrigin` is the placeholder, sign-in stays with Greenroom and Upload and Share say "Not available yet". The token goes to these two hosts only, redirects are not followed; Lab sends `X-Greenroom-Lab`, no Greenroom version |
| `App/LabAccountStore.swift` | device link, Lab's own token (Keychain via `Shims/SecretStore`), who is signed in |
| `App/LabLaptopRules.swift`, `App/LabLaptopSessions.swift` | the lab's laptops without a pairing code, and this Mac as one member of the website's session (CR39 step 2; `server/lab/API-live.md`): the rows (paired and lab laptops, each once), start, join, the state by polling, a `mac` permit per laptop renewed and taken back, control, talk and every other write (`say`), end or leave. `LabDeviceHub.addLab` pins the certificate in memory only. Tests `Tests/LabLaptopTests.swift`, and against the real agent `Tests/LabLaptopLoopbackTests.swift` |
| `App/Session/LabCrewPanel.swift` | the Crew segment in a lab's session: who asks (control, to join), take over, people and roles, invite, Notes and Chat with private messages (CR49) |
| `App/Session/LabLiveModels.swift` | what the server says of a session, and what follows: roles, what is done to the connections, messages, unread; tests `Tests/LabLiveModelsTests.swift` |
| `App/Session/LabLiveRecordRules.swift`, `App/Session/LabLiveSections.swift`, `App/Session/LabEndedCard.swift` | recording in a lab's session (CR46): the laptop records by the server's order, this Mac writes nothing (`LabControlRoomModel.savedOnLaptop` refuses, `LabModel.record` routes). The Record button's states, what is said, uploads, in the website's words; sections through the server, also in full screen; the ended session's recordings on Today. Tests `Tests/LabLiveRecordRulesTests.swift`, `Tests/LabLaptopTests.swift` |
| `Agent/protocol-examples/`, `Tests/LabProtocolExamplesTests.swift` | one set of messages for the agent, the website and this app: every one the laptop sends is read by the app's readers, every one the Mac sends is made by its writers |
| `App/Net/LabMemberWire.swift` | a member's control stream (PROTOCOL.md 18): the browser's messages with `n` and `at`, `ready`, live heatmap, what is held in control. `LabRealAgent` uses it when `env.member` is set; tests `Tests/LabMemberWireTests.swift` |
| `App/LabConnectionsStore.swift` | WorkDrive status, connect (browser, then polling), disconnect; the list of all connectors (`ConnectionsRules.shown` says which are listed: WorkDrive only) |
| `App/LabUploadStore.swift` | one upload at a time; records per account in `Application Support/Greenroom Lab/Sharing/shares-<id>.json`; pause, resume, cancel; stops while recording; resumes after quit |
| `App/LabShareModel.swift` | the Share sheet's people, roles, invitation answers |
| `App/LabWebCopying.swift`, `LabWebCopies.swift` | the web copies made before an upload, and `pathsNotToUpload` (hidden originals, copies made from them earlier) |
| `App/LabWakeHold.swift` | no idle sleep while an upload runs |
| `App/LabSessionZip.swift` | the zip export: hidden layers and every web copy left out |
| `App/LabCloudRules.swift` | pure: row state, actions (strip and card menu), the steps before an upload, words. Tested |
| `App/LabAccountViews.swift` | top-bar account button and panel |
| `App/LabUploadViews.swift` | session page strip, Upload sheet, Share sheet, confirms |
| `Shared/Account/`, `Shared/Share/` | Lab's copies (cuts listed in `Shared/README.md`): `ServiceClient`, `ShareEngine` (scan, plan, upload, manifest, commit), `CarrierClient` (`/api/lab/…`), `LiveWorkDriveClient` |

Flow of an upload: press → `LabCloud.perform(.upload)` → `LabUploadSheet` (size; sign in and connect if needed) → `LabUploadStore.press` → `LabWebCopying.prepare` → `ShareScanner.scan` (`ShareIncludeRules`) → `ShareEngine.run` → WorkDrive `Greenroom Lab/<session folder>`, manifest last → `package/commit`. Hidden layers: what `pathsNotToUpload` names is not scanned; a hide during a run (`LabPlayerModel.viewChanged` → `uploads.hiddenChanged`, and a check before each file) starts it over; web copies and hidden files the package does not list are trashed in WorkDrive; hiding later shows "Changed since upload". Tests: `Tests/LabCloudWebTests.swift` (the real copies), `Tests/LabCloudTests.swift` with `LabCloudFakes.swift` (service and WorkDrive in memory).

## Net (`Lab/App/Net/`, M4)

| File | Role |
|---|---|
| `LabRealAgent.swift` | `LabAgent` + `LabAgentConnection` for a real grlab: control link, hello, clock pings, session, media streams, marks, talk, take control, reconnect |
| `LabLivenessRules.swift` | a silent device (Wi-Fi off sends no FIN): 5 s "Not responding", 15 s the link is torn down; `LabInputGate` drops control input meanwhile (releases of held keys still go). `LabControlRoomModel` says "input paused" once, ends a talk 3 s after its machine goes silent (`checkTalkLinks`, no auto-resume; one machine leaving a talk to several logs its own `talk.end`, reason `dropped`), and Record starts without a silent machine, whose tracks begin when it is back; tested in `Tests/LabLivenessRulesTests.swift` and, with a frozen agent, `LabRealAgentLoopbackTests` |
| `LabTLSChannel.swift` | one mutual-TLS 1.3 `NWConnection` with PROTOCOL.md framing; pins a fingerprint (or accepts any while pairing). Gives up after 8 s without `.ready` (a Bonjour endpoint can stay `.preparing` for ever); `LabRealAgent` then retries, and discovery changes re-kick a stale attempt. TCP keepalive 5 s / 2 s / 3 |
| `LabPairRequestClient.swift` | `pair.request` (the code appears on the tester's screen) and `pair.cancel` |
| `LabPairingClient.swift` | host side of the code exchange (PROTOCOL.md section 5) over `LabPairingSession` |
| `LabHostIdentity.swift`, `LabTrustStore.swift` | the host's certificate (CryptoKit key, never one with a leading zero byte, which `SecPKCS12Import` turns into no identity; openssl for the certificate; `lab-host.p12` + `lab-host.pass`) and the trust store (`lab-trust.json`, `LabFileKeychain`), 0600 files in Lab's support folder; the old Keychain items are only read, quietly, and migrated |
| `LabDiscovery.swift` | `NWBrowser` for `_greenroomlab._tcp` on the normal network |
| `LabWireMessages.swift` | agent messages parsed (`LabAgentMessage`), outbound builders (`LabWire`) |
| `LabReleaseCheck.swift` | newest `lab-agent-v*` release from GitHub, hourly at most, cached in Lab's defaults |
| `LabMachineTypes.swift` | machine controls (6.14 to 6.17): `LabCapability`, `LabCapabilities`, `LabCommand`, `LabDeviceInfo`, confirm token; `LabPreset`, `LabAfterTest`, `LabAppInfo`, `LabAudioOutput`, `LabCommandResult`, `LabTestProgress` are the helper's wire types under Lab names |
| `LabCommandChannel.swift` | `command` ↔ `command.result` by request id, progress, timeouts, link loss; `LabCommanding` |
| `LabWakeOnLAN.swift` | magic packet, UDP broadcast on ports 9 and 7 |
| `LabNetRules.swift` | fingerprints, agent error words, mark diff (`LabMarkWire`), reconnect, discovery TXT, control input mapping |
| `LabClockRules.swift` | clock exchange, min-RTT offset estimator, ping tracker |
| `LabOpusTalkEncoder.swift` | talk-back Opus encoder behind `LabTalkEncoder` |

Outside `Lab/App`: `Lab/Agent/` is the device side (Rust crate `labagent`, binary `grlab`; packaging and install: `Lab/scripts/package-agent.sh`, `Lab/scripts/release-agent.sh`, `docs/lab/install.sh`; signed releases (LA16): `Agent/src/release_sig.rs` (the accepted keys, the signed statement, the check `update.rs` makes), `Agent/examples/lab_sign.rs` (the release Mac's signing tool); `PROTOCOL.md` the wire contract, `README.md`), `Lab/Agent/helper/` the Swift session helper (capture, overlay, input, speaker; `--selftest` for synthetic devices; `build.sh`), `Lab/Agent/win-helper/` the Windows session helper (its own Cargo root, binary `grlab-helper`, same section 9 contract: `controller.rs`, `ipc.rs` (framing, messages, back-pressure, named pipe), `clock.rs`, `media/` (pure rules and converters tested on any OS; `media/win/` Windows.Graphics.Capture / DXGI, Media Foundation camera and H.264, WASAPI), `ui/` (`state.rs` what is on screen, `render.rs` draws it on any OS, `overlay.rs` the capture-excluded window; cards, marks, pointer, calibration; `LAB_RENDER_DIR=<dir> cargo test render` writes PNGs), `input/` (`keys.rs`, `inject.rs` SendInput, `log.rs` hooks; a key event never names the key), `system/` (`commands.rs`, `levels.rs` (volume, brightness, Bluetooth), `info.rs`, `windows_machine.rs`); `--selftest` for synthetic devices), `Lab/Agent/pairing-ffi/` the SPAKE2 library for Swift (`build-universal.sh` makes `target/universal/liblabpairing.a`). Setup guide: `docs/lab-setup.md`.

This Mac (R54, PROTOCOL.md 13), the control-room Mac as a machine: `Agent/src/this_mac.rs` (the allow list, trust file, `ready` line; wired in `agent.rs` on `AgentConfig.this_mac`, run by `main.rs` `run_this_mac`), helper `Rules/HelperThisMacRules.swift` (how it is started, what is Lab's under the pointer) and `Capture/HelperLeaveOut.swift` (Lab left out of picture and sound), `Lab/scripts/build-this-mac.sh` (`.build/this-mac/{grlab,GreenroomLabHelper.app}`, bundle id `…helper.thismac`, for Lab's `Contents/Helpers`). Tests `Agent/tests/this_mac.rs`, `helper/Tests/HelperThisMacTests.swift`.

Recording to the laptop's disk (`docs/specs/lab-crew.md` CR30 to CR35, local only so far; `Agent/README.md`): `Agent/src/record/` (`mod.rs` the API, limits and writer thread, `raw.rs` crash-safe files, `private.rs`, `mp4.rs` the muxer, `data.rs` the Mac app's names and data files, `finish.rs` the package), `Agent/src/agent_record.rs` (child of `agent.rs`: the capture, sharing it with a host session, refusals), admin socket `record.*`, `grlab record`, helper `Media/PackageTools.swift` (`--encode-aac`, `--thumbnail`). Flow: media frames and events → `Recorder` → `<session>/raw/Take N/` → Stop or next start → `<session>/package/`. Tests `Agent/tests/record.rs` (the recorder, ffprobe), `Agent/tests/record_agent.rs` (the agent, the `--selftest` helper, a killed `grlab`), `helper/Tests/HelperPackageToolsTests.swift`. The crew's voices (CR48, PROTOCOL.md 6.29): `Recorder::talk` (from `agent_live.rs` and `agent.rs` `handle_talk`) → `raw/Take N/talk.rec`, one file for every talker → `finish.rs` `talk_tracks`, one `.m4a` each in `Take N voices/` and `voices` in `lab-web.json`. Delay (CR50): catch-up rules `helper/Sources/Rules/HelperTalkRules.swift` and `win-helper/src/media/rules.rs` `talk_plan`; the first word held for the turn `Agent/src/live/talk.rs`.

The web page's side panel (CR47, PROTOCOL-live.md): `Agent/src/live/rules.rs` (who may send `command`, `identify`, `device.set_bluetooth`, `heat`), `agent_live.rs` (`command`/`answer`, `heat`, `send_info`), `live/heat.rs` (the heatmap's sums, memory only), `power_mode.rs` (energy mode through `pmset`, `AgentConfig::energy`, put back by `agent.rs` `power_loop`; PROTOCOL.md 6.28).

Joining a lab (PROTOCOL.md 14, `docs/specs/lab-admin.md` LA5): `Agent/src/lab.rs` (signed requests through the system curl, `lab.json` membership, the join steps, the "here" loop), wired in `agent.rs` on `AgentConfig.lab` (admin socket `lab.*`; None for `--this-mac`), `main.rs` `join` (`grlab join | leave`, the lab's name in `status`). The service makes the requests because only it can read the key on Windows. Server address: `lab::SERVER`, a placeholder for now.

Live web sessions on the laptop (`Agent/PROTOCOL-live.md`, `server/lab/API-live.md`): `Agent/src/live/` (pure: `permit.rs` permits, orders and the answer's text, `rules.rs` what each channel message may do, lateness and held keys, `rate.rs` bitrate with the recording first, `takes.rs` ordered recordings, `decide.rs` what the session loop decides (polling again after a lost server, the end of a session, orders, rounds, crew changes), `media.rs` Annex B, `say.rs` the messages the laptop says and reads of an offer (one example of each in `Agent/protocol-examples/`, read by `Agent/tests/examples.rs`, `server/lab/test/protocol-examples.test.js` and the Mac app's tests); `engine.rs` str0m on one UDP socket, no I/O of its own), `Agent/src/agent_mac.rs` (child of `agent.rs`: the Lab Mac app as a member of the session, CR39 step 2, PROTOCOL.md 18: its way in by a `mac` permit and its own connections; `agent_live.rs` holds it beside the browsers (`Via::Mac`) under the same `live/rules.rs`; verifiers in `live/permit.rs`, tests `Agent/tests/mac.rs`), `Agent/src/agent_live.rs` (child of `agent.rs`: the poll, signals, capture ownership, helper messages), `lab.rs` `live`/`signal`/pinned `permit_key`; helper `bitrate` and `voice`. Poll → offer → permit check → answer signed with the laptop key → media from the helper's own H.264/Opus; input → `forward` to the helper; order → `Recorder`. Tests `Agent/tests/live_engine.rs` (a str0m browser stand-in), `Agent/tests/restart.rs` (a take across an agent restart, a full disk, a start that outlives its session), `Agent/tests/live.rs` (ignored: real server, page, agent and `--selftest` helper, through `Agent/tests/server/live_server.js`).

Who is using this laptop: `Agent/src/usage.rs` (every refusal about sessions, recording, web, lab Mac, set-up, update and uploads; its `Flags`), fed by `agent.rs` `Shared::usage`. Ask it, never the flags.

Looking after a laptop (LA7, PROTOCOL.md 14): `here` carries health and may bring one of six requests. `Agent/src/care.rs` (the verbs, reports and `care.json`, so each runs once), `Agent/src/agent_care.rs` (child of `agent.rs`: busy under the session lock, `did`, after a restart), through `control::power_command`, `update.rs` (`busy`, `restart_agent`) and the helper's `power.lock` / `test.prepare` (`clear_clipboard`, in both helpers). Tests `Agent/tests/care.rs` (its ignored test runs the real `server/lab` app too, through `Agent/tests/server/lab_server.js`).

Tests: `Agent/tests/lab.rs` (a stand-in server on this computer), shared signature vector `Agent/tests/data/lab-signature.json`.

Website test (PROTOCOL.md 6.23): `Agent/src/web/` (`cdp.rs` + `ws.rs` DevTools client on 127.0.0.1, `engine.rs` tabs, visits, click answers and health, `clean.rs` the gate every `web.event` leaves through, `pageclock.rs`); `Agent/web/recorder.js` runs in every page (built into the service; element prints, clicks, views, fields; its own checks in `Agent/web/test/`: `node run.js`, `run.js --held`, `checks.js <set>`, hidden Chrome); starting Chrome and the app in front are the helpers' (`helper/Sources/Web/`, `helper/Sources/Activity/`; `win-helper/src/web/`, `activity/`, `fileinfo.rs`); `agent.rs` has `web.open`/`web.close` and the helper's `web.*`. Tests: `tests/web_chrome.rs` and `tests/support/` (hidden Chrome, local sites; skipped without Chrome).

Windows tester PCs (spec `docs/specs/lab-windows.md`) use the same crate, everything behind `cfg(windows)`: `src/win/` (`mod.rs` security descriptors and console user; `ipc.rs` named pipes used through `helper_ipc`; `session.rs` starts `grlab-helper.exe` in the signed-in session; `host.rs` the service's run entry; `service.rs` is `crate::service` there, install/uninstall; `update.rs` zip swap and rollback, a child of `update.rs`; `interface.rs` MAC address), `src/netsh.rs` the Wi-Fi keeper's and network lock's words (tested on macOS too; the lock is `src/netlock.rs`, the undo `src/network.rs`, macOS's saved networks `src/known_networks.rs`), `Lab/Agent/win-helper/` the session helper (own Cargo root). Installer `docs/lab/install.ps1`; CI `.github/workflows/lab-agent-windows.yml`; tests `tests/binary.rs` (runs the built `grlab` on every OS) and `tests/update_windows.rs`.

## Data flow (M4: a real agent)

`LabDiscovery` (Bonjour) → `LabDeviceHub.found` → Pair (kept for laptops already paired by code; the app no longer offers it) → `LabPairRequestClient` (the agent has its helper draw a code on the tester's screen) → Pair sheet → `LabPairingClient` → `LabTrustStore` → `LabRealAgent` (endpoint from discovery). Link: `LabTLSChannel` control → `hello` → pings → `LabOffsetEstimator` → agent stamps become take-clock seconds. Session: `session.start` (with the profile) → screen/camera/mic channels → `LabAgentFeed` (`WifiCamDecoder`, `WifiMicIngest`) → `LabMediaRouter` as for the fake. Out: marks (`LabMarkWire`), talk (`LabTalkSender` → `LabOpusTalkEncoder`; on the device `HelperSpeaker`, `Rules/HelperTalkRules.swift`), `profile.set`, `control.*` (from `LabControlCaptureView`). In: `profile.confirmed` → `network.profile` event; `control.started/denied`; `device.connected/lost` → tile problem and event; with `resuming` / `code: resumed` (agent 0.1.6) a neutral notice and `capture.stopped/resumed` instead, and `device.notice` → `network.restored` (words in `LabResumeRules.swift`).

## Data flow (a device that goes silent)

The 1 s `clock.ping` is the heartbeat: any inbound control frame or media frame counts (`LabRealAgent.heard`). `checkLiveness` (0.5 s) sets `LabAgentStatus.silentSince` at 5 s and closes control and media at 15 s, or at once when Bonjour names the device again (`setEndpoint`), then the usual retry. A check that comes late (this Mac stalled or slept) starts the count again. `LabControlRoomModel.refreshSilence` → `LabTile.silentSeconds` → card, machine window, full screen; `link.lost` (stamped when last heard) and `link.regained` in a running take.

Restored on the next link: the preview or full session (so Listen and the take's tracks), Draw with its tool, Pointer, talk, chosen display. Not restored: marks, take control (ended, with `control.end` and a notice), a gaze calibration in progress. `device.lost` / `audioOff` reasons that are not faults are dropped (`LabSourceRules`, in `LabNetRules.swift`).

## Data flow (agent update, R45)

`LabReleaseCheck` → `LabDeviceHub.latestRelease`; version from `hello` (`LabRealAgent.refreshVersion`) → `LabPairedDevice.agentVersion` → `LabUpdateRules.display` → `LabUpdateRow` (card menu, machine window). Update → `hub.update` → `LabRealAgent.update` (`agent.update`, its own link across the restart) → `agent.rs start_update` → `update.rs` (download, verify, `service::place_files`, `launchctl kickstart`) → `agent.update.progress/failed` and the next `hello` → `LabUpdateRules.advance`. Rollback: `grlab update-watch` from the previous binary. Tests: `Agent/tests/update.rs`, `Tests/LabUpdateRulesTests.swift`.

## Data flow (machines)

`LabDeviceStore` → `LabDeviceHub` (paired machines, status from each `LabAgent`) → `LabControlRoomModel` (one `LabTile` each) → `LabMachineState.resolve` → cards, window and menu bar. A grid on screen asks for previews, an open window or a recording asks for the full stream (`LabStreamRules.level`, applied by `applyStreams`): `session.start` with no camera or mic, 3 fps, 640 px, plus `preview:true` when the agent lists `preview` (no marks, control or gaze then). The protocol cannot change a running session, so a level change stops and starts it; preview screen pictures never reach the recorder. Record: `fleet.record(ids)` (at most 4) → `LabSessionStore.create` → folder with `session.json` + `lab-session.json` → state `.starting` (machines switch to the full stream) → the take begins (t = 0) when `LabStartGate` sees a full-size screen picture, and a camera one when recorded (not from a machine that has no camera or may not use it), from every answering machine, or after 6 s with a notice naming the late one (`LabMediaRouter` keeps each machine's newest full picture and seeds the recorder with it); Stop while starting calls it off and removes the new session, else Stop finishes the session. Player: Show Screen/Camera toggles are kept per take in `lab-session.json` (`takeViews`), and hidden video files are left out of the exported zip (`hiddenFilePatterns`); nothing is deleted. `LabFlakyWire` (tests) relays the loopback link so it can be held or cut; `LabRobustTests` covers no camera, silent machines and talk. `LabRealAgentLoopbackTests.testARecordedTakeIsWholeOnDisk` records a take through this path and checks every file.

The cards' `LabMachineFacts` (model, battery, charging, Wi-Fi, locked, asleep, controlled by someone else) are filled by `LabControlRoomModel.refreshFacts` through `LabMachineInfoRules.facts`; asleep is `LabAwayRules` (seen in the last hour and wakeable). Preview fps and size follow Settings → Preview quality (`LabPreviewQuality`). Window and grid fade what a device cannot do with `hub.blockReason`. A full session's fps and size come from the machine's Quality (`applyStreams`); the chosen display is sent again after each full session starts (the device resets to its main screen).

## Data flow (This Mac, R54)

`LabDeviceHub(thisMac: LabThisMacHost)` (only `LabModel` passes one) puts `LabThisMac.device` first in `hub.machines`; `hub.paired` stays the saved and Bonjour-matched list. `LabControlRoomModel.updateThisMacUse` (from `applyStreams`) → `LabThisMacHost.setNeeded` while its window is open, its card's Start is on (`startThisMac`; ends on Turn off, leaving Machines or closing the main window), or it records, holds gaze or a website. The launcher writes `trust-host.json`, starts `Contents/Helpers/grlab … run --this-mac` with stdin open, reads the `ready` line, opens `Contents/Helpers/GreenroomLabHelper.app` through NSWorkspace, restarts up to 3 times. `onReady` → a memory-only trust entry and `127.0.0.1:<port>` for its `LabRealAgent`; `onDown` forgets both. What it lacks is asked once, `hub.offers(feature, on:)` / `hub.takes(command, on:)`: screens leave it out. `LabMonitorMix.play` drops its mic and sound. The two programs get into the app by the "Put This Mac's programs in the app" phase in `Lab/project.yml`, from `.build/this-mac` (made by `Lab/scripts/build-this-mac.sh`). Tests: `Tests/LabThisMacTests.swift` (stand-in programs), `LabRealAgentLoopbackTests.testThisMacRunsFromTheLauncher` (skipped until `grlab` knows `--this-mac`).

## Machine controls API

`LabDeviceHub` (`@MainActor`), for the UI; `id` is the device id, changes arrive through `hub.statuses` (`LabAgentStatus.capabilities`, `.info`, `.holder`).

```swift
func capabilities(for id: String) -> LabCapabilities          // .has(LabCapability), .supports(LabCommand)
func info(for id: String) -> LabDeviceInfo?                   // .batteryPercent, .wifi, .displays, .mac, .controller ...
func controller(for id: String) -> String?
func holder(for id: String) -> String?                        // the other host, after `busy`
func blockReason(_ command: LabCommand, on id: String) -> String?
func run(_ command: LabCommand, on id: String, progress: (@MainActor (LabTestProgress) -> Void)? = nil) async -> LabCommandResult
func prepare(_ id: String, preset: LabPreset, progress: @escaping @MainActor (LabTestProgress) -> Void) async -> LabCommandResult
func finish(_ id: String, after: LabAfterTest, progress: (@MainActor (LabTestProgress) -> Void)? = nil) async -> LabCommandResult
func canWake(_ id: String) -> Bool
@discardableResult func wake(_ id: String) -> Bool
```

`LabCommandResult`: `ok`, `code`, `reason`, `apps`, `outputs`, `text`. Host-made codes: `not_connected`, `unsupported`, `disconnected`, `timeout` (10 s; test runs 60 s after their last step). Confirm `.restart`, `.shutDown`, `.logOut` with the person before `run`; the token is added at send time. The MAC for Wake is kept in `devices.json` (`LabPairedDevice.mac`). Tests: `Tests/LabMachineControlsTests.swift`.

## Data flow (heatmaps, R42 to R44)

Helper input log (`HelperInput`, moves throttled; full sessions only, never a preview) → agent `input.event` → `LabRealAgent` (`.move`, click button) → `LabMediaRouter.labInput` → `LabRecorder.input` → `T.<Device>.events.json` (clicks, keys) and, through `LabPointerSampler`, `Take N.<Device>.pointer.jsonl`, finished to `.pointer.json` at Stop (or by `LabCrashRecovery`). Input events are never lines of `T.lab.json`; that log has `input.state` (on/off per machine at the start) and later `device.lost`/`connected` for `input`. Player: `LabPlayerModel.heatData` (`LabHeatmapData`: pointer file, else `events.json` clicks; `gaze.json`) → `heatPoints` → `LabPlayerHeatLayer` over the video; Export PNG draws the same points over a still. Machine with no input: notice with "Ask on X" (heatmap on or recording), warning beside the record controls.

Website test: Open Website… → `LabWebSession.open` → `LabHostCommand.webOpen` → `LabRealAgent` (only to an agent that lists `web`, in a full session) → `web.open`. Back: `web.state` → session state (`closed` without a reason is the machine's session ending: still wanted, opened again when it is back; an `error` answering `web.open` names no test and is given to the one waiting); `web.event`/`activity.event` → agent µs to host seconds (`LabOffsetEstimator`) → `LabMediaRouter.labWeb` → `LabWebLog` (off the main thread) → take milliseconds with pauses removed (`t` and `of`), live `.jsonl`, finished at Stop (`finish()`, awaited before the take is closed) or by `LabCrashRecovery`. Before a take the log keeps the open page, its last view and layout and the app in front, and writes them at time 0. An open website keeps the machine's full session.

Observer pointer: `LabPointerTrackingView` (window picture and full screen while viewing; in full screen control the bar's Pointer pauses the mouse going to the tester) → `LabControlRoomModel.pointerMoved/Clicked` → `LabHostCommand.pointer` → `pointer.move|click|hide` → agent forwards → helper `PointerTrail` → `HelperOverlay` (same panel as marks, so never in the recording). While recording: `pointer.on|off|click` events and `Take N.<Device>.observer.pointer.json` → player overlay, "Observer pointer" lane and toggle. Agent 0.1.5, capability `pointer`. lab.log says `pointer on/off` (host), then `pointer sending to the device` or `pointer dropped: <why>` once per time on; `pointer on` with neither means no mouse move reached the view.

The Mac's sound: helper `HelperSystemAudioCapture` (ScreenCaptureKit, `HelperSoundRules`; `excludesCurrentProcessAudio`, so the helper's own talk-back playback is never in it) → Opus stereo on stream `sound` (only when `session.start.sound` and the capability `system_audio`, never a preview) → `LabSoundIngest` → monitor (with Listen), `LabRecorder.sound` → `Take N voices/<Device> sound.m4a` (listed in `voices.json`) → player lane and "Mac sound" toggle.

Set-up window (Name, Allow, Lab, Ready): pure flow `Rules/HelperSetupFlow.swift` → `Platform/HelperSetupCoordinator` → `HelperSetupView`; renders `HelperSetupRender`; tests `helper/Tests/HelperSetupFlowTests.swift`, `HelperSetupViewTests.swift`. Join and leave from it: `lab.*` → `agent.rs` → `Agent/src/agent_lab.rs` (child) → `lab.rs` (`join_as`, `confirm_as`, `leave_laptop`, `watch`), behind `Agent/src/admin_auth.rs` (macOS asks for the administrator's password, checked by the root service; helper side `Platform/HelperAuthorization.swift`); test `Agent/tests/lab_window.rs`. `service.rs` writes `/Applications/Greenroom Lab.app`, which opens the window.

Set-up (R46): rules and words `Rules/HelperSetupRules.swift`, also compiled into the host → `helper.permissions` / `device.rename` → `agent.rs` (hello, status, Bonjour `setup=1`) → `LabRealAgent` → `LabAgentStatus.permissions` → `LabSetupNotice` (machine window; the card names the missing permissions) and Add machine's "Setting up permissions…". Back: **Show setup** → `LabDeviceHub.showSetup` → `setup.show` → helper. Installer: `docs/lab/install.sh`; public instructions: `docs/lab/index.html`.

Asking again (6.19): before a prompt for Screen Recording, Accessibility or Input Monitoring that is still missing, `HelperSetupCoordinator` sends `permission.reset` → `agent.rs` → `src/tcc.rs` (`tccutil reset`, helper's bundle id only) → `permission.reset_done`, then prompts (rules `Rules/HelperPermissionResetRules.swift`; it runs `tccutil` itself if the service does not). `Platform/HelperDragTile.swift` is the tile beside System Settings: drag the helper app into the list, Show in Finder.

Tester's screen (helper): `HelperController` → `CardPresenter` (one white card in `HelperOverlay`'s single panel, so capture exclusion covers it) with `TesterCardView` (`HelperCardViews`; look: `Lab/App/Style` compiled into the helper plus `HelperKit`, so a kit change shows there too), rules in `HelperCardRules` / `HelperPairingCardRules`; agent sends `pairing.show|update|hide` and `identify` (host `LabRealAgent.identify(testerLabel:)`, `LabTesterScreen.swift`). `grlab-helper --render-cards DIR` renders each card, the pointer and marks (light and dark, 1440x900 and 3024x1964), the set-up window and permission cards to PNG (`HelperCardRender`, `HelperSetupRender`). The screen capture leaves out every helper window (`HelperScreenCapture`), not only the overlay.

Tester's menu bar item (CR35): `Agent/src/indicator.rs` (pure: web session, take, captured streams → `indicator`), `agent.rs` `sync_indicator` (5 times a second, sends on change) → helper `HelperController` → `Rules/HelperIndicatorRules.swift` (words, click test), `Platform/HelperStatusItem.swift` (the `NSStatusItem`), `Platform/HelperIndicatorArt.swift` (symbols; drawn to PNG by `--render-cards`); Windows `win-helper/src/ui/indicator.rs` (words, icon) and `ui/tray.rs` (notification area). A click on it is logged nowhere. The Mac app says when it records (`recording.state`, PROTOCOL.md 6.25).

The tester's set-up asks for everything (LA10): `Rules/HelperSetupFlow.swift` (the pages), `Rules/HelperSetupRules.swift` (the five permissions), `Platform/HelperQuestions.swift` and `Rules/HelperQuestionRules.swift` (macOS's other questions, and what Lab does not do until they are answered). The list is in PROTOCOL.md 6.19.

Staying awake (LA12, PROTOCOL.md 7a): `Agent/src/awake.rs` (`hold` system and display, `hold_system`; nothing happens until `use_system`, so tests touch nothing), held by sessions (`agent.rs`, `agent_live.rs`), `record/mod.rs` and the upload loop; Windows display: `ToHelper::Awake` → `win-helper/src/system/staying.rs`. Sleep and wake: `Agent/src/power.rs` (IOKit; Windows: power events in `win/host.rs`) → log and `lab.rs` `going_to_sleep` / `woke`.

Staying reachable (LA15, PROTOCOL.md "A lab laptop stays reachable"): `here`'s `stay_online` / `wake_before` are kept in `lab.rs`; `agent.rs` `reach_loop` holds `awake::stay_plugged_in` and keeps this agent's own `pmset` wake-ups (`Agent/src/reach.rs`, `wakes.json`, `AgentConfig::energy`); `screen_on` / `wake` are requests in `agent_care.rs`, the wake signal goes through `AgentConfig::wake`; health keys in `agent_care.rs` `health`.

Who may send what: `Agent/src/who.rs` (every message), `control.rs` `COMMAND_TABLE` (every command), `live/rules.rs` (the web crew's roles). Something not named there is refused; a new message does not compile until it is decided. In use and whose session it is: `agent.rs` `in_use`, `held_elsewhere`, `session_of_another` (PROTOCOL.md 6.26).

Gaze (experimental): eye button / card menu / selection bar → `LabControlRoomModel.calibrateGaze` → `feedGaze` (`LabGazeFlow`; an active gaze makes `LabStreamRules` ask for a full session) → `lookAtGaze` waits for the camera → `LabHostCommand.gazeCalibrate` → agent → helper (`HelperController.startGaze`) → `gaze.calibrated` → `LabLiveGaze.finishCalibration` → ready. Every camera frame then → `gazeFrame` → gaze dot, live heat buffer, and the running take's samples → `Take N.<Device>.gaze.json` at Stop. Then `LabGazeQueue` reads the camera file again with H14 (calibrating on the kept calibration frames, or on the take's own dots) and replaces the file; `LabMomentsPanel` shows its progress and reloads the map.

Live heat: `LabMediaRouter.labInput` (tester clicks and moves) and `noteGaze` → `LabLiveHeat` per device → `LabLiveHeatLayer`. Player: `LabHeatmapData.timeline` → `LabPlayerModel.heatPoints`. Observer-only; nothing is sent to the tester.

Screens (R51): `Take N layers/<Device>/screen.mp4` and the `LabPointerTrack` → `LabScreenAnalyzer.analyze` (a small picture every 200 ms, every 66 ms around clicks, to `LabScreenBuilder` and `LabClickWatcher`) → `LabScreenStore` → `Take N.<Device>.screens.json` → heatmaps per screen, and with keys, speech and events `LabTroubleRules.find`. Thresholds are constants at the top of the two rules files; tests use made-up pictures (`LabTestPage` in `LabScreenRulesTests`).
## Data flow (screens and trouble spots, R51)

`LabPlayerModel.select` → `openScreens` → `LabScreensModel.open` (`LabScreenStore.load`, else `LabScreenAnalyzer.analyze` through `LabScreenGate`, then `save`); `LabModel.playerModel` hands it the fleet's recording state, `LabSessionPage` closes it. The model's changes redraw the player; a new file clears the map caches and re-runs `findTrouble` (`LabTroubleRules.find` over the pointer track, `events.json` keys, `tester.speech`, events) into `troubleItems`, which `deviceItems` merges in. Export PNG of This screen draws over that screen's still and names it.

## Data flow (the take's log of actions)

Every `hub.run` passes `hub.commandLog` / `stepLog`, which the fleet sets: the command is stamped when sent and logged with its answer (`LabActionLog`). Everything else is logged where it happens in `LabControlRoomModel` (`log` drops events of machines not in the take and stamps `wall`); what is already on at Record is logged at t = 0. A new `LabCommand` needs a case in `LabActionLog.entry` and `words`; a new `LabEventKind` needs `category`, `symbol` and `describe`.

## Ask on a machine

Inspector permission rows, the card's Setting up state and refused-permission toasts → `LabCommand.askPermission` (capability `permissions.ask`). `control.denied` for Accessibility sets `tile.deniedPermission` / `awaitingAccessibility`; `notePermissions` takes control again once `status.permissions.accessibility` is true.

## Data flow (web copies, LW4)

`LabWebCopies.prepare(session:)` → takes via `LabTakeRules.takeNames`, devices via `lab-session.json` (else the take's folders) → `LabTakeLoader` (what the player plays; layers the watcher hid are left out) → `web/Take N - <Device>.mp4`, `web/cameras/…`, `thumbnail.jpg`, `lab-web.json`. `web/` belongs to it: an .mp4 there that the plan does not name is deleted. `web/.lab-web-state.json` remembers source sizes and dates. The machine's sound is muxed into the screen copy and then not listed as `sound`. `LabWebCopies.pathsNotToUpload(session:)` is what the upload leaves out. The recording is never written to. An audio `offset` is the empty stretch its track opens with (0 for every file Lab records).

## Data flow (M2)

Agent (`LabAgentConnection`) → `LabMediaRouter` → machine pictures (`LabPicturePort`), meters and the monitor mix, and, while a take runs, `LabRecorder` (pictures → `StageLayerFrame` → one `TakeLayers` per device; tester audio → `TakeVoices`; the Mac's own sound → `LabSoundWriter`; control-room talk → `TakeVoices`). The observer's actions (marks, talk, profile, notes, control, volume, brightness, Bluetooth) → `LabEventRules` → `LabEventStore` (`T.lab.jsonl`, finished to `T.lab.json`) and out to the device. Every stamp is the host take clock (`LabTakeClock` over `PauseClock`). After Stop: `LabSpeechAnalyzer` adds `tester.speech`. Sessions → take → `LabTakeLoader` → `LabPlayerModel` (one `AVPlayer`).

Before calling any shared code that names a Greenroom path, check `docs/specs/lab.md`, "M2 concerns".

## Reuse map (feature → file in `Lab/Shared/`, copied from Greenroom's `App/`)

| Lab feature | Reuses | How |
|---|---|---|
| Layers per device | `TakeLayers`, `LayerRules`, `StageLayerFrame` (`StageFrames`), `LayerStore` | compiled in; one writer per device in `Take N layers/<Device>/` |
| Voices | `TakeVoices`, `VoiceRules` (`.phoneMic` case), `VoiceStore` | compiled in |
| Take clock | `PauseClock` | compiled in, wrapped by `LabTakeClock` |
| Take files, marker | `TakeFiles`, `TakeMarkerStore`, `TakeLayerManifest` | compiled in; `LabTakeFiles` adds Lab's names |
| Crash recovery | `CrashRecoveryRules`, `LayerRecovery`, `VoiceRecovery` | compiled in; `LabCrashRecovery` is the Lab-side walk (`CrashRecovery.run` scans Greenroom's folder) |
| Pen tools | `ScreenAnnotationModel`, `AnnotationPainter`, `MarkProjection`, `AnnotationToolbarView`, `AnnotationCanvasView` | compiled in; hosted by `LabAnnotationCanvas` |
| Live video, tester audio | `WifiCamDecoder`, `WifiFeedRules`, `WifiMicIngest`, `OpusPacketDecoder`, `PhoneAudioAligner` | compiled in; wrapped by `LabAgentFeed` (used by M4's real connection) |
| Talk-back | `MicrophoneTap`, `MicRules`, `AudioMixer.floats(from:)` | compiled in; Opus encode is the helper's `OpusEncoder` + `OpusBlocker` (`LabOpusTalkEncoder`) |
| Monitor mix | none: `AudioMixer` is a single-stream mixer, so `LabMonitorMix` uses `AVAudioEngine` | new |
| Per-device clicks and keys | `RecordingEvents`, `InputEventTracker` rules | compiled in (the helper copies the tracker's privacy rules); pointer path and heatmaps are Lab's own (`LabPointerRules`, `LabHeatmapRules`) |
| Notes | `ScreenroomNote`, `ScreenroomNotesFile` | compiled in |
| Event log pattern | `ChatLogRules`, `ReactionLogStore` pattern | clock compiled in; store pattern copied into `LabEventStore` |
| Speech spans | `SpeechActivity` | compiled in |
| Storage and sleep | `StorageEstimateRules`, `SessionFolders.spaceLevel`, `LayerRules.isLowDisk`, `StayAwake` | compiled in |
| Player | `TakeLayerManifest`, `LayerStore`, `VoiceStore`, `AnnotationPainter` | compiled in; `AVPlayer` composition is Lab's own (the editor's `TakeComposer` expects one layers.json plus a layout timeline) |
| Host messages, framing | helper's `HostMessage`/`HelperJSON`, `HelperFraming` | compiled in place (`Agent/helper/Sources/IPC`); one copy of the host-message Codable twin |
| Key names, mouse throttle for take control | helper's `HelperKeys`, `MoveThrottle` | compiled in place (`Rules/HelperInputRules.swift`) |
| Opus encode | helper's `OpusEncoder`, `OpusBlocker` | compiled in place |
| Pairing maths | Rust `labpairing` via `LabPairingSession` | `liblabpairing.a` linked, wrapper compiled in (`Agent/pairing-ffi/swift`) |
| Host certificate | `WifiCamIdentity` | pattern copied into `LabHostIdentity` (it hardcodes Greenroom's folder); key password via the `SecretStore` shim |
| TLS pinning | `WifiCam` `sec_protocol_options_set_verify_block` | pattern copied into `LabTLSChannel` |
| Media timestamps | `WifiCamWire` | compiled in; `LabWire.opusFrame` builds with it |
| Not used | `SessionRecorder` (Zoom audio sink), `CrashRecovery.run`, `SessionFolders.recordingsDirectory`, `WifiDeviceBook` | |

## Reuse (copied structure, with the source named in each file)

The three words from `WifiLink`; sessions card from `App/UI/SessionsRow.swift`; pairing sheet shape from `App/UI/PhonePairingSheet.swift`. Compiled in directly: `Glass.swift` and `AnnotationToolbar.swift` (the shared screen annotation draws with them); Lab's own look is `App/Style/`.


## Off-screen renders (UX5)
The test bundle cannot link app-only views: tests compile the pure files listed in `Lab/project.yml`.

`.context/rr-lab/go.sh <repo-root>` (untracked, in the main Conductor workspace) renders the grid, selection bar, machine window, Settings and Sessions to PNG with sample values. `LabModel.previewPlayer`, `LabControlRoomModel(preview:)` and `LabPlayerModel(preview:)` exist for such renders.

## On the web (`server/lab/`)

A second AppSail app, `greenroom-lab`, beside Greenroom's (spec `docs/specs/lab-web.md`, setup and tables `server/lab/README.md`). `appsail/lab-app.js` mounts it; `lab.js` is `/api/lab/`;
`lab-lib.js` maps the `Lib*` tables to `Lab*`; `lab-rules.js` reads `lab-web.json` (and each device's `tasks`, LW9) and hides restricted data from Can view; `lab-heat-rules.js` works out `GET sessions/<id>/heat` (LW8: places, clicks, pointer, `inputOff`) from the raw files for everyone who may view, with the app's numbers (`LabHeatmapRules.swift`, `LabWebPageRules.swift`: change both together); `lab-who.js` is `mayUseLabs` (`LAB_EMAIL_DOMAINS`). The Mac app's sign-in is `web/app/link/` + `lab-app.js` `accountRoute` (auth.js's routes; `test/labs-link.test.js`); `web/app/return.js` must let sign-in come back to it. Pages in
`web/`. The labs pages (spec `docs/specs/lab-admin.md` LA6, API `server/lab/API-labs.md`): `index.html` + `today.js` (labs and laptops, or Today), `request/`, `new/` (create a lab, reached by a create link only, LA11: `appsail/labs-links.js` makes and reads it, `create-link.sh <email>` asks `POST /api/internal/lab-create-link` for one; `lab-join.js` adds a laptop by its code, `lab-people.js` asks somebody to be an admin), `admin/` (requests, calendar with cancel, and `schedule.js` for scheduling for somebody, changing a booking's time or laptops and giving it on (LA8), laptops, one laptop's page `laptop.js`, people, history; a side list on a wide window and tabs below 1000 px, Lab settings (rename, leave, delete) after them, LA14: `test/labs-admin-side.test.js`), `/recordings/` (`list.js`: rows with where each upload is, asking again with `?onway=` while one is on its way; `upload-words.js` the words and the 12-hour time of day, `test/upload-words.test.js`; `upload-row.js` + `upload-row.css` the row, shared with the ended page). `frame.js` is the bar, `Sh.boot` (asks `/api/labs` first; 403 `labs_domain` shows the refused page on every page); `lab-net.js` gives every call a limit and says whether a change with no answer left (loaded after the shared sign-in script); `lab-rules.js` is the pure words and sums (`test/pages-rules.test.js`); `lab-ui.js`, `lab.css`. The recording page `session/` (LW8): `session.js` (the page, its states, Share / Rename / Delete), `media.js` (screen, camera and voices on one clock, drift, new signed addresses), `timeline.js` (Time, Sections from the data's `tasks`, Notes, Voices, the slider), `panel.js` (Notes with the box for a new one, Transcript, Heatmap, Activity), `heat.js` (the map over the playing video, the pages' small frames, Save picture), `player-rules.js` (pure words and sums, the data files' formats, the heat grid and colours of `LabHeatmapRules.swift`; `test/player-rules.test.js`), `session.css`. `build.sh` copies Greenroom's modules (`packages.js`, `session-access.js`, `grants.js`, ...) and shared web files (`shell.js`, `share-dialog.js`, `app.css`, sign-in) in; edit
those in `server/questions/appsail` and `server/short-link/site`, never the copies, and run both test suites.

Session page in a hidden browser (over pretend laptops, `test/helpers-browser.js`): `test/live-record-page.test.js` (the switches beside Record), `test/live-examples-page.test.js` (the laptop's messages from `Agent/protocol-examples/`), `test/live-full-page.test.js` (the full screen's bar: recording clock, Add section, one line), `test/buttons-page.test.js` (the side panel, the tester's camera, note tags, and in Admin and Today what wakes a laptop or gives a booking up).

Leaving: `appsail/labs-leaving.js` is the one way somebody or a laptop leaves (freeing, cancelling, giving, ending access, removing a laptop, deleting a lab): the session first, then the permission, then the people; `labs.js` and `labs-agent.js` call it (`test/labs-leaving.test.js`). It also mails every cancelled booking (LA4, `test/labs-cancel-mail.test.js`).

WorkDrive in Lab's own files goes through `appsail/lab-drive.js` (connected, token, folder listing and calls); where a recording is on its way there is `appsail/recording-where.js` (one answer, sent as `ended.takes[].upload` and as the list's `upload`), said on the pages by `web/upload-words.js`.

The upload permission (lab-crew.md CR40): `upload-permission.js` + `upload-permission-rules.js` are the second, create-files-only WorkDrive consent (a consent under way rides with the browser, encrypted; `test/upload-permission.test.js`), `upload-grant.js` keeps it and mints passes, `upload-http.js` is the transport (`test/upload-http.test.js`). Tests run over a pretend Zoho (`helpers-upload.js`).

What the Recordings list says beyond the cloud copy (laptop, sections, upload state, recordings still on a laptop): `server/lab/appsail/recording-list.js`
(`API-live.md` "The list of recordings"), read from package rows and the live session's log; it adds no column.
Notes added to or deleted from a finished recording (LW12): `server/lab/appsail/recording-notes.js` (`notes.jsonl` and the manifest in the owner's
WorkDrive, one writer at a time across instances; `test/recording-notes.test.js`).
What instances must agree on (a laptop's used signatures, a lock by name) is in `LabLiveSlot`: `appsail/lab-shared.js` (`test/lab-shared.test.js`).
A recording still on its laptop is deleted from Recordings (CR33): `recording-list.js` `drop`, `web/list.js` (`test/recording-drop.test.js`).

### A laptop's recording going to WorkDrive (CR40)

Every call and rule: `server/lab/API-live.md` "Uploading". Server (`server/lab/appsail/`): `upload-permission.js` (the host's consent) → `upload-grant.js`
(`LabUploadPermission`, passes) → `recording-upload.js` (the laptop's `upload` call via `labs-agent.js`: folder, package through `packages.js`, upload
sessions, commit, checks; `statuses` for the pages) with `recording-upload-rules.js` (pure: names, `lab-web.json`, `greenroom-share.json`, and the crew's `notes.jsonl` and `chat.jsonl`, written by the server at `finish` from `live-fold.js` `takeNotes`/`takeChat`). Once checked there, `live.js` `scrub` empties those words in the log (CR42; `live-fold.js` `removable`, test `live-words.test.js`). `live.js`
refuses Record without the permission (`host_upload`). Pages: `web/live/` (`R.upload` words, "Allow uploads"). Laptop: `Lab/Agent/src/upload.rs`
(state in `<session>/uploads/Take N.json`; `agent_live.rs` marks a web session's take, `agent.rs` `upload_loop` sends when nothing is on).
Tests: `server/lab/test/recording-upload.test.js`, `Lab/Agent/tests/upload.rs`, and the whole way in `Lab/Agent/tests/live.rs`.

### Labs, laptops and the admin panel (`/api/labs/`, the server half)

Spec `docs/specs/lab-admin.md`; every request and answer `server/lab/API-labs.md`; the seven tables and live checks `server/lab/README.md`.

| File (`server/lab/appsail/`) | Role |
|---|---|
| `labs.js` | the pages' routes: who may do what (from the signed-in account only), create/rename/delete, laptops, people, offers, history |
| `labs-bookings.js` | asking, approving, declining, cancelling, scheduling for somebody, changing a booking and giving it on (LA8), the calendar; `holdAll` holds every laptop and time or none |
| `labs-answers.js` | the answers and the small reads both of those use |
| `labs-agent.js` | the laptop's calls (join, joined, confirm, here, asleep, did, leave; live, signal, upload), by signature only, for the host in `LAB_ORIGIN` |
| `labs-care.js`, `labs-care-rules.js` | looking after a laptop (LA7): asking, cancelling, handing out in `here`, `did`, lazy expiry, newest version; the pure limits and health reading |
| `laptop-status.js` | CR42: a laptop’s seen and health in the Catalyst Cache, when its row is still written, and the merge of the two (every `LabLaptop` row `labs-store.js` reads goes through it) |
| `labs-store.js` | the seven tables (column names that differ from the code's are mapped here only), members, history, and `hold`, which keeps two bookings from overlapping with two servers |
| `labs-rules.js` | pure: roles, `mayUseNow`, overlap, validation, key and signed text |
| `labs-codes.js`, `labs-mail.js` | the six-digit join code (kept as a keyed hash); the emails |

Mounted in `lab-app.js`; `app.js` hands it the ordered read for history. Tests `server/lab/test/labs*.test.js`, `helpers-labs.js`, vector `test/data/lab-signature.json`.
A host is somebody with a booking, in its hours only (LA9: `labs-rules.js` `mayUseNow`, `live.js` rights; `LabMember` holds the owner and admins; `test/labs-host.test.js`, pages `test/labs-host-page.test.js`). The routes that can take access away are wrapped in `live.watch`, so a session hears at once (`test/live-access.test.js`); booking expiry keeps CR14's courtesy. The Remove laptop and Delete lab dialogs ask `.../unsent` (`recording-list.js` `unsent`, `test/labs-unsent.test.js`). A missing permission makes a laptop not ready (LA10: `labs-rules.js` `missingOf`, `test/labs-missing.test.js`). A failed session start: `test/live-start-fail.test.js`. A laptop asleep (PROTOCOL.md 14, column `LabLaptop.asleep_ms`) or low on disk is said by name: `test/labs-asleep.test.js`. Every time a person reads is 12-hour (`lab-rules.js` `L.time`, `L.end`, `labs-mail.js`): `test/times.test.js`. A silent laptop, an order to record never confirmed (`live-fold.js` `ORDER_MS`) and calls with no answer: `test/live-silent.test.js`.

### Live sessions (`/api/labs/live`, the server half)

Spec `docs/specs/lab-crew.md`; every request and answer, the four tables and the signed permissions `server/lab/API-live.md`. A session is an
append-only log (`LabLiveEvent`, one unique number per row, so the server decides races); its state is that log read in order. The pages are below; no
agent code yet. The snapshot carries each laptop's public key (copied into the `start` event) and marks who started (`starter`); `record` with
`camera: false` is kept in the `rec` event and reaches the laptop in its order; crew are changed and removed by `POST crew/change` and `crew/remove`.

| File (`server/lab/appsail/`) | Role |
|---|---|
| `live.js` | routes for the crew and the laptop (`agentLive`, `agentSignal`, reached through `labs-agent.js`): who may do what, settling what has run out, endings; `labs.js` asks it who holds a laptop and tells it what a lab takes away |
| `live-recordings.js` | what is read of sessions' recordings: for the list of recordings and for a laptop's upload |
| `live-fold.js` | pure: the events, control, talk, tester, recording, sections (`secAdd`/`secName`/`secDel`, `sectionTasks` to LW8 `tasks` for the upload), limits, the night end |
| `live-log.js` | the four tables, appending with a unique slot, one-session-per-laptop claims, who was last seen, introductions, short per-server memory |
| `live-permit.js` | Ed25519 permissions and orders under `LAB_PERMIT_KEY` |

Tests `server/lab/test/live*.test.js`, `helpers-live.js`.

### Live sessions, the pages (`/live/`)

Drawings 9 to 9k and 10 to 10d. `/live/?place=<place>` starts a session, `/live/?id=<session>` is it (lobby, live, ask to join, ended); Today
(`web/today.js`) has **Start a session** and **Live now**. The laptop's half of the connection is `Lab/Agent/PROTOCOL-live.md`, built in the Rust agent (below).

| File (`server/lab/web/live/`) | Role |
|---|---|
| `live.js` | the session's screen: polling, one connection per laptop, hold to talk, the bars, dialogs, lobby, live, outside, ended |
| `live-stage.js` | the picture as something to act on: mouse and keys while controlling, drawing, pointing, full screen |
| `live-sections.js` | sections of a recording (LW9): Add section (⌘↩), the name typed in place, the menu; one node kept across redraws so typing survives a poll |
| `live-start.js` | the start page (9c) |
| `live-rules.js` | pure: what each role sees, the words, the notice over the picture, polling |
| `live-link.js` | one WebRTC connection to one laptop: certificate, permit and renewal, offer and answer, retries, the answer's signature, buffer |
| `live-input.js` | pure: key names, where the pointer is, stamps, what is held and letting it all go, the draw bar's tools and inks (the Mac's), this page's strokes with Undo, and its picture of them (the eraser as the laptop rubs) |
| `live-ui.js`, `live.css`, `tick.js` | small parts, styles, and the poll timer in a worker (hidden tabs slow their own timers) |

Video elements, the talk button and the text boxes are made once; only the parts around them are redrawn (`LiveParts.patch`).
Tests `server/lab/test/live-pages-rules.test.js` (pure), `live-page.test.js` (headless Chrome against the real server code, with a pretend laptop
from `helpers-browser.js`: a second tab with canvas pictures and a tone, fake media devices; skipped without Chrome).


- `docs/specs/lab-words.md`: the words both apps use, and the sentences of starting a session; `server/lab/test/lab-words.test.js` holds the website to its table, `Lab/Tests/LabWordsTests.swift` the Mac.
- The session page's side panel (CR47): `web/live/live-panel.js` (Test, Heatmap, Laptop; Crew is in `live.js`) and `web/live/live-heat.js` (the live heatmap's sums and drawing); tests `test/live-panel-page.test.js`, `test/live-heat.test.js`.
