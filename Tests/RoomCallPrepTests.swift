import XCTest

/// Night 3, Q2: one request for one question, the reads side by side, and nothing kept that went wrong.
@MainActor final class RoomCallPrepTests: XCTestCase {
    private final class Meetings: RoomMeetingService {
        var sent: [String] = []
        var delay: UInt64 = 0
        var failure: Error?
        var live: [Int64] = []

        private func take(_ name: String) async {
            sent.append(name)
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        }
        func createScheduledMeeting(_ spec: NewMeetingRequest) async throws
            -> ZoomServerToServerClient.CreatedScheduledMeeting { throw URLError(.badURL) }
        func meetingDetails(id: Int64) async throws -> [String: Any] {
            await take("details")
            if let failure { throw failure }
            return ["password": "p", "join_url": "https://example.invalid/j", "settings": ["waiting_room": true]]
        }
        func patchMeeting(id: Int64, body: [String: Any]) async throws { await take("patch") }
        func deleteScheduledMeeting(id: Int64) async throws { await take("delete") }
        func liveMeetings() async -> [Int64] { await take("live"); return live }
    }

    private struct Refused: Error {}
    private var base: Meetings!
    private var memo: RoomCallMemo!
    private var now: TimeInterval = 100
    private var keys = 0
    private var lines: [String] = []

    override func setUp() async throws {
        base = Meetings()
        memo = RoomCallMemo()
        now = 100; keys = 0; lines = []
        memo.clock = { [unowned self] in now }
        memo.log = { [unowned self] in lines.append($0) }
    }

    private var service: RoomRememberingService { RoomRememberingService(base: base, account: "a", memo: memo) }
    private var link: RoomGuestLink {
        RoomGuestLink(meetingID: 7, passcode: "p", joinURL: "https://example.invalid/j", account: "a", name: "Hall")
    }
    private func fetchKey() async throws -> String { keys += 1; return "key\(keys)" }

    /// What a join does after reading ahead: find the link, check the waiting room, look for another, take a key.
    private func join() async throws -> String {
        let meetings = RoomMeetings(service: service, account: "a")
        var found = try await meetings.link(name: "Hall", stored: link).link
        _ = await meetings.isLeftOpen(&found)
        _ = await meetings.anotherIsRunning(than: found.meetingID)
        let key = try await service.hostKey { [unowned self] in try await fetchKey() }
        _ = try await service.meetingDetails(id: found.meetingID)
        return key
    }

    func testAJoinAfterReadingAheadSendsEachRequestOnce() async throws {
        await service.readAhead(link) { [unowned self] in try await fetchKey() }
        _ = try await join()
        XCTAssertEqual(base.sent.sorted(), ["details", "live"])
        XCTAssertEqual(keys, 1)
    }

