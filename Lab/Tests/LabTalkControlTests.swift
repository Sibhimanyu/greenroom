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

    /// Right ⌥ types special characters: the chord reaches the tester as typed.
    func testARightOptionChordReachesTheTesterWithOption() throws {
        let view = LabControlCaptureView()
        var sent: [LabControlInput] = []
        view.onInput = { sent.append($0) }
        view.startCapture()
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: option | 0x40),
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "a",
                                                   charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        view.keyDown(with: event)
        guard case let .key(_, _, modifiers)? = sent.first else { return XCTFail("nothing sent") }
        XCTAssertEqual(modifiers, ["alt"])
    }

    func testRightOptionTalksOnlyWhenHeldAlone() {
        var hold = LabTalkHold()
        let down = option | 0x40
        XCTAssertEqual(hold.flags(keyCode: 61, flags: down), .arm)
        XCTAssertEqual(hold.state, .waiting, "nothing is said yet")
        XCTAssertEqual(hold.elapsed(), .begin)
        XCTAssertEqual(hold.flags(keyCode: 61, flags: 0), .end)
        XCTAssertEqual(hold.elapsed(), .none, "a clock that fires late does nothing")

        // ⌥e: the key lands inside the wait.
        XCTAssertEqual(hold.flags(keyCode: 61, flags: down), .arm)
        XCTAssertEqual(hold.otherKey(), .disarm)
        XCTAssertEqual(hold.elapsed(), .none)
        XCTAssertEqual(hold.flags(keyCode: 61, flags: 0), .none)

        // Typed slowly: the talk that had begun ends.
        _ = hold.flags(keyCode: 61, flags: down); _ = hold.elapsed()
        XCTAssertEqual(hold.otherKey(), .end)
        XCTAssertEqual(hold.state, .idle)

        // With another modifier it is a chord from the start, or becomes one.
        XCTAssertEqual(hold.flags(keyCode: 61, flags: down | NSEvent.ModifierFlags.command.rawValue), .none)
        XCTAssertEqual(hold.flags(keyCode: 61, flags: down | 0x20), .none)
        _ = hold.flags(keyCode: 61, flags: down)
        XCTAssertEqual(hold.flags(keyCode: 56, flags: down | NSEvent.ModifierFlags.shift.rawValue), .disarm)
        XCTAssertEqual(hold.flags(keyCode: 58, flags: option | 0x20), .none, "the left Option never arms")

        // An ⌥-click disarms; a click once talking does not stop the talk.
        _ = hold.flags(keyCode: 61, flags: down)
        XCTAssertEqual(hold.mouseDown(), .disarm)
        _ = hold.flags(keyCode: 61, flags: 0)
        _ = hold.flags(keyCode: 61, flags: down); _ = hold.elapsed()
        XCTAssertEqual(hold.mouseDown(), .none)
        XCTAssertEqual(hold.state, .talking)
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
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir), talkMic: mic, connections: { _ in connection }, freeBytes: { 100_000_000_000 })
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

    /// Polls rather than sleeping a guessed time: a loaded Mac runs timers late.
    private func eventually(_ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testATakeSaysWhichMachinesWereTalkedTo() async throws {
        let dir2 = dir.appendingPathComponent("three")
        let devices = LabDeviceStore(directory: dir2)
        devices.save((1...3).map { LabPairedDevice(id: "d\($0)", name: "Mac \($0)", pairedAt: 0) })
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let connection = connection
        let three = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir2), talkMic: mic, connections: { _ in connection },
                                        freeBytes: { 100_000_000_000 })
        for tile in three.tiles { tile.link = .connected }
        three.startTimeout = 0
        three.record(["d1", "d2", "d3"])
        three.beginTalk(to: ["d1", "d2"])
        three.endTalk()
        let take = LabTakeFiles.takeURL(name: "Take 1", in: try XCTUnwrap(three.folder))
        three.stopWithoutAsking()
        try await eventually { three.state == .idle }
        XCTAssertEqual(three.state, .idle)
        let talk = LabEventStore.load(for: take).filter { $0.kind == .talkStart || $0.kind == .talkEnd }
        XCTAssertEqual(talk.map(\.payload.targets), [["d1", "d2"], ["d1", "d2"]])
        XCTAssertEqual(LabReportCounts.of(talk, device: "d3").talkBacks, 0)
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
        try await eventually { self.fleet.talkTarget == nil }
        XCTAssertNil(fleet.talkTarget)
        XCTAssertEqual(fleet.notice, "Microphone access is off for Greenroom Lab. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Microphone.")
    }

    func testTheRightOptionKeyHoldsToTalkInARegisteredWindowAfterAMoment() async throws {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let key = LabTalkKey.shared
        key.install(fleet)
        key.register(window) { ["d1"] }
        key.holdDelay = 0.05
        defer { key.holdDelay = LabTalkKeyRules.holdDelay; key.cancel() }
        let down = NSEvent.ModifierFlags.option.rawValue | 0x40

        key.event(.flagsChanged, code: 58, flags: down, window: window)
        key.event(.flagsChanged, code: 61, flags: down, window: window)
        XCTAssertNil(fleet.talkTarget, "not at once")
        try await eventually { self.fleet.talkTarget != nil }
        XCTAssertNotNil(fleet.talkTarget)
        key.event(.flagsChanged, code: 61, flags: 0, window: window)
        XCTAssertNil(fleet.talkTarget)

        // ⌥e typed quickly never opens the microphone.
        connection.commands = []
        key.event(.flagsChanged, code: 61, flags: down, window: window)
        key.event(.keyDown, code: 14, flags: down, window: window)
        try await Task.sleep(nanoseconds: 200_000_000)
        key.event(.flagsChanged, code: 61, flags: 0, window: window)
        XCTAssertNil(fleet.talkTarget)
        XCTAssertEqual(connection.commands, [])

        // A window with nobody to talk to never arms.
        let other = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        key.event(.flagsChanged, code: 61, flags: down, window: other)
        XCTAssertEqual(key.hold.state, .idle)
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

/// Full screen: what leaves it, and where it is drawn on a notched screen.
final class LabFullScreenExitTests: XCTestCase {
    func testEscHoldTiming() {
        var hold = LabEscapeHold()
        XCTAssertTrue(hold.down(at: 10))
        XCTAssertFalse(hold.down(at: 10.1), "a key repeat")
        XCTAssertEqual(hold.tick(at: 10.4), .none)
        XCTAssertEqual(hold.tick(at: 10.5), .hint)
        XCTAssertEqual(hold.tick(at: 11.5), .exit)
        XCTAssertEqual(hold.tick(at: 12), .none, "once")
        XCTAssertEqual(hold.up(at: 12), .swallowed)
        XCTAssertEqual(hold.up(at: 12.1), .notOurs)
        _ = hold.down(at: 20)
        XCTAssertEqual(hold.up(at: 21), .tap)
    }

    private func key(_ type: NSEvent.EventType, code: UInt16, at time: Double) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                                       characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: code))
    }

    private func capture() -> (LabControlCaptureView, () -> [Bool], () -> Int) {
        let view = LabControlCaptureView()
        var downs: [Bool] = [], exits = 0
        view.onInput = { if case let .key(_, down, _) = $0 { downs.append(down) } }
        view.onEscapeExit = { exits += 1 }
        view.startCapture()
        return (view, { downs }, { exits })
    }

    func testAShortEscGoesToTheTesterAndAHeldOneDoesNot() throws {
        let (view, sent, exits) = capture()
        view.keyDown(with: try key(.keyDown, code: 53, at: 1))
        XCTAssertEqual(sent(), [], "held back until it is let go")
        view.keyUp(with: try key(.keyUp, code: 53, at: 1.2))
        XCTAssertEqual(sent(), [true, false])
        view.keyDown(with: try key(.keyDown, code: 53, at: 5))
        view.escapeTick(at: 6.5)
        view.keyUp(with: try key(.keyUp, code: 53, at: 6.6))
        XCTAssertEqual(exits(), 1)
        XCTAssertEqual(sent(), [true, false], "the hold is not forwarded")
    }

    func testControlAndOptionLetGoAloneSaySo() throws {
        let (view, _, _) = capture()
        var chords = 0
        view.onKeysChord = { chords += 1 }
        func flags(_ mods: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: mods, timestamp: 1, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59))
        }
        view.flagsChanged(with: try flags([.control, .option]))
        XCTAssertEqual(chords, 0, "still held")
        view.flagsChanged(with: try flags([]))
        XCTAssertEqual(chords, 1)
        view.startCapture()
        view.releaseCapture()
        XCTAssertEqual(chords, 1, "losing the keyboard another way is not the chord")
    }

    func testAnotherKeyDuringEscSendsTheEscFirst() throws {
        let (view, sent, exits) = capture()
        view.keyDown(with: try key(.keyDown, code: 53, at: 1))
        view.keyDown(with: try key(.keyDown, code: 0, at: 1.1))
        view.keyUp(with: try key(.keyUp, code: 53, at: 1.3))
        view.escapeTick(at: 3)
        XCTAssertEqual(sent(), [true, true, false])
        XCTAssertEqual(exits(), 0)
    }

    func testTheBarAndThePictureSitBelowTheNotch() {
        let size = CGSize(width: 1512, height: 982)
        XCTAssertEqual(LabFullScreenRules.barFrame(width: 500, in: size, safeTop: 38), CGRect(x: 506, y: 38, width: 500, height: 44))
        XCTAssertEqual(LabFullScreenRules.barFrame(width: 500, in: size, safeTop: 0).minY, 0)
        XCTAssertGreaterThanOrEqual(LabFullScreenRules.pictureRect(aspect: 1512.0 / 982, in: size, safeTop: 38).minY, 38)
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 45, barShown: false, safeTop: 38))
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 60, barShown: false, safeTop: 38))
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 80, barShown: true, safeTop: 38))
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 10, barShown: false))
    }
}

