//
//  FakeAgent.swift
//
//  The agent that runs inside the host and appears as a device, "This Mac (demo)"
//  (docs/specs/lab.md R20 to R22). It lets the whole host UI be built and tested before the real
//  agent exists, and stays afterwards as a demo and a test fixture.
//
//  M1: it reported status and accepted one fixed pairing code. M2: it is also a `LabAgentConnection` and
//  streams this Mac's own screen, camera and microphone (`LabMacCapture`) into the same `LabMediaSink` path the real
//  connection will use. DEBUG builds can show up to four fake devices (Devices screen) to try the grid; they share
//  one capture, so every tile shows the same pictures.
//
import AppKit
import Carbon.HIToolbox
import Foundation

final class FakeAgent: LabAgent, LabAgentConnection {
    static let deviceID = "lab-demo-this-mac"
    static let deviceName = "This Mac (demo)"
    /// R21: always pairable with this code, and shown in the Pair sheet in DEBUG builds only.
    static let pairingCode = "123456"
    /// R20: the fake appears as at most this many devices (DEBUG).
    static let maxCount = LabDeviceRules.maxDevicesPerSession

    /// What the demo device pretends to be doing; DEBUG builds can switch it to see each of the three words.
    enum Availability: String, CaseIterable, Identifiable {
        case linked = "Connected", ready = "Ready", offline = "Not connected"
        var id: String { rawValue }
    }

    var availability: Availability = .linked

    /// 1 for "This Mac (demo)", 2 to 4 for the extra fake devices.
    let number: Int
    private let capture: LabMacCapture

    init(number: Int = 1, capture: LabMacCapture = .shared) {
        self.number = number
        self.capture = capture
    }

    var deviceID: String { number <= 1 ? Self.deviceID : "\(Self.deviceID)-\(number)" }
    var deviceName: String { number <= 1 ? Self.deviceName : "This Mac (demo \(number))" }
    var kind: LabDeviceKind { .demo }

    func status() -> LabAgentStatus {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return LabAgentStatus(reachable: availability != .offline, linked: availability == .linked,
                              system: "macOS \(version.majorVersion)", wiredUp: true)
    }

    func acceptsPairing(code: String) -> Bool {
        number <= 1 && LabPairingRules.sanitized(code) == Self.pairingCode
    }

    // MARK: Streaming (LabAgentConnection)

    private let lock = NSLock()
    private var token: UUID?
    private var input: LabFakeInput?
    private weak var sink: LabMediaSink?
    /// What the fake was told, for the tests and the DEBUG readout.
    private(set) var receivedMarks: [LabMarkRecord] = []
    private(set) var receivedControlInput: [LabControlInput] = []
    private(set) var talkBytes = 0
    private(set) var talking = false
    private(set) var profile: LabProfileChoice = .preset(.default)
    private(set) var inControl = false

    func connect(sink: LabMediaSink) {
        disconnect()
        let id = deviceID
        let subscription = LabMacCapture.Subscriber(
            onScreen: { [weak sink] buffer, time in sink?.labPicture(LabPicture(buffer: buffer, hostTime: time), track: .screen, device: id) },
            onCamera: { [weak sink] buffer, time in sink?.labPicture(LabPicture(buffer: buffer, hostTime: time), track: .camera, device: id) },
            onAudio: { [weak sink] samples, time in sink?.labAudio(LabAudioBlock(samples: samples, hostStart: time), device: id) },
            onProblem: { [weak sink] text in sink?.labSignal(.problem(text), device: id) })
        lock.lock()
        self.sink = sink
        token = capture.subscribe(subscription)
        // Clicks and keys on this Mac are the demo device's input (the first fake only: they would repeat otherwise).
        if number <= 1 {
            let monitor = LabFakeInput { [weak sink] event in sink?.labInput(event, device: id) }
            monitor.start()
            input = monitor
        }
        lock.unlock()
        sink.labSignal(.connected, device: id)
    }

    func disconnect() {
        lock.lock()
        let t = token, i = input
        token = nil; input = nil
        lock.unlock()
        i?.stop()
        if let t { capture.unsubscribe(t) }
    }

    func send(_ command: LabHostCommand) {
        lock.lock()
        let sink = self.sink
        var reply: LabDeviceSignal?
        switch command {
        case .marks(let state): receivedMarks = state.marks
        case .talk(let on): talking = on
        case .talkAudio(let data): talkBytes += data.count
        case .networkProfile(let choice):
            profile = choice
            // The demo device shapes nothing; it confirms what it was asked, so the tile reads like a real one.
            reply = .profileApplied(choice.values, note: nil)
        case .control(let on):
            inControl = on
            if on { reply = .controlStarted }
        case .controlInput(let input): receivedControlInput.append(input)
        case .sessionStart, .sessionStop: break
        }
        lock.unlock()
        if let reply { sink?.labSignal(reply, device: deviceID) }
    }
}

/// Clicks and keys on this Mac, for the demo device's sidecar. The shape and the privacy rules are those of
/// `InputEventTracker` (App/Recording/InputEventTracker.swift), which keeps its events inside itself and writes
/// them straight to a file, so it cannot feed a `LabMediaSink`: mouse presses become 0 to 1 clicks on the main
/// display, keys are shortcuts and special keys only (never typing) and nothing is logged while secure input is on.
final class LabFakeInput {
    private var monitors: [Any] = []
    private let handler: (LabInputEvent) -> Void

    init(handler: @escaping (LabInputEvent) -> Void) { self.handler = handler }

    func start() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let point = CGEvent(source: nil)?.location else { return }
            let frame = CGDisplayBounds(CGMainDisplayID())
            guard frame.contains(point), frame.width > 0, frame.height > 0 else { return }
            self?.handler(LabInputEvent(kind: .click(x: Double((point.x - frame.minX) / frame.width),
                                                     y: Double((point.y - frame.minY) / frame.height)),
                                        hostTime: LabTakeClock.hostNow()))
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard !IsSecureEventInputEnabled(), let text = LabFakeInput.display(for: event) else { return }
            self?.handler(LabInputEvent(kind: .key(text), hostTime: LabTakeClock.hostNow()))
        }) { monitors.append(m) }
    }

    func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
    }

    /// Modifier symbols and the key name; nil for plain typing.
    static func display(for event: NSEvent) -> String? {
        var parts = ""
        let flags = event.modifierFlags
        if flags.contains(.control) { parts += "\u{2303}" }
        if flags.contains(.option) { parts += "\u{2325}" }
        if flags.contains(.shift) { parts += "\u{21E7}" }
        if flags.contains(.command) { parts += "\u{2318}" }
        let special: [UInt16: String] = [36: "\u{21A9}", 48: "\u{21E5}", 49: "Space", 51: "\u{232B}", 53: "Esc",
                                         123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}"]
        if let name = special[event.keyCode] {
            let typingKey = event.keyCode == 49 || event.keyCode == 51
            return (typingKey && parts.isEmpty) ? nil : parts + name
        }
        guard flags.contains(.command) || flags.contains(.control),
              let c = event.charactersIgnoringModifiers, let scalar = c.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar) else { return nil }
        return parts + c.uppercased()
    }
}
