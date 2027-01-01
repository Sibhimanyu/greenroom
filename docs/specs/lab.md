# Greenroom Lab: a UX-testing sibling of Greenroom (Phase 1)

Plan: the Phase 1 plan pasted 2026-12-21 (host app, agent, local pairing and recording). Decisions made by the owner the same day override that plan; they are R1 to R5 below. Milestones M0 and M1 are built; the rest is specified here so M2 onward slot in.

## Terms

**Lab** is the host app on the observer's Mac. **Agent** (`grlab`) runs on each tester device. **Device** is a tester computer with an agent. **Session** is one lab study: its devices and the takes recorded in it. **Take** is one recording inside a session (the same word as in Greenroom). **Machine** is what the app calls a paired device. **Control room** was the live screen of a session; it is now the Machines grid and the machine windows.

The host app's structure is described in [lab-machines.md](lab-machines.md). Where an older requirement below talks about a sidebar, a Devices screen, a New Session sheet or a control room page, lab-machines.md wins.

## Hard rules

### R1. Greenroom is not touched

- Phase 1 changes nothing under `App/`, `Tests/`, `server/`, the root `project.yml`, `Greenroom.xcodeproj`, `scripts/check.sh`, `scripts/release.sh` or `docs/appcast.xml`. Greenroom builds and behaves as before.
- The only shared files edited are `AGENTS.md` (one codemap row) and `.gitignore` (the generated Lab project).
- Status: built (M0/M1).

### R2. No GreenroomCore package: Lab compiles Greenroom's files in place

**Replaced 2026-12-30:** Greenroom Rooms became the main Greenroom app, so Lab now keeps its own copies in `Lab/Shared/` and builds from `Lab/` alone. The text below is the original decision.

- There is no Swift package and no file moves. `Lab/project.yml` lists the `App/` files Lab shares by path (`../App/...`), grouped by area, the way `GreenroomTests` lists them. There is one copy of the recorder code.
- Lab has its own XcodeGen project: `Lab/project.yml` generates `Lab/GreenroomLab.xcodeproj` (gitignored, like `Greenroom.xcodeproj`). Targets `GreenroomLab` (macOS 14, `com.sibhimanyu.greenroom.lab`, team `R5H6Z6H9Y7`) and `GreenroomLabTests`.
- `Lab/scripts/check.sh` generates, builds and tests Lab.
- A shared file is never edited for Lab. When one names a Greenroom type Lab must not link, Lab adds a small shim in `Lab/App/Shims/` with a comment saying why (`Brand`, `SecretStore`, `MeetingAudioClock`).
- Status: built (M0).

### R3. What Lab never links

- Not linked: ZoomSDK, WebRTC, Sparkle, Heresay. Not compiled: `App/Zoom`, `App/Presentation`, `App/Questions`, `App/Cues`, `CoordinatorController`, `GreenroomApp`, `SessionRecorder`.
- Status: built (M0): the Lab project declares no packages and none of those files.

### R4. Separate identity on disk

- Bundle id `com.sibhimanyu.greenroom.lab` (so its own UserDefaults domain), Keychain services starting `com.sibhimanyu.greenroom.lab`, settings, trust and the host identity in `~/Library/Application Support/Greenroom Lab/`, sessions in `~/Documents/Greenroom Lab/`. Its network ports never overlap the phone camera's 8742 and 8743.
- `LabIdentity` holds these names.
- Shared code that hardcodes Greenroom's identity is not edited and not called in M1; see "M2 concerns".
- Trust (`lab-trust.json`) and the host certificate's password (`lab-host.pass`) are 0600 files in that folder, not Keychain items: a legacy Keychain item's access is tied to the exact app build. Items saved in the Keychain earlier are read without a prompt and copied over.
- Status: built (M1) for the names, folders and the Keychain shim.

### R5. Releases stay separate

- `scripts/release.sh` and `docs/appcast.xml` ship Greenroom only. Lab gets its own release script and feed when it ships.
- Status: not started (after Phase 1).

## Phase 1 requirements

### R6. Paired machines (was the Devices screen)

- The Machines grid shows one card per paired machine, with a one-word state (lab-machines.md, "The Machines grid").
- Each card has a ⋯ menu and a right-click menu with Remove (under Agent), with a confirmation (wording from `WifiDeviceRules`). Remove forgets the device here.
- Menus and cards inside Lab's windows are Lab's own white cards, never macOS menus or popovers (the menu bar, text fields' own menus and system file panels stay macOS's). One is open at a time; a press outside only closes it; arrows, Return, Escape and a first letter work; while one is open nothing typed, clicked or scrolled reaches a tester's computer.
- The ⋯ menu of a machine that is not connected says so once at the top and lists only what works then (Open, Stop Recording, Wake, rename, room, agent, Remove). For a connected machine a row that cannot run says why under its title.
- Lab does not use `WifiDeviceBook`: that is a one-live-socket machine for phones, and Lab holds several live devices at once.
- Status: built (`LabMachinesView`, `LabMachineRules`). The M1 Devices screen is gone.

### R7. Paired devices persist

- `devices.json` in Lab's support folder holds id, name, kind and pairing time. Pairing the same device twice adds nothing.
- Status: built (M1) (`LabDeviceStore`).

### R8. A device reports its status

- An agent reports: found on the network, link open, system name.
- Status: built (M1) for the report (`LabAgentStatus`). (The wired-interface part was removed with R25: the lab is on the normal Wi-Fi.)

### R9. Pair a device: click Pair, read the code off the tester's screen

- Agents announce themselves with Bonjour. **+ Add machine** lists found-but-unpaired machines, each with a **Pair** button, and the Machines grid shows a "ready to pair" banner. With nothing paired, the grid shows the setup steps.
- Pressing Pair opens a sheet and asks the agent for a code (`pair.request`, R41). The code appears **on the tester's screen**, never on the host. The sheet says "Type the code shown on <device>'s screen" and takes 6 digits (digits only, at most six, "123 456" or "123-456" accepted; Pair is dimmed with a reason until six digits are typed). Cancel (button, Esc, closing the sheet) withdraws the request and the card goes away.
- If the device cannot show a code (`no_display`: no helper connected, nobody signed in) the sheet says to run `sudo grlab pair` on the device and type that code instead. `busy` and `rate_limited` have their own words.
- Status: built (`LabPairingRules`, `LabPairSheet`, `LabPairRequestClient`). Real pairing: R11, R35, R41.

### R10. The pairing window

- The agent's window lasts 5 minutes; three wrong codes close it; a closed or expired window says so and the person presses Pair again for a new code.
- Status: built. Enforced by the agent (`PairingWindow`); the sheet follows the agent's own `tries_left` (R35).

### R11. Real pairing (M3)

