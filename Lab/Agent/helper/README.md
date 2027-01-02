# Greenroom Lab session helper

The per-user half of the tester-device agent: a small macOS app (`GreenroomLabHelper.app`, bundle id
`com.sibhimanyu.greenroom.lab.agent.helper`, `LSUIElement`, team R5H6Z6H9Y7) that the root `grlab` service talks to over a Unix
socket ([../PROTOCOL.md](../PROTOCOL.md) section 9). It is an app bundle so the macOS privacy permissions attach to it and
System Settings shows a name. A LaunchAgent starts it in the tester's login session with `--socket <path>` (`src/service.rs`).

It captures the whole display (ScreenCaptureKit), the camera and the microphone, encodes H.264 (VideoToolbox) and Opus
(AudioToolbox), and sends them in **exactly** the `WifiCamWire` framing the host already decodes. It draws the control room's
marks and the pairing code on a click-through overlay, logs the tester's clicks and shortcuts, injects input during take control, and plays the
control room's voice (talk-back).

```
Lab/Agent/helper/build.sh          # pairing-ffi, xcodegen, build, the tests, then tests/swift_helper.rs against the real agent
GreenroomLabHelper --socket PATH [--selftest]     # --selftest: synthetic devices, no GUI; prints "SELFTEST {json}" lines
GreenroomLabHelper --encode-aac IN OUT CHANNELS SAMPLES | --thumbnail VIDEO OUT SECONDS   # converters for recordings; no window
```

Own XcodeGen project (`project.yml`, generated `LabAgentHelper.xcodeproj` is gitignored), own derived data
`.build/LabHelperDerivedData`. It does not touch Greenroom's project, the Lab project or any file under `App/`.

## The website test and what was clicked (PROTOCOL.md 6.23, 6.24)

**Test Chrome** (`Web/HelperWebBrowser.swift`, `Rules/HelperWebRules.swift`, capability `web`): Google Chrome, else Chromium, as a new
instance through LaunchServices on a new profile under `~/Library/Application Support/Greenroom Lab Helper/web/` (0700) with
`--remote-debugging-port=0`. The new profile turns off sign-in, password saving and translate offers; nothing turns off Chrome's own
protections. Only a process whose arguments name one of these profiles is ever ended, and only a folder with the helper's marker file is
deleted (also what a crashed helper left, at the next start). The tests run the installed Chrome headless with a mock keychain.

**Activity** (`Activity/HelperActivityRecorder.swift`, `Rules/HelperActivityRules.swift`, `Platform/HelperActivityProbe.swift`, capability
`activity`): the app in front (NSWorkspace), `idle` (the event tap's own events, the control room's marked ones excluded) and the element
under a tester's click (Accessibility, already granted for take control; never asked for here). Without Accessibility there is no
`element`; without Input Monitoring there is neither `element` nor `idle`. Names are left out for content, secure fields, anything that is
part of a window title, tabs of browsers and documents, and History, Bookmarks, Window, Tab and Open Recent menu items (those menu names
are matched in English only). `AXManualAccessibility` / `AXEnhancedUserInterface` are not set, so an Electron or Chromium app whose tree
is off answers with its window or a group and no name.

