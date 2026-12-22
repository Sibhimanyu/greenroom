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

    private func finishStopping(_ fleet: LabControlRoomModel) async throws {
        let end = Date().addingTimeInterval(20)
        while fleet.state != .idle, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(fleet.state, .idle)
    }

    func testEveryPairedMachineHasATileAndNothingIsSaved() {
        let fleet = LabControlRoomModel(hub: hub, store: store)
        XCTAssertEqual(fleet.tiles.map(\.id), ["d1", "d2", "d3", "d4", "d5"])
        XCTAssertEqual(fleet.tiles.map(\.label), ["Mac 1", "Mac 2", "Mac 3", "Mac 4", "Mac 5"])
        XCTAssertNil(fleet.session)
        XCTAssertEqual(store.list(), [])
        hub.remove(id: "d2")
        fleet.syncTiles(hub.paired)
        XCTAssertEqual(fleet.tiles.map(\.id), ["d1", "d3", "d4", "d5"])
    }

    func testRenamingKeepsTheSameTile() {
        let fleet = LabControlRoomModel(hub: hub, store: store)
        let tile = fleet.tiles[0]
        hub.rename(id: "d1", to: "Lab-01")
        fleet.syncTiles(hub.paired)
        XCTAssertTrue(fleet.tiles[0] === tile)
        XCTAssertEqual(tile.label, "Lab-01")
    }

    func testARecordingIsOneSessionOfTheMachinesRecorded() async throws {
        let fleet = LabControlRoomModel(hub: hub, store: store)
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
        fleet.stop()
        try await finishStopping(fleet)
        XCTAssertNil(fleet.session)
        XCTAssertEqual(fleet.lastSaved?.folderName, session.folderName)
        XCTAssertTrue(fleet.recordedTiles.isEmpty)
        XCTAssertEqual(hub.sessionDevices, [])

        fleet.record(["d1"])
        let second = try XCTUnwrap(fleet.session)
        XCTAssertNotEqual(second.folderName, session.folderName)
        XCTAssertEqual(store.list().count, 2)
        fleet.stop()
        try await finishStopping(fleet)
    }

    func testFiveMachinesCannotBeRecordedTogether() {
        let fleet = LabControlRoomModel(hub: hub, store: store)
        fleet.tiles.forEach { $0.link = .connected }
        XCTAssertEqual(fleet.recordAllBlockReason, LabRecordRules.tooMany)
        fleet.record(fleet.tiles.map(\.id))
        XCTAssertNil(fleet.session)
        XCTAssertNil(fleet.recordBlockReason(["d1", "d2", "d3", "d4"]))
    }

    func testTheSettingsOptionsAreRead() async throws {
        let fleet = LabControlRoomModel(hub: hub, store: store, options: { LabSessionOptions(recordCamera: false, calibrateGaze: false) })
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        let session = try XCTUnwrap(fleet.session)
        XCTAssertEqual(store.file(in: session.folderName)?.recordCamera, false)
        fleet.stop()
        try await finishStopping(fleet)
    }

    func testAWindowOrListeningDoesNotBlockAnUpdate() {
        let fleet = LabControlRoomModel(hub: hub, store: store)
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

    func testControlAskedBeforeThePictureRunsWaitsAndEndsWithTheWindow() {
        let fleet = LabControlRoomModel(hub: hub, store: store)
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
        let fleet = LabControlRoomModel(hub: hub, store: store)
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
