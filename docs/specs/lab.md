# Greenroom Lab: a UX-testing sibling of Greenroom (Phase 1)

Plan: the Phase 1 plan pasted 2026-12-21 (host app, agent, local pairing and recording). Decisions made by the owner the same day override that plan; they are R1 to R5 below. Milestones M0 and M1 are built; the rest is specified here so M2 onward slot in.

## Terms

**Lab** is the host app on the observer's Mac. **Agent** (`labagent`) runs on each tester device. **Device** is a tester computer with an agent. **Session** is one lab study: devices, tasks, starting networks and the takes recorded in it. **Take** is one recording inside a session (the same word as in Greenroom). **Control room** is the live screen of a session.

## Hard rules

### R1. Greenroom is not touched

- Phase 1 changes nothing under `App/`, `Tests/`, `server/`, the root `project.yml`, `Greenroom.xcodeproj`, `scripts/check.sh`, `scripts/release.sh` or `docs/appcast.xml`. Greenroom builds and behaves as before.
- The only shared files edited are `AGENTS.md` (one codemap row) and `.gitignore` (the generated Lab project).
- Status: built (M0/M1).

### R2. No GreenroomCore package: Lab compiles Greenroom's files in place

- There is no Swift package and no file moves. `Lab/project.yml` lists the `App/` files Lab shares by path (`../App/...`), grouped by area, the way `GreenroomTests` lists them. There is one copy of the recorder code.
- Lab has its own XcodeGen project: `Lab/project.yml` generates `Lab/GreenroomLab.xcodeproj` (gitignored, like `Greenroom.xcodeproj`). Targets `GreenroomLab` (macOS 14, `com.sibhimanyu.greenroom.lab`, team `R5H6Z6H9Y7`) and `GreenroomLabTests`.
- `Lab/scripts/check.sh` generates, builds and tests Lab.
- A shared file is never edited for Lab. When one names a Greenroom type Lab must not link, Lab adds a small shim in `Lab/App/Shims/` with a comment saying why (`Brand`, `SecretStore`, `MeetingAudioClock`).
- Status: built (M0).

### R3. What Lab never links

- Not linked: ZoomSDK, WebRTC, Sparkle, Heresay. Not compiled: `App/Zoom`, `App/Presentation`, `App/Questions`, `App/Cues`, `CoordinatorController`, `GreenroomApp`, `SessionRecorder`.
- Status: built (M0): the Lab project declares no packages and none of those files.

### R4. Separate identity on disk

- Bundle id `com.sibhimanyu.greenroom.lab` (so its own UserDefaults domain), Keychain services starting `com.sibhimanyu.greenroom.lab`, settings and trust in `~/Library/Application Support/Greenroom Lab/`, sessions in `~/Documents/Greenroom Lab/`. Its network ports never overlap the phone camera's 8742 and 8743.
- `LabIdentity` holds these names.
- Shared code that hardcodes Greenroom's identity is not edited and not called in M1; see "M2 concerns".
- Status: built (M1) for the names, folders and the Keychain shim.

### R5. Releases stay separate

- `scripts/release.sh` and `docs/appcast.xml` ship Greenroom only. Lab gets its own release script and feed when it ships.
- Status: not started (after Phase 1).

## Phase 1 requirements

### R6. Devices screen

- Lists paired devices with three states in Greenroom's own words (`WifiLink`): Connected (a control link is open), Ready (paired and found, no link), Not connected (not found). Order: Connected, Ready, Not connected, then by name.
- Each row has a "..." menu and right-click menu with Remove, with a confirmation (wording from `WifiDeviceRules`). Remove forgets the device here.
- Lab does not use `WifiDeviceBook`: that is a one-live-socket machine for phones, and Lab holds several live devices at once.
- Status: built (M1) (`LabDeviceRules`, `LabDevicesView`).

### R7. Paired devices persist

- `devices.json` in Lab's support folder holds id, name, kind and pairing time. Pairing the same device twice adds nothing.
- Status: built (M1) (`LabDeviceStore`).

### R8. A device reports its status

- An agent reports: found on the network, link open, system name, wired lab interface up. A device without its wired interface is shown as such, and (M3) a session will not start on it.
- Status: built (M1) for the report (`LabAgentStatus`); the refusal to start is M3.

