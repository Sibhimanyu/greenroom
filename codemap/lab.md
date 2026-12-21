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
| `GreenroomLabApp.swift` | `@main`, one window |
| `LabRootView.swift` | sidebar (Devices, Sessions), shared page header, list box, link chip |
| `LabDevicesView.swift`, `LabPairSheet.swift` | Devices screen, "Pair a device" code sheet |
| `LabSessionsView.swift`, `LabSessionSetupSheet.swift` | Sessions list, New session sheet |
| `ControlRoomView.swift`, `LabTileView.swift` | control room: top bar, grid or focus, notes bar; one device tile |
| `LabControlRoomModel.swift` | the console's state: take lifecycle, tasks, notes, talk, mute, profile, marks, storage; `LabMediaRouter` is the sink agents write into |
| `LabRecorder.swift`, `LabClock.swift` | one take's writers (layers per device, voices, events, marker, disk watchdog) on the host take clock |
| `LabCrashRecovery.swift` | launch-time recovery of Lab's own folder |
| `LabAgentConnection.swift` | the connection protocol (fake now, real in M4), `LabAgentFeed`, `LabTalkEncoder` |
| `LabMacCapture.swift` | screen, camera and mic capture for the fake agent |
| `LabAudioIO.swift`, `LabPictureView.swift` | monitor mix (per-device mute), talk mic; picture port for frames |
| `LabAnnotationCanvas.swift` | hosts Greenroom's pen canvas and toolbar over a tile |
| `LabSessionPage.swift`, `LabPlayerView.swift`, `LabPlayerModel.swift`, `LabTakeLoader.swift`, `LabSpeechAnalyzer.swift` | session page, multi-track player, take reader, post-take speech |
| `LabEventRules.swift`, `LabEventStore.swift`, `LabTakeFiles.swift`, `LabMarkRules.swift`, `LabConsoleRules.swift`, `LabSpeechRules.swift`, `LabTimelineRules.swift` | M2 pure rules, tested
| `LabModel.swift`, `LabDeviceHub.swift` | window state; every agent, paired devices, pairing |
| `FakeAgent.swift` | the in-host demo agent behind the `LabAgent` protocol |
| `LabStores.swift` | `devices.json` and the session folders on disk |
| `LabIdentity.swift` | names and folders (R4) |
| `LabPairingRules.swift`, `LabDeviceRules.swift`, `NetworkProfileRules.swift`, `LabSessionRules.swift` | pure decisions, tested in `Lab/Tests/` |
| `Shims/` | `Brand`, `SecretStore`, `MeetingAudioClock`, `SessionPhase`: Greenroom types Lab cannot link (each file says why) |
| `Assets.xcassets` | Lab's own `AccentColor` (copy of Greenroom's) |

## Data flow (M1)

`LabModel` → `LabDeviceHub` (paired devices from `LabDeviceStore`, status from each `LabAgent`) → rows from `LabDeviceRules.rows`. Create session: `LabSessionDraft` → `LabSessionRules.createBlockReason` → `LabSessionStore.create` → folder with `session.json` + `lab-session.json` → `LabModel.openSession` → `ControlRoomView`.

## Data flow (M2)

Agent (`LabAgentConnection`; the fake captures this Mac) → `LabMediaRouter` → tile pictures (`LabPicturePort`), meters and the monitor mix, and, while a take runs, `LabRecorder` (pictures → `StageLayerFrame` → one `TakeLayers` per device; tester audio → `TakeVoices`; control-room talk → `TakeVoices`). The observer's actions (marks, talk, profile, tasks, notes, control) → `LabEventRules` → `LabEventStore` (`T.lab.jsonl`, finished to `T.lab.json`) and out to the device. Every stamp is the host take clock (`LabTakeClock` over `PauseClock`). After Stop: `LabSpeechAnalyzer` adds `tester.speech`. Sessions → take → `LabTakeLoader` → `LabPlayerModel` (one `AVPlayer`).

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
| Talk-back | `MicrophoneTap`, `MicRules`, `AudioMixer.floats(from:)` | compiled in; Opus encode is stubbed behind `LabTalkEncoder` |
| Monitor mix | none: `AudioMixer` is a single-stream mixer, so `LabMonitorMix` uses `AVAudioEngine` | new |
| Screen capture | `StageScreenSource` core | copied into `LabMacCapture` (the original needs `CoordinatorController`) |
| Per-device clicks and keys | `RecordingEvents`, `InputEventTracker` rules | compiled in; `FakeAgent` copies the tracker's privacy rules (it cannot emit live) |
| Notes | `ScreenroomNote`, `ScreenroomNotesFile` | compiled in |
| Event log pattern | `ChatLogRules`, `ReactionLogStore` pattern | clock compiled in; store pattern copied into `LabEventStore` |
| Speech spans | `SpeechActivity` | compiled in |
| Storage and sleep | `StorageEstimateRules`, `SessionFolders.spaceLevel`, `LayerRules.isLowDisk`, `StayAwake` | compiled in |
| Player | `TakeLayerManifest`, `LayerStore`, `VoiceStore`, `AnnotationPainter` | compiled in; `AVPlayer` composition is Lab's own (the editor's `TakeComposer` expects one layers.json plus a layout timeline) |
| Not used | `SessionRecorder` (Zoom audio sink), `CrashRecovery.run`, `SessionFolders.recordingsDirectory`, `WifiDeviceBook` | |

## Reuse (copied structure, with the source named in each file)

Device rows and "..." menu from `App/UI/DevicesCameraSection.swift`; the three words from `WifiLink`; sessions tile from `App/UI/SessionsRow.swift`; pairing sheet shape from `App/UI/PhonePairingSheet.swift`. Compiled in directly: `Fields.swift`, `Tiles.swift`, `Glass.swift`, `Unavailable.swift`, `GreenroomPopover.swift`.
