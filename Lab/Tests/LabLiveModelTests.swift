//
//  LabLiveModelTests.swift
//
//  The control room as a live view (R47) and its levels (R49), with a hub that has no network: nothing is written until Record.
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

    private func paired(_ n: Int) -> LabPairedDevice { hub.paired[n - 1] }

    func testDevicesJoinOnePageUpToFourAndNothingIsSaved() {
        let room = LabControlRoomModel(live: hub, store: store)
        (1...4).forEach { room.add(paired($0)) }
        room.add(paired(2))
        XCTAssertEqual(room.tiles.map(\.id), ["d1", "d2", "d3", "d4"])
        XCTAssertEqual(room.tiles.map(\.label), ["Tester 1", "Tester 2", "Tester 3", "Tester 4"])
        room.add(paired(5))
        XCTAssertEqual(room.tiles.count, 4)
        XCTAssertEqual(room.notice, LabLiveRules.fullReason)
        XCTAssertNil(room.session)
        XCTAssertEqual(store.list(), [])
    }

    func testClosingATileBeforeRecordForgetsIt() {
        let room = LabControlRoomModel(live: hub, store: store)
        room.add(paired(1)); room.add(paired(2))
        room.remove(room.tiles[0])
        XCTAssertEqual(room.tiles.map(\.id), ["d2"])
        XCTAssertEqual(room.file.devices.map(\.id), ["d2"])
        room.add(paired(3))
        XCTAssertEqual(room.tiles.map(\.label), ["Tester 2", "Tester 1"])
    }

    func testRecordMakesASessionAndLaterDevicesJoinIt() async throws {
        let room = LabControlRoomModel(live: hub, store: store)
        room.add(paired(1))
        room.record()
        XCTAssertNil(room.session, "nothing connected: nothing recorded, nothing saved")
        room.tiles[0].link = .connected
        room.record()
        let session = try XCTUnwrap(room.session)
        XCTAssertEqual(room.state, .recording)
        XCTAssertEqual(store.list().map(\.folderName), [session.folderName])
        XCTAssertNotNil(room.removeBlockReason(for: room.tiles[0]))
        room.add(paired(2))
        XCTAssertNil(room.removeBlockReason(for: room.tiles[1]), "not in this take")
        XCTAssertEqual(store.file(in: session.folderName)?.devices.map(\.id), ["d1", "d2"])
        room.stop()
        let end = Date().addingTimeInterval(20)
        while room.state != .idle, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(room.state, .idle)
        room.remove(room.tiles[0])
        XCTAssertEqual(store.file(in: session.folderName)?.devices.map(\.id), ["d1", "d2"], "a saved session keeps its devices")
    }

    func testLevelsAreSentOnlyWhereReportedAndLogged() {
        let room = LabControlRoomModel(live: hub, store: store)
        room.add(paired(1))
        let tile = room.tiles[0]
        room.setVolume(0.5, muted: false, on: tile, commit: true)
        XCTAssertNil(tile.levels, "a device that never reported has no volume to set")
        tile.levels = LabDeviceLevels(volume: 0.2, muted: false, brightness: nil)
        room.setVolume(3, muted: true, on: tile, commit: true)
        XCTAssertEqual(tile.levels, LabDeviceLevels(volume: 1, muted: true, brightness: nil))
        room.setBrightness(0.5, on: tile, commit: true)
        XCTAssertNil(tile.levels?.brightness)
    }
}