### R9. Pair a device: type a code

- "Pair a device" is a sheet with one field for a 6-digit code. No QR. The field keeps digits only, at most six, and accepts "123 456" or "123-456". Pair is dimmed with a reason until six digits are typed.
- Status: built (M1) (`LabPairingRules`, `LabPairSheet`). Real pairing is M3.

### R10. The pairing window

- The agent's window lasts 5 minutes; three wrong codes close it; a closed or expired window says so and asks for a new code on the device.
- Status: built (M1) as pure rules (`LabPairingRules.Attempts`); enforced by the agent in M3.

### R11. Real pairing (M3)

- Both sides run SPAKE2 keyed by the code, then swap and confirm long-term certificate fingerprints; a wrong code reveals nothing. The host stores the agent's fingerprint in its Keychain-backed trust store (service prefix per R4), the agent in a root-only file. Transport is mutual TLS 1.3 with pinned self-signed certificates.
- Status: not started.

### R12. Sessions screen

- Lists the session folders found under `~/Documents/Greenroom Lab/`, newest first, each with date, device count and task count. A folder without `lab-session.json` is not listed. Empty state when there are none.
- Status: built (M1) (`LabSessionStore.list`, `LabSessionsView`).

### R13. Session setup

- A sheet: name, devices, task list, starting network per device. Create is dimmed with a reason until the name is real (not only separators), at least one device is picked, and every picked device is still paired.
- Status: built (M1) (`LabSessionRules`, `LabSessionSetupSheet`).

### R14. The session folder

- Create makes `~/Documents/Greenroom Lab/<Name> - <date>/` (a repeat gets "(2)"), holding `session.json` (shared `SessionMetadata`, title and `kind` "lab") and `lab-session.json` (devices with their starting network, tasks).
- Lab's own fields live in `lab-session.json` and not in `session.json` because shared code rewrites `session.json` as `SessionMetadata` and would drop unknown fields.
- Later takes add `T layers/`, `T voices/`, `T.lab.jsonl`, `T.<Device>.events.json`, `notes.jsonl` and `take-in-progress.json`, every name through `TakeFiles` first.
- Status: built (M1) for the folder and the two files.

### R15. At most four devices per session

- A session uses up to 4 devices (owner, 2026-12-21). This sets the decode and disk budget (HEVC layers run about 4 to 5 Mbps each, so about 8 layers plus voices at most). The fifth device cannot be ticked and says why.
- Status: built (M1) (`LabDeviceRules.maxDevicesPerSession`).

### R16. Tasks

- One typed line per task. Blank lines are dropped, exact repeats (ignoring case) are dropped, order is kept, ids are `t1`, `t2`, ... Start and end of each task are stamped on the take clock in M2.
- Status: built (M1) for the list.

### R17. Network presets

- Four named presets: Good Wi-Fi, Slow 3G, Patchy Wi-Fi, Offline, each with download and upload rate, delay, jitter and loss (`NetworkProfileRules`). Default Good Wi-Fi. A custom profile is later.
- Status: built (M1) for the presets and the per-device starting choice.

### R18. Applying a network profile (M5)

- The host sends a profile; the agent applies it to the Wi-Fi interface only and reports what is in effect. The agent clears its rules when a session ends, when the host link is lost for 10 seconds, and at every start.
- Status: not started.

### R19. Control room placeholder

- Opening or creating a session shows a Control room screen. In M1 it is an empty state naming the session, with a back link. M2 fills it in (`ControlRoomView` is the slot).
- Status: replaced by the real control room in M2 (R24).

### R20. The fake agent

- `FakeAgent` lives inside the host and appears as one device, "This Mac (demo)", behind the same `LabAgent` seam the real agent will use. M1: it only reports status. M2: it streams this Mac's screen, camera and mic so the control room and recorder can be finished before the real agent exists. It stays afterwards as a demo and a test fixture.
- Status: built (M1) for status; streaming built (M2, R29). It can appear as up to four devices in DEBUG (R29).

### R21. The demo device is always pairable

- Fixed code 123456, shown in the Pair sheet in DEBUG builds only (checked on the release binary before shipping, as for every debug row).
- Status: built (M1).

### R22. Demo device states

