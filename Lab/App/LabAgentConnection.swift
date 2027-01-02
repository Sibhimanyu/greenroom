//
//  LabAgentConnection.swift
//
//  The seam between the control room and a device (docs/specs/lab.md R24, R28). Everything the screens
//  and the recorder know about a device is here:
//
//   - `LabAgentConnection`: what the host can ask a device (start and stop streaming, send marks, talk-back audio,
//     take control). `LabRealAgent` implements it; tests put a stand-in behind it.
//   - `LabMediaSink`: what a device sends back, already DECODED: pictures (BGRA) of the screen and the camera,
//     the tester's microphone as 48 kHz mono floats, clicks and keys, and signals. Every time is a host-clock
//     second (the take clock's own clock); the real connection maps the agent's clock onto it before calling.
//   - `LabAgentFeed`: the decode half of a real connection, made of Greenroom's own `WifiCamDecoder` (H.264 to
//     BGRA, behind the `WifiFeedRules` drop gate) and `WifiMicIngest` (Opus or PCM16, `PhoneAudioAligner`). The real
//     connection hands frames to it.
//
import CoreVideo
import Foundation

enum LabVideoTrack: String, Equatable { case screen, camera }

/// A decoded picture. Not `Sendable`-checked: a pixel buffer is shared read-only between the display and the recorder.
struct LabPicture: @unchecked Sendable {
    var buffer: CVPixelBuffer
    /// Host-clock seconds the picture was captured.
    var hostTime: Double
}

/// The tester's microphone: mono, 48 kHz, first frame at `hostStart` (host-clock seconds).
struct LabAudioBlock {
    var samples: [Float]
    var hostStart: Double
}

struct LabInputEvent: Equatable {
    enum Kind: Equatable {
        /// 0 to 1, top-left origin, in the device's screen.
        case click(x: Double, y: Double)
        case key(String)
        /// The pointer moved (0 to 1, top-left origin). The recorder keeps 10 a second (`LabPointerRules`).
        case move(x: Double, y: Double)
    }
    var kind: Kind
    var hostTime: Double
    /// A click's button ("left", "right", "middle"), when the device said.
    var button: String? = nil
}

enum LabDeviceSignal: Equatable {
    case connected
    /// The streams `session.started` named, said just before `.streaming`.
    case sessionStreams([String])
    /// A session is running and its streams are opening; `preview` says which kind.
    case streaming(preview: Bool)
    case lost(reason: String)
    /// Something the observer should read on the tile ("Screen Recording is off for Greenroom Lab").
    case problem(String)
    /// One capture source of the device came or went (`device.connected` / `device.lost`: screen, camera, mic, speaker, input, helper).
    case source(name: String, connected: Bool, detail: String?)
    /// A source stopped and the device is starting it again (`device.lost` with `resuming`), and it is back (`code: resumed`).
    case interrupted(name: String, code: String?)
    case resumed(name: String)
    /// The device put its own network back (`device.notice` `network_restored` or `network_switched_back`).
    case networkRestored(detail: String, offSeconds: Int?, ageSeconds: Int? = nil)
    /// The device accepted take control (R39): input may flow now.
    case controlStarted
    /// The device refused take control; the sentence says why.
    case controlDenied(String, missing: SetupPermission? = nil)
    /// The device's output volume, built-in display brightness and Bluetooth power (`device.levels`). Never sent by an agent older than 0.1.3.
    case levels(LabDeviceLevels)
    /// The calibration dots were shown (or the run was cut short: `completed` false). `dots` are in host-clock seconds.
    case gazeCalibrated(id: String, dots: [LabGazeShownDot], completed: Bool)
}

/// One dot the device showed, its start and end on the host clock (seconds).
struct LabGazeShownDot: Equatable {
    var x: Double
    var y: Double
    var startHost: Double
    var endHost: Double
}

protocol LabMediaSink: AnyObject {
    /// Any queue. Must return quickly.
    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String)
    func labAudio(_ block: LabAudioBlock, device: String)
    /// What the tester's Mac plays (stereo), from a device that lists `system_audio`.
    func labSound(_ block: LabSoundBlock, device: String)
    func labInput(_ event: LabInputEvent, device: String)
    func labSignal(_ signal: LabDeviceSignal, device: String)
    /// A website test and the app in front (PROTOCOL.md 6.23, 6.24).
    func labWeb(_ message: LabWebMessage, device: String)
}

extension LabMediaSink {
    func labSound(_ block: LabSoundBlock, device: String) {}
    func labWeb(_ message: LabWebMessage, device: String) {}
}

/// The capability of a device that takes `recording.state`.
enum LabRecordingStateWords { static let capability = "recording.state" }

enum LabHostCommand: Equatable {
    /// `preview`: a small, slow screen only (the Machines grid). Asked again with the other value, the session restarts.
    /// `fps` and `maxDimension` are what a full session asks for (the machine's Quality); asked again with others, it restarts.
    case sessionStart(name: String, preview: Bool = false, fps: Int = 30, maxDimension: Int = 1920)
    case sessionStop
    /// What this Mac records of the device now (PROTOCOL.md `recording.state`), so its menu bar can say Recording (CR35).
    /// Only sent to a device with the capability `recording.state`.
    case recordingState(on: Bool, screen: Bool, camera: Bool, mic: Bool, sound: Bool)
    /// The strokes now on the device's overlay, in 0 to 1 device coordinates (the whole set: sending it again is harmless).
    case marks(LabMarkRules.State)
    /// The observer's laser pointer: `.pointerMove`, `.pointerClick` or `.pointerHide` (PROTOCOL.md 6.18).
    case pointer(HostMessage)
    /// A website under test (PROTOCOL.md 6.23). A device without the capability `web` is never sent these.
    case webOpen(testID: String, url: String, salt: String)
    case webClose(testID: String)
    case talk(on: Bool)
    /// One Opus packet of the control room's voice: 20 ms, 48 kHz, mono (the wire's kind 4; `LabOpusTalkEncoder` makes them).
    case talkAudio(Data)
    /// Take control (R39): the device answers with `.controlStarted` or `.controlDenied`; input is sent only after the first.
    case control(on: Bool)
    case controlInput(LabControlInput)
    /// The tester Mac's output volume (0 to 1) and mute. Sent only to a device that has reported its levels.
    case setVolume(level: Double, muted: Bool)
    /// The tester Mac's built-in display brightness (0 to 1).
    case setBrightness(level: Double)
    /// The tester Mac's Bluetooth on or off.
    case setBluetooth(on: Bool)
    /// Experimental gaze calibration (R44): show these dots one at a time on the device's screen, `dwellMs` each. The device
    /// answers with `LabDeviceSignal.gazeCalibrated`.
    case gazeCalibrate(id: String, points: [UnitPoint], dwellMs: Int)
}

