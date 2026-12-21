//
//  LabAgentConnection.swift
//
//  The seam between the control room and a device (docs/specs/lab.md R20, R24, R28). Everything the screens
//  and the recorder know about a device is here:
//
//   - `LabAgentConnection`: what the host can ask a device (start and stop streaming, send marks, talk-back audio,
//     a network profile, take control). `FakeAgent` implements it now (M2); the real agent's connection (M4)
//     implements the same protocol, so nothing above it changes.
//   - `LabMediaSink`: what a device sends back, already DECODED: pictures (BGRA) of the screen and the camera,
//     the tester's microphone as 48 kHz mono floats, clicks and keys, and signals. Every time is a host-clock
//     second (the take clock's own clock); the real connection maps the agent's clock onto it before calling.
//   - `LabAgentFeed`: the decode half of a real connection, made of Greenroom's own `WifiCamDecoder` (H.264 to
//     BGRA, behind the `WifiFeedRules` drop gate) and `WifiMicIngest` (Opus or PCM16, `PhoneAudioAligner`). M4's
//     socket code hands frames to it; the fake bypasses it because it already has pictures.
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
    }
    var kind: Kind
    var hostTime: Double
}

enum LabDeviceSignal: Equatable {
    case connected
    case lost(reason: String)
    /// Something the observer should read on the tile ("Screen Recording is off for Greenroom Lab").
    case problem(String)
    /// The agent applied a network profile and says what is really in effect (nil values: it could not say).
    case profileApplied(LabNetworkPreset, NetworkProfileValues?)
}

protocol LabMediaSink: AnyObject {
    /// Any queue. Must return quickly.
    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String)
    func labAudio(_ block: LabAudioBlock, device: String)
    func labInput(_ event: LabInputEvent, device: String)
    func labSignal(_ signal: LabDeviceSignal, device: String)
}

enum LabHostCommand: Equatable {
    case sessionStart(name: String)
    case sessionStop
    /// The strokes now on the device's overlay, in 0 to 1 device coordinates (the whole set: sending it again is harmless).
    case marks([LabMarkRecord])
    case talk(on: Bool)
    /// A block of the control room's voice: 16-bit little-endian PCM, mono, 48 kHz (the wire's `.pcm16` kind; Opus
    /// replaces it behind `LabTalkEncoder` when an encoder exists).
    case talkAudio(Data)
    case networkProfile(LabNetworkPreset)
    /// Take control (M7 implements the injection; M2 sends and logs).
    case control(on: Bool)
    case controlClick(x: Double, y: Double, button: String)
}

protocol LabAgentConnection: AnyObject {
    var deviceID: String { get }
    /// Starts streaming into `sink`. Calling it again replaces the sink.
    func connect(sink: LabMediaSink)
    func disconnect()
    func send(_ command: LabHostCommand)
}

// MARK: The decode half of a real connection (used from M4)

final class LabAgentFeed {
    private let device: String
    private weak var sink: LabMediaSink?
    let screen = WifiCamDecoder(label: "Lab screen")
    let camera = WifiCamDecoder(label: "Lab camera")
    let mic = WifiMicIngest()

    /// The real connection asks the agent for a key frame when a decoder says it needs one.
    var onNeedKeyframe: ((LabVideoTrack) -> Void)?

    init(device: String, sink: LabMediaSink) {
        self.device = device
        self.sink = sink
        screen.onPicture = { [weak self] buffer in self?.deliver(buffer, .screen) }
        camera.onPicture = { [weak self] buffer in self?.deliver(buffer, .camera) }
        screen.onNeedKeyframe = { [weak self] in self?.onNeedKeyframe?(.screen) }
        camera.onNeedKeyframe = { [weak self] in self?.onNeedKeyframe?(.camera) }
        mic.onBlock = { [weak self] samples, start in
            guard let self else { return }
            self.sink?.labAudio(LabAudioBlock(samples: samples, hostStart: start), device: self.device)
        }
    }

    private func deliver(_ buffer: CVPixelBuffer, _ track: LabVideoTrack) {
        sink?.labPicture(LabPicture(buffer: buffer, hostTime: WifiMicIngest.hostSeconds()), track: track, device: device)
    }

    func reset() { screen.reset(); camera.reset(); mic.reset() }
}

// MARK: Talk-back audio encoding

/// Turns the control room's voice into what goes on the wire. Opus is the plan (docs/specs/lab.md R28) but Greenroom
/// has a decoder and no encoder, so M2 sends PCM16, a kind the wire and `WifiMicIngest` already carry.
protocol LabTalkEncoder {
    func encode(_ mono48k: [Float]) -> Data
}

struct LabPCM16TalkEncoder: LabTalkEncoder {
    func encode(_ mono48k: [Float]) -> Data {
        var out = Data(capacity: mono48k.count * 2)
        for s in mono48k {
            let v = Int16(max(-1, min(1, s)) * Float(Int16.max))
            withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) }
        }
        return out
    }
}
