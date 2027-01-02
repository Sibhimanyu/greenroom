//
//  LabRobustTests.swift
//
//  A machine with no camera, a machine that stops answering (input, recording, talk). The right ⌥ rules are in
//  LabTalkControlTests; reconnecting is in LabRealAgentLoopbackTests.
//
import XCTest

final class LabInputGateTests: XCTestCase {
    func testWhileSilentOnlyTheReleaseOfAHeldKeyOrButtonGoes() {
        var gate = LabInputGate()
        XCTAssertTrue(gate.admit(.key(name: "a", down: true, modifiers: []), quiet: false))
        XCTAssertTrue(gate.admit(.button(x: 0, y: 0, button: .left, action: .down), quiet: false))

        XCTAssertFalse(gate.admit(.move(x: 0, y: 0), quiet: true))
        XCTAssertFalse(gate.admit(.scroll(x: 0, y: 0, dx: 0, dy: 1), quiet: true))
        XCTAssertFalse(gate.admit(.button(x: 0, y: 0, button: .left, action: .click), quiet: true))
        XCTAssertFalse(gate.admit(.button(x: 0, y: 0, button: .right, action: .down), quiet: true))
        XCTAssertFalse(gate.admit(.button(x: 0, y: 0, button: .right, action: .up), quiet: true), "its press never went")
        XCTAssertFalse(gate.admit(.key(name: "b", down: true, modifiers: []), quiet: true))
        XCTAssertFalse(gate.admit(.key(name: "b", down: false, modifiers: []), quiet: true))

        XCTAssertTrue(gate.admit(.key(name: "a", down: false, modifiers: []), quiet: true), "or it stays held down")
        XCTAssertTrue(gate.admit(.button(x: 0, y: 0, button: .left, action: .up), quiet: true))
        XCTAssertFalse(gate.admit(.key(name: "a", down: false, modifiers: []), quiet: true), "once")
        XCTAssertTrue(gate.admit(.move(x: 0, y: 0), quiet: false))
    }
}

@MainActor
final class LabRobustModelTests: XCTestCase {
    private final class Mic: LabTalkMicSource {
        var onBlock: (([Float], Double) -> Void)?
        var onProblem: ((String) -> Void)?
        var open = false
        func begin() { open = true }
        func end() { open = false }
    }

    private final class Connection: LabAgentConnection {
        let deviceID: String
        var commands: [LabHostCommand] = []
        init(_ id: String) { deviceID = id }
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
        var talk: [LabHostCommand] { commands.filter { if case .talk = $0 { return true }; return false } }
    }

