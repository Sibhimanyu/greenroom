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

    private let takesIt: LabCapabilities = ["recording.state", "system_audio"]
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
        link("d1", up: true, capabilities: takesIt)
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

    /// `session.started` on this link.
    private func session(_ id: String, streams: [String] = ["screen", "camera", "mic", "sound"]) {
        fleet.handle(.sessionStreams(streams), device: id)
        fleet.handle(.streaming(preview: false), device: id)
    }

    private func record() async throws {
        fleet.record(["d1", "d2"])
        try await wait(for: .recording)
    }

    private func told(_ id: String = "d1") -> [LabHostCommand] { links[id]!.told }

    private func state(camera: Bool = true, mic: Bool = true, sound: Bool = true) -> LabHostCommand {
        .recordingState(on: true, screen: true, camera: camera, mic: mic, sound: sound)
    }

    func testToldAtTheStartAndAtTheStop() async throws {
        session("d1")
        XCTAssertEqual(told(), [], "nothing to say before a take")
        try await record()
        fleet.syncLinks()
        XCTAssertEqual(told(), [on], "once")
        fleet.stopWithoutAsking()
        XCTAssertEqual(told(), [on, off])
    }

    func testPausedIsOff() async throws {
        session("d1")
        try await record()
        fleet.pauseOrResume()
        XCTAssertEqual(told(), [on, off])
        fleet.pauseOrResume()
        XCTAssertEqual(told(), [on, off, on])
        fleet.pauseOrResume()
        fleet.stopWithoutAsking()
        XCTAssertEqual(told(), [on, off, on, off], "stopping while paused says nothing more")
    }

    func testNothingBeforeTheSessionHasStarted() async throws {
        try await record()
        fleet.syncLinks()
        XCTAssertEqual(told(), [])
        fleet.handle(.streaming(preview: true), device: "d1")
        XCTAssertEqual(told(), [], "a preview is not a session to say it in")
        session("d1")
        XCTAssertEqual(told(), [on])
    }

    func testASessionStartedAgainOnTheSameLinkIsToldAgain() async throws {
        session("d1")
        try await record()
        session("d1")
        XCTAssertEqual(told(), [on, on])
    }

    func testToldAgainAfterALostLink() async throws {
        session("d1")
        try await record()
        link("d1", up: false, capabilities: [])
        fleet.syncLinks()
        link("d1", up: true, capabilities: takesIt)
        fleet.syncLinks()
        XCTAssertEqual(told(), [on], "not before session.started on the new link")
        session("d1")
        XCTAssertEqual(told(), [on, on])
    }

    /// The agent forgets with the link, so there is nothing to take back.
    func testNothingForALaptopThatComesBackAfterTheStop() async throws {
        session("d1")
        try await record()
        link("d1", up: false, capabilities: [])
        fleet.syncLinks()
        fleet.stopWithoutAsking()
        try await wait(for: .idle)
        link("d1", up: true, capabilities: takesIt)
        fleet.syncLinks()
        session("d1")
        XCTAssertEqual(told(), [on])
    }

    func testAChangedSetIsSaidAndTheSameOneIsNot() async throws {
        session("d1")
        try await record()
        fleet.handle(.source(name: "camera", connected: false, detail: nil), device: "d1")
        XCTAssertEqual(told(), [on, state(camera: false)])
        fleet.handle(.source(name: "camera", connected: false, detail: nil), device: "d1")
        XCTAssertEqual(told().count, 2, "the same set says nothing")
        fleet.handle(.source(name: "mic", connected: false, detail: nil), device: "d1")
        XCTAssertEqual(told().last, state(camera: false, mic: false))
        fleet.handle(.source(name: "camera", connected: true, detail: nil), device: "d1")
        XCTAssertEqual(told().last, state(mic: false))
        var permissions = HelperPermissions(screen: true, camera: false, mic: true, accessibility: true, input: true)
        fleet.handle(.source(name: "mic", connected: true, detail: nil), device: "d1")
        hub.statusOverride["d1"]?.permissions = permissions
        hub.refreshStatuses()
        fleet.syncLinks()
        XCTAssertEqual(told().last, state(camera: false))
        permissions.camera = true
        hub.statusOverride["d1"]?.permissions = permissions
        hub.refreshStatuses()
        fleet.syncLinks()
        XCTAssertEqual(told().last, on)
    }

    /// `sound` is what the session sends and the Mac writes, not only what the laptop could.
    func testOnlyTheStreamsOfTheSessionAreNamed() async throws {
        session("d1", streams: ["screen", "mic"])
        try await record()
        XCTAssertEqual(told(), [state(camera: false, sound: false)])
    }

    func testAnAgentWithoutTheCapabilityIsNeverSentAnything() async throws {
        session("d2")
        try await record()
        fleet.pauseOrResume()
        fleet.pauseOrResume()
        session("d2")
        fleet.handle(.source(name: "camera", connected: false, detail: nil), device: "d2")
        fleet.stopWithoutAsking()
        XCTAssertEqual(told("d2"), [])
    }

    func testALaptopThatLeavesIsToldOff() async throws {
        session("d1")
        try await record()
        fleet.laptopLeaving("d1", .byPerson)
        XCTAssertEqual(told(), [on, off])
    }

    func testTheWireForm() {
        XCTAssertEqual(LabWire.recordingState(on: true, screen: true, camera: false, mic: true, sound: false),
                       #"{"camera":false,"mic":true,"on":true,"screen":true,"sound":false,"type":"recording.state"}"#)
    }
}