/// Draw: turning it off leaves nothing on either screen.
@MainActor
final class LabDrawTests: XCTestCase {
    private final class Connection: LabAgentConnection {
        let deviceID = "d1"
        var commands: [LabHostCommand] = []
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
    }

    func testDrawOffClearsTheMarksAndTakingControlKeepsThem() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-draw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let devices = LabDeviceStore(directory: dir)
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let connection = Connection()
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir), connections: { _ in connection }, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        tile.link = .connected
        func draw() {
            fleet.setDrawing(true, on: tile)
            tile.annotation.add(.init(tool: .arrow, color: .red, points: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 90)]))
        }
        let empty = LabHostCommand.marks(LabMarkRules.State(marks: [], inProgress: nil))

        draw()
        fleet.setDrawing(false, on: tile)
        XCTAssertTrue(tile.annotation.marks.isEmpty)
        XCTAssertEqual(connection.commands.last, empty)

        draw()
        fleet.closeDrawing(on: tile)
        XCTAssertFalse(fleet.hasMarks(tile))
        XCTAssertEqual(connection.commands.last, empty)

        draw()
        fleet.takeControl(of: tile, fullScreen: false)
        XCTAssertTrue(fleet.hasMarks(tile))
        XCTAssertTrue(tile.drawing, "control starts paused")
        XCTAssertNotEqual(connection.commands.last, empty)
    }

    func testControlAndDrawTogether() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-draw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let devices = LabDeviceStore(directory: dir)
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let connection = Connection()
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir), connections: { _ in connection }, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        tile.link = .connected
        var inputs: [LabControlInput] { connection.commands.compactMap { if case let .controlInput(i) = $0 { return i }; return nil } }
        var ends: Int { connection.commands.filter { $0 == .control(on: false) }.count }
        let click = LabControlInput.button(x: 0.5, y: 0.5, button: .left, action: .down)

        fleet.setControl(true, on: tile)
        tile.inControl = true; tile.controlPending = false
        fleet.setDrawing(true, on: tile)
        XCTAssertTrue(tile.inControl, "the session is kept")
        fleet.controlInput(click, on: tile)
        fleet.controlInput(.key(name: "d", down: true, modifiers: []), on: tile)
        XCTAssertEqual(inputs, [])
        fleet.send([LabKeyStroke("tab", ["command"])], to: tile)
        XCTAssertEqual(inputs.count, 2, "Send keys is asked for, so it goes")

        fleet.setDrawing(false, on: tile)
        XCTAssertTrue(tile.inControl)
        XCTAssertEqual(ends, 0, "no control.end, no asking again")
        fleet.controlInput(click, on: tile)
        XCTAssertEqual(inputs.last, click)

        fleet.setDrawing(true, on: tile)
        fleet.setControl(false, on: tile)
        XCTAssertTrue(tile.drawing, "ending control leaves you drawing")
        XCTAssertEqual(ends, 1)
    }

    func testWhatDrawingDoesToControl() {
        XCTAssertTrue(LabDrawControlRules.forwardsInput(inControl: true, drawing: false))
        XCTAssertFalse(LabDrawControlRules.forwardsInput(inControl: true, drawing: true))
        XCTAssertFalse(LabDrawControlRules.forwardsInput(inControl: false, drawing: false))
        XCTAssertFalse(LabDrawControlRules.forwardsInput(inControl: false, drawing: true))
        XCTAssertTrue(LabDrawControlRules.paused(inControl: true, drawing: true))
        XCTAssertFalse(LabDrawControlRules.paused(inControl: false, drawing: true))
        XCTAssertTrue(LabDrawControlRules.resumesCapture(inControl: true, windowIsKey: true))
        XCTAssertFalse(LabDrawControlRules.resumesCapture(inControl: false, windowIsKey: true))
        XCTAssertFalse(LabDrawControlRules.resumesCapture(inControl: true, windowIsKey: false))
        let chord = LabShortcuts.drawInControl.chords[0]
        XCTAssertEqual(chord, LabChord(key: "d", modifiers: [.shift, .command]))
        XCTAssertTrue(LabControlInputRules.isDrawChord(keyCode: 2, modifiers: ["shift", "command"]))
        XCTAssertTrue(LabControlInputRules.isDrawChord(keyCode: 2, modifiers: ["command", "shift"]))
        XCTAssertFalse(LabControlInputRules.isDrawChord(keyCode: 2, modifiers: []), "plain D is theirs")
    }

    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], down: Bool = true) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0,
                                       context: nil, characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: code))
    }

    func testTheDrawChordAndEscAreNeverSentOn() throws {
        let view = LabControlCaptureView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        var sent: [LabControlInput] = [], chords = 0, stops = 0
        view.onInput = { sent.append($0) }
        view.onDrawChord = { chords += 1; view.paused.toggle() }
        view.onStopDrawing = { stops += 1; view.paused = false }
        view.mayResume = { true }
        view.isKey = { _ in true }
        view.startCapture()

        // ⇧⌘D, captured: Draw on, and neither the press nor the release is theirs.
        XCTAssertTrue(view.performKeyEquivalent(with: try press(2, [.command, .shift])))
        view.keyUp(with: try press(2, [.command, .shift], down: false))
        XCTAssertTrue(view.paused)
        XCTAssertFalse(view.isCaptured)
        view.keyDown(with: try press(2))
        view.keyUp(with: try press(2, down: false))
        XCTAssertNil(view.hitTest(NSPoint(x: 50, y: 50)))
        view.startCapture()
        XCTAssertFalse(view.isCaptured, "not while drawing")

        // Esc ends the drawing, not control, and its release is not sent either.
        view.keyDown(with: try press(53))
        XCTAssertEqual(stops, 1)
        XCTAssertTrue(view.isCaptured, "theirs again at once")
        view.keyUp(with: try press(53, down: false))
        XCTAssertEqual(sent, [])

        view.keyDown(with: try press(2))
        view.keyUp(with: try press(2, down: false))
        XCTAssertEqual(sent.count, 2, "plain D goes to the tester")
        XCTAssertEqual(chords, 1)
    }

    func testTheDrawBarHasNoWhiteboard() {
        XCTAssertEqual(LabDrawRules.tools, [.pen, .highlighter, .arrow, .eraser])
        XCTAssertEqual(LabDrawRules.Action.allCases.map(\.rawValue), ["undo", "clear", "done"])
    }
}