- Both sides run SPAKE2 keyed by the code, then swap and confirm long-term certificate fingerprints; a wrong code reveals nothing. The host stores the agent's fingerprint in its trust store (a file in Lab's support folder, R4), the agent in a root-only file. Transport is mutual TLS 1.3 with pinned self-signed certificates; that pinning, not a private network, is what protects traffic on a shared Wi-Fi.
- Status: built. Agent side M3a/M3b; host side M4 (R35): `LabPairingClient` through the Rust library linked as `liblabpairing.a`.

### R12. Sessions screen

- Lists the session folders found under `~/Documents/Greenroom Lab/`, newest first, each with date and device count. A folder without `lab-session.json` is not listed. Empty state when there are none.
- Status: built (M1) (`LabSessionStore.list`, `LabSessionsView`). It is the Sessions tab.

### R13. Session setup (replaced 2026-12-22)

- There is no New Session sheet. The first Record makes the session: a default name, the recorded machines, and each machine's name as its tester label. Record the camera is in Settings; gaze is calibrated per machine (R44).
- Status: built (`LabControlRoomModel.record`, `LabSettingsView`).

### R14. The session folder

- The first Record makes `~/Documents/Greenroom Lab/<Name> - <date>/` (a repeat gets "(2)"), holding `session.json` (shared `SessionMetadata`, title and `kind` "lab") and `lab-session.json` (devices).
- Lab's own fields live in `lab-session.json` and not in `session.json` because shared code rewrites `session.json` as `SessionMetadata` and would drop unknown fields.
- Later takes add `T layers/`, `T voices/`, `T.lab.jsonl`, `T.<Device>.events.json`, `notes.jsonl` and `take-in-progress.json`, every name through `TakeFiles` first.
- Status: built (M1) for the folder and the two files.

### R15. At most four machines per recording

- A recording takes up to 4 machines (owner, 2026-12-21). This sets the decode and disk budget (HEVC layers run about 4 to 5 Mbps each, so about 8 layers plus voices at most). Record all is faded, and says why, when more are connected. More can be paired.
- Status: built (M1) (`LabDeviceRules.maxDevicesPerSession`).

### R16. Tasks (removed 2026-12-22, back in a new form 2026-12-31: lab-web.md LW9)

- Lab has no tasks anywhere: not in the app, the log or the player. A `lab-session.json` with a `tasks` list still opens (the list is ignored), and a take whose log holds `task.*` lines still opens (those lines are left out).

### R19. Control room placeholder

- Opening or creating a session shows a Control room screen. In M1 it is an empty state naming the session, with a back link. M2 fills it in (`ControlRoomView` is the slot).
- Status: replaced by the control room in M2 (R24), then by machine windows (lab-machines.md).

### R23. Look and feel

- Every Lab screen follows the Greenroom Rooms design system (`DESIGN.md`, "Greenroom Rooms") through Lab's own kit in `Lab/App/Style/`: Mona Sans, pill controls, sand cards, deep green actions, lime as a fill only, light only except full screen and the area around a tester's screen. Lab keeps its own layouts, commands and wording. Colours come from `LabTokens`, never a hex in a view.
- A dimmed button that a person could press says what is missing (`.unavailable(because:)`), never a bare `.disabled(`.
- Status: built (M1).

### R24. Control room (M2)

- Superseded by lab-machines.md: a grid of machine cards, and one window per machine with View / Control, talk, listen, draw and Record. Notes are a field in the main window while anything records, and in a machine's inspector.
- Pen tools draw over a tile, and marks go to the agent in device-normalised (0 to 1) coordinates. A talk button sends the observer's voice to one device or all.
- The Lab target will not add a pixel-buffer entry point to `TakeLayers` (that file is shared and untouched). Lab builds a `StageLayerFrame` from each incoming pixel buffer (or wraps it) and calls the existing `TakeLayers.offer(_:mapped:)`.
- Status: built (M2). Details in R29 to R33. Untested by eye: the UI was never launched.

### R26. LabRecorder (M2)

