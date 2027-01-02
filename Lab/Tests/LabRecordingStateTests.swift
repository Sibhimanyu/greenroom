//
//  LabRecordingStateTests.swift
//
//  The laptop's menu bar says Recording when this Mac records (docs/specs/lab-merge.md M7): `recording.state`, to a
//  laptop that says it takes it, at the start and stop of a take, again after a lost link, and off when it leaves.
//
import XCTest

@MainActor
final class LabRecordingStateTests: XCTestCase {
    private final class Connection: LabAgentConnection {
        let deviceID: String
        var commands: [LabHostCommand] = []
        init(_ id: String) { deviceID = id }
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
        var told: [LabHostCommand] { commands.filter { if case .recordingState = $0 { return true }; return false } }
    }

    private var dir: URL!
    private var hub: LabDeviceHub!
    private var fleet: LabControlRoomModel!
    private var links: [String: Connection] = [:]
    private let on = LabHostCommand.recordingState(on: true, screen: true, camera: true, mic: true, sound: true)
    private let off = LabHostCommand.recordingState(on: false, screen: false, camera: false, mic: false, sound: false)

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-state-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Ada", pairedAt: 0), LabPairedDevice(id: "d2", name: "Grace", pairedAt: 0)])
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        links = ["d1": Connection("d1"), "d2": Connection("d2")]
        link("d1", up: true, capabilities: ["recording.state", "system_audio"])
        link("d2", up: true, capabilities: ["system_audio"])
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                    connections: { [weak self] id in self?.links[id] }, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
        fleet.syncLinks()
    }

    override func tearDown() async throws {
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
        try? FileManager.default.removeItem(at: dir)
    }

    private func link(_ id: String, up: Bool, capabilities: LabCapabilities) {
        hub.statusOverride[id] = LabAgentStatus(reachable: up, linked: up, system: "macOS 15", capabilities: up ? capabilities : [])
        hub.refreshStatuses()
    }

    private func wait(for state: LabTakeState) async throws {
        let end = Date().addingTimeInterval(30)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    private func record() async throws {
        fleet.record(["d1", "d2"])
        try await wait(for: .recording)
    }

    func testToldAtTheStartAndAtTheStopOnlyWhenTheLaptopTakesIt() async throws {
        XCTAssertEqual(links["d1"]!.told, [], "nothing to say before a take")
        try await record()
        fleet.syncLinks()
        XCTAssertEqual(links["d1"]!.told, [on], "once")
        fleet.stopWithoutAsking()
        XCTAssertEqual(links["d1"]!.told, [on, off])
        XCTAssertEqual(links["d2"]!.told, [])
    }

    func testToldAgainAfterALostLink() async throws {
        try await record()
        link("d1", up: false, capabilities: [])
        fleet.syncLinks()
        link("d1", up: true, capabilities: ["recording.state", "system_audio"])
        fleet.syncLinks()
        XCTAssertEqual(links["d1"]!.told, [on, on])
    }

    func testALaptopThatComesBackAfterTheStopHearsItIsOff() async throws {
        try await record()
        link("d1", up: false, capabilities: [])
        fleet.syncLinks()
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
        link("d1", up: true, capabilities: ["recording.state", "system_audio"])
        fleet.syncLinks()
        XCTAssertEqual(links["d1"]!.told, [on, off])
    }

    func testALaptopThatLeavesIsToldOffAndOneThatJoinsARunningTakeIsToldOn() async throws {
        fleet.record(["d1", "d2"])
        try await wait(for: .recording)
        fleet.laptopLeaving("d1", .byPerson)
        XCTAssertEqual(links["d1"]!.told, [on, off])

        // One that was not answering at the start joins when back.
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
        link("d1", up: false, capabilities: [])
        fleet.syncLinks()
        links["d1"]!.commands = []
        fleet.tiles[0].link = .connected
        fleet.tiles[0].silentSeconds = 12
        fleet.record(["d1", "d2"])
        try await wait(for: .recording)
        XCTAssertEqual(links["d1"]!.told, [])
        link("d1", up: true, capabilities: ["recording.state", "system_audio"])
        fleet.syncLinks()
        XCTAssertEqual(links["d1"]!.told, [on])
    }

    func testTheWireForm() {
        XCTAssertEqual(LabWire.recordingState(on: true, screen: true, camera: false, mic: true, sound: false),
                       #"{"camera":false,"mic":true,"on":true,"screen":true,"sound":false,"type":"recording.state"}"#)
    }
}
