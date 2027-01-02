//
//  HelperPlatform.swift
//
//  The seams between the helper's logic (HelperController) and the machine: pictures, microphone, overlay, input log,
//  input injection and the speaker are each a small protocol. The real ones (Capture/, Platform/) need the screen,
//  macOS permissions and a window server; `SyntheticPlatform` stands in for all of them so the whole protocol, the
//  encoders and the IPC can run headless (`--selftest`, and the cross-language test in Lab/Agent/tests/swift_helper.rs).
//
import CoreGraphics
import CoreVideo
import Foundation

/// A source of pictures (the screen, a camera).
protocol PictureSource: AnyObject {
    /// `onFrame` is called on a capture queue with each complete picture and its capture time on the host-time clock.
    func start(maxDimension: Int?, fps: Int, onFrame: @escaping (CVPixelBuffer, Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void)
    func stop()
}

/// The microphone as mono 48 kHz floats with the capture time of the first sample.
protocol MicSource: AnyObject {
    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void)
    func stop()
}

/// What the Mac itself plays, without this process's own sound (talk-back), as interleaved stereo 48 kHz floats
/// with the capture time of the first frame.
protocol SystemAudioSource: AnyObject {
    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void)
    func stop()
}

protocol OverlayPresenting: AnyObject {
    /// Shows the (empty) panel. Called before screen capture starts so its window can be excluded from the picture.
    func show()
    func hide()
    func update(_ board: MarkBoard)
    /// The observer's laser pointer (6.18), drawn and faded by the overlay itself; part of the one panel, so not captured.
    func showPointer(_ trail: PointerTrail)
    /// The one card on the tester's screen (pairing, Identify, the calibration's intro and done cards), or none. A card of
    /// another kind crossfades over the old one; the same kind is updated in place. Independent of `show`/`hide`: a card
    /// appears when no session is running, and the panel stays up for as long as anything needs it.
    func presentCard(_ card: TesterCard?)
    /// The calibration's dim and dot (R44), or none (the dim lifts). Like marks and cards it is part of the one overlay
    /// panel, so it is never in the screen capture.
    func showCalibration(_ scene: CalibrationScene?)
    /// The overlay's CGWindowID (0 when it has none).
    var windowID: UInt32 { get }
    /// Draw on this display (nil: the main one).
    func setDisplay(_ id: UInt32?)
}

extension OverlayPresenting {
    func setDisplay(_ id: UInt32?) {}
}

/// One thing the tester did.
struct LoggedInput: Equatable {
    var kind: HostInputKind
    var x: Double?
    var y: Double?
    var button: HostMouseButton?
    var key: String?
    var down: Bool?
    var modifiers: [String] = []
    var hostSeconds: Double
}

protocol InputLogging: AnyObject {
    /// Returns false (and logs nothing) when the permission is missing.
    func start(display: CGRect, onEvent: @escaping (LoggedInput) -> Void) -> Bool
    func stop()
    /// While set, a press of Esc by the tester (never an injected one) calls it, on any thread. This is how the gaze calibration
    /// is skipped; the controller sets it only during a calibration and clears it after. Esc still reaches the app in front:
    /// the tap only listens.
    func listenForEscape(_ handler: (() -> Void)?)
    /// Every mouse or key press or move of the tester's (never an injected one), with its host-clock time, before any
    /// filtering and with nothing about what it was: only for telling that the tester is there. Nil stops.
    func watchInput(_ handler: ((Double) -> Void)?)
}

protocol InputInjecting: AnyObject {
    /// Accessibility granted.
    var isTrusted: Bool { get }
    func post(_ actions: [InjectAction])
}

/// How the speaker path opened.
enum TalkStart: Equatable {
    case failed
    /// Playing, without echo cancellation: the microphone path stays as it was.
    case plain
    /// Playing with echo cancellation: `onMic` now supplies the microphone.
    case echoCancelled
}

protocol TalkPlaying: AnyObject {
    /// `voiceProcessing`: echo-cancel the microphone against what is played (no headset). When on, the speaker also
    /// supplies the microphone, because only its own input path is echo-cancelled; `onMic` receives it (mono 48 kHz).
    func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> TalkStart
    /// One Opus packet from the control room.
    func play(opus packet: Data)
    /// The numbers since the last call.
    func takeStats() -> TalkStats
    func stop()
}

