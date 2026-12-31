import XCTest

/// What the host is told about presenters' laptops, and can do about them.
@MainActor final class RoomPresenterGapTests: XCTestCase {
    private var home: URL!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("gaps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func facts() -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.isUp = true
        f.signedIn = true
        f.laptopAsked = true
        f.laptops = [.init(slot: 1, name: "Maya")]
        f.picturedSlots = [1]
        f.onAirSlot = 1
        f.shareKind = .presentation
        return f
    }

    private func model(_ facts: RoomScreenFacts, add: RoomAddPanel? = nil,
                       memory: inout RoomModelMemory) -> RoomModel {
        let library = RoomLibrary(folder: home, firstName: "Hall")
        var visit = RoomVisitState()
        visit.add = add
        return RoomModel.make(library.rooms[0], facts: facts, visit: visit, page: .room, hides: [], memory: &memory)
    }

    private func model(_ facts: RoomScreenFacts, add: RoomAddPanel? = nil) -> RoomModel {
        var memory = RoomModelMemory()
        return model(facts, add: add, memory: &memory)
    }

    private func row(_ model: RoomModel) -> RoomPerson? { model.people.first { $0.id == "laptop:1" } }

    // 1. Two let in before either has joined.

    func testAPlaceJustAllowedIsTaken() {
        let first = HotSwitchRules.taken(joined: [], allowed: [(1, 100)], now: 101)
        XCTAssertEqual(HotSwitchRules.slotForAllow(place: .thisMac, occupied: first), 2)
        XCTAssertEqual(HotSwitchRules.taken(joined: [1], allowed: [(2, 100), (3, 100)], now: 101), [1, 2, 3])
        // Somebody who never came does not keep it for ever.
        XCTAssertEqual(HotSwitchRules.taken(joined: [], allowed: [(1, 100)], now: 100 + HotSwitchRules.allowHoldSeconds), [])
    }

    // 2. Stop showing.

    func testThePresenterOnAirCanBeStopped() {
        XCTAssertEqual(row(model(facts()))?.menu, [.stopShowing, .remove])

        let engine = FakeRoom(), line = FakeLaptopLine()
        engine.line = line
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        engine.roomLaptopAsked = true
        let laptops = RoomLaptops(engine: engine, line: line, visit: visit)
        line.join(1, "Maya", sharing: true)
        laptops.follow()
        XCTAssertEqual(engine.shareTarget.kind, .presentation)
        laptops.act(1, .stopShowing)
        laptops.follow(); laptops.follow()
        XCTAssertEqual(engine.shareTarget.kind, .nothing)
        XCTAssertEqual(line.removed, [])
    }

    // 3. Try again with presenters in.

    func testAnErrorWithPresentersInKeepsTheCodeAndDoesNotStartAgain() {
        var f = facts()
        f.presenterCode = "483920"
        f.presenterProblem = "That didn\u{2019}t go through."
        let add = model(f, add: .presenter).add
        XCTAssertEqual(add?.presenter, .code(code: "483920", address: QuestionsRules.shortAddress))
        XCTAssertEqual(add?.presenterWarning, "That didn\u{2019}t go through.")
        XCTAssertFalse(RoomPeopleRules.restartsPresenters(presentersIn: 1))
        XCTAssertTrue(RoomPeopleRules.restartsPresenters(presentersIn: 0))
        f.laptops = []
        XCTAssertEqual(model(f, add: .presenter).add?.presenter, .failed("That didn\u{2019}t go through."))
    }

    // 4. A dropped connection.

    func testOnlyAConnectionThatWasUpCanDrop() {
        var drop = HotSwitchRules.Drop()
        drop.dropped(1)
        XCTAssertNil(drop.slot)
        drop.up(1); drop.dropped(1)
        XCTAssertEqual(drop.slot, 1)
        drop.up(1)
        XCTAssertNil(drop.slot)
        drop.dropped(1); drop.back(1)
        XCTAssertNil(drop.slot)
        drop.dropped(1); drop.gone(1); drop.dropped(1)
        XCTAssertNil(drop.slot)
    }

    func testAHiddenScreenIsSaidOnTheirRow() {
        var f = facts()
        for i in f.laptops.indices { f.laptops[i].hidden = true }
        XCTAssertEqual(row(model(f))?.place, "Presenter, screen hidden")
        XCTAssertNil(model(f).problem, "not a lost picture")
    }

    func testADroppedPresenterIsShownAndSaid() {
        var f = facts()
        f.reconnectingSlot = 1
        let dropped = model(f)
        XCTAssertEqual(row(dropped)?.place, "Presenter, reconnecting")
        XCTAssertEqual(dropped.problem?.kind, .presenterLost)
        XCTAssertEqual(dropped.problem?.text, "Maya\u{2019}s connection dropped. Waiting for them to come back.")
        // Taken off the stage for having no picture, it is still on its way back.
        f.shareKind = .nothing
        XCTAssertEqual(row(model(f))?.place, "Presenter, reconnecting")
        f.reconnectingSlot = nil
        XCTAssertNil(model(f).problem)
    }

    // 5. The presenters' service.

    func testThePresenterProblemIsSaidUntilItEndsOrIsPutAway() {
        var f = facts()
        f.presenterProblem = "Can\u{2019}t reach the presenter service. Trying again."
        var memory = RoomModelMemory()
        let line = model(f, memory: &memory).problem
        XCTAssertEqual(line?.kind, .presenterService)
        XCTAssertEqual(line?.text, f.presenterProblem)
        XCTAssertEqual(line?.button, "OK")
        XCTAssertEqual(RoomLines.dismissal(of: line ?? RoomProblem(kind: .offline, text: "", button: "OK"),
                                           stopped: nil, folder: nil, wake: nil), .trouble(.presenterService))
        memory.trouble.dismiss(.presenterService)
        XCTAssertNil(model(f, memory: &memory).problem)
        var well = f
        well.presenterProblem = nil
        XCTAssertNil(model(well, memory: &memory).problem)
        XCTAssertEqual(model(f, memory: &memory).problem?.kind, .presenterService, "a new one is said again")
        f.laptopAsked = false
        XCTAssertNil(model(f).problem)
    }

    // 6. Back, with no picture yet.

    func testAPresenterWhoComesBackGoesUpOnlyWithAPicture() {
        let engine = FakeRoom(), line = FakeLaptopLine()
        engine.line = line
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        engine.roomLaptopAsked = true
        let laptops = RoomLaptops(engine: engine, line: line, visit: visit)
        line.join(1, "Maya", sharing: true)
        laptops.follow()
        line.leave(1)
        laptops.follow()
        line.join(1, "Maya")
        laptops.follow(); laptops.follow()
        XCTAssertEqual(engine.shareTarget.kind, .nothing, "nothing to show yet")
        line.picturedSlots.insert(1)
        laptops.follow()
        XCTAssertEqual(engine.shareTarget.kind, .presentation)
    }
}