- In DEBUG the Devices screen can switch the demo device between Connected, Ready and Not connected, to see each word.
- Status: built (M1).

### R23. Look and feel

- Every Lab screen follows `DESIGN.md`: system fonts, the 4-point scale, the `md` and `lg` radii, brand green from `Brand.green` (Lab's own `AccentColor`, a copy of Greenroom's value) and `Brand.text` for green words, never a hardcoded green. Rows, tiles, the field style, glass and the "what is missing" popover are Greenroom's own files, compiled in.
- A dimmed button that a person could press says what is missing (`.unavailable(because:)`), never a bare `.disabled(`.
- Status: built (M1).

### R24. Control room (M2)

- A grid of device tiles, each the tester's screen with their camera in a corner; click to focus. Per tile: tester audio level and mute, talk button, pen tools, network profile, take control. Across the top: Record, Pause, Stop, the take clock, task start and end, and a notes field that stamps each note on the take clock.
- Pen tools draw over a tile, and marks go to the agent in device-normalised (0 to 1) coordinates. A talk button sends the observer's voice to one device or all.
- The Lab target will not add a pixel-buffer entry point to `TakeLayers` (that file is shared and untouched). Lab builds a `StageLayerFrame` from each incoming pixel buffer (or wraps it) and calls the existing `TakeLayers.offer(_:mapped:)`.
- Status: built (M2). Details in R29 to R33. Untested by eye: the UI was never launched.

### R25. Valid results only (M3)

- Agents bind their sockets to the wired lab interface; the host does the same. If the wired link is missing the agent says so and the host will not start a session on that device.
- Status: not started.

### R26. LabRecorder (M2)