extension TalkPlaying {
    func takeStats() -> TalkStats { TalkStats() }
}

/// The permissions and the window that asks for them. One per helper (not per connection).
protocol PermissionSetup: AnyObject {
    /// What is allowed now, for this process.
    var permissions: HelperPermissions { get }
    /// Called on any thread when `permissions` changes. The newest controller takes it over.
    var onPermissionsChange: ((HelperPermissions) -> Void)? { get set }
    /// The tester saved a new name in the window.
    var onRename: ((String) -> Void)? { get set }
    /// Called when whether the window shows the pairing code itself has changed.
    var onPairingPlaceChange: (() -> Void)? { get set }
    /// Opens the window, unless a session is running or nothing is left to do.
    func show()
    /// Asks on this Mac for whatever of these is missing: macOS's prompt, or the one-permission card (also during a
    /// session). Only for the crew's own `permissions.ask`.
    @discardableResult
    func ask(_ permissions: [SetupPermission]) -> [SetupPermission: PermissionAskOutcome]
    /// Asks the service to clear an old privacy entry (`permission.reset`). The newest controller takes it over.
    var onPermissionReset: ((SetupPermission) -> Void)? { get set }
    /// The service's `permission.reset_done`.
    func permissionResetDone(_ permission: SetupPermission, ok: Bool)
    /// What the window asks of the service about the lab. The newest controller takes it over.
    var onLabRequest: ((HelperLabRequest) -> Void)? { get set }
    /// The service's `lab` news.
    func labNews(_ news: HelperLabNews)
    /// Whether the window shows the lab at all (the control-room Mac's helper never does).
    var watchesLab: Bool { get }
    /// What the agent says about this Mac.
    func setDevice(name: String, paired: Bool)
    /// The pairing in progress (nil: none). True: the window shows it, so no overlay card is needed.
    func presentPairing(_ card: PairingCard?) -> Bool
    /// A session closes the window and keeps it closed.
    func setSessionActive(_ active: Bool)
}

protocol HelperPlatform: AnyObject {
    /// The helper bundled in Greenroom Lab (`--this-mac`, spec R54), and the Lab process to leave out.
    var thisMac: Bool { get }
    var leftOutPID: Int32? { get }
    var setup: PermissionSetup { get }
    /// The captured display in global points, and in pixels.
    var displayFrame: CGRect { get }
    /// The display the host chose with `display.select` (nil: the main one).
    var selectedDisplayID: UInt32? { get set }
    /// The one being captured.
    var capturedDisplayID: UInt32 { get }
    var machine: MachineControls { get }
    /// The test Chrome, one for the helper's whole life.
    var web: WebBrowsing { get }
    func makeActivityProbe() -> ActivityProbe
    var displayPixels: CGSize { get }
    var capabilities: HelperCapabilities { get }
    var helperVersion: String { get }

    func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource
    func makeCamera() -> PictureSource
    func makeMic() -> MicSource
    func makeSystemAudio() -> SystemAudioSource
    func makeOverlay() -> OverlayPresenting
    func makeInputLogger() -> InputLogging
    func makeInjector() -> InputInjecting
    func makeSpeaker() -> TalkPlaying
    /// The tester's menu bar item (CR35); nil takes it away. One for the helper's whole life.
    func showIndicator(_ indicator: TesterIndicator?)
    /// Whether a click here (global points) is on that item or its open menu, so it is not logged.
    func isOnIndicator(_ point: CGPoint) -> Bool
    /// The default output has no headset on it (so echo cancellation is needed while talking).
    func needsEchoCancellation() -> Bool
    /// The default output is muted or at zero volume.
    func outputIsSilent() -> Bool
    /// Output volume, mute, built-in display brightness and Bluetooth power as they are now.
    func readLevels() -> DeviceLevels
    /// Levels are already clamped to 0...1. A control this Mac does not have is ignored.
    func setVolume(_ level: Double, muted: Bool)
    func setBrightness(_ level: Double)
    func setBluetooth(_ on: Bool)
}
