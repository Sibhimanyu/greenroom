//
//  LabWebSessionTests.swift
//
//  Website tests in the control room (docs/specs/lab.md R52): who can open one, the state on each machine, close, a
//  dropped link, an agent without the capability, the salt, and a recorded take.
//
import XCTest

@MainActor
final class LabWebSessionTests: XCTestCase {
    private final class Connection: LabAgentConnection {
        let deviceID: String
        var commands: [LabHostCommand] = []
        init(_ id: String) { deviceID = id }
        func connect(sink: LabMediaSink) {}
        func disconnect() {}
        func send(_ command: LabHostCommand) { commands.append(command) }
        /// ("open"/"close", test id, url, salt)
        var web: [(String, String, String, String)] {
            commands.compactMap {
                if case let .webOpen(id, url, salt) = $0 { return ("open", id, url, salt) }
                if case let .webClose(id) = $0 { return ("close", id, "", "") }
                return nil
            }
        }
    }

    private var dir: URL!
    private let one = Connection("d1"), two = Connection("d2")
    private var fleet: LabControlRoomModel!
    private var web: LabWebSession { fleet.web }
    private var old = Set<String>()

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-web-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0), LabPairedDevice(id: "d2", name: "Mac 2", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let (one, two) = (one, two)
        fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                    connections: { $0 == "d1" ? one : two }, freeBytes: { 100_000_000_000 })
        fleet.web.capabilities = { [unowned self] in self.old.contains($0) ? ["pointer"] : ["web", "activity"] }
        for tile in fleet.tiles { tile.link = .connected; tile.stream = .full }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func say(_ state: String, on id: String = "d1", test: String? = nil, reason: String? = nil) {
        web.handle(.state(testID: test ?? web.tests[id]!.testID, state: state, reason: reason), device: id)
    }

    func testOneLinkOnSeveralMachinesWithOneSalt() {
        XCTAssertEqual(web.open("example.com", on: ["d1", "d2"]), [])
        let a = one.web[0], b = two.web[0]
        XCTAssertEqual([a.0, a.2], ["open", "https://example.com"])
        XCTAssertEqual(a.3, b.3); XCTAssertEqual(a.3.count, 32); XCTAssertNotEqual(a.1, b.1)
        XCTAssertEqual(web.tests["d1"]?.state, .opening)
        say("open")
        XCTAssertEqual(web.line("d1"), "example.com is open")
        XCTAssertTrue(web.holds("d1"))
        XCTAssertNotNil(fleet.qualityNote(for: fleet.tiles[0]))
    }

    func testWhyItCannot() {
        XCTAssertEqual(web.open("ftp://x", on: ["d1"]), ["Only web addresses (http or https) can be opened."])
        old = ["d1"]
        XCTAssertEqual(web.openBlockReason("d1"), LabWebWords.tooOld("Mac 1"))
        XCTAssertNil(web.openBlockReason(["d1", "d2"]), "one of them can")
        XCTAssertEqual(web.open("example.com", on: ["d1", "d2"]), [LabWebWords.tooOld("Mac 1")])
        XCTAssertTrue(one.web.isEmpty, "an old agent is never sent these")
        XCTAssertEqual(two.web.count, 1)
        old = []
        fleet.tiles[0].stream = .preview
        XCTAssertEqual(web.openBlockReason("d1"), LabWebWords.noSession("Mac 1"))
        fleet.tiles[0].link = .notConnected
        XCTAssertEqual(web.openBlockReason("d1"), "Mac 1 is not connected.")
        XCTAssertNotNil(web.closeBlockReason(["d1"]))
    }

    func testFailuresSayWhyAndAStaleAnswerIsIgnored() {
        web.open("example.com", on: ["d1"])
        say("closed", test: "w0")
        XCTAssertEqual(web.tests["d1"]?.state, .opening)
        say("failed", reason: "Chrome is not installed.")
        XCTAssertEqual(web.line("d1"), "example.com did not open: Chrome is not installed.")
        XCTAssertEqual(fleet.notice, "Mac 1: example.com did not open: Chrome is not installed.")
        XCTAssertFalse(web.holds("d1"))
        web.close(["d1"])
        XCTAssertNil(web.line("d1"))
        XCTAssertEqual(one.web.map(\.0), ["open"], "nothing to close there")
    }

    func testAMachineThatNeverAnswers() async throws {
        web.openTimeout = 0.05
        web.open("example.com", on: ["d1"])
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(web.tests["d1"]?.state, .failed("the machine did not answer."))
        XCTAssertEqual(one.web.map(\.0), ["open", "close"])
    }

    func testCloseAndClosedOnTheMachine() {
        web.open("example.com", on: ["d1", "d2"])
        say("open"); say("open", on: "d2")
        say("closed", on: "d2", reason: "Chrome was closed.")
        XCTAssertEqual(web.tests["d2"]?.state, .closed)
        XCTAssertEqual(fleet.notice, "Mac 2: example.com was closed on the machine. Chrome was closed.")
        web.close(["d1", "d2"])
        XCTAssertEqual(one.web.map(\.0), ["open", "close"])
        XCTAssertEqual(one.web[1].1, one.web[0].1)
        XCTAssertEqual(two.web.map(\.0), ["open"])
        XCTAssertTrue(web.tests.isEmpty)
    }

    func testADroppedLink() {
        web.open("example.com", on: ["d1"])
        say("open")
        fleet.handle(.lost(reason: "The link was lost."), device: "d1")
        XCTAssertEqual(web.tests["d1"]?.state, .interrupted)
        XCTAssertTrue(web.holds("d1"), "the session is asked for again")
        // The agent kept the session: Chrome is still there.
        web.handle(.ready(fresh: false), device: "d1")
        say("open")
        XCTAssertEqual(web.tests["d1"]?.state, .open)
        XCTAssertEqual(one.web.map(\.0), ["open"])
        // It did not: the link is opened again, under a new id, with the same salt.
        web.linkLost("d1")
        web.handle(.ready(fresh: true), device: "d1")
        XCTAssertEqual(one.web.map(\.0), ["open", "open"])
        XCTAssertNotEqual(one.web[1].1, one.web[0].1)
        XCTAssertEqual(one.web[1].3, one.web[0].3)
        XCTAssertEqual(web.tests["d1"]?.state, .opening)
    }

    func testAKeptSessionWithoutItsTestOpensTheLinkAgain() async throws {
        web.resumeWait = 0.05
        web.open("example.com", on: ["d1"])
        say("open")
        web.linkLost("d1")
        web.handle(.ready(fresh: false), device: "d1")
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(one.web.map(\.0), ["open", "open"])
        XCTAssertNotEqual(one.web[1].1, one.web[0].1)
    }

    /// The agent says `closed` before `session.stopped`.
    func testClosedByTheSessionEndingIsNotTheTestClosing() {
        web.open("example.com", on: ["d1"])
        say("open")
        say("closed")
        XCTAssertEqual(web.tests["d1"]?.state, .interrupted)
        web.handle(.sessionLost, device: "d1")
        web.handle(.ready(fresh: true), device: "d1")
        XCTAssertEqual(one.web.map(\.0), ["open", "open"])
    }

    func testASessionTheMachineEndedOpensTheLinkAgain() {
        web.open("example.com", on: ["d1"])
        say("open")
        web.handle(.sessionLost, device: "d1")
        XCTAssertEqual(web.tests["d1"]?.state, .interrupted)
        web.handle(.ready(fresh: true), device: "d1")
        XCTAssertEqual(one.web.map(\.0), ["open", "open"])
    }

    func testACloseThatCouldNotBeSentGoesWhenTheMachineIsBack() {
        web.open("example.com", on: ["d1"])
        let id = one.web[0].1
        fleet.tiles[0].link = .notConnected
        web.close(["d1"])
        XCTAssertEqual(one.web.map(\.0), ["open"])
        fleet.tiles[0].link = .connected
        web.handle(.ready(fresh: false), device: "d1")
        XCTAssertEqual(one.web.map(\.0), ["open", "close"])
        XCTAssertEqual(one.web[1].1, id)
    }

    func testAStreamHeldForTheWebsite() {
        var input = LabStreamRules.Input()
        input.gridVisible = true
        input.website = true
        XCTAssertEqual(LabStreamRules.level(input), .full)
    }

    func testARecordedTakeKeepsTheDataAndTheSessionTheSalt() async throws {
        web.open("example.com", on: ["d1"])
        say("open")
        let testID = web.tests["d1"]!.testID, salt = one.web[0].3
        var start = LabWebEvent(t: 1, visit: "v1", kind: "visit.start"); start.url = "https://example.com/"
        fleet.mediaSink.labWeb(.event(testID: testID, event: start, host: LabTakeClock.hostNow() - 5, answeredHost: nil), device: "d1")
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        fleet.startTimeout = 0
        fleet.mediaSink.labPicture(LabPicture(buffer: try XCTUnwrap(buffer), hostTime: LabTakeClock.hostNow()), track: .screen, device: "d1")
        fleet.record(["d1"])
        try await wait(.recording)
        let folder = try XCTUnwrap(fleet.folder)
        XCTAssertEqual(LabSessionStore(root: dir.appendingPathComponent("sessions")).file(in: folder.lastPathComponent)?.webSalt, salt)
        fleet.mediaSink.labWeb(.activity(event: LabActivityEvent(t: 1, kind: "app", app: "Google Chrome"), host: LabTakeClock.hostNow()), device: "d1")
        fleet.stopWithoutAsking()
        try await wait(.idle)
        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        XCTAssertEqual(LabWebStore.load(device: "Mac 1", for: take)?.events.map(\.kind), ["visit.start"])
        XCTAssertEqual(LabWebStore.loadActivity(device: "Mac 1", for: take)?.events.map(\.app), ["Google Chrome"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: LabTakeFiles.webURL(device: "Mac 1", for: take, live: true).path))
    }

    private func wait(_ state: LabTakeState, seconds: Double = 60) async throws {
        let end = Date().addingTimeInterval(seconds)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    func testAnOldSessionFileStillOpens() throws {
        let json = #"{"version":1,"name":"A","createdAt":"2026-01-01T00:00:00Z","devices":[]}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        XCTAssertNil(try decoder.decode(LabSessionFile.self, from: Data(json.utf8)).webSalt)
    }
}