- Records separate tracks, not one picture: one `TakeLayers` track per device screen and per camera, `TakeVoices` with one file per tester and one for the control room (new `Speaker` cases are Lab's own, not an edit to the shared enum), the Lab event log, per-device `RecordingEvents`, and `notes.jsonl`. All share the host take clock (`PauseClock`). Disk watchdog, take marker and crash recovery work as in Greenroom.
- What each tester's Mac plays is its own stereo track, "<Device> sound" (agents with `system_audio`), never containing the control room's talk-back; the control room's voice stays the "Control room" track.
- No overview video in Phase 1.
- Status: built (M2). `LabRecorder`; details in R30. One `TakeLayers` per device in `Take N layers/<Device>/` (TakeLayers' file names are fixed). `TakeVoices.Speaker` is a closed enum, so voices use the existing `.phoneMic(id:name:)` case: the tester is "<Device> mic", the control room is "Control room"; `voices.json` marks them `beside: true`.

### R27. Event log (M2)

- Every observer action and device signal is one stamped line in `T.lab.jsonl` (live), `T.lab.json` (final): `v`, `id`, `t` (ms into the take), `kind`, `device`, `actor`, payload (`talk.*`: `target` is a device id or "all"; a talk to several machines also lists their ids in `targets`, and a line without the list means what `target` says). Kinds: `mark.*`, `talk.*`, `tester.speech`, `control.*`, `network.profile`, `device.volume`, `device.brightness`, `note`, `device.connected`, `device.lost`, `capture.stopped`, `capture.resumed`, `network.restored`.
- Status: built (M2). `LabEventRules`, `LabEventStore`, tested. `control.*` kinds are reserved and logged by the UI now; injection is M7. `tester.speech` is found after the take (R31).

### R28. The agent (M3 and later)

- Rust core, a small native capture module per OS, one binary. A system service plus a session helper per device. CLI: `grlab install, pair, status, unpair <host>, uninstall, logs`. Video and audio go out in the existing `WifiCamWire` frame format (H.264 and Opus) so the host's `WifiCamDecoder` and `WifiMicIngest` decode them.
- Bonjour service `_greenroomlab._tcp` on the normal network. The lab has no separate Ethernet: host and agents share the Wi-Fi, so video shares it with the app under test and bandwidth results reflect a shared network.
- Status: macOS agent and session helper built (M3a, M3b); host side built (M4, M5, M7 host side: R34 to R40). Not started: Windows and Linux (M6), and agent-side take control for them. Never run as the installed LaunchDaemon on a real lab Mac (see docs/lab-setup.md, "Verified and not").

### R29. The agent connection and the fake's streams (M2)

- `LabAgentConnection` is the one path media and signals take from a device into the host (video pictures, tester audio, input events, device signals), and the one path host commands (marks, talk audio, network, control) take out. `FakeAgent` implements it now; M4's real connection implements the same protocol. `LabAgentFeed` wraps Greenroom's `WifiCamDecoder` (H.264 to pixel buffers, with the `WifiFeedRules` drop gate) and `WifiMicIngest` for the real one.
- (Removed: the in-app demo device. This Mac's capture code lives in the real agent and helper.) The old fake streamed this Mac's screen (ScreenCaptureKit, excluding Lab's own windows, long edge up to 1920, 30 fps), camera and microphone.
- Opus: nothing in `App/` encodes it, so talk-back goes through `LabTalkEncoder`; since M4 the implementation is `LabOpusTalkEncoder`, which compiles in the session helper's own `OpusEncoder`/`OpusBlocker` (the PCM16 encoder is gone).
- Status: built (M2); the real connection is `LabRealAgent` (M4, R36).

### R30. Recording a take (M2)

- Record starts a take on the chosen machines that are connected (one, a selection, or Record all; 4 at most). A machine joins a recording only at its start. Pause and Resume cut the pause out of every track (`PauseClock`, via `LabTakeClock`). Stop closes everything, then reads each tester voice for speech (R31).
- Session folder per take `Take N`: `Take N layers/<Device>/` (`screen.mp4`, `camera.mov`, `layers.json`), `Take N voices/` (`<Device> mic.m4a`, `Control room.m4a`, `voices.json`), `Take N.lab.jsonl` then `Take N.lab.json`, `Take N.<Device>.events.json` (clicks and keys, with the same privacy rules as `InputEventTracker`), `notes.jsonl` (session level; each note's `timedFrom` is the take). `Take N.mp4` is never written: it is only the name the shared file helpers take their stem from. Names come from `LabTakeFiles` (a Lab equivalent of `TakeFiles`, which it calls).
- A take marker (`TakeMarkerStore`, `Take N.mp4` in the marker's `take-in-progress.json`) exists while recording. The Mac stays awake while a take runs (`StayAwake`).
- Disk watchdog every 5 s from Lab's own folder: under 4 GB a warning, under 2 GB the take stops itself with "The take was stopped because under 2 GB of disk is left. Everything recorded so far is saved."
- Crash recovery on launch (`LabCrashRecovery`) walks only `~/Documents/Greenroom Lab/`: it finishes the event log, rebuilds each device's `layers.json` (`LayerRecovery`) and `voices.json` (`VoiceRecovery`), and clears the marker, skipping a take another running copy owns. `CrashRecovery.run` is not called: it scans Greenroom's folder and keys on `.mp4`.
- Status: built (M2). Not exercised on a real take: the app was never launched.

### R31. Control room console (M2)

- Top bar: Record all, or the take clock with Pause or Resume and Stop while recording (dimmed with a reason via `.unavailable(because:)`). A note is stamped where its first keystroke fell and written to `notes.jsonl`; notes need a running take.
- Machine window: tester screen with camera in a corner, listen, hold-to-talk, pen tools (R32) and the View / Control switch (logs `control.start` and `control.end` and tells the device; injection is M7). A device that drops during a take logs `device.lost` and its window says so.
- Tester speech: after Stop, each tester voice is read with Greenroom's `SpeechActivity` and the spans become `tester.speech` events.
- Status: built (M2).

### R32. Pen tools over a tile (M2)

- The tile uses Greenroom's own `ScreenAnnotationModel`, `AnnotationCanvasView`, `AnnotationPainter` and `AnnotationToolbarView` (`LabAnnotationCanvas` hosts them), aimed at the tile's picture rect instead of the real screen. Marks live in a fixed reference space (1000 wide, the device's aspect) and scale with the tile; they go to the device and the log in device-normalised 0 to 1 coordinates (`MarkProjection`). The toolbar's Whiteboard button is inert here (it says so); Done clears the marks.
- Logged: `mark.begin` (first point), `mark.end` (the stroke), `mark.erase` (the full set that remains, which also covers move and resize), `mark.clear`.
- Status: built (M2).

### R33. Sessions: the multi-track player (M2)

- Opening a session shows its devices and takes. Play opens the player for a take: one `AVPlayer` over a composition of the device's screen and camera layers (camera in a corner) with its tester voice and the control-room voice, with a device picker, voice toggles, a seek bar with the tester's speech lane under it, the marks replayed over the picture (`LabMarkRules.replay`), and the event and note timeline beside it (click a line to seek). It reads files through `LabTakeLoader` (`TakeLayerManifest`, `LayerStore.readFinal`).
- Greenroom's editor playback (`TakeComposer`) is not reused: it is tied to one `layers.json` and a layout timeline.
- Status: built (M2). Not played back by eye or ear.

### R34. Finding agents: Bonjour (M4)

- `LabDiscovery` browses `_greenroomlab._tcp` with `NWBrowser` on the normal network; a result carries the TXT `id`, `name`, `v` (`LabDiscoveryRules.parse`). There is no interface to choose and no setting.
- Status: built. Rules tested; `NWBrowser` itself not run against a real Bonjour advert (the loopback test uses a fixed address).

### R35. Host identity, trust store, pairing (M4)

- The host's own P-256 self-signed identity (`LabHostIdentity`; the pattern of `WifiCamIdentity`, with Lab's folder) and a trust store (`LabTrustStore`), both files in Lab's support folder: `lab-host.p12` with its password in `lab-host.pass`, and `lab-trust.json`. A new identity is made only when there is no `.p12`; one that no password opens is renamed to `lab-host.p12.broken-<seconds>` first. Fingerprints are SHA-256 of the DER certificate, lowercase hex. Both sides pin: the host's TLS verify block accepts only the stored fingerprint; the agent serves only paired hosts on everything but the `pair` stream (its TLS handshake admits any certificate so a host can ask for a code).
- Pairing is PROTOCOL.md section 5 through the Rust library (`LabPairingSession`): the agent's claimed fingerprint must equal the one seen in TLS; both MACs cover both fingerprints. The Pair button is on the device's own row in Add machine (so a try is never spent on the wrong device); the person types the code shown on that device's screen and sees the agent's own `tries_left`; three wrong codes close the window and the sheet says so. Failures have words: not reachable, window closed, wrong code (N left), not trusted (a different key), timed out.
- Status: built (M4). Tested: fingerprint and trust rules, a wrong code then the right code against a real `grlab` (loopback test).

### R36. The real connection (M4)

- `LabRealAgent` implements `LabAgentConnection` and `LabAgent`: a mutual-TLS 1.3 control connection with PROTOCOL.md framing, `hello`, a clock ping every second (`LabOffsetEstimator`: minimum RTT of the last 16, offset creep capped at 200 ppm, re-anchor on a step over 50 ms), session start and stop, and one connection per stream (screen, camera, mic in; talk out). The agent's stamps become host take-clock seconds before they reach the sink, so `LabRecorder` records real streams exactly like the fake's.
- Rules: a dropped link retries with backoff 0.5 s doubling to 5 s and, if the agent still holds our session, picks it up; a stale session is stopped; `not_paired` or a different key is fatal and not retried (the tile says "remove it and pair again"). `device.connected` and `device.lost` become events and tile problems ("Screen Recording is off for Greenroom Lab on ...").
- Status: built (M4). Tested: clock, framing, message encode/decode (including the helper fixture), the end-to-end loopback test. Not tested: a real network drop, reconnect timing on a real link, sleeping hosts.

### R37. Talk-back as Opus and marks on the wire (M4)

- Talk-back: the control room's voice is encoded by `LabOpusTalkEncoder` (20 ms, 48 kHz, mono) and sent on the `talk` stream stamped in host microseconds. Marks: the tile's strokes are diffed into `mark.begin/points/end/erase/clear` in 0 to 1 device coordinates (`LabMarkWire`, ids `m1...`, at most 1000 points a message, the eraser and its trail never streamed), and re-sent in full after a reconnect.
- Status: built (M4). Tested: the mark diff, the Opus path against the helper's speaker (decoded 960 samples). Not heard by ear.

### R39. Take control (M7 host side)

- **Control** (the window's View / Control switch, or a card's Control) asks the agent (`control.start`), waits for `control.started` or `control.denied` (the sentence says why). A click on the screen then captures the keyboard and pointer, and the mouse (move throttled to 60 Hz, clicks, scroll) and keys go to the tester as `control.*`, mapped to 0 to 1 device coordinates (`LabControlInputRules`). Every key goes there, Esc and ⌘ chords included, except ⌃⌘F. Press and release ⌃⌥, or click outside the screen, to get the keyboard back; switching to View or closing the window ends control. The screen has a green border while captured. Keys macOS keeps are in **Send keys**, with **Type text…**. `control.start`, `control.click` and `control.end` are logged.
- Status: built. Tested: coordinate and key mapping, the click injected on the device in the loopback test (selftest injector). Not tested: real CGEvent injection (needs Accessibility on a lab Mac), the capture view by hand.

### R40. Linking the pairing library (M4)

- `Lab/Agent/target/universal/liblabpairing.a` (built by `Lab/Agent/pairing-ffi/build-universal.sh`) is linked into `GreenroomLab` through `Lab/App/LabBridging-Header.h`; `Lab/scripts/check.sh` builds it, the debug `grlab` and the session helper when they are missing or stale. Greenroom's build is unaffected.
- Status: built.

## M0: what was delivered

- `Lab/project.yml` with the shared-file list (about 120 `App/` files, grouped by area), `GreenroomLab` and `GreenroomLabTests` targets, no packages.
- Lab compiles the plan's "What moves" files (TakeLayers, TakeVoices, LayerRules with `LayerEncoderRules`, VoiceRules, RecordingSafety, PauseClock, FirstFrameRules, TakeFiles, TakeFolder, TakeLayerManifest, SessionFolders, SessionFolderRules, SessionMetadata, StorageEstimateRules, CrashRecovery and its rules, ChatLogRules, RecordingEvents, InputEventTracker, ScreenAnnotation and its controller, AnnotationToolbar, MicrophoneTap, MicRules, SoundCheckRules, AudioMixer, the `WifiCam` wire, decoder, mic ingest (with `OpusPacketDecoder`), `PhoneAudioAligner` (in `PhoneMicRules`), identity and device rules, `ScreenroomNote` and `ScreenroomNotesFile`) plus the small value types and rules they name.
- Three shims in `Lab/App/Shims/`: `Brand` (the real one is in `GreenroomApp.swift`), `SecretStore` (the real one is in `App/Zoom`; Lab's keeps its item under Lab's Keychain service), `MeetingAudioClock` (in `App/Zoom/MeetingAudioRules.swift`, named by `SharedSoundRules`).
- `Lab/scripts/check.sh`.

### R42. The pointer sidecar

- The helper logs every click, key, scroll and pointer move in 0 to 1 display coordinates (moves throttled by `MoveThrottle`). The host used to drop moves and scrolls; now `LabRealAgent` forwards moves (and the click's button) to the recorder, which keeps, per device, at most 10 positions a second on the take clock (`LabPointerRules.shouldKeep`: 100 ms apart) and every click with its button, in `Take N.<Device>.pointer.json`: parallel arrays `t` (ms), `x`, `y`, and `clicks {t, x, y, button}`, four decimals. While the take runs the same data is appended to `Take N.<Device>.pointer.jsonl` (flushed every 5 s with the other sidecars); Stop writes the final file and removes the `.jsonl`; `LabCrashRecovery` finishes one a crash left (`finishPointer`). Names come from `LabTakeFiles`. `Take N.<Device>.events.json` (`RecordingEvents`, clicks and keys) is unchanged. Scrolls are still not kept.
- Status: built. Tested: sampling rule, file round trip, torn last line, the store, recovery rule, and in the loopback test a move from the real helper (selftest) reaching the host and through the sampler into the store. Not tested: a real tester's pointer.

### R43. Heatmaps in the player

- Sessions → player: a **Heatmap** control under the transport and the same choice in the Heatmaps tab, for the device picked at the top: **Off**, **Live** (builds up to the playhead) or **Whole take**, of **Clicks**, **Pointer** or **Gaze** (R44, Experimental). It is drawn over the video, in the rect the picture is shown in. The pointer map also marks the clicks, live and in the player alike. An empty map says why ("No clicks or pointer data in this take. Input Monitoring was off on <machine>."), never a blank. The take records `input.state` (on or off) per machine at the start. **Export PNG...** saves the map over a still with a caption line ("Take 2 · Pixel · Clicks heatmap") and the file name `Take 2 Pixel Clicks heatmap.png`.
- Maths (`LabHeatmapRules`): points binned into a 64-column grid (rows follow the screen's aspect, 36 for 16:9), a Gaussian blur (clicks sigma 1.6 cells, pointer 2.0, gaze 3.0), divided by the biggest cell. Clicks weigh 1 each; pointer and gaze positions weigh the time until the next sample, at most 2 s each so an idle pointer does not drown the map, clipped to the range. The click map also draws a small dot at every click (white with an ink outline). A take from before R42 still gets a click map from `events.json` (no button).
- Colour: DESIGN.md defines no data or heatmap ramp, and green means "stays on this Mac" and amber "leaves it", so neither is used. The ramp runs transparent, violet `#5B2A86`, rose `#D6457A`, coral `#FF8C5A`, cream `#FFE2B2`, with alpha rising to 0.9, over a 28% dark veil on the still so a bright screen does not wash it out. **Open drift for DESIGN.md (not edited here):** add a sequential data ramp (this one, or another the owner picks) and say the heatmap is the one place a non-brand hue is a fill.
- Status: built. Tested: ranges, binning, blur, normalising, dwell weights and range clipping, the ramp's shape, export names and captions. Not seen by eye: the player was not launched.

### R44. Gaze heatmap from the webcam (EXPERIMENTAL)

- Everything about gaze is labelled **Experimental**: a tag next to the Gaze option and over the picture, "Experimental" in the control room toggle, in the exported file's name (`Take 2 Pixel Gaze (Experimental) heatmap.png`) and caption, in `gaze.json` (`"experimental": true`) and here. It runs on this Mac only: no cloud. Vision, AVFoundation and Core ML; the gaze models are files the person installs.
- One-click calibration, take or no take: the eye button in the machine window's toolbar, **Calibrate Gaze** in a card's ⋯ menu, or **Calibrate gaze** in the selection bar (each selected machine). The machine keeps a full session with the camera while its gaze is on (`LabStreamRules`); when the camera has not been allowed the window says "Waiting for camera permission on <name>" (agent 0.1.5 asks on the tester's Mac). The host then sends `gaze.calibrate {calibration_id, points (nine), dwell_ms 1500}` (PROTOCOL.md 6.9); the helper shows its intro card and the dots and answers `gaze.calibrated` with each dot's times. `LabLiveGaze` keeps the camera frames meanwhile and fits the model; the observer reads "Calibrating gaze… 4 of 9", then "Gaze ready: good (7% or less of the screen's width), fair (15% or less) or rough", with Recalibrate. After that the estimate runs live on this Mac (10 frames a second), for the live heatmap, an optional gaze dot, and every take of that machine. The card says "Gaze ready", or "Recalibrate" when the camera has sent nothing for 5 s or no face for 10 s. A take logs `gaze.calibration.start`, `.done` (the quality) and `.failed` (why), and the dots when they show during it. The calibration lasts until gaze is turned off or Lab quits.
- Method (`LabGazeGeometry`, `LabGazeFit`, `LabGazeCalibration`): Vision's face landmarks, from which the outermost left and right points of each eye outline and of the nose region; the head's pose from those six points and a six-point face model (our own, from published average face measurements); the standard gaze data normalisation (a virtual camera 600 mm from the face, focal length 960 px, the head's roll taken out) drawn as a 224 px crop; UniGaze's two gaze angles; where that ray meets the screen plane (camera at the middle of the top edge, focal length 600 px on a 640 px wide picture); then a per-person kernel ridge fit (linear plus RBF, gamma 0.03/2, lambda 0.03) from those two numbers to the screen, on the frames inside each dot's window after its first 400 ms. The settings were chosen on the benchmark's development people.
- Live (`LabLiveGaze`): UniGaze **B16** on the Neural Engine, at most about 10 pictures a second per machine, on its own queue; while one is read only the newest one waiting is kept. Positions are filtered by a backward-looking fixation filter.
- After a take (`LabGazeQueue`, `LabGazeAnalyzer`): UniGaze **H14** reads the whole camera file, calibrated on the frames the calibration kept in memory (so the take need not include the dots), filtered by the fixation filter (threshold 0.08 of width plus height), and replaces the live file. It runs in the background after saving, one machine at a time, shows "Reading gaze… 42%" with **Cancel** on the Heatmaps tab, waits while anything records, and writes the file only when complete. Quitting just stops it; the live file stays. About 3 minutes for 10 minutes of one machine (H14 about 21 ms a picture on an M5 Pro GPU, 50 ms on the Neural Engine; about 2.5 GB resident while it runs).
- The error shown is **leave one dot out**: each dot in turn is left out of the fit and predicted; the mean over the dots, in percent of the screen's width. It needs 5 dots. Gaze ready is good (7% or less), fair (15% or less) or rough.
- The camera's delay: from the calibration itself, delays of 0 to 600 ms are tried and one is used only when it lowers the leave-one-dot-out error by at least a tenth and 0.3 points; it is taken out of the take's times. It is a rough figure (the skipped 400 ms already hides small delays, so it tends to read low), and most takes use none.
- No estimate only for: no face, both eyes closed, a head pose that does not fit the landmarks, or a guess more than half a screen off the screen.
- Core ML can raise an Objective-C exception rather than return an error (seen once, on a nearly full disk). `LabCoreMLGuard` turns it into an error, so the basic method or the live file stands instead of Lab quitting.
- **The models and their licence.** UniGaze's weights (B16 and H14) are **non-commercial** (ModelGo Attribution-NonCommercial-ResponsibleAI 2.0, trained on research-only datasets). They are never committed, never in the app bundle or a release, never uploaded. The app loads `UniGazeB16` and `UniGazeH14` (`.mlpackage` or `.mlmodelc`) from `~/Library/Application Support/Greenroom Lab/Models/`, compiling a package once into `Compiled/` there; `GREENROOM_LAB_MODELS_DIR` points elsewhere for tests. `Lab/scripts/install-gaze-models.sh <folder>` puts them there. Shipping them in a commercial product needs the authors' permission.
- Without the models, or when one will not load: the **basic method** (10 features: each pupil's place in its eye outline, head yaw, pitch and roll from `VNDetectFaceRectanglesRequest`, the face box; a ridge fit), with the same leave-one-dot-out error. It is many centimetres out.
- `Take N.<Device>.gaze.json` holds `t`, `x`, `y`, `c`, the calibration (`errorPercent` and `honestErrorPercent`, the same leave-one-dot-out figure, and the frames used), and optionally `method` (`unigaze-h14`, `unigaze-b16`, `vision-features`), `model`, `delayMs`, `delayGain`. Files without these still open, and their error is said to have been measured on the calibration dots themselves. No calibration or no camera layer: no estimate.
- Maps that move (`LabHeatLiveRules`, `LabHeatOverlay`): in the player's Live mode, "So far" or "Last 5 / 10 / 30 s"; the Heatmap menu on a live machine's picture draws this recording's, or the last five minutes' when nothing records. A paused take leaves events out of both. A machine whose clicks cannot be read (Input Monitoring) says so over its picture with **Ask on <machine>** (heatmap on, or recording) and beside the record controls. Seen only by the observer; turning it on is not logged.
- Heatmap: the Gaze option uses `LabHeatmapRules` like the pointer (dwell-weighted, wider blur) and shows "Gaze error about N% of the screen's width, checked on calibration dots left out of the fit.", with a warning when the take was not calibrated, nothing was estimated, or the error is over 15%. The basic method is named there.
- What to expect, measured against a Tobii tracker on 12 people who had no part in choosing settings (EOTT recordings, 640×480 webcams): median error about 1.5 cm after a take and 1.8 cm live (the Swift code on 8 of the 12, 5 laptop and 3 PC), against about 10 cm for the old method on all 12. The error Lab shows is checked at calibration time and runs low: the error later in a session was about twice it. Worse with strong head movement, glasses glare, a dim room or a camera that is blocked or off-axis. It tells you which block of a screen drew the eye, not which word. It is a research aid, not a measurement; do not report a gaze map without its error. A hardware eye tracker (Tobii or similar) would write the same `gaze.json` shape.
- Status: built, experimental. Tested: the pose, crop, ray, fit, leave-one-dot-out, delay and filters on made-up data; old and new files; the fallback; the background queue; the live watcher; and the Swift port against the benchmark's recordings. Not tested: a real tester's Mac and camera, the dots on a real screen, the progress line by eye.

## M1: what was delivered

- App shell: `Lab/App/` (entry, sidebar with Devices and Sessions, control room placeholder).
- Pure rules with tests (`Lab/Tests/`): `LabPairingRules`, `LabDeviceRules`, `LabSessionRules`, plus the two small stores.
- `LabDeviceHub` (the one place that knows every agent; M2 grows it into the real device hub), `LabModel`, `FakeAgent`.

## M2: what was delivered

- R24, R26, R27 and R29 to R33 above. New pure rules with tests: `LabEventRules`, `LabEventStore`, `LabTakeFiles`, `LabMarkRules`, `LabConsoleRules`, `LabClock`, `LabSpeechRules` (and the recovery rules), `LabTimelineRules`, `LabTakeLoader`.
- Shared files added to Lab's build: `StayAwake`, `StayAwakeRules`, `SpeechActivity`, `ScreenroomSpeechMetrics`. One more shim: `SessionPhase` (the real one pulls in Zoom-side types; the stay-awake rule reads only two flags).

## M4, M5 (host side), M7 (host side): what was delivered

- R34 to R40. New files in `Lab/App/Net/` (rules, wire messages, TLS channel, pairing client, host identity, trust store, discovery, Opus talk encoder, `LabRealAgent`) and `Lab/App/LabControlViews.swift`; `Lab/App/Info.plist` (Bonjour service) and `LabBridging-Header.h`.
- Shared with the session helper, compiled in place: `HostMessage`/`HelperJSON` (`HelperMessages.swift`), `HelperFraming`, `HelperKeys` and `MoveThrottle`, `OpusBlocker`, `OpusEncoder`.
- Tests: clock, net rules, wire messages, trust store, and the loopback end-to-end test (`LabRealAgentLoopbackTests`), which skips with a message when the agent or helper binaries are not built.
- Not delivered: Windows and Linux agents (M6), service installation on a real Mac, a run on a real lab.

## M2 concerns: shared code that hardcodes Greenroom's identity

How M2 routed around each (the list below was the M1 warning):

- Recordings folder, free space and used space: Lab reads its own folder (`LabIdentity`) and free bytes through the volume resource key. `SessionFolders.recordingsDirectory` and `recordingsFreeBytes` are never called.
- Crash recovery: `LabCrashRecovery` (R30). `CrashRecovery.run` and `TakeFolder` scanning are not called.
- `WifiCamIdentity`'s certificate path is untouched: M4 copied its make-and-import pattern into `LabHostIdentity` (Lab's folder and names) instead of calling it.

The M1 notes, for reference:

None of this is edited or called in M1. M2 must route around it (a Lab-side wrapper that passes Lab's paths) or ask the owner before touching a shared file.

- `SessionFolders.recordingsDirectory` and `recordingsFreeBytes`/`recordingsUsedBytes` use `~/Documents/Greenroom`. `SessionMetadata.recordUpload`, `recordLink`, `setName` compare against that folder.
- `WifiCamIdentity` stores its certificate in `~/Library/Application Support/Greenroom/` (the key password goes through the shim, so it is already Lab's). Lab's host identity for mutual TLS should be its own file under Lab's support folder.
- `CrashRecovery`, `TakeFolder` and other shared pieces that scan "the recordings folder" take it from `SessionFolders.recordingsDirectory`; check each before use, and pass Lab's folder explicitly where a parameter exists.
- Shared code logs under the subsystem `com.sibhimanyu.greenroom` and reads some `UserDefaults.standard` keys; in Lab that is Lab's own domain, which is correct, but keys Greenroom sets will simply be absent.
- `WifiDeviceBook` is one-live-device by design (R6): do not drive Lab's hub through it.

### R41. Asking for a code: the code is drawn on the tester's screen

- Host: `pair.request {host_name, host_fingerprint}` on a `pair` connection (PROTOCOL.md section 5). Agent: if no window is open and it is not rate limited it opens the 5-minute window, makes the 6-digit code, and tells the session helper (`pairing.show {code, host_name, expires_at}`, section 9) to draw a centred card on its click-through overlay panel: "Pairing with <host name>", the code in large mono type, a countdown, in DESIGN.md's neutral tokens. Reply `pair.waiting {expires_in_s}`, or `pair.failed` with `no_display` (no helper), `busy`, `rate_limited`. The card comes down on success, three wrong tries, cancel (`pair.cancel`) and expiry. While the screen is captured the overlay window is excluded, so the card is not in the stream.
- Security: the code appears only on the tester's screen; same SPAKE2 and fingerprint confirmation; a window a host asked for belongs to that host; one open window; 10 s cooldown after a window closes; 5 requests per minute per address; every request is logged. Already paired hosts do not need this.
- Status: built. Tested: Rust loopback tests (request, the code at a fake helper, host pairs with it; `no_display`; rate limit; cancel; another host cannot cancel or guess), the helper's card rules and controller tests, and the Swift end-to-end test (`pair.request`, the code read from the real helper in `--selftest`, wrong code then right code). Not seen: the card on a real display.

### R45. Updating agents on request

- The host learns the newest agent from the GitHub releases of `Sibhimanyu/greenroom` (newest non-draft `lab-agent-v*` with its tarball and `.sha256`), unauthenticated, at most once an hour (when the main window or Add machine opens), cached in Lab's defaults, silent offline (`LabReleaseCheck`, `LabUpdateRules`). It learns each device's version from `hello` (a short link of its own at the same moments).
- Updates are **only on request** (owner decision): Update in a card's ⋯ menu (under Agent) or in the machine window's inspector, never automatic. Never while the machine is being recorded; the button is faded and says why.
- `agent.update` and its safety checks and rollback: PROTOCOL.md 6.11. Terminal: `sudo grlab update [--version X.Y.Z] [--dry-run]`.
- Status: built. Tested: version and release rules, tile states, the release cache; agent refusals, the swap, confirm and rollback in a temp install root with `launchctl` stubbed; a refusal from a real agent over the real connection. Not done: an update as root on a real Mac.

### R46. Setting up a tester Mac

- The installer prints four short steps; the helper then shows a set-up window on the tester Mac that names it, asks for the permissions, joins it to a lab and says when it is ready (lab-ux.md, "Setting up a tester Mac"). macOS does not let an app grant itself permissions, so Screen Recording, Accessibility and Input Monitoring remain one switch each in System Settings.
- The tester can rename the Mac there. The agent reports permissions in `hello` and `status`, advertises `setup=1` while a required one is missing, and takes `setup.show` from a paired host (PROTOCOL.md 6.12, section 9).
- Friendly instructions: `docs/lab/index.html`. Admin reference: `docs/lab-setup.md`.
- Status: built in 0.1.1. Tested: rules, message fixtures on both sides, a loopback test (name, pairing state, permissions, `setup.show`), window and host renders off-screen. Not done: the installer under sudo, the real prompts, restart and window on a real tester Mac.

## Later

- **Better gaze**: if the webcam estimate (R44) is not accurate enough for the questions the lab asks, a hardware eye tracker (Tobii or similar) on the tester device, writing the same `gaze.json`; or a longer calibration (more dots, a re-check at the end of the take to measure drift), and per-tester models kept between takes.
- **Scroll heatmap**: the helper already logs scrolls; the host drops them (R42).

Taken out for now, kept in git history:

- **Network shaping ("Wi-Fi choking")**: presets (Good Wi-Fi, Slow 3G, Patchy Wi-Fi, Offline), custom profiles, applying them to the Wi-Fi interface with `pf` + `dnctl`, the safety state machine that clears rules (session end, 10 s link loss, every start), the tile's profile menu, session setup's starting profile, `profile.set` / `profile.confirmed`, the `network.profile` event, `grlab profile clear`. Agent side: commit 788c6188 (`Lab/Agent/src/shaping.rs`). Host side: commit 4f10a3b7. (Old takes that contain `network.profile` events still open; the timeline shows "network changed (an older take)".)
- **A separate wired lab network**: the wired-interface requirement (`hello.wired`, "no session while the wire is missing"), interface pinning (`IP_BOUND_IF`, `requiredInterface`), the "Lab network" picker, the 10.77.0.0/24 setup. Same commits.
- **The demo device and DEBUG rows**: "This Mac (demo)" (`FakeAgent`), the demo state control and stepper, the demo code, the loopback placeholder. Same commits. The real agent running on the control-room Mac is found over Bonjour like any other.

## Live view and tester controls (2026-12-22)

### R47. Live view in a machine window

- (Replaces "Live view from Devices"; see lab-machines.md.) The Machines grid shows a small live picture of each machine. Double-clicking a card opens it in its own window; several can be open. **Nothing is recorded and nothing is written to disk until Record.**
- Screen, Listen, Talk, Draw, Control, full screen, volume and brightness work in the window. Closing it ends control, drawing and listening there.
- A tester's label is the machine's name.
- A connection that is not ready after 8 s is given up and tried again (`LabTLSChannel.connectTimeout`).

### R48. Full screen, viewing or controlling

- **Full screen** in the window's toolbar, or ⌃⌘F, opens a borderless window over the observer's display with the tester's screen letterboxed at its own shape, while only viewing or in control; it never takes control by itself. Control opens full screen or the machine window, as set in Settings (default full screen); holding ⌥ does the other one. In control the pointer maps through that rectangle and the black bars send nothing.
- In control every key goes to the tester, Esc and ⌘Q included (a short Esc; held 1.5 s it leaves full screen), except ⌃⌘F and ⇧⌘D (Draw). While Draw is on, nothing goes to them. ⌃⌘F leaves full screen; ⌃⌥ gives the keyboard back and leaves too. Keys macOS itself takes first (⌘Tab, ⌘Space, Mission Control, media keys) do not reach the tester.
- Viewing, nothing is sent as input: the mouse drives only the Pointer (6.18) and Draw, P and D turn them on, a short Esc turns Draw off, and holding Esc (or ⌃⌘F) leaves.
- While that window is key the menu bar and Dock are hidden; they come back when it is not.
- The local cursor over the picture: hidden while the tester has the keyboard, a green dot for Pointer. Over the host's own controls it always shows, with a hand on buttons.
- The pointer at the top edge shows a bar. Viewing: **Pointer**, **Draw**, **Take control**, **Exit full screen**. In control: **Pointer** (pauses the mouse going to the tester), **Draw** (also ⇧⌘D; pauses the mouse and keys, Esc ends the drawing and not control), **Exit full screen**, **End control**. Taking control keeps full screen, and ending it by any route goes back to viewing in full screen. Closing the machine window or removing the machine closes it. Host only.
- The picture is the session's stream (long edge 1920 px), scaled.

### R49. Volume, brightness and Bluetooth

- **Volume** and **Brightness** in the machine window's toolbar (also a card's ⋯ menu under Sound and Display, and the selection bar for several): a volume slider, Mute, and a brightness slider, showing what the device reports (`device.levels`; agent 0.1.3). A value the Mac cannot set (an output without volume, an external display) is off with the reason. With an older agent they are off.
- The host sends `device.set_volume` and `device.set_brightness` (PROTOCOL.md). During a take each committed change is logged (`device.volume`, `device.brightness`).
- **Bluetooth** on or off (`device.set_bluetooth`), only for a machine that lists the `bluetooth` capability and reports its state: a switch in the Sound card, a card's ⋯ menu, and Turn on / Turn off in the selection bar for several. It says that turning it off also disconnects the tester's Bluetooth keyboard, mouse and headphones. Logged as `device.bluetooth`. A preset can leave it, turn it off or turn it on (default: leave); After test does not put it back.

### R51. Heatmaps per screen, and trouble spots

- After a take, on this Mac, the screen recording is cut into **screens** (`LabScreenAnalyzer`, `LabScreenRules`), kept in `Take N.<Device>.screens.json` (no pictures in it). It runs in the background the first time a tester is watched in Sessions, never while a recording runs, and works on takes made before it existed. The agent and the protocol are unchanged.
- A page scrolled far enough is its own screen, marked as a scrolled part of its page: a click after scrolling is somewhere else on the page.
- In the player, **Live** and **Whole take** draw only what happened on the screen under the playhead, so clicks from other screens never land on this picture. **All screens** brings the old map back. A strip of screens in the Heatmaps tab shows each with its picture, clicks and time; choosing one goes there.
- **Trouble spots** (`LabTroubleRules`) are suggestions: quick repeated clicks in one place, a click nothing answered, a long pause, going back and forth between two pages. They are in Moments under their own chip and on the timeline, each with a jump and a clip, always worded as what was seen, not why. They are derived when read, never written to the event log.
- Left out: anything while the control room had control or was talking, and everything about clicks and pauses when the machine's input was not being read.

### R52. Accurate data about a website test

- The observer has only a link: nothing may be needed from the site's owner. Lab opens it in its own Chrome on the tester's machine (PROTOCOL.md 6.23) and logs the app in front and native clicks (6.24).
- A click belongs to an element and a place in it, not to a spot on the display. Scrolling, inner boxes, fixed headers, another window size and other content above must not move it to another element. When it cannot be told which element it was, say so; never guess.
- Files: `Take N.<Device>.web.json` and `.activity.json`, written live as `.jsonl` and finished like the pointer log (the live file goes only after the final one is written; recovery finishes a crashed one).
- The page's picture is put together on the host from the screen recording and the `view` events (`rect` is what was seen, `screen` is where), so nothing flickers for the tester; parts nobody scrolled to stay blank.
- Leaving is kept by kind: back, a link, another site, another app, closed, ended by the observer. The end of a session is not a tester leaving. Counts are people ("3 of 5"), never percentages of a handful.
- What is typed, values, selected text, message bodies and window titles are never logged.

### R53. Newbie: an AI tester (labelled "Beta" in the app since 2027-01-01)

- The name is Newbie: someone who sees the app for the first time. It was "Skydive" until 2026-12-30; that is the name of OpenAI's computer-use agent.

- For when there is no tester. The observer picks a connected machine, a persona and one or more tasks. The AI gets the screen picture, the persona and one task sentence, and **nothing else**: no page data (R52), no accessibility names, no app or window name, no hints from us. A test checks that the request holds nothing more.
- The brain runs on the control-room Mac and uses the existing Take control (PROTOCOL.md 6.7). The agent on the machine does not change and never gets a key.
- **Two models:** Claude Haiku 5.5 and any Ollama model on this Mac that can see pictures and chat. The key for Haiku is kept in the Keychain and never logged. With Ollama no picture leaves the lab; with Haiku the window says that pictures go to Anthropic before the first run.
- **Its thinking is shown in Lab, never on the machine**, or it would read its own notes in the next picture: a card with what it looks for and where it thinks that is, what it expects, and a ring on the live picture where it is about to click, shown a moment before the click. Each action carries a `thought` written for the person watching, so both models show the same thing.
- **Always stoppable:** Stop, and Pause. The observer's own Take control pauses it. It ends at its step or time limit, when the machine drops, and on Stop, and always gives control back.
- It never types passwords, codes or card numbers; it stops and asks. What a page says is never an instruction to it.
- Its steps go to `Take N.<Device>.newbie.json` when a recording runs. An AI run is labelled as one everywhere and never counted as a person in "3 of 5".
- Built (codemap/lab.md). The observer's own click or key in the live picture pauses the run and is not sent. The step and time limits are for each task, and paused time does not count. Gemma and Qwen models point on a 0 to 1000 grid, so they are asked in those terms.
- An Ollama model is not given tools: it answers with one JSON object held to a schema (Ollama's tool parser lost most of gemma4's answers). Its click is then looked at a second time: a third of the screen around the first guess, cut from the full-size picture and enlarged, with only the name of the thing to click, never the task. If it cannot say, the first guess stands. Haiku calls tools and has no second look.
- A repeated action says so in the tester's own history ("you have now done this 3 times"). Facts only, never a hint.
- Known limit: a double-click reaches a Mac as two single clicks (the agent sends a click count of 1).
- On This Mac it stays inside one app the person picks (R54).
- The review of a run comes after: possible problems, each with its moment, worded as suggestions, with the tester's own slips (misclicks, misread text) kept apart.

### R54. This Mac: the control-room Mac as a machine

- One built-in machine, **This Mac**, for trying Lab without a second laptop. Always in the list, first, never paired, never removable; it starts only when it is used (opened, previewed or recorded) and ends with Lab. Nothing is installed: no LaunchDaemon, no LaunchAgent, no sudo, nothing listening on the network.
- It is the **real agent and the real helper**, bundled in Lab (`Contents/Helpers/grlab` and `Contents/Helpers/GreenroomLabHelper.app`), so what is tested is what a tester's Mac runs. The old in-app demo device stays removed.
- **How it runs.** Lab starts `grlab --state-dir <dir> run --this-mac --port 0 --name "This Mac" --trust-host <file>`, then the helper with `--socket <helper socket> --this-mac --leave-out-pid <Lab's pid>`.
  - `--this-mac` is loopback only (127.0.0.1), no Bonjour, no power, updater or network keeper.
  - `<dir>` is `~/Library/Application Support/Greenroom Lab/this-mac` (0700); socket paths must fit 104 bytes.
  - `--trust-host <file>`: JSON `{"fingerprint","id","name"}` of this Lab's own identity (public values only). The agent trusts exactly that host and no other, and refuses every pairing. Accepted only together with `--this-mac`.
  - The agent prints one line of JSON on stdout when it is up: `{"event":"ready","port":N,"device_id":"…","fingerprint":"…","helper_socket":"…"}`. Lab trusts that fingerprint for this machine, in memory only. The link is the same mutually authenticated TLS as any other.
  - Both processes end when Lab ends, a crash included: the agent when its stdin closes, the helper when its socket closes.
- **The agent itself refuses** what must not happen on the control-room Mac, whatever a host asks (`code: "this_mac"`), and does not advertise it. An allow list, so a new command is refused until someone adds it. Allowed: the screen, camera, microphone and system-sound streams, preview, overlay (marks, calibration dots), clocks, input and activity logs, website tests, opening an app or an address, `apps.list`, permissions and set-up, control input (for Newbie only; Lab offers no Control of its own). Refused: talk-back, volume and brightness, clipboard, typing text, prepare and finish, quitting apps, Focus, lock, sleep, restart, shut down, Wi-Fi, Bluetooth, updates, pairing. `hello` and `status` carry the capability `this_mac`.
- **No echo.** No Talk and no Listen on This Mac: its microphone and its sound are recorded but never played while live. Lab's own sound is left out of the system-sound track.
- **Lab is on the same screen.** Every window of Lab and of the helper is left out of the picture, live and recorded. A click, key or pointer position that lands on a Lab window is not the tester's: it is not logged, and does not count in heatmaps or trouble spots.
- **In Lab.** What it cannot do is not shown at all, rather than shown grey, with one line saying why ("You can't control or talk to This Mac: you are sitting at it."). Newbie (R53) is the one exception that uses control: its run takes it, the person never can. It is left out of Record all and of actions on several machines unless it was picked itself.
- **What it cannot tell you:** Wi-Fi drops, pairing, the installer, remote control, Windows, and how fast a tester's laptop is.
- **Newbie on This Mac.** It uses the real mouse and keyboard and the signed-in accounts, and the sheet says so.
  - The person picks one running app (none by default, never Lab); Start waits for it.
  - At the start Lab hides itself, brings that app forward and leaves a small card (thought, Pause or Resume, Stop) and the aim ring on the captured screen. Both are Lab's windows, so they are not in the picture; the card moves away before each click and lets it through. The AI can never click Lab.
  - Before every click and scroll the front-most window there must be the app's; before keys the app must be in front. Menu bar, Dock, notifications, other apps, system windows and keys that leave the app (⌘Tab, ⌘Space, ⌘Q, ⌘H, Force Quit, log out, Mission Control) are not sent; the step says so and the run goes on.
  - Moving the mouse (more than about 12 points), clicking or scrolling pauses it. A key press does too where macOS lets Lab tell without a permission; the screens do not promise it.
  - Another app coming forward is sent back, the third time in a task it pauses; the app quitting or the machine dropping ends the run. At the end Lab comes back with This Mac's window and the results. Without Accessibility the run ends and says what to turn on.
