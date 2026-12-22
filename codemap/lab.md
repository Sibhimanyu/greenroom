# Greenroom Lab (`Lab/`)

A second macOS app in the same repo, separate from Greenroom: the host (control room) for UX-testing lab devices. Spec: `docs/specs/lab.md`. Nothing under `App/`, `Tests/`, `server/` or the root project changes for Lab.

## Build

- `Lab/project.yml` → generates `Lab/GreenroomLab.xcodeproj` (gitignored). Own targets `GreenroomLab` and `GreenroomLabTests`, bundle id `com.sibhimanyu.greenroom.lab`, no Swift packages.
- `Lab/scripts/check.sh`: generate, build, test; derived data in `.build/LabDerivedData`. Greenroom's own check is `scripts/check.sh`.
- The shared files are listed in `Lab/project.yml`, grouped by area, as `../App/...` paths (compiled in place, never copied). To add one: add its path under the right group, build with `Lab/scripts/check.sh`, and if it drags in Zoom, WebRTC, Sparkle or the coordinator, write a shim instead.
- Not compiled into Lab: `App/Zoom`, `App/Presentation`, `App/Questions`, `App/Cues`, `CoordinatorController`, `GreenroomApp`, `SessionRecorder`.

## Files (`Lab/App/`)

| File | Role |
|---|---|
| `GreenroomLabApp.swift`, `LabCommands.swift` | `@main`, one window; menu bar: ⌘N and the Session menu (titles, keys, reasons from `LabShortcutRules`) |
| `LabRootView.swift` | `NavigationSplitView`: system sidebar (Live with REC badge, Sessions, Devices with nearby badge), New Session in the toolbar, sheets, Trash undo bar |
| `LabUXComponents.swift`, `LabKeyMapping.swift`, `LabThumbnailStore.swift`, `LabSessionDetails.swift` | status dot/chip, mono field with Copy, floating bar, amber colours; `LabChord` as SwiftUI keys; cached last-screen thumbnails for Devices; first frames and length for Sessions tiles |
| `LabDevicesView.swift`, `LabPairSheet.swift` | Devices screen (paired devices; found-but-unpaired devices each with a Pair button), the Pair sheet (asks for a code, then "Type the code shown on <device>'s screen") |
| `LabSessionsView.swift`, `LabSessionSetupSheet.swift` | Sessions browse grid (mosaic tiles, search); New Session sheet (testers with labels, options) |
| `ControlRoomView.swift`, `LabTileView.swift` | control room: toolbar take status, Talk to all (also the live view from Devices, R47); grid (`LabGridRules`) or focus with a live-feed inspector; notes bar; one tile column (header, picture, camera inset, overlays, Zoom-style controls) |
| `LabDigitBoxRules`, `LabLayoutRules`, `LabShortcutRules`, `LabNoteTagRules`, `LabDeviceViewRules`, `LabLaneRules`, `LabSessionBrowseRules`, `LabTileStateRules` | UX pure rules, each tested in `Lab/Tests/` |
| `LabControlRoomModel.swift` | the console's state: take lifecycle, devices in the room (live view: no session until Record), notes, talk, mute, marks, volume and brightness, storage; `LabMediaRouter` is the sink agents write into |
| `LabRecorder.swift`, `LabClock.swift` | one take's writers (layers per device, voices, events, marker, disk watchdog) on the host take clock |
| `LabCrashRecovery.swift` | launch-time recovery of Lab's own folder |
| `LabAgentConnection.swift` | `LabAgent` and `LabAgentConnection` protocols, `LabAgentFeed`, `LabTalkEncoder`, `LabHostCommand`, `LabControlInput` |
| `LabUpdateRules.swift` | agent updates (R45): versions, newest release, when Update can be pressed, progress states and words |
| `LabMicCapture.swift` | the microphone for talk-back |
| `LabAudioIO.swift`, `LabPictureView.swift` | monitor mix (per-device mute), talk mic; picture port for frames |
| `LabTalk.swift` | `LabTalkSender`: a press sends `talk.on`, encodes the mic and sends the packets, a release sends `talk.off` |
| `LabAnnotationCanvas.swift` | hosts Greenroom's pen canvas and toolbar over a tile |
| `LabSessionPage.swift` (watch page + toolbar), `LabPlayerView.swift` (`LabWatchView`, lanes, inspector tabs incl. Heatmaps), `LabPlayerModel.swift`, `LabTakeLoader.swift`, `LabSpeechAnalyzer.swift` | session page, multi-track player, take reader, post-take speech |
| `LabEventRules.swift`, `LabEventStore.swift`, `LabTakeFiles.swift`, `LabMarkRules.swift`, `LabConsoleRules.swift`, `LabSpeechRules.swift`, `LabTimelineRules.swift` | M2 pure rules, tested
| `LabPointerRules.swift` | pointer sidecar (R42): 10 Hz sampling rule, `LabPointerSampler`, `.pointer.jsonl` lines and the final arrays, `LabPointerStore` (append, finish, load) |
| `LabHeatmapRules.swift`, `LabHeatmapRender.swift`, `LabPlayerView.swift` (heatmap bar) | heatmaps (R43): modes, binning, blur, dwell weights, colour ramp, export names; the still (`AVAssetImageGenerator`), composing, PNG, `LabHeatmapData` per device |
| `LabGazeRules.swift`, `LabGazeAnalyzer.swift` | EXPERIMENTAL gaze (R44): features, ridge model, calibration windows and events, smoothing, `gaze.json`; the Vision + AVAssetReader pass after a take |
| `LabModel.swift`, `LabDeviceHub.swift` | window state; every agent, paired devices, pairing |
| `LabStores.swift` | `devices.json` and the session folders on disk |
| `LabIdentity.swift` | names and folders (R4) |
| `LabPairingRules.swift`, `LabDeviceRules.swift`, `LabSessionRules.swift` | pure decisions, tested in `Lab/Tests/` |
| `Net/` | M4 real agents: see "Net" below |
| `LabControlViews.swift` | take-control capture view (mouse, scroll, keys over a tile) |
| `LabFullScreen.swift` | full screen while controlling (R48): borderless window, letterboxed picture, top bar |
| `LabLiveRules.swift`, `LabLevelRules.swift`, `LabLevelsView.swift` | live view and full-screen rules; volume and brightness values and popover (R49) |
| `Info.plist`, `LabBridging-Header.h` | Bonjour service name; exposes `labpairing.h` (the Rust pairing library) to Swift |
| `Shims/` | `Brand`, `SecretStore`, `MeetingAudioClock`, `SessionPhase`: Greenroom types Lab cannot link (each file says why) |
| `Assets.xcassets` | Lab's own `AccentColor` (copy of Greenroom's) |

