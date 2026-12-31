import XCTest

/// "Lock the room" and who may share (day 31), over a stand-in engine.
@MainActor final class RoomSecurityTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        engine.roomFacts.isCall = true
        door = RoomEntrance(engine: engine, visit: visit)
        actions = RoomActions()
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private var room: SavedRoom { visit.library.rooms[0] }

    private func facts(locked: Bool = false, hosts: Bool = true) -> RoomScreenFacts {
        var facts = RoomScreenFacts()
        facts.isCall = true
        facts.onCallAndJoined = true
        facts.hostsCall = hosts
        facts.callLocked = locked
        return facts
    }

    private func drawn(_ facts: RoomScreenFacts) -> RoomModel {
        var m = RoomModel(room: room)
        m.knocks = [RoomKnock(id: "zoom:7", name: "Maya", detail: ""), RoomKnock(id: "laptop:a", name: "Ravi", detail: "")]
        m.waiting = [RoomKnock(id: "zoom:9", name: "Li", detail: "")]
        door.security(&m, facts: facts)
        return m
    }

    func testALockedRoomAsksAboutNobodyNewUntilItIsUnlocked() {
        XCTAssertEqual(drawn(facts()).knocks.count, 2)
        actions.setLocked(true)
        XCTAssertEqual(engine.lockedCall, true)
        let locked = drawn(facts(locked: true))
        XCTAssertTrue(locked.locked)
        XCTAssertTrue(locked.knocks.isEmpty && locked.waiting.isEmpty)
        XCTAssertEqual(locked.waitingOutside, 3)
        actions.setLocked(false)
        XCTAssertEqual(drawn(facts()).knocks.count, 2)
    }

    func testALockTheCallRefusesIsSaidAndNotShown() {
        engine.lockRefused = true
        actions.setLocked(true)
        XCTAssertFalse(drawn(facts()).locked)
        XCTAssertEqual(visit.state.toast?.text, "The room couldn\u{2019}t be locked.")
    }

    func testALockEndsWithTheMeetingAndFollowsAnotherHost() {
        XCTAssertTrue(drawn(facts(locked: true)).locked)
        XCTAssertFalse(drawn(facts()).locked)
        actions.setLocked(true)
        var gone = facts()
        gone.isCall = false
        gone.onCallAndJoined = false
        XCTAssertFalse(drawn(gone).offersSecurity)
        XCTAssertFalse(drawn(facts()).locked)
    }

    func testOnlyAHostIsOffered() {
        XCTAssertFalse(drawn(facts(hosts: false)).offersSecurity)
        XCTAssertTrue(drawn(facts()).offersSecurity)
    }

    func testWhoMayShareStaysWithTheRoom() {
        XCTAssertNil(room.onlyYouShare)
        var called = facts()
        called.callOnlyHostShares = true
        XCTAssertTrue(drawn(called).onlyYouShare, "never chosen: the call\u{2019}s own rule is said")
        actions.setOnlyYouShare(false)
        XCTAssertEqual(engine.onlyYouShares, false)
        XCTAssertEqual(room.onlyYouShare, false)
        XCTAssertFalse(drawn(called).onlyYouShare)
        actions.setOnlyYouShare(true)
        XCTAssertEqual(room.onlyYouShare, true)
    }
}