- Records separate tracks, not one picture: one `TakeLayers` track per device screen and per camera, `TakeVoices` with one file per tester and one for the control room (new `Speaker` cases are Lab's own, not an edit to the shared enum), the Lab event log, per-device `RecordingEvents`, and `notes.jsonl`. All share the host take clock (`PauseClock`). Disk watchdog, take marker and crash recovery work as in Greenroom.
- No overview video in Phase 1.
- Status: built (M2). `LabRecorder`; details in R30. One `TakeLayers` per device in `Take N layers/<Device>/` (TakeLayers' file names are fixed). `TakeVoices.Speaker` is a closed enum, so voices use the existing `.phoneMic(id:name:)` case: the tester is "<Device> mic", the control room is "Control room"; `voices.json` marks them `beside: true`.

### R27. Event log (M2)

- Every observer action and device signal is one stamped line in `T.lab.jsonl` (live), `T.lab.json` (final): `v`, `id`, `t` (ms into the take), `kind`, `device`, `actor`, payload. Kinds: `mark.*`, `talk.*`, `tester.speech`, `control.*`, `network.profile`, `task.*`, `note`, `device.connected`, `device.lost`.
- Status: built (M2). `LabEventRules`, `LabEventStore`, tested. `control.*` kinds are reserved and logged by the UI now; injection is M7. `tester.speech` is found after the take (R31).

### R28. The agent (M3 and later)

- Rust core, a small native capture module per OS, one binary. A system service plus a session helper per device. CLI: `labagent install, pair, status, unpair <host>, profile clear, uninstall, logs`. Video and audio go out in the existing `WifiCamWire` frame format (H.264 and Opus) so the host's `WifiCamDecoder` and `WifiMicIngest` decode them.
- Bonjour service `_greenroomlab._tcp` on the wired interface only.
- Status: not started. Order: macOS (M3, M4), shaping (M5), Windows and Linux (M6), take control (M7).

### R29. The agent connection and the fake's streams (M2)

- `LabAgentConnection` is the one path media and signals take from a device into the host (video pictures, tester audio, input events, device signals), and the one path host commands (marks, talk audio, network, control) take out. `FakeAgent` implements it now; M4's real connection implements the same protocol. `LabAgentFeed` wraps Greenroom's `WifiCamDecoder` (H.264 to pixel buffers, with the `WifiFeedRules` drop gate) and `WifiMicIngest` for the real one.
- The fake streams this Mac's screen (ScreenCaptureKit, excluding Lab's own windows, long edge up to 1920, 30 fps), camera and microphone. In DEBUG, Devices has a "Demo devices" stepper (1 to 4): each extra fake shares the same capture, so the grid can be tried with four tiles. The demo device starts muted in the monitor mix, so the room's own mic never feeds back.
- Opus: nothing in `App/` encodes it, so talk-back goes through `LabTalkEncoder`, with a PCM16 default (the wire's `pcm16` kind). An Opus encoder drops in behind the same protocol (open problem).
- Status: built (M2).

### R30. Recording a take (M2)

- Record starts a take on every connected device in the session; devices with no link are left out and the console says how many record (`LabConsoleRules.recordingNote`). Pause and Resume cut the pause out of every track (`PauseClock`, via `LabTakeClock`). Stop closes everything, then reads each tester voice for speech (R31).
- Session folder per take `Take N`: `Take N layers/<Device>/` (`screen.mp4`, `camera.mov`, `layers.json`), `Take N voices/` (`<Device> mic.m4a`, `Control room.m4a`, `voices.json`), `Take N.lab.jsonl` then `Take N.lab.json`, `Take N.<Device>.events.json` (clicks and keys, with the same privacy rules as `InputEventTracker`), `notes.jsonl` (session level; each note's `timedFrom` is the take). `Take N.mp4` is never written: it is only the name the shared file helpers take their stem from. Names come from `LabTakeFiles` (a Lab equivalent of `TakeFiles`, which it calls).
- A take marker (`TakeMarkerStore`, `Take N.mp4` in the marker's `take-in-progress.json`) exists while recording. The Mac stays awake while a take runs (`StayAwake`).
- Disk watchdog every 5 s from Lab's own folder: under 4 GB a warning, under 2 GB the take stops itself with "The take was stopped because under 2 GB of disk is left. Everything recorded so far is saved."
- Crash recovery on launch (`LabCrashRecovery`) walks only `~/Documents/Greenroom Lab/`: it finishes the event log, rebuilds each device's `layers.json` (`LayerRecovery`) and `voices.json` (`VoiceRecovery`), and clears the marker, skipping a take another running copy owns. `CrashRecovery.run` is not called: it scans Greenroom's folder and keys on `.mp4`.
- Status: built (M2). Not exercised on a real take: the app was never launched.

### R31. Control room console (M2)

- Top bar: Record, Pause or Resume, Stop (dimmed with a reason via `.unavailable(because:)`), the take clock, a task menu (start a task, end it; starting one ends the one before), "Talk to all", then notes at the bottom. A note is stamped where its first keystroke fell and written to `notes.jsonl`; notes need a running take.
- Tile: tester screen with camera in a corner, level meter and mute, hold-to-talk, pen tools (R32), network profile menu (the presets of R17; logs `network.profile`; the shaping itself is M5), take-control button (logs `control.start` and `control.end` and tells the device; injection is M7). A device that drops during a take logs `device.lost` and its tile says so.
- Tester speech: after Stop, each tester voice is read with Greenroom's `SpeechActivity` and the spans become `tester.speech` events.
- Status: built (M2).

### R32. Pen tools over a tile (M2)

- The tile uses Greenroom's own `ScreenAnnotationModel`, `AnnotationCanvasView`, `AnnotationPainter` and `AnnotationToolbarView` (`LabAnnotationCanvas` hosts them), aimed at the tile's picture rect instead of the real screen. Marks live in a fixed reference space (1000 wide, the device's aspect) and scale with the tile; they go to the device and the log in device-normalised 0 to 1 coordinates (`MarkProjection`). The toolbar's Whiteboard button is inert here (it says so); Done clears the marks.
- Logged: `mark.begin` (first point), `mark.end` (the stroke), `mark.erase` (the full set that remains, which also covers move and resize), `mark.clear`.
- Status: built (M2).

### R33. Sessions: the multi-track player (M2)

- Opening a session shows its devices, tasks and takes. Play opens the player for a take: one `AVPlayer` over a composition of the device's screen and camera layers (camera in a corner) with its tester voice and the control-room voice, with a device picker, voice toggles, a seek bar with the tester's speech lane under it, the marks replayed over the picture (`LabMarkRules.replay`), and the event and note timeline beside it (click a line to seek). It reads files through `LabTakeLoader` (`TakeLayerManifest`, `LayerStore.readFinal`).
- Greenroom's editor playback (`TakeComposer`) is not reused: it is tied to one `layers.json` and a layout timeline.
- Status: built (M2). Not played back by eye or ear.

## M0: what was delivered

- `Lab/project.yml` with the shared-file list (about 120 `App/` files, grouped by area), `GreenroomLab` and `GreenroomLabTests` targets, no packages.
- Lab compiles the plan's "What moves" files (TakeLayers, TakeVoices, LayerRules with `LayerEncoderRules`, VoiceRules, RecordingSafety, PauseClock, FirstFrameRules, TakeFiles, TakeFolder, TakeLayerManifest, SessionFolders, SessionFolderRules, SessionMetadata, StorageEstimateRules, CrashRecovery and its rules, ChatLogRules, RecordingEvents, InputEventTracker, ScreenAnnotation and its controller, AnnotationToolbar, MicrophoneTap, MicRules, SoundCheckRules, AudioMixer, the `WifiCam` wire, decoder, mic ingest (with `OpusPacketDecoder`), `PhoneAudioAligner` (in `PhoneMicRules`), identity and device rules, `ScreenroomNote` and `ScreenroomNotesFile`) plus the small value types and rules they name.
- Three shims in `Lab/App/Shims/`: `Brand` (the real one is in `GreenroomApp.swift`), `SecretStore` (the real one is in `App/Zoom`; Lab's keeps its item under Lab's Keychain service), `MeetingAudioClock` (in `App/Zoom/MeetingAudioRules.swift`, named by `SharedSoundRules`).
- `Lab/scripts/check.sh`.

## M1: what was delivered

- App shell: `Lab/App/` (entry, sidebar with Devices and Sessions, control room placeholder).
- Pure rules with tests (`Lab/Tests/`): `LabPairingRules`, `LabDeviceRules`, `NetworkProfileRules`, `LabSessionRules`, plus the two small stores.
- `LabDeviceHub` (the one place that knows every agent; M2 grows it into the real device hub), `LabModel`, `FakeAgent`.

## M2: what was delivered

- R24, R26, R27 and R29 to R33 above. New pure rules with tests: `LabEventRules`, `LabEventStore`, `LabTakeFiles`, `LabMarkRules`, `LabConsoleRules`, `LabClock`, `LabSpeechRules` (and the recovery rules), `LabTimelineRules`, `LabTakeLoader`.
- Shared files added to Lab's build: `StayAwake`, `StayAwakeRules`, `SpeechActivity`, `ScreenroomSpeechMetrics`. One more shim: `SessionPhase` (the real one pulls in Zoom-side types; the stay-awake rule reads only two flags).

## M2 concerns: shared code that hardcodes Greenroom's identity

How M2 routed around each (the list below was the M1 warning):

- Recordings folder, free space and used space: Lab reads its own folder (`LabIdentity`) and free bytes through the volume resource key. `SessionFolders.recordingsDirectory` and `recordingsFreeBytes` are never called.
- Crash recovery: `LabCrashRecovery` (R30). `CrashRecovery.run` and `TakeFolder` scanning are not called.
- `WifiCamIdentity`'s certificate path is untouched by M2 (it arrives with real pairing, M3).

The M1 notes, for reference:

None of this is edited or called in M1. M2 must route around it (a Lab-side wrapper that passes Lab's paths) or ask the owner before touching a shared file.

- `SessionFolders.recordingsDirectory` and `recordingsFreeBytes`/`recordingsUsedBytes` use `~/Documents/Greenroom`. `SessionMetadata.recordUpload`, `recordLink`, `setName` compare against that folder.
- `WifiCamIdentity` stores its certificate in `~/Library/Application Support/Greenroom/` (the key password goes through the shim, so it is already Lab's). Lab's host identity for mutual TLS should be its own file under Lab's support folder.
- `CrashRecovery`, `TakeFolder` and other shared pieces that scan "the recordings folder" take it from `SessionFolders.recordingsDirectory`; check each before use, and pass Lab's folder explicitly where a parameter exists.
- Shared code logs under the subsystem `com.sibhimanyu.greenroom` and reads some `UserDefaults.standard` keys; in Lab that is Lab's own domain, which is correct, but keys Greenroom sets will simply be absent.
- `WifiDeviceBook` is one-live-device by design (R6): do not drive Lab's hub through it.