## Net (`Lab/App/Net/`, M4)

| File | Role |
|---|---|
| `LabRealAgent.swift` | `LabAgent` + `LabAgentConnection` for a real grlab: control link, hello, clock pings, session, media streams, marks, talk, take control, reconnect |
| `LabTLSChannel.swift` | one mutual-TLS 1.3 `NWConnection` with PROTOCOL.md framing; pins a fingerprint (or accepts any while pairing). Gives up after 8 s without `.ready` (a Bonjour endpoint can stay `.preparing` for ever); `LabRealAgent` then retries, and discovery changes re-kick a stale attempt |
| `LabPairRequestClient.swift` | `pair.request` (the code appears on the tester's screen) and `pair.cancel` |
| `LabPairingClient.swift` | host side of the code exchange (PROTOCOL.md section 5) over `LabPairingSession` |
| `LabHostIdentity.swift`, `LabTrustStore.swift` | the host's certificate (openssl, `lab-host.p12` + `lab-host.pass`) and the trust store (`lab-trust.json`, `LabFileKeychain`), 0600 files in Lab's support folder; the old Keychain items are only read, quietly, and migrated |
| `LabDiscovery.swift` | `NWBrowser` for `_greenroomlab._tcp` on the normal network |
| `LabWireMessages.swift` | agent messages parsed (`LabAgentMessage`), outbound builders (`LabWire`) |
| `LabReleaseCheck.swift` | newest `lab-agent-v*` release from GitHub, hourly at most, cached in Lab's defaults |
| `LabNetRules.swift` | fingerprints, agent error words, mark diff (`LabMarkWire`), reconnect, discovery TXT, control input mapping |
| `LabClockRules.swift` | clock exchange, min-RTT offset estimator, ping tracker |
| `LabOpusTalkEncoder.swift` | talk-back Opus encoder behind `LabTalkEncoder` |

Outside `Lab/App`: `Lab/Agent/` is the device side (Rust crate `labagent`, binary `grlab`; packaging and install: `Lab/scripts/package-agent.sh`, `Lab/scripts/release-agent.sh`, `docs/lab/install.sh`; `PROTOCOL.md` the wire contract, `README.md`), `Lab/Agent/helper/` the Swift session helper (capture, overlay, input, speaker; `--selftest` for synthetic devices; `build.sh`), `Lab/Agent/pairing-ffi/` the SPAKE2 library for Swift (`build-universal.sh` makes `target/universal/liblabpairing.a`). Setup guide: `docs/lab-setup.md`.

## Data flow (M4: a real agent)

`LabDiscovery` (Bonjour) → `LabDeviceHub.found` → Pair button → `LabPairRequestClient` (the agent has its helper draw a code on the tester's screen) → Pair sheet → `LabPairingClient` → `LabTrustStore` → `LabRealAgent` (endpoint from discovery). Link: `LabTLSChannel` control → `hello` → pings → `LabOffsetEstimator` → agent stamps become take-clock seconds. Session: `session.start` (with the profile) → screen/camera/mic channels → `LabAgentFeed` (`WifiCamDecoder`, `WifiMicIngest`) → `LabMediaRouter` as for the fake. Out: marks (`LabMarkWire`), talk (`LabTalkSender` → `LabOpusTalkEncoder`; on the device `HelperSpeaker`, `Rules/HelperTalkRules.swift`), `profile.set`, `control.*` (from `LabControlCaptureView`). In: `profile.confirmed` → `network.profile` event; `control.started/denied`; `device.connected/lost` → tile problem and event.

## Data flow (agent update, R45)

`LabReleaseCheck` → `LabDeviceHub.latestRelease`; version from `hello` (`LabRealAgent.refreshVersion`) → `LabPairedDevice.agentVersion` → `LabUpdateRules.display` → `LabUpdateRow` (Devices tile, control-room tile). Update → `hub.update` → `LabRealAgent.update` (`agent.update`, its own link across the restart) → `agent.rs start_update` → `update.rs` (download, verify, `service::place_files`, `launchctl kickstart`) → `agent.update.progress/failed` and the next `hello` → `LabUpdateRules.advance`. Rollback: `grlab update-watch` from the previous binary. Tests: `Agent/tests/update.rs`, `Tests/LabUpdateRulesTests.swift`.

## Data flow (M1)

`LabModel` → `LabDeviceHub` (paired devices from `LabDeviceStore`, status from each `LabAgent`) → rows from `LabDeviceRules.rows`. Live: a Devices click → `LabModel.openLive` → `LabControlRoomModel(live:)`.`add`; Record → `LabSessionStore.create`. Create session: `LabSessionDraft` → `LabSessionRules.createBlockReason` → `LabSessionStore.create` → folder with `session.json` + `lab-session.json` → `LabModel.openSession` → `ControlRoomView`.

## Data flow (heatmaps, R42 to R44)

Helper input log (`HelperInput`, moves throttled) → agent `input.event` → `LabRealAgent` (`.move`, click button) → `LabMediaRouter.labInput` → `LabRecorder.input` → `LabPointerSampler` → `Take N.<Device>.pointer.jsonl`, finished to `.pointer.json` at Stop (or by `LabCrashRecovery`). Player: `LabPlayerModel.refreshHeatmap` → `LabHeatmapData` (pointer file, else `events.json` clicks; `gaze.json`) → `LabHeatmapRules.grid` → `LabHeatmapRender.compose` over a still of `screen.mp4`.

Set-up (R46): helper `HelperSetupCoordinator` (window `HelperSetupView`, rules and words `Rules/HelperSetupRules.swift`, also compiled into the host; renders `HelperSetupRender`) → `helper.permissions` / `device.rename` → `agent.rs` (hello, status, Bonjour `setup=1`) → `LabRealAgent` → `LabAgentStatus.permissions` → `LabSetupNotice` (Devices tile, control-room tile) and Nearby's "Setting up permissions…". Back: **Show setup** → `LabDeviceHub.showSetup` → `setup.show` → helper. Installer: `docs/lab/install.sh`; public instructions: `docs/lab/index.html`.

Tester's screen (helper): `HelperController` → `CardPresenter` (one glass card in `HelperOverlay`'s single panel, so capture exclusion covers it) with `TesterCardView` (`HelperCardViews`), rules in `HelperCardRules` / `HelperPairingCardRules`; agent sends `pairing.show|update|hide` and `identify` (host `LabRealAgent.identify(testerLabel:)`, `LabTesterScreen.swift`). `grlab-helper --render-cards DIR` renders each card to PNG (`HelperCardRender`).

Gaze (experimental): tile button or Record-start toggle → `LabHostCommand.gazeCalibrate` → `gaze.calibrate` → agent → helper (`HelperController.startGaze`, `GazeRunTracker`, `OverlayCanvas.drawGazeDot`) → `gaze.calibrated` (agent-clock times) → `LabDeviceSignal.gazeCalibrated` → `gaze.calibration` events (take clock). After Stop: `LabGazeAnalyzer` (camera layer, Vision) → `LabGazeRules.estimate` → `Take N.<Device>.gaze.json`.

## Data flow (M2)

Agent (`LabAgentConnection`) → `LabMediaRouter` → tile pictures (`LabPicturePort`), meters and the monitor mix, and, while a take runs, `LabRecorder` (pictures → `StageLayerFrame` → one `TakeLayers` per device; tester audio → `TakeVoices`; control-room talk → `TakeVoices`). The observer's actions (marks, talk, profile, notes, control, volume, brightness) → `LabEventRules` → `LabEventStore` (`T.lab.jsonl`, finished to `T.lab.json`) and out to the device. Every stamp is the host take clock (`LabTakeClock` over `PauseClock`). After Stop: `LabSpeechAnalyzer` adds `tester.speech`. Sessions → take → `LabTakeLoader` → `LabPlayerModel` (one `AVPlayer`).

Before calling any shared code that names a Greenroom path, check `docs/specs/lab.md`, "M2 concerns".

## Reuse map (feature → App/ file)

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

Device rows and "..." menu from `App/UI/DevicesCameraSection.swift`; the three words from `WifiLink`; sessions tile from `App/UI/SessionsRow.swift`; pairing sheet shape from `App/UI/PhonePairingSheet.swift`. Compiled in directly: `Fields.swift`, `Tiles.swift`, `Glass.swift`, `Unavailable.swift`, `GreenroomPopover.swift`.


## Off-screen renders (UX5)

`.context/rr-lab/go.sh` (after `.context/rr-lab/quick-check.sh build`) compiles `main.swift` against the app's debug dylib and writes PNGs of Devices, pairing, New Session, control room, session page and Sessions to `.context/lab-ux-renders/`. `LabModel.adoptPreviewRoom`, `previewPlayer`, `LabControlRoomModel(preview:)` and `LabPlayerModel(preview:)` exist only for it.