NOT tested on a real screen: the LaunchServices launch (in front, apart from the tester's Chrome), and everything the Accessibility API
and window list say about real apps.

## Reuse map: feature to Greenroom file

"In place" means the file under `App/` is compiled into this project as it is (listed in `project.yml` with `../../../App/...`);
"copied" means the original cannot be compiled in (it needs the coordinator, Zoom, the take files or Stage rules), so the part
that is needed is rewritten here with a header comment naming the original.

| Feature | Greenroom file | How | Helper file |
|---|---|---|---|
| Frame format (9-byte header, kinds, `avcC` parsing) | `App/WifiCam/WifiCamWire.swift` | in place | used by `HelperController`, `H264Encoder`, tests |
| 48 kHz mono blocks | `App/WifiCam/PhoneMicRules.swift` (`rate`) | in place | `HelperMediaRules.swift` |
| Marks: model, painter, projection, renderer | `App/Recording/ScreenAnnotation.swift` (`ScreenAnnotationModel`, `AnnotationPainter`, `AnnotationMarksRenderer`, `MarkProjection`) | in place | `HelperMarkRules.swift`, `HelperOverlay.swift` |
| Overlay window (draws marks over the screen) | `App/Recording/ScreenAnnotationController.swift` | **copied in spirit**: that is an interactive drawing window (toolbar, mouse, follow-window); the helper's panel is click-through and only paints the model | `HelperOverlay.swift` |
| Screen capture (display) | `App/Stage/StageScreenSource.swift` (`.display`) | **copied (trimmed)**: it logs through `CoordinatorController` and uses Stage share-window rules; kept: one display, BGRA, complete frames only, cursor, permission words. Adds `SCContentFilter(display:excludingWindows:)` for the overlay | `HelperScreenCapture.swift` |
| Camera capture | `App/Stage/CutoutPublisher.swift` (capture half), `CameraProbe` | **copied (trimmed)**: AVCaptureSession + BGRA output; no cutout, look or mirroring | `HelperCameraCapture.swift` |
| Microphone | `App/Recording/MicrophoneTap.swift`, `MicRules.swift` (`MicStartOutcome`), `AudioMixer.floats(from:)`, `SoundGuards.swift` | in place | `HelperMicCapture.swift` (mono downmix = `TakeVoices.mono`, 3 lines copied) |
| H.264 settings (bitrate by size, rate cap, keyframe every 2 s) | `App/Recording/StageEncoderRules.swift`, `StageEncoder.swift` (settings) | rules in place; settings **copied** onto a `VTCompressionSession` (StageEncoder writes a file through AVAssetWriter) | `H264Encoder.swift` |
| Opus encode | mirror of `OpusPacketDecoder` in `App/WifiCam/WifiMicIngest.swift`; `AVAudioConverter` encodes `kAudioFormatOpus` natively on macOS 11+ (no dependency) | new, same format | `OpusEncoder.swift` |
| Opus decode (talk-back) | `OpusPacketDecoder` in `App/WifiCam/WifiMicIngest.swift` | in place | `HelperSpeaker.swift` |
| Input log: privacy rule, key names | `App/Recording/InputEventTracker.swift` (`recordKey`, `display(for:)`: shortcuts and special keys only, never typing, never under secure input); event format `App/Editor/RecordingEvents.swift` | **copied rule**: the tracker uses NSEvent monitors and the take files; the helper needs a `CGEventTap` with more detail (button, scroll, move, 0..1 coordinates) | `HelperInputRules.swift` (`HelperKeys.shouldLog`), `HelperInput.swift` |
| Take control | none in Greenroom | new: `CGEvent.post` after Accessibility check | `HelperInput.swift`, `HelperInputRules.swift` (`InjectRules`, `ControlGate`) |
| Device kind names | `App/WifiCam/WifiDeviceRules.swift`, `App/Stage/Camera2Rules.swift` | in place (`WifiCamWire` names `WifiDeviceKind`) | none |
| Pairing | none (new) | `../pairing-ffi` for the maths (not part of the helper) | `HelperPairingCardRules.swift`, `HelperOverlay.swift`: the card that shows the code on the tester's screen (`pairing.show` / `pairing.hide`) |
| Set-up window (permissions, pairing, ready) | none (new) | new | `HelperSetupRules.swift` (also compiled into Greenroom Lab), `HelperSetupView.swift`, `HelperSetupCoordinator.swift`, `HelperSetupRender.swift` |
| The look of every window and card | `Lab/App/Style` (tokens, Mona Sans and its licence, buttons, cards, fields, mark) | in place | `HelperKit.swift` |

## How it is laid out

```
Sources/main.swift                 options, runner (connect / reconnect), NSApplication or --selftest
Sources/HelperController.swift     the brain: protocol in, capture/encode/overlay/input/speaker out
Sources/IPC/                       HelperMessages (JSON twin of helper_ipc.rs), HelperFraming, HelperLink (POSIX socket client)
Sources/Rules/                     pure: card, identify and calibration rules (HelperCardRules, HelperGazeRules timeline), pairing card (words, grouping, countdown, layout), marks board and mapping, input and key rules, clock, media (avcC, 20 ms blocker, size fit), audio route
Sources/Media/                     H264Encoder (VideoToolbox), OpusEncoder (AVAudioConverter)
Sources/Capture/                   ScreenCaptureKit, camera, microphone
Sources/Web/, Sources/Activity/    the test Chrome, and activity.event (below)
Sources/Platform/                  the tester cards (HelperKit on Lab's kit; HelperCardViews, HelperCardPresenter, HelperCalibrationPainter, HelperCardRender), the protocols between controller and machine; RealPlatform, SyntheticPlatform, overlay, input, speaker
Tests/                             209 XCTests
```

Everything the controller needs from the machine is a protocol (`HelperPlatform.swift`); `SyntheticPlatform` implements all of it
without a window server, which is what makes the rest testable.

## Look

The Lab app's own kit, compiled in place from `Lab/App/Style` (paths in `project.yml`), plus `Platform/HelperKit.swift` (brand row,
the one check mark, the code boxes, the floating card). White and sand, Mona Sans (with its licence in the bundle's Resources), deep
green pills, **light only**: every window and card sets aqua itself. A change to the kit changes the helper too; run `build.sh`.

## Tester cards (docs/specs/lab-ux.md, UX4)

One panel holds everything (marks, the card, the calibration dim and dot), so the single capture exclusion covers all of it. The card
is opaque white with a hairline and its own shadow, so it reads over any screen. Esc during calibration is heard by the existing
listen-only event tap. `GreenroomLabHelper --render-cards DIR` writes each card state to PNG over a sample desktop, 1x and 2x, long
names included (no window on screen, no focus).

NOT tested: the enter/leave/shake animations and Reduce Motion in a live panel, the capture exclusion of the card and dim, the Esc tap
with Input Monitoring granted, multi-display placement.

## Set-up window (docs/specs/lab-ux.md, "Setting up a tester Mac")

The one normal window the helper ever shows: Name, Allow, Lab, Ready. `Rules/HelperSetupFlow.swift` is the whole of it as
pure values (facts, presses and the service's news in; a page and effects out), `Platform/HelperSetupCoordinator.swift`
does the effects, `Platform/HelperSetupView.swift` draws the page. It never opens during a session.

* A start opens it on a new laptop, or on one that has been through it and misses one of the five (one page for that
  permission). A laptop that was already joined or paired before this window existed counts as set up. It also opens when
  a session has just ended and one is missing.
* A person opens **Greenroom Lab** in Applications (or the helper): what is still missing, "Not in a lab yet", or the
  name, lab and permissions with Rename and Leave lab.
* `setup.show` and `grlab setup` (`--show-setup`) open it when something is to be allowed.
* Joining and leaving go to the service as `lab.*` (PROTOCOL.md 14) with an authorisation from
  `Platform/HelperAuthorization.swift`; the service, not the helper, asks for the administrator's password.

macOS does not tell a running process about some new grants (Screen Recording above all), so while the window is open a fresh child
(`--permission-probe`) asks, and the helper restarts itself (`launchctl kickstart -k`, at most once in two minutes) when the child sees a
grant it does not. A helper started by hand or by macOS's "Quit & Reopen" hands over to the LaunchAgent's job.
`--render-cards DIR` also writes `tester-setup-*.png` (01 to 20 as drawn, `extra-*` for states not drawn), `tester-ask-*.png` and `tester-drag-tile.png` (`-1x` for 1x).

**Asking** (`Rules/HelperPermissionAskRules.swift`, PROTOCOL.md 6.19): only the set-up window and the crew's `permissions.ask`
raise macOS's prompt or the one-permission card (`tester-ask-*.png`, a non-activating panel). A session, take control and a
preview never ask. macOS's other questions (Bluetooth, Downloads, logging out, the screen-and-audio one) are raised from
the window (`Platform/HelperQuestions.swift`); what was not answered is refused by its command (`Rules/HelperQuestionRules.swift`).

**Stopped by itself** (0.1.6, `Rules/HelperResumeRules.swift`, PROTOCOL.md 6.20): Stop Sharing, a stream or capture session
error or a camera interruption is reported and the source replaced, with backoff and a cap. The system's sharing indicator stays.
NOT tested on a real Mac: that ScreenCaptureKit lets a stream start again right after Stop Sharing (especially on macOS 26),
the AVFoundation interruption notices, and the card after a permission is taken away while the helper runs.

## What is tested, and how

* **Unit tests** (`xcodebuild test`, 209): IPC messages (every message in `../tests/fixtures/helper_ipc.json` round-trips), framing,
  media tag, mark board and mapping (against `MarkProjection`, and painted by Greenroom's own `AnnotationMarksRenderer`), eraser,
  key names, privacy rule, display coordinates, move throttle, `CGEvent` plans (click, scroll direction, keys), control gate,
  size fit, `avcC` (parsed by `WifiCamWire.parseAVCC`), codec string, the 20 ms Opus blocker, agent-clock mapping, audio route,
  **real VideoToolbox H.264** (config before key frame, delta frames, AVCC length prefixes, requested key frame, restart repeats
  config) and **real Opus** (round trip through Greenroom's `OpusPacketDecoder`), the **controller** over synthetic devices
  (clock stamps, ordering of `config`/`audio` before frames, key frame request, marks, take-control gating and denial, link loss,
  talk-back), the **link** over a real Unix socket, and the **pairing FFI** (both roles in Swift, and the host role against the
  real Rust agent side).
* **Cross-language** (`../tests/swift_helper.rs`, run by `build.sh`, skipped without `LABHELPER_BIN`): the built helper in
  `--selftest` against the real agent, with a paired host over mutual TLS: parses the helper's `avcC`, checks H.264/Opus frames and
  stamps on the agent clock, marks painted by the overlay model, take control acting only between start and end, talk-back
  decoded. The two JSON sides are held together by the shared fixture.

## NOT tested (needs a window server, hardware or permissions; try on a real Mac)

* ScreenCaptureKit capture (`HelperScreenCapture`), that the overlay window is actually left out of it, and `showsCursor`.
* The camera (`HelperCameraCapture`) and the microphone path through `MicrophoneTap` in this app bundle (TCC prompts attach to the bundle).
* The overlay panel itself (`HelperOverlay`): that it is click-through, above full-screen apps, on all Spaces, and follows display changes.
  Its drawing is Greenroom's painter on the same model, tested off-screen.
* The `CGEventTap` input log (needs Input Monitoring) and `CGEvent` injection (needs Accessibility), including that injected events are
  not logged back as the tester's (marker in `eventSourceUserData`).
* Talk-back playback, voice processing and the mic hand-over to the echo-cancelled path (`HelperSpeaker`), and the headset check against real devices.
* Multi-display set-ups: only the main display is captured, the overlay covers its `NSScreen`.
* Retina scaling of the overlay's drawing, and the CPU cost of 1080p30 encoding on an older Mac.
* Running as a LaunchAgent, and Gatekeeper / notarisation of the bundle (only Debug-signed builds were made).

## Permissions the tester must grant

All five: Screen & System Audio Recording, Camera, Microphone, Accessibility (take control) and Input Monitoring (the click
and key log). The set-up window asks for each before it offers a lab. No app can
grant itself these: Camera and Microphone have a macOS prompt, the other three need a switch in System Settings. A missing permission is
also reported as `capture.state … denied`, and as `helper.permissions`.

Not tested for the window: macOS's other questions and the pasteboard, Bluetooth and Automation guards, the real prompts and System Settings panes, the grant probe and restart, "Quit & Reopen", `--show-setup`
reaching the LaunchAgent's process, macOS's password box for joining and leaving, opening Greenroom Lab from
Applications, and the window on a real tester Mac (it has only been rendered off-screen).
