//
//  LabTakeLeaveTests.swift
//
//  A laptop that leaves during a recording (docs/specs/lab-merge.md M8): its part of the take is ended and saved with
//  everything a normal Stop does, the others go on, and the take keeps its own list of what it records.
//
import XCTest

@MainActor
final class LabTakeLeaveTests: XCTestCase {
    private var dir: URL!
    private var hub: LabDeviceHub!
    private var store: LabSessionStore!
    private var saved: [[String]] = []

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-leave-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Ada", pairedAt: 0), LabPairedDevice(id: "d2", name: "Grace", pairedAt: 0)])
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        store = LabSessionStore(root: dir.appendingPathComponent("sessions"))
        saved = []
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func room(_ ids: [String], timeout: Double = 0) async throws -> LabControlRoomModel {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = timeout
        fleet.onTakeSaved = { [weak self] _, _, folders in self?.saved.append(folders.sorted()) }
        for tile in fleet.tiles { tile.link = .connected }
        fleet.record(ids)
        if timeout == 0 { try await wait(for: .recording, in: fleet) }
        return fleet
    }

    private func wait(for state: LabTakeState, in fleet: LabControlRoomModel) async throws {
        let end = Date().addingTimeInterval(30)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    /// What `LabDeviceHub` does to the tiles when `id` is no longer a machine.
    private func gone(_ id: String, _ fleet: LabControlRoomModel) { fleet.syncTiles(hub.paired.filter { $0.id != id }) }

    private func sections(of folder: String, in fleet: LabControlRoomModel, session: String, take: String) -> [LabSectionTime] {
        LabSectionRun.load(from: LabTakeFiles.sectionsURL(device: folder, for: LabTakeFiles.takeURL(name: take, in: store.folder(session))))?.sections ?? []
    }

    func testTheOnlyLaptopLeavingStopsAndSavesTheTake() async throws {
        let fleet = try await room(["d1"])
        let session = try XCTUnwrap(fleet.session?.folderName), take = try XCTUnwrap(fleet.takeName)
        fleet.addSection(on: fleet.tiles[0], surface: UUID())
        gone("d1", fleet)
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(saved, [["Ada"]])
        XCTAssertEqual(fleet.lastSaved?.folderName, session)
        let kept = sections(of: "Ada", in: fleet, session: session, take: take)
        XCTAssertEqual(kept.count, 1)
        XCTAssertNotNil(kept.first?.to, "the last section has its end")
    }

    func testOneOfTwoLeavingEndsItsPartAndTheOtherGoesOn() async throws {
        let fleet = try await room(["d1", "d2"])
        let session = try XCTUnwrap(fleet.session?.folderName), take = try XCTUnwrap(fleet.takeName)
        fleet.addSection(on: fleet.tiles[0], everywhere: true, surface: UUID())
        gone("d1", fleet)
        XCTAssertEqual(fleet.state, .recording)
        XCTAssertEqual(fleet.recordedTiles.map(\.id), ["d2"])
        XCTAssertNotNil(sections(of: "Ada", in: fleet, session: session, take: take).first?.to, "ended when it left")
        XCTAssertNil(sections(of: "Grace", in: fleet, session: session, take: take).first?.to, "still running")
        fleet.stopWithoutAsking()
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(saved, [["Ada", "Grace"]], "the take remembers the one that left")
    }

    func testWhatTheWindowSaysAndTheWayToTheRecording() async throws {
        let fleet = try await room(["d1"])
        fleet.laptopLeaving("d1", .bookingOver)
        XCTAssertEqual(fleet.ended?.sentence, "Your booking of Ada is over, so the recording stopped. It is being saved.")
        gone("d1", fleet)
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(fleet.ended?.sentence, "Your booking of Ada is over, so the recording stopped and was saved.")
        XCTAssertEqual(fleet.ended?.session, fleet.lastSaved)
        XCTAssertEqual(saved, [["Ada"]], "leaving and then going from the tiles saves once")
    }

    func testSignedOutWithOneOfTwoThenTheOtherStopsByHand() async throws {
        let fleet = try await room(["d1", "d2"])
        fleet.laptopLeaving("d1", .signedOut)
        XCTAssertEqual(fleet.ended?.sentence, "You were signed out, so the recording of Ada ended and is kept. The others are still recording.")
        fleet.mediaSink.labInput(LabInputEvent(kind: .key("a"), hostTime: LabTakeClock.hostNow()), device: "d1")
        fleet.stopWithoutAsking()
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(fleet.ended?.sentence, "You were signed out, so the recording of Ada ended early. It is saved with the rest.")
        XCTAssertNotNil(fleet.ended?.session)
    }

    func testALostLinkKeepsRecording() async throws {
        let fleet = try await room(["d1"])
        fleet.tiles[0].link = .notConnected
        fleet.syncLinks()
        XCTAssertEqual(fleet.state, .recording)
        XCTAssertEqual(fleet.recordedTiles.map(\.id), ["d1"])
        XCTAssertNil(fleet.ended)
        fleet.stopWithoutAsking()
        try await wait(for: .idle, in: fleet)
    }

    func testTheOnlyOneLeavingWhileStartingRecordsNothing() async throws {
        let fleet = try await room(["d1"], timeout: 60)
        XCTAssertEqual(fleet.state, .starting)
        fleet.laptopLeaving("d1", .accessTaken)
        XCTAssertEqual(fleet.state, .idle)
        XCTAssertEqual(fleet.ended?.sentence, "You can no longer use Ada before the recording began, so nothing was recorded.")
        XCTAssertNil(fleet.ended?.session)
        XCTAssertEqual(store.list(), [])
    }

    func testOneOfTwoLeavingWhileStartingLeavesItOut() async throws {
        let fleet = try await room(["d1", "d2"], timeout: 1)
        XCTAssertEqual(fleet.state, .starting)
        fleet.laptopLeaving("d1", .sessionEnded)
        gone("d1", fleet)
        try await wait(for: .recording, in: fleet)
        let session = try XCTUnwrap(fleet.session?.folderName)
        XCTAssertEqual(store.file(in: session)?.devices.map(\.id), ["d2"])
        fleet.stopWithoutAsking()
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(saved, [["Grace"]])
    }

    func testLeavingWhileSavingChangesNothing() async throws {
        let fleet = try await room(["d1"])
        fleet.stopWithoutAsking()
        XCTAssertEqual(fleet.state, .saving)
        fleet.laptopLeaving("d1", .bookingOver)
        gone("d1", fleet)
        try await wait(for: .idle, in: fleet)
        XCTAssertEqual(saved, [["Ada"]])
        XCTAssertEqual(fleet.ended?.sentence, "Your booking of Ada is over. The recording was saved.")
    }

    func testEndingTheSessionRightAfterStopNeedsNoSentence() async throws {
        let fleet = try await room(["d1"])
        fleet.stopWithoutAsking()
        fleet.laptopLeaving("d1", .byPerson)
        gone("d1", fleet)
        try await wait(for: .idle, in: fleet)
        XCTAssertNil(fleet.ended)
    }
}
