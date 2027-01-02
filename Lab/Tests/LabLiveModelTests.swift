//
//  LabLiveModelTests.swift
//
//  The fleet model with a hub that has no network: one tile per paired machine, nothing on disk until Record, one session
//  per recording, levels (R49), control asked before the full picture runs, and what keeps an update from being offered.
//
import XCTest

@MainActor
final class LabLiveModelTests: XCTestCase {
    private var dir: URL!
    private var hub: LabDeviceHub!
    private var store: LabSessionStore!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-live-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save((1...5).map { LabPairedDevice(id: "d\($0)", name: "Mac \($0)", pairedAt: 0) })
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        store = LabSessionStore(root: dir.appendingPathComponent("sessions"))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// A room that records at once: there are no pictures to wait for in these tests.
    private func room(options: @escaping () -> LabSessionOptions = { LabSessionOptions() }) -> LabControlRoomModel {
        let fleet = LabControlRoomModel(hub: hub, store: store, options: options, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
        return fleet
    }

    private func picture(_ width: Int, _ height: Int) -> LabPicture {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return LabPicture(buffer: buffer!, hostTime: LabTakeClock.hostNow())
    }

    private func wait(for state: LabTakeState, in fleet: LabControlRoomModel) async throws {
        let end = Date().addingTimeInterval(30)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    func testTheTakeBeginsWhenTheFullScreenPictureArrives() async throws {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 60
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .starting)
        XCTAssertNil(fleet.takeName, "nothing is on the take clock yet")
        XCTAssertNotNil(fleet.recordBlockReason(["d1"]))
        fleet.mediaSink.labPicture(picture(640, 480), track: .camera, device: "d1")
        fleet.mediaSink.labPicture(picture(640, 412), track: .screen, device: "d1")   // the grid preview's picture
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(fleet.state, .starting, "the camera and a small preview picture are not the screen")
        XCTAssertEqual(fleet.clockMs, 0)
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d1")
        try await wait(for: .recording, in: fleet)
        XCTAssertNil(fleet.notice)
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
    }

    func testAMachineThatStaysSilentIsNamedAndTheTakeStartsAnyway() async throws {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0.2
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .starting)
        try await wait(for: .recording, in: fleet)
        XCTAssertTrue(fleet.notice?.contains("Mac 1 had sent no screen or camera picture") == true, fleet.notice ?? "nil")
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
    }