/// What the observer does with the mouse and keyboard over a tile in control, in 0 to 1 device coordinates (PROTOCOL.md 6.7).
enum LabControlInput: Equatable {
    case button(x: Double, y: Double, button: HostMouseButton, action: HostButtonAction)
    case move(x: Double, y: Double)
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    case key(name: String, down: Bool, modifiers: [String])

    var message: HostMessage {
        switch self {
        case let .button(x, y, button, action): return .controlClick(x: x, y: y, button: button, action: action)
        case let .move(x, y): return .controlMove(x: x, y: y)
        case let .scroll(x, y, dx, dy): return .controlScroll(x: x, y: y, dx: dx, dy: dy)
        case let .key(name, down, modifiers): return .controlKey(key: name, down: down, modifiers: modifiers)
        }
    }
}

protocol LabAgentConnection: AnyObject {
    var deviceID: String { get }
    /// Starts streaming into `sink`. Calling it again replaces the sink.
    func connect(sink: LabMediaSink)
    func disconnect()
    func send(_ command: LabHostCommand)
}

// MARK: The decode half of a real connection (used by `LabRealAgent`)

final class LabAgentFeed {
    private let device: String
    private weak var sink: LabMediaSink?
    let screen = WifiCamDecoder(label: "Lab screen")
    let camera = WifiCamDecoder(label: "Lab camera")
    let mic = WifiMicIngest()
    let sound = LabSoundIngest()

    /// The real connection asks the agent for a key frame when a decoder says it needs one.
    var onNeedKeyframe: ((LabVideoTrack) -> Void)?
    /// A decoder cannot use the stream at all: the connection asks the agent to restart its encoder.
    var onNeedRestart: ((LabVideoTrack) -> Void)?

    private let lock = NSLock()
    /// The host time of the newest frame handed to each decoder (from the agent's stamp), used for the picture that comes out.
    private var stamps: [LabVideoTrack: Double] = [:]

    init(device: String, sink: LabMediaSink) {
        self.device = device
        self.sink = sink
        screen.onPicture = { [weak self] buffer in self?.deliver(buffer, .screen) }
        camera.onPicture = { [weak self] buffer in self?.deliver(buffer, .camera) }
        screen.onNeedKeyframe = { [weak self] in self?.onNeedKeyframe?(.screen) }
        camera.onNeedKeyframe = { [weak self] in self?.onNeedKeyframe?(.camera) }
        screen.onUnusable = { [weak self] in self?.onNeedRestart?(.screen) }
        camera.onUnusable = { [weak self] in self?.onNeedRestart?(.camera) }
        sound.onBlock = { [weak self] block in
            guard let self else { return }
            self.sink?.labSound(block, device: self.device)
        }
        mic.onBlock = { [weak self] samples, start in
            guard let self else { return }
            self.sink?.labAudio(LabAudioBlock(samples: samples, hostStart: start), device: self.device)
        }
    }

    /// A frame for the decoder. `hostSeconds` is its agent stamp on the host clock when the clock is known. The decoder gives
    /// back a picture without a stamp, so a picture is stamped with the newest frame submitted (decoding takes milliseconds
    /// and the drop gate keeps the backlog short); with no stamp, or one that is stale, arrival time is used.
    func submitVideo(_ track: LabVideoTrack, header: WifiCamWire.FrameHeader, payload: Data, hostSeconds: Double?) {
        lock.lock(); stamps[track] = hostSeconds; lock.unlock()
        (track == .screen ? screen : camera).submit(header, payload)
    }

    private func deliver(_ buffer: CVPixelBuffer, _ track: LabVideoTrack) {
        let now = WifiMicIngest.hostSeconds()
        lock.lock(); let stamp = stamps[track]; lock.unlock()
        let time = stamp.map { abs(now - $0) < 1 ? $0 : now } ?? now
        sink?.labPicture(LabPicture(buffer: buffer, hostTime: time), track: track, device: device)
    }

    func reset() { screen.reset(); camera.reset(); mic.reset(); sound.reset(); lock.lock(); stamps = [:]; lock.unlock() }
}

// MARK: Talk-back audio encoding

/// Turns the control room's voice into what goes on the wire: Opus packets, 20 ms of 48 kHz mono each (docs/specs/lab.md R28,
/// R37). `LabOpusTalkEncoder` is the one implementation; the protocol keeps it replaceable in tests.
protocol LabTalkEncoder: AnyObject {
    /// Mono 48 kHz floats of any length, the first one captured at `hostStart` (host-clock seconds); the packets now complete.
    func encode(_ mono48k: [Float], hostStart: Double) -> [Data]
    /// A new push-to-talk starts: forget the half block left from the last.
    func reset()
}
