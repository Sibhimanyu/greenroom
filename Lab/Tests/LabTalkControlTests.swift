import AppKit
import XCTest

final class LabTalkControlTests: XCTestCase {
    // MARK: The press

    func testAQuickClickLatchesUntilTheNextClick() {
        var press = LabTalkPress()
        XCTAssertEqual(press.down(.pointer, at: 10), .begin)
        XCTAssertEqual(press.up(.pointer, at: 10.1), .none)
        XCTAssertTrue(press.isLatched)
        XCTAssertEqual(press.down(.pointer, at: 12), .end)
        XCTAssertEqual(press.up(.pointer, at: 12.1), .none)
        XCTAssertEqual(press.state, .idle)
    }

    func testAHoldIsPushToTalkAndADragOffNeverLatches() {
        var press = LabTalkPress()
        _ = press.down(.pointer, at: 0)
        XCTAssertEqual(press.up(.pointer, at: 0.5), .end)
        _ = press.down(.pointer, at: 1)
        XCTAssertEqual(press.up(.pointer, at: 1.05, cancelled: true), .end)
    }

    func testTheKeyIsAlwaysPushToTalkAndLeavesAClickAlone() {
        var press = LabTalkPress()
        XCTAssertEqual(press.down(.key, at: 0), .begin)
        XCTAssertEqual(press.up(.pointer, at: 0.05), .none, "the mouse does not end a talk the key started")
        XCTAssertEqual(press.up(.key, at: 0.1), .end)
        _ = press.down(.pointer, at: 1); _ = press.up(.pointer, at: 1.1)
        XCTAssertEqual(press.down(.key, at: 2), .none)
        XCTAssertEqual(press.up(.key, at: 2.1), .none)
        XCTAssertTrue(press.isLatched)
    }

    // MARK: The right Option key

    private let option = NSEvent.ModifierFlags.option.rawValue

    func testOnlyTheRightOptionKeyTalks() {
        XCTAssertEqual(LabTalkKeyRules.rightOption(keyCode: 61, flags: option | 0x40), true)
        XCTAssertEqual(LabTalkKeyRules.rightOption(keyCode: 61, flags: 0), false)
        XCTAssertNil(LabTalkKeyRules.rightOption(keyCode: 58, flags: option | 0x20), "the left Option is ignored")
    }

    func testTheRightOptionIsNotSentToTheTester() {
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: LabTalkKeyRules.stripping(option | 0x40)), [])
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: LabTalkKeyRules.stripping(option | 0x20)), ["alt"])
        XCTAssertEqual(LabControlInputRules.modifiers(rawFlags: LabTalkKeyRules.stripping(option | 0x60)), ["alt"], "the left one is still held")
    }

    func testAKeyTypedWhileTalkingReachesTheTesterWithoutOption() throws {
        let view = LabControlCaptureView()
        var sent: [LabControlInput] = []
        view.onInput = { sent.append($0) }
        view.startCapture()
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: option | 0x40),
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "a",
                                                   charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        view.keyDown(with: event)
        guard case let .key(_, _, modifiers)? = sent.first else { return XCTFail("nothing sent") }
        XCTAssertEqual(modifiers, [])
    }
}

@MainActor
final class LabTalkModelTests: XCTestCase {
    private final class Mic: LabTalkMicSource {
        var onBlock: (([Float], Double) -> Void)?
        var onProblem: ((String) -> Void)?
        var open = false
        func begin() { open = true }
        func end() { open = false }
        func speak() {
            for i in 0..<20 { onBlock?([Float](repeating: 0.2, count: 480), Double(i) * 0.01) }
        }
    }

    private final class Connection: LabAgentConnection {
        let deviceID = "d1"
        var commands: [LabHostCommand] = []
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
        var hasAudio: Bool { commands.contains { if case .talkAudio = $0 { return true }; return false } }
    }

    private var dir: URL!
    private let mic = Mic()
    private let connection = Connection()
    private var fleet: LabControlRoomModel!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-talk-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir)
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let connection = connection
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir), talkMic: mic, connections: { _ in connection })
        fleet.tiles[0].link = .connected
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    func testTalkingSendsOnAudioAndOff() {
        fleet.beginTalk(to: "d1")
        XCTAssertTrue(mic.open)
        XCTAssertTrue(fleet.tiles[0].talking)
        XCTAssertEqual(fleet.talkingWords, "Talking to Mac 1")
        mic.speak()
        fleet.endTalk()
        XCTAssertEqual(connection.commands.first, .talk(on: true))
        XCTAssertTrue(connection.hasAudio)
        XCTAssertEqual(connection.commands.last, .talk(on: false))
        XCTAssertFalse(mic.open)
        XCTAssertNil(fleet.talkingWords)
    }

    func testAClickLatchesAndTheNextClickStops() {
        fleet.talkDown(["d1"], source: .pointer, at: 0)
        fleet.talkUp(.pointer, at: 0.1)
        XCTAssertTrue(fleet.isTalking(toAnyOf: ["d1"]))
        fleet.talkDown(["d1"], source: .pointer, at: 5)
        fleet.talkUp(.pointer, at: 5.1)
        XCTAssertFalse(fleet.isTalking(toAnyOf: ["d1"]))
        XCTAssertEqual(connection.commands, [.talk(on: true), .talk(on: false)])
    }

    func testAMicrophoneThatIsOffEndsTheTalkAndSaysSo() async throws {
        fleet.talkDown(["d1"], source: .pointer)
        mic.onProblem?(LabMicCapture.deniedMessage)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(fleet.talkTarget)
        XCTAssertEqual(fleet.notice, "Microphone access is off for Greenroom Lab. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Microphone.")
    }

    func testTheRightOptionKeyHoldsToTalkInARegisteredWindow() {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        LabTalkKey.shared.install(fleet)
        LabTalkKey.shared.register(window) { ["d1"] }
        let down = NSEvent.ModifierFlags.option.rawValue | 0x40
        XCTAssertFalse(LabTalkKey.shared.key(58, flags: down, window: window))
        XCTAssertTrue(LabTalkKey.shared.key(61, flags: down, window: window), "swallowed")
        XCTAssertNotNil(fleet.talkTarget)
        XCTAssertTrue(LabTalkKey.shared.key(61, flags: 0, window: window))
        XCTAssertNil(fleet.talkTarget)
    }

    func testTheLogRotates() throws {
        let logs = dir.appendingPathComponent("logs")
        LabLog.use(directory: logs)
        let line = String(repeating: "x", count: 100_000)
        for _ in 0..<13 { LabLog.log(line) }
        LabLog.flush()
        let files = try FileManager.default.contentsOfDirectory(atPath: logs.path).sorted()
        XCTAssertEqual(files, ["lab.log", "lab.log.1"])
        LabLog.use(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lab-log-tests"))
    }
}
