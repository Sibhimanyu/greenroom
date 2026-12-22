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

protocol OverlayPresenting: AnyObject {
    /// Shows the (empty) panel. Called before screen capture starts so its window can be excluded from the picture.
    func show()
    func hide()
    func update(_ board: MarkBoard)
    /// Draws the pairing card (centred, on top of everything) until `hidePairing`. Independent of `show`/`hide`: it appears
    /// when no session is running, and the panel stays up for as long as either needs it.
    func showPairing(_ card: PairingCard)
    func hidePairing()
    /// Draws one calibration dot (R44) until the next call; nil takes it down. Like marks and the card it is part of the overlay,
    /// so it is never in the screen capture.
    func showGaze(_ dot: GazeDisplay?)
    /// The overlay's CGWindowID (0 when it has none).
    var windowID: UInt32 { get }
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
}

protocol InputInjecting: AnyObject {
    /// Accessibility granted.
    var isTrusted: Bool { get }
    func post(_ actions: [InjectAction])
}

protocol TalkPlaying: AnyObject {
    /// `voiceProcessing`: echo-cancel the microphone against what is played (no headset). When on, the speaker also
    /// supplies the microphone, because only its own input path is echo-cancelled; `onMic` receives it (mono 48 kHz).
    func start(voiceProcessing: Bool, onMic: (([Float], Double) -> Void)?) -> Bool
    /// One Opus packet from the control room.
    func play(opus packet: Data)
    func stop()
}

protocol HelperPlatform: AnyObject {
    /// The captured display in global points, and in pixels.
    var displayFrame: CGRect { get }
    var displayPixels: CGSize { get }
    var capabilities: HelperCapabilities { get }
    var helperVersion: String { get }

    func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource
    func makeCamera() -> PictureSource
    func makeMic() -> MicSource
    func makeOverlay() -> OverlayPresenting
    func makeInputLogger() -> InputLogging
    func makeInjector() -> InputInjecting
    func makeSpeaker() -> TalkPlaying
    /// The default output has no headset on it (so echo cancellation is needed while talking).
    func needsEchoCancellation() -> Bool
}