    func testStopWhileStartingKeepsNothing() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .starting)
        fleet.stopWithoutAsking()
        XCTAssertEqual(fleet.state, .idle)
        XCTAssertNil(fleet.session)
        XCTAssertTrue(fleet.recordedTiles.isEmpty)
        XCTAssertEqual(store.list(), [])
        XCTAssertEqual(hub.sessionDevices, [])
    }

    func testFullPicturesAlreadyRunningStartTheTakeAtOnce() async throws {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.tiles[0].link = .connected
        fleet.mediaSink.labPicture(picture(1920, 1240), track: .screen, device: "d1")
        fleet.mediaSink.labPicture(picture(640, 480), track: .camera, device: "d1")
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .recording)
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
    }

    func testTheTakeSaysAtTheStartThatInputWasNotBeingRead() async throws {
        let fleet = room()
        fleet.tiles[0].link = .connected
        fleet.tiles[0].permissions = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: false)
        fleet.record(["d1"])
        try await wait(for: .recording, in: fleet)
        XCTAssertEqual(fleet.recordedWithoutInput.map(\.id), ["d1"])
        let take = LabTakeFiles.takeURL(name: try XCTUnwrap(fleet.takeName), in: try XCTUnwrap(fleet.folder))
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
        let events = LabEventStore.load(for: take)
        XCTAssertEqual(events.first { $0.kind == .inputState }?.payload.status, "off")
        XCTAssertTrue(LabInputRules.wasOff(events, device: "d1"))
    }

    private func finishStopping(_ fleet: LabControlRoomModel) async throws {
        let end = Date().addingTimeInterval(60)
        while fleet.state != .idle, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(fleet.state, .idle)
    }

    func testARecordingDoesNotStartOnAFullDisk() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 1_000_000_000 })
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .idle)
        XCTAssertNil(fleet.session, "nothing is made on disk")
        XCTAssertEqual(fleet.notice, LabStorageRules.noSpaceToRecordSentence)
    }

    func testEveryPairedMachineHasATileAndNothingIsSaved() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        XCTAssertEqual(fleet.tiles.map(\.id), ["d1", "d2", "d3", "d4", "d5"])
        XCTAssertEqual(fleet.tiles.map(\.label), ["Mac 1", "Mac 2", "Mac 3", "Mac 4", "Mac 5"])
        XCTAssertNil(fleet.session)
        XCTAssertEqual(store.list(), [])
        hub.remove(id: "d2")
        fleet.syncTiles(hub.paired)
        XCTAssertEqual(fleet.tiles.map(\.id), ["d1", "d3", "d4", "d5"])
    }

    func testRenamingKeepsTheSameTile() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        hub.rename(id: "d1", to: "Lab-01")
        fleet.syncTiles(hub.paired)
        XCTAssertTrue(fleet.tiles[0] === tile)
        XCTAssertEqual(tile.label, "Lab-01")
    }

    func testARecordingIsOneSessionOfTheMachinesRecorded() async throws {
        let fleet = room()
        fleet.record(["d1"])
        XCTAssertNil(fleet.session, "nothing connected: nothing recorded, nothing saved")
        fleet.tiles[0].link = .connected
        fleet.tiles[2].link = .connected
        fleet.record(["d1", "d2", "d3"])
        let session = try XCTUnwrap(fleet.session)
        XCTAssertEqual(fleet.state, .recording)
        XCTAssertEqual(fleet.recordedTiles.map(\.id), ["d1", "d3"], "only the connected ones are recorded")
        XCTAssertEqual(store.file(in: session.folderName)?.testerLabels, ["Mac 1", "Mac 3"])
        XCTAssertEqual(hub.sessionDevices, ["d1", "d3"], "a recorded machine is not offered an update")
        XCTAssertEqual(fleet.recordBlockReason(["d4"]), LabRecordRules.alreadyRunning)
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
        XCTAssertNil(fleet.session)
        XCTAssertEqual(fleet.lastSaved?.folderName, session.folderName)
        XCTAssertTrue(fleet.recordedTiles.isEmpty)
        XCTAssertEqual(hub.sessionDevices, [])

        fleet.record(["d1"])
        let second = try XCTUnwrap(fleet.session)
        XCTAssertNotEqual(second.folderName, session.folderName)
        XCTAssertEqual(store.list().count, 2)
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
    }

    func testMarkingWritesNotesAndUndoTakesThemBack() async throws {
        let fleet = room()
        fleet.tiles[0].link = .connected
        fleet.tiles[1].link = .connected
        XCTAssertNil(fleet.mark(.bug, scope: .grid([])), "nothing records")
        fleet.record(["d1", "d2"])
        let folder = store.folder(try XCTUnwrap(fleet.session).folderName)
        let take = LabTakeFiles.takeURL(name: try XCTUnwrap(fleet.takeName), in: folder)

        let everyone = try XCTUnwrap(fleet.mark(.confused, scope: .grid([])))
        XCTAssertEqual(everyone.noteIDs.count, 1)
        XCTAssertTrue(everyone.text.contains("all machines"))
        XCTAssertNil(fleet.mark(.bug, scope: .machine("d3")))
        let one = try XCTUnwrap(fleet.mark(.bug, scope: .machine("d2")))
        XCTAssertEqual(fleet.notes(about: fleet.tiles[1]).count, 2)
        XCTAssertTrue(fleet.addWords("button does nothing", to: one))
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).map(\.text), ["", "button does nothing"])

        fleet.undoMark()
        XCTAssertNil(fleet.lastMark)
        XCTAssertEqual(ScreenroomNotesFile.load(in: folder).count, 1)
        XCTAssertEqual(fleet.takeNotes.count, 1)
        XCTAssertFalse(LabEventStore.load(for: take).contains { one.eventIDs.contains($0.id) })
        XCTAssertFalse(fleet.addWords("late", to: one))

        let late = try XCTUnwrap(fleet.mark(.quote, scope: .grid(["d1"])))
        fleet.undoMark(now: late.markedAt.addingTimeInterval(6))
        XCTAssertEqual(fleet.takeNotes.count, 2, "past the window it stays")
        fleet.stopWithoutAsking()
        XCTAssertNil(fleet.lastMark)
        try await finishStopping(fleet)
        let events = LabEventStore.load(for: take)
        XCTAssertEqual(events.filter { $0.kind == .note }.count, 2)
        XCTAssertEqual(LabNotesFile.marks(in: folder).values.map(\.tag).sorted { $0.rawValue < $1.rawValue }, [.confused, .quote])
    }

    func testFiveMachinesCannotBeRecordedTogether() {
        let fleet = room()
        fleet.tiles.forEach { $0.link = .connected }
        XCTAssertEqual(fleet.recordAllBlockReason, LabRecordRules.tooMany)
        fleet.record(fleet.tiles.map(\.id))
        XCTAssertNil(fleet.session)
        XCTAssertNil(fleet.recordBlockReason(["d1", "d2", "d3", "d4"]))
    }

    func testTheSettingsOptionsAreRead() async throws {
        let fleet = room(options: { LabSessionOptions(recordCamera: false) })
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        let session = try XCTUnwrap(fleet.session)
        XCTAssertEqual(store.file(in: session.folderName)?.recordCamera, false)
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
    }

    func testAWindowOrListeningDoesNotBlockAnUpdate() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.windowOpened("d1")
        fleet.setMuted(false, on: fleet.tiles[1])
        XCTAssertEqual(hub.sessionDevices, [], "only a recording or take control does")
        fleet.tiles[0].link = .connected
        fleet.takeControl(of: fleet.tiles[0], fullScreen: false)
        fleet.windowOpened("d3")
        XCTAssertEqual(hub.sessionDevices, ["d1"])
        fleet.windowClosed("d1")
        XCTAssertEqual(hub.sessionDevices, [])
    }

    /// One click to the recording: no take needed to calibrate, and every take after carries the gaze.
    func testGazeCalibratesWithoutATakeAndIsWrittenIntoTheNextOne() async throws {
        let agent = GazeAgent()
        let fleet = LabControlRoomModel(hub: hub, store: store, connections: { $0 == "d1" ? agent : nil }, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
        // Vision's stand-in: the features say where the eyes point, which the test moves with the dot.
        let eyes = GazeEyes()
        var tap: LabLiveGaze?
        // No model here: the basic method, so the test needs no weights whatever this Mac has installed.
        fleet.makeLiveGaze = { let made = LabLiveGaze(see: { _, t in LabGazeSeen(frame: eyes.frame(t)) }, net: { nil }, settle: 0); tap = made; return made }
        fleet.gazeModelAfterTake = { false }
        let tile = fleet.tiles[0]
        tile.link = .connected
        fleet.calibrateGaze(on: tile)
        XCTAssertTrue(tile.gaze.isActive)
        XCTAssertNotNil(fleet.gazeBlockReason(for: tile))
        fleet.feedGaze(.look(cameraReady: false, permissionMissing: true, nowMs: 0), tile)
        XCTAssertEqual(tile.gaze, .waitingPermission)
        fleet.feedGaze(.look(cameraReady: true, permissionMissing: false, nowMs: 100), tile)
        guard case .calibrating = tile.gaze else { return XCTFail("\(tile.gaze)") }
        let id = try XCTUnwrap(agent.calibrations.first)

        // Nine dots, fifteen frames each, sent through the router like camera pictures.
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &buffer)
        var host = LabTakeClock.hostNow() - 100
        var dots: [LabGazeShownDot] = []
        let router = fleet.mediaSink
        let gaze = try XCTUnwrap(tap)
        // Each frame is read before the eyes move on, however busy the Mac is: the gaze queue skips frames it has no time
        // for, and the eyes are read there. `drain` waits for the frame, the hop for what it sent to the main queue.
        func settle() async {
            gaze.drain()
            await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        }
        func feed(_ x: Double, _ y: Double) async {
            eyes.look(x, y)
            host += 0.1
            router.labPicture(LabPicture(buffer: buffer!, hostTime: host), track: .camera, device: "d1")
            await settle()
        }
        for p in LabGazePlan.points {
            let start = host + 0.05
            for _ in 0..<15 { await feed(p.x, p.y) }
            dots.append(LabGazeShownDot(x: p.x, y: p.y, startHost: start, endHost: host + 0.01))
        }
        router.labSignal(.gazeCalibrated(id: id, dots: dots, completed: true), device: "d1")
        try await wait { tile.gaze.isReady }
        guard case .ready(let error) = tile.gaze else { return XCTFail("\(tile.gaze)") }
        XCTAssertLessThan(error, 7)

        fleet.record(["d1"])
        XCTAssertEqual(fleet.state, .recording)
        let take = try XCTUnwrap(fleet.folder.map { LabTakeFiles.takeURL(name: fleet.takeName ?? "", in: $0) })
        // Live frames are stamped now, inside the take.
        host = LabTakeClock.hostNow()
        for _ in 0..<5 {
            eyes.look(0.5, 0.5)
            router.labPicture(LabPicture(buffer: buffer!, hostTime: LabTakeClock.hostNow()), track: .camera, device: "d1")
            await settle()
            try await Task.sleep(nanoseconds: 120_000_000)       // the tap takes about ten a second
        }
        fleet.stopWithoutAsking()
        try await finishStopping(fleet)
        let data = try Data(contentsOf: LabTakeFiles.gazeURL(device: tile.folderName, for: take))
        let file = try JSONDecoder().decode(LabGazeRules.File.self, from: data)
        XCTAssertFalse(file.t.isEmpty)
        XCTAssertNotNil(file.calibration)
        XCTAssertTrue(LabEventStore.load(for: take).contains { $0.kind == .gazeDone && $0.payload.reason == "good" })
        tile.heat.set(.gaze, true)
        XCTAssertFalse(fleet.liveHeatPoints(tile, .gaze).isEmpty)
        fleet.stopGaze(on: tile)
        XCTAssertEqual(tile.gaze, .none)
    }

    private func wait(_ done: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(30)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done())
    }

    func testControlAskedBeforeThePictureRunsWaitsAndEndsWithTheWindow() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        fleet.takeControl(of: tile, fullScreen: true)
        XCTAssertFalse(tile.controlPending, "not connected: nothing to control")
        tile.link = .connected
        fleet.windowOpened("d1")
        fleet.takeControl(of: tile, fullScreen: true)
        XCTAssertTrue(tile.controlPending)
        XCTAssertFalse(tile.inControl)
        XCTAssertTrue(tile.wantsFullScreen)
        fleet.windowClosed("d1")
        XCTAssertFalse(tile.controlPending)
        XCTAssertFalse(tile.wantsFullScreen)
    }

    func testLevelsAreSentOnlyWhereReportedAndLogged() {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        fleet.setVolume(0.5, muted: false, on: tile, commit: true)
        XCTAssertNil(tile.levels, "a device that never reported has no volume to set")
        tile.levels = LabDeviceLevels(volume: 0.2, muted: false, brightness: nil)
        fleet.setVolume(3, muted: true, on: tile, commit: true)
        XCTAssertEqual(tile.levels, LabDeviceLevels(volume: 1, muted: true, brightness: nil))
        fleet.setBrightness(0.5, on: tile, commit: true)
        XCTAssertNil(tile.levels?.brightness)
    }
}

private final class GazeEyes: @unchecked Sendable {
    private let lock = NSLock()
    private var at = (0.5, 0.5)
    func look(_ x: Double, _ y: Double) { lock.lock(); at = (x, y); lock.unlock() }
    func frame(_ t: Int) -> LabGazeFrame {
        lock.lock(); defer { lock.unlock() }
        return LabGazeFrame(t: t, features: [at.0, at.1, at.0, at.1, 0, 0, 0, 0.5, 0.5, 0.3], confidence: 1)
    }
}

/// An agent that only remembers which calibrations it was asked for.
private final class GazeAgent: LabAgentConnection {
    let deviceID = "d1"
    var calibrations: [String] = []
    func connect(sink: LabMediaSink) {}
    func disconnect() {}
    func send(_ command: LabHostCommand) {
        if case let .gazeCalibrate(id, _, _) = command { calibrations.append(id) }
    }
}