    func testTheReadsGoSideBySideAndAJoinWaitsForThoseInFlight() async throws {
        base.delay = 300_000_000
        let began = Date()
        async let ahead: Void = service.readAhead(link) { [unowned self] in try await fetchKey() }
        _ = try await join()
        await ahead
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.55)   // one delay, not two
        XCTAssertEqual(base.sent.sorted(), ["details", "live"])
    }

    func testNoLinkReadsNoMeeting() async {
        await service.readAhead(nil) { [unowned self] in try await fetchKey() }
        XCTAssertEqual(base.sent, ["live"])
    }

    func testReadsAreAskedAgainWhenOldOrAfterAJoinButTheKeyStays() async throws {
        _ = try await join()
        now += RoomCallPrepRules.readLife + 1
        _ = try await join()
        XCTAssertEqual(base.sent.count, 4)
        memo.forget { $0.hasPrefix(RoomRememberingService.reads) }
        _ = try await join()
        XCTAssertEqual(base.sent.count, 6)
        XCTAssertEqual(keys, 1)
        now += RoomCallPrepRules.keyLife + 1
        _ = try await join()
        XCTAssertEqual(keys, 2)
    }

    func testAWriteForgetsTheMeetingItChanges() async throws {
        _ = try await service.meetingDetails(id: 7)
        try await service.patchMeeting(id: 7, body: [:])
        _ = try await service.meetingDetails(id: 7)
        XCTAssertEqual(base.sent, ["details", "patch", "details"])
    }

    func testAFailureReadAheadIsToldOnceThenAskedAgain() async {
        base.failure = Refused()
        await service.readAhead(link) { [unowned self] in try await fetchKey() }
        base.failure = nil
        do {
            _ = try await service.meetingDetails(id: 7)
            XCTFail("the early answer was a refusal")
        } catch {}
        XCTAssertEqual(base.sent.filter { $0 == "details" }.count, 1)
        _ = try? await service.meetingDetails(id: 7)
        XCTAssertEqual(base.sent.filter { $0 == "details" }.count, 2)
    }

    func testANetworkFailureReadAheadIsNotKept() async throws {
        base.failure = URLError(.notConnectedToInternet)
        await service.readAhead(link) { [unowned self] in try await fetchKey() }
        base.failure = nil
        _ = try await service.meetingDetails(id: 7)
    }

    func testARunningMeetingStillRefuses() async {
        base.live = [99]
        await service.readAhead(link) { [unowned self] in try await fetchKey() }
        let running = await RoomMeetings(service: service, account: "a").anotherIsRunning(than: 7)
        XCTAssertTrue(running)
    }

    func testForgettingWhileAskingKeepsAndSaysNothing() async {
        base.delay = 100_000_000
        let ahead = Task { await service.readAhead(link) { [unowned self] in try await fetchKey() } }
        try? await Task.sleep(nanoseconds: 20_000_000)
        memo.forget({ _ in true }, cancel: true)
        lines = []
        await ahead.value
        XCTAssertFalse(lines.contains { $0.contains("meeting settings read") })
        _ = try? await service.meetingDetails(id: 7)
        XCTAssertEqual(base.sent.filter { $0 == "details" }.count, 2)
    }

    func testAnOpeningRoomAsksToBeGotReadyAndOneWithParticipantsOffAsksNothing() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("prep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        let door = RoomEntrance(engine: engine, visit: visit)
        door.accountReady = { true }
        var room = visit.library.rooms[0]
        engine.up()
        door.carryOnWaiting(room)
        XCTAssertEqual(engine.prepared, [], "a room that is up asks for its call, not ahead of it")
        engine.roomFacts.isLive = false
        engine.roomFacts.isSettled = false
        room.remotePeople = .askToComeIn
        door.carryOnWaiting(room)
        XCTAssertEqual(engine.prepared, ["ready"])
        room.remotePeople = .nobody
        door.carryOnWaiting(room)
        XCTAssertEqual(engine.prepared, ["ready", "forget"])
    }

    /// 27 Dec: the service behind the code had stopped, nothing asked for it again, and the page said "Getting the
    /// code." for ever.
    func testThePresentersPageAsksAgainWhenTheServiceBehindItsCodeHasStopped() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("code-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        let door = RoomEntrance(engine: engine, visit: visit)
        let room = visit.library.rooms[0]
        func times() -> Int { engine.asked.filter { $0 == "laptop" }.count }
        engine.up()
        engine.roomSignedIn = true
        visit.state.add = .presenter
        door.carryOnWaiting(room)
        XCTAssertEqual(times(), 1)
        door.carryOnWaiting(room)
        XCTAssertEqual(times(), 1, "asked once while it runs")
        engine.roomLaptopServed = false
        door.carryOnWaiting(room)
        XCTAssertEqual(times(), 2, "it stopped: asked again")
        visit.state.add = nil
        door.carryOnWaiting(room)
        XCTAssertEqual(times(), 2, "nobody is waiting for it")
    }

    func testOnlyAnOpeningRoomWithParticipantsOnIsGotReady() {
        func prepares(open: Bool = true, up: Bool = false, closing: Bool = false, participants: Bool = true,
                      oneLink: Bool = false, account: Bool = true, online: Bool = true) -> Bool {
            RoomCallPrepRules.prepares(isOpen: open, isUp: up, closing: closing, participants: participants,
                                       oneLink: oneLink, accountReady: account, online: online)
        }
        XCTAssertTrue(prepares())
        XCTAssertFalse(prepares(open: false))
        XCTAssertFalse(prepares(up: true))
        XCTAssertFalse(prepares(closing: true))
        XCTAssertFalse(prepares(participants: false))
        XCTAssertFalse(prepares(oneLink: true))
        XCTAssertFalse(prepares(account: false))
        XCTAssertFalse(prepares(online: false))
    }
}