    private var dir: URL!
    private let mic = Mic()
    private let one = Connection("d1"), two = Connection("d2")
    private var fleet: LabControlRoomModel!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-robust-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0), LabPairedDevice(id: "d2", name: "Mac 2", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let (one, two) = (one, two)
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), talkMic: mic,
                                    connections: { $0 == "d1" ? one : two }, freeBytes: { 100_000_000_000 })
        fleet.tiles.forEach { $0.link = .connected }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func picture(_ width: Int, _ height: Int) -> LabPicture {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return LabPicture(buffer: buffer!, hostTime: LabTakeClock.hostNow())
    }

    private func wait(for state: LabTakeState, seconds: Double = 30) async throws {
        let end = Date().addingTimeInterval(seconds)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    private func stopAndWait() async throws {
        fleet.stopWithoutAsking()
        try await wait(for: .idle, seconds: 60)
    }

    // MARK: No camera

    func testALostCameraIsNotWaitedFor() async throws {
        fleet.startTimeout = 60
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .starting)
        fleet.handle(.source(name: "camera", connected: false, detail: "Mac 1 has no camera."), device: "d1")
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d1")
        try await wait(for: .recording)
        XCTAssertFalse(fleet.notice?.contains("Recording started after") == true, fleet.notice ?? "")
        let take = LabTakeFiles.takeURL(name: "Take 1", in: try XCTUnwrap(fleet.folder))
        try await stopAndWait()
        XCTAssertTrue(LabEventStore.load(for: take).contains { $0.payload.reason == "camera lost" })
    }

    func testACameraThatIsNotAllowedIsNotWaitedFor() {
        fleet.tiles[0].permissions = HelperPermissions(screen: true, camera: false, mic: true, accessibility: true, input: true)
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d1")
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .recording)
        fleet.stopWithoutAsking()
    }

    func testANewFullSessionIsAskedAboutItsCameraAgain() {
        let tile = fleet.tiles[0]
        tile.lostSources = ["camera"]
        fleet.handle(.streaming(preview: true), device: "d1")
        XCTAssertEqual(tile.lostSources, ["camera"])
        fleet.handle(.streaming(preview: false), device: "d1")
        XCTAssertEqual(tile.lostSources, [])
    }

    // MARK: Not responding

    func testInputForASilentMachineIsSaidToBePausedOnce() async {
        let tile = fleet.tiles[0]
        tile.inControl = true
        tile.silentSeconds = 7
        fleet.controlInput(.button(x: 0.5, y: 0.5, button: .left, action: .down), on: tile)
        XCTAssertEqual(fleet.notice, "Mac 1 isn\u{2019}t responding; input paused")
        fleet.notice = nil
        fleet.controlInput(.key(name: "a", down: true, modifiers: []), on: tile)
        XCTAssertNil(fleet.notice)
        one.commands = []
        fleet.sendTyped([], to: tile)
        let typed = await fleet.typeText("hello", on: tile)
        XCTAssertFalse(typed.ok)
        XCTAssertEqual(one.commands, [])
    }

    func testARecordingStartsWithoutTheSilentMachineWhichJoinsWhenBack() async throws {
        fleet.startTimeout = 60
        fleet.tiles[1].silentSeconds = 8
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d2")     // old: from before it went quiet
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d1")
        fleet.mediaSink.labPicture(picture(640, 480), track: .camera, device: "d1")
        XCTAssertNil(fleet.recordBlockReason(["d1", "d2"]))
        fleet.record(["d1", "d2"])
        XCTAssertEqual(fleet.state, .recording, "not waited for")
        XCTAssertEqual(fleet.recordedTiles.map(\.id), ["d1", "d2"])
        XCTAssertEqual(fleet.notice, "Mac 2 isn\u{2019}t responding. It joins the recording when back.")
        XCTAssertFalse(fleet.mediaSink as? LabMediaRouter == nil)
        XCTAssertEqual((fleet.mediaSink as? LabMediaRouter)?.has(.screen, device: "d2"), false, "the old picture is not recorded")

        try await Task.sleep(nanoseconds: 500_000_000)
        fleet.tiles[1].silentSeconds = nil
        fleet.handle(.connected, device: "d2")
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d2")
        let folder = try XCTUnwrap(fleet.folder)
        let name = fleet.tiles[1].folderName
        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        let screen = LabTakeFiles.layersFolder(device: name, for: take).appendingPathComponent(LayerStore.screenName)
        // Its writer opens on the recorder's next tick; wait for that, not for a guess at how long it takes.
        let end = Date().addingTimeInterval(30)
        while !FileManager.default.fileExists(atPath: screen.path), Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        try await stopAndWait()

        let events = LabEventStore.load(for: take).filter { $0.device == "d2" }
        let lost = try XCTUnwrap(events.first { $0.kind == .linkLost })
        XCTAssertEqual(lost.t, 0)
        let back = try XCTUnwrap(events.first { $0.kind == .linkRegained })
        XCTAssertGreaterThan(back.t, 300)
        XCTAssertTrue(FileManager.default.fileExists(atPath: screen.path), "its track begins when it returns")
    }

    func testASilentMachineCannotBeTheWholeRecording() {
        fleet.tiles[0].silentSeconds = 8
        fleet.tiles[1].silentSeconds = 8
        fleet.tiles[1].link = .ready                                // reconnecting
        fleet.tiles[0].lostAt = Date()
        XCTAssertEqual(fleet.recordBlockReason(["d1"]),
                       "\(LabLivenessRules.lost("Mac 1", since: fleet.tiles[0].lostAt!)). Check that it is awake and has internet.")
        XCTAssertEqual(fleet.recordBlockReason(["d1", "d2"]), "None of these machines is responding.")
        fleet.record(["d1", "d2"])
        XCTAssertEqual(fleet.state, .idle)
        XCTAssertNil(fleet.session)
    }

    // MARK: Talk

    private func latch(_ ids: [String]) {
        fleet.talkDown(ids, source: .pointer, at: 0)
        fleet.talkUp(.pointer, at: 0.1)
    }

    func testALatchedTalkEndsAfterTheGraceAndDoesNotComeBack() {
        latch(["d1"])
        XCTAssertTrue(mic.open)
        fleet.handle(.lost(reason: "The link to Mac 1 was lost."), device: "d1")
        let now = LabTakeClock.hostNow()
        fleet.checkTalkLinks(now: now)
        fleet.checkTalkLinks(now: now + LabControlRoomModel.talkLinkGrace - 0.1)
        XCTAssertNotNil(fleet.talkTarget, "still inside the grace")
        fleet.checkTalkLinks(now: now + LabControlRoomModel.talkLinkGrace)
        XCTAssertNil(fleet.talkTarget)
        XCTAssertNil(fleet.talkingWords)
        XCTAssertFalse(fleet.tiles[0].talking)
        XCTAssertFalse(mic.open)
        XCTAssertEqual(one.talk, [.talk(on: true), .talk(on: false)], "so the connection does not start it again")
        fleet.handle(.connected, device: "d1")
        fleet.checkTalkLinks(now: now + 30)
        XCTAssertNil(fleet.talkTarget)
        XCTAssertEqual(one.talk.count, 2)
        // The next click starts a new talk.
        latch(["d1"])
        XCTAssertNotNil(fleet.talkTarget)
    }

    func testAShortDropLeavesTheTalkAlone() {
        latch(["d1"])
        let tile = fleet.tiles[0]
        tile.silentSeconds = 6
        let now = LabTakeClock.hostNow()
        fleet.checkTalkLinks(now: now)
        tile.silentSeconds = nil
        fleet.checkTalkLinks(now: now + 1)
        tile.silentSeconds = 6
        fleet.checkTalkLinks(now: now + 10)
        XCTAssertNotNil(fleet.talkTarget, "the count starts again at each drop")
        XCTAssertTrue(mic.open)
    }

    func testOnlyTheLostMachineLeavesATalkToSeveral() {
        latch(["d1", "d2"])
        fleet.tiles[1].linkIsDown = true
        let now = LabTakeClock.hostNow()
        fleet.checkTalkLinks(now: now)
        fleet.checkTalkLinks(now: now + 10)
        XCTAssertEqual(fleet.talkIDs, ["d1"])
        XCTAssertTrue(mic.open)
        XCTAssertEqual(two.talk, [.talk(on: true), .talk(on: false)])
        XCTAssertEqual(one.talk, [.talk(on: true)])
    }

    func testADroppedMachinesTalkEndsInItsLane() async throws {
        fleet.startTimeout = 0
        fleet.record(["d1", "d2"])
        XCTAssertEqual(fleet.state, .recording)
        latch(["d1", "d2"])
        try await Task.sleep(nanoseconds: 100_000_000)
        fleet.tiles[1].linkIsDown = true
        let now = LabTakeClock.hostNow()
        fleet.checkTalkLinks(now: now)
        fleet.checkTalkLinks(now: now + 10)
        try await Task.sleep(nanoseconds: 300_000_000)
        fleet.endTalk()
        let take = LabTakeFiles.takeURL(name: "Take 1", in: try XCTUnwrap(fleet.folder))
        try await stopAndWait()

        let events = LabEventStore.load(for: take)
        func talk(_ device: String?) -> LabLaneBar? {
            LabLaneRules.speech(events: events, device: device, totalMs: 60_000).first { $0.source == .controlRoom }
        }
        let dropped = try XCTUnwrap(talk("d2")), stayed = try XCTUnwrap(talk("d1")), whole = try XCTUnwrap(talk(nil))
        XCTAssertLessThan(dropped.endMs, stayed.endMs - 200, "the dropped machine stops being talked to")
        XCTAssertEqual(whole.endMs, stayed.endMs, "the talk itself goes on")
    }

    func testATakeBegunAfterADropDoesNotSayThatMachineIsTalkedTo() async throws {
        latch(["d1", "d2"])
        fleet.tiles[1].linkIsDown = true
        let now = LabTakeClock.hostNow()
        fleet.checkTalkLinks(now: now)
        fleet.checkTalkLinks(now: now + 10)
        fleet.tiles[1].linkIsDown = false
        fleet.startTimeout = 0
        fleet.record(["d1", "d2"])
        let take = LabTakeFiles.takeURL(name: "Take 1", in: try XCTUnwrap(fleet.folder))
        try await stopAndWait()
        let bars = LabLaneRules.speech(events: LabEventStore.load(for: take), device: "d2", totalMs: 60_000)
        XCTAssertEqual(bars.filter { $0.source == .controlRoom }, [])
    }
}
