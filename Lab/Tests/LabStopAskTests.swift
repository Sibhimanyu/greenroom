//
//  LabStopAskTests.swift
//
//  Every Stop recording asks first (docs/specs/lab-merge.md M9): pressing it only puts the question where it was
//  pressed. The one call that stops without asking says so in its name.
//
import XCTest

@MainActor
final class LabStopAskTests: XCTestCase {
    private var dir: URL!
    private var fleet: LabControlRoomModel!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-stop-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Ada", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                    freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
        fleet.tiles[0].link = .connected
        fleet.record(["d1"])
        try await wait(for: .recording)
    }

    override func tearDown() async throws {
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
        try? FileManager.default.removeItem(at: dir)
    }

    private func wait(for state: LabTakeState) async throws {
        let end = Date().addingTimeInterval(30)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    func testAskingStopsNothing() {
        for place in [LabStopPlace.main, .session, .menu] {
            fleet.askToStop(in: place)
            XCTAssertEqual(fleet.stopQuestion, place)
            XCTAssertEqual(fleet.state, .recording)
        }
        fleet.answerStop(false)
        XCTAssertNil(fleet.stopQuestion)
        XCTAssertEqual(fleet.state, .recording)
    }

    func testYesStops() async throws {
        fleet.askToStop(in: .menu)
        fleet.answerStop(true)
        XCTAssertNil(fleet.stopQuestion)
        XCTAssertEqual(fleet.state, .saving)
    }

    func testAQuestionGoesWhenTheRecordingStopsByItselfAndNoneIsAskedWhenNothingRecords() async throws {
        fleet.askToStop(in: .main)
        fleet.stopWithoutAsking()
        XCTAssertNil(fleet.stopQuestion)
        try await wait(for: .idle)
        fleet.askToStop(in: .main)
        XCTAssertNil(fleet.stopQuestion)
    }
}
