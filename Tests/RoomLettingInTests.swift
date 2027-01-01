import XCTest

/// "Let in" answers the press at once: one owner of who is being let in, read by every place that has the button.
@MainActor final class RoomLettingInTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var model: RoomModel!
    private let start = Date()

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("letin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.accountReady = { true }
        door.redraw = { [unowned self] in draw(atDoor) }
        actions = RoomActions()
        door.wire(&actions)
        atDoor = []
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    /// Who the call and the link say is at the door.
    private var atDoor: [(String, String)] = []

    /// One look at the room, `after` seconds from the start.
    private func draw(_ door: [(String, String)], after: TimeInterval = 0) {
        atDoor = door
        var m = RoomModel(room: model.room)
        m.knocks = door.map { RoomKnock(id: $0.0, name: $0.1, detail: "Waiting to come in") }
        m.waiting = visit.state.door.sort(&m.knocks)
        self.door.lettingIn(&m, now: Date().addingTimeInterval(after))
        model = m
    }

    private let maya = ("zoom:7", "Maya"), ravi = ("zoom:8", "Ravi")
    private var said: String? { visit.state.toast?.text }

    // MARK: The rules

    func testAPressIsHeldUntilTheyGoOrTheTimeRunsOut() {
        var held = RoomLettingIn()
        XCTAssertTrue(held.begin("zoom:7", "Maya", now: start))
        XCTAssertFalse(held.begin("zoom:7", "Maya", now: start + 1), "a second press asks nothing")
        XCTAssertEqual(held.deadline, start + RoomLettingIn.patience)
        XCTAssertTrue(held.sync(present: ["zoom:7"], now: start + RoomLettingIn.patience - 0.1).isEmpty)
        XCTAssertEqual(held.sync(present: ["zoom:7"], now: start + RoomLettingIn.patience).map(\.name), ["Maya"])
        XCTAssertFalse(held.has("zoom:7"))
        XCTAssertEqual(held.failed["zoom:7"], "Maya couldn\u{2019}t be let in. Try again.")
        XCTAssertTrue(held.sync(present: ["zoom:7"], now: start + 60).isEmpty, "said once")
        XCTAssertTrue(held.begin("zoom:7", "Maya", now: start + 61))
        XCTAssertNil(held.failed["zoom:7"], "a new try clears the old words")
    }

    func testWhoeverHasGoneIsForgottenWithNothingSaid() {
        var held = RoomLettingIn()
        held.begin("zoom:7", "Maya", now: start)
        XCTAssertTrue(held.sync(present: [], now: start + 60).isEmpty)
        XCTAssertNil(held.deadline)
        XCTAssertTrue(held.failed.isEmpty)
    }

    func testASlowJoinHasTenSeconds() {
        XCTAssertEqual(RoomLettingIn.patience, 10)
    }

    // MARK: The press

    func testThePressShowsAtOnceAndASecondOneAsksNothing() {
        draw([maya])
        var looks: [TimeInterval] = []
        door.lookAgain = { looks.append($0) }
        actions.letIn("zoom:7")
        XCTAssertEqual(looks, [RoomLettingIn.patience + 0.05], "looked at again when their time is up")
        XCTAssertEqual(model.knocks.first?.lettingIn, true, "before the call has moved them")
        actions.letIn("zoom:7")
        actions.letAllIn(["zoom:7"])
        XCTAssertEqual(engine.asked, ["admit 7"])
        XCTAssertNil(said)
    }

    func testNotNowDoesNothingOnceTheyAreBeingLetIn() {
        draw([maya])
        actions.letIn("zoom:7")
        actions.notNow("zoom:7")
        draw([maya])
        XCTAssertEqual(model.knocks.map(\.id), ["zoom:7"])
        XCTAssertTrue(model.waiting.isEmpty)
    }

    func testTheyArriveAndNothingIsSaid() {
        draw([maya, ravi])
        actions.letIn("zoom:7")
        draw([ravi], after: 2)
        XCTAssertEqual(model.knocks.map(\.name), ["Ravi"])
        XCTAssertEqual(model.knocks.first?.lettingIn, false)
        draw([ravi], after: 60)
        XCTAssertNil(said)
    }

    func testTooLongGivesTheButtonBackAndSaysSo() {
        draw([maya])
        actions.letIn("zoom:7")
        draw([maya], after: RoomLettingIn.patience + 0.1)
        XCTAssertEqual(model.knocks.first?.lettingIn, false)
        XCTAssertEqual(model.knocks.first?.problem, "Maya couldn\u{2019}t be let in. Try again.")
        XCTAssertEqual(said, "Maya couldn\u{2019}t be let in. Try again.")
        XCTAssertEqual(model.toast?.text, said, "on the page being made, not the next")
        actions.letIn("zoom:7")
        XCTAssertNil(said)
        XCTAssertNil(model.knocks.first?.problem)
        XCTAssertEqual(engine.asked, ["admit 7", "admit 7"])
    }

    func testARefusalAtOnceSaysItAtOnce() {
        engine.gone = [7]
        draw([maya])
        actions.letIn("zoom:7")
        XCTAssertEqual(model.knocks.first?.lettingIn, false)
        XCTAssertEqual(model.knocks.first?.problem, "Maya couldn\u{2019}t be let in. Try again.")
        XCTAssertEqual(said, "Maya couldn\u{2019}t be let in. Try again.")
    }

    func testAPresentersLaptopIsHeldUntilItIsAnswered() {
        draw([("laptop:a", "Ravi")])
        actions.letIn("laptop:a")
        actions.letIn("laptop:a")
        XCTAssertEqual(engine.asked, ["allow a"])
        XCTAssertEqual(model.knocks.first?.lettingIn, true)
        engine.laptopLater?(false)
        draw([("laptop:a", "Ravi")])
        XCTAssertEqual(model.knocks.first?.lettingIn, false)
        XCTAssertEqual(model.knocks.first?.problem, "Ravi couldn\u{2019}t be let in. Try again.")
    }

    func testALinkGuestAndAModeratorAreHeldTheSameWay() {
        engine.directAnswer = .done
        draw([("direct:k", "Asha"), ("crew:c", "Omar")])
        actions.letIn("direct:k")
        actions.letIn("crew:c")
        actions.letIn("direct:k")
        actions.letIn("crew:c")
        XCTAssertEqual(engine.directAsked, ["direct:k"])
        XCTAssertEqual(engine.asked, ["crew c true"])
        XCTAssertEqual(model.knocks.map(\.lettingIn), [true, true])
    }

    func testLetAllAsksOnlyForThoseNotOnTheirWay() {
        draw([maya, ravi])
        actions.letIn("zoom:7")
        actions.letAllIn(["zoom:7", "zoom:8"])
        XCTAssertEqual(engine.asked, ["admit 7", "admit 8"])
        XCTAssertEqual(model.knocks.map(\.lettingIn), [true, true])
    }

    func testFromWaitingTheyStayThereUntilItFails() {
        draw([maya])
        actions.notNow("zoom:7")
        draw([maya])
        XCTAssertEqual(model.waiting.map(\.id), ["zoom:7"])
        actions.letIn("zoom:7")
        XCTAssertEqual(model.waiting.first?.lettingIn, true, "the row under the finger stays where it is")
        draw([maya], after: RoomLettingIn.patience + 0.1)
        XCTAssertEqual(model.knocks.map(\.id), ["zoom:7"], "then it is asked about again")
        XCTAssertNotNil(model.knocks.first?.problem)
        XCTAssertTrue(model.waiting.isEmpty)
    }

    func testLettingPeopleInAutomaticallyDoesNotAskAgain() {
        draw([maya])
        actions.letIn("zoom:7")
        var m = RoomModel(room: model.room)
        m.room.autoAdmit = true
        m.knocks = [RoomKnock(id: "zoom:7", name: "Maya", detail: "")]
        var facts = RoomScreenFacts()
        facts.isCall = true
        facts.onCallAndJoined = true
        facts.callWaiting = [.init(id: 7, name: "Maya")]
        door.comeStraightIn(&m, facts: facts)
        XCTAssertEqual(m.knocks.map(\.id), ["zoom:7"])
        XCTAssertEqual(engine.asked, ["admit 7"])
    }

    // MARK: The places

    private func knock(_ id: String, _ name: String, lettingIn: Bool = false) -> RoomKnock {
        var knock = RoomKnock(id: id, name: name, detail: "")
        knock.lettingIn = lettingIn
        return knock
    }

    func testTheIslandSaysLettingInWithNothingToPress() {
        let card = RoomIslandRules.door([knock("zoom:7", "Maya", lettingIn: true)])
        XCTAssertEqual(card?.title, "Maya is here")
        XCTAssertEqual(card?.buttons.map(\.label), ["Letting in\u{2026}"])
        XCTAssertEqual(card?.buttons.map(\.busy), [true])
        XCTAssertEqual(card?.buttons.first?.spoken, "Letting Maya in")
        XCTAssertEqual(card?.key, RoomIslandRules.door([knock("zoom:7", "Maya")])?.key, "the same card, changed")
    }

    func testTheIslandMovesOnToTheNextPerson() {
        let card = RoomIslandRules.door([knock("zoom:7", "Maya", lettingIn: true), knock("zoom:8", "Ravi")])
        XCTAssertEqual(card?.title, "Ravi is here")
        XCTAssertEqual(card?.buttons.map(\.press), [.letIn("zoom:8"), .notNow("zoom:8")])
    }

    func testSeveralAllOnTheirWay() {
        let card = RoomIslandRules.door([knock("zoom:7", "Maya", lettingIn: true), knock("zoom:8", "Ravi", lettingIn: true)])
        XCTAssertEqual(card?.title, "Maya and Ravi are waiting")
        XCTAssertEqual(card?.buttons.map(\.busy), [true])
        XCTAssertEqual(card?.buttons.first?.spoken, "Letting Maya, Ravi in")
    }

    func testTheKeyAndTheMenuPassOverWhoeverIsOnTheirWay() {
        var m = RoomModel(room: model.room)
        m.knocks = [knock("zoom:7", "Maya", lettingIn: true)]
        XCTAssertNil(RoomKeyRules.press(.letIn, in: m, actions: actions))
        m.knocks.append(knock("zoom:8", "Ravi"))
        RoomKeyRules.press(.letIn, in: m, actions: actions)?()
        XCTAssertEqual(engine.asked, ["admit 8"])
    }
}
