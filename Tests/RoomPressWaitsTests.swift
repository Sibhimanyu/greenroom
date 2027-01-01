import XCTest

/// Every press that waits shows it: one owner per person and kind, over by the room's own word or out of time.
@MainActor final class RoomPressWaitsTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var model: RoomModel!
    private var said: [String] = []
    private let start = Date()

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("waits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        model = RoomModel(room: visit.library.rooms[0])
        said = []
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.sayBriefly = { [unowned self] in said.append($0) }
        door.ask = { $1() }
        actions = RoomActions()
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func maya(mic: Bool = true, camera: Bool = true, id: String = "zoom:7", name: String = "Maya") -> RoomPerson {
        var person = RoomPerson(id: id, name: name, tint: .oat, place: "Participant", isRemote: true,
                                menu: [.mute, .stopVideo, .remove])
        (person.micOn, person.cameraOn) = (mic, camera)
        return person
    }

    /// One look at the room, `after` seconds from now.
    private func look(_ people: [RoomPerson], after: TimeInterval = 0, waiting: [RoomKnock] = []) {
        var m = model!
        m.people = people
        m.waiting = waiting
        m.knocks = []
        door.waits(&m, now: Date().addingTimeInterval(after))
        model = m
    }

    private var toast: String? { visit.state.toast?.text }
    private func signs(_ i: Int = 0) -> [RoomWaitKind] { model.people[i].waits.map(\.kind) }

    // MARK: The rules

    func testAPressIsHeldOncePerPersonAndKind() {
        var held = RoomPressWaits()
        XCTAssertTrue(held.begin("zoom:7", .init(kind: .mute, name: "Maya"), now: start))
        XCTAssertFalse(held.begin("zoom:7", .init(kind: .mute, name: "Maya"), now: start + 1))
        XCTAssertTrue(held.begin("zoom:7", .init(kind: .stopVideo, name: "Maya"), now: start))
        XCTAssertTrue(held.begin("zoom:8", .init(kind: .mute, name: "Ravi"), now: start))
        XCTAssertTrue(held.begin("zoom:7", .init(kind: .moderator, name: "Maya"), now: start))
        XCTAssertFalse(held.begin("zoom:7", .init(kind: .operatorRole, name: "Maya"), now: start), "one role at a time")
    }

    func testNoSpinnerForAQuickAnswer() {
        var held = RoomPressWaits()
        held.begin("zoom:7", .init(kind: .mute, name: "Maya"), now: start)
        var m = model!
        m.people = [maya()]
        held.mark(&m, now: start + 0.2)
        XCTAssertEqual(m.people[0].waits.map(\.spinner), [false], "pressed, no spinner yet")
        held.mark(&m, now: start + RoomPressWaits.spinnerAfter + 0.01)
        XCTAssertEqual(m.people[0].waits.map(\.spinner), [true])
        XCTAssertEqual(m.people[0].waits.first?.words, "Muting\u{2026}")
        XCTAssertEqual(m.people[0].waits.first?.spoken, "Muting Maya")
    }

    func testTenSecondsThenItSaysSo() {
        XCTAssertEqual(RoomPressWaits.patience, 10)
        var held = RoomPressWaits()
        held.begin("zoom:7", .init(kind: .mute, name: "Maya"), now: start)
        var m = model!
        m.people = [maya()]
        XCTAssertEqual(held.sync(m, now: start + 9.9).late, [])
        XCTAssertEqual(held.sync(m, now: start + 10).late, ["Maya couldn\u{2019}t be muted. Try again."])
        XCTAssertEqual(held.sync(m, now: start + 30).late, [], "said once")
        held.mark(&m, now: start + 30)
        XCTAssertEqual(m.people[0].problem, "Maya couldn\u{2019}t be muted. Try again.")
        XCTAssertTrue(m.people[0].waits.isEmpty)
        m.people = [maya(mic: false)]
        _ = held.sync(m, now: start + 31)
        held.mark(&m, now: start + 31)
        XCTAssertNil(m.people[0].problem, "muted after all")
    }

    // MARK: The presses

    func testMuteWaitsForTheMicToGoAndAsksOnce() {
        var looks: [TimeInterval] = []
        door.lookAgain = { looks.append($0) }
        look([maya()])
        actions.personMenu("zoom:7", .mute)
        actions.personMenu("zoom:7", .mute)
        XCTAssertEqual(engine.asked, ["mute 7"])
        XCTAssertEqual(looks, [RoomPressWaits.spinnerAfter + 0.02, RoomPressWaits.patience + 0.05])
        look([maya()])
        XCTAssertEqual(signs(), [.mute])
        actions.personMenu("zoom:7", .remove)
        XCTAssertEqual(engine.asked, ["mute 7", "remove 7"], "the rest of the row still works")
        look([maya(mic: false)])
        XCTAssertEqual(signs(), [.remove])
        look([])
        look([maya()], after: 60)
        XCTAssertNil(toast, "gone: nothing is said")
    }

    func testARefusalGivesTheButtonBackAtOnce() {
        engine.gone = [7]
        look([maya()])
        actions.personMenu("zoom:7", .mute)
        XCTAssertEqual(toast, "Maya couldn\u{2019}t be muted. Try again.")
        look([maya()])
        XCTAssertTrue(signs().isEmpty)
        XCTAssertEqual(model.people[0].problem, toast)
        visit.state.toast = nil
        actions.personMenu("zoom:7", .remove)
        XCTAssertEqual(toast, "Maya couldn\u{2019}t be removed. Try again.")
    }

    func testStopVideoIsSaidWhenItIsOff() {
        look([maya()])
        actions.personMenu("zoom:7", .stopVideo)
        look([maya()])
        XCTAssertEqual(signs(), [.stopVideo])
        XCTAssertTrue(said.isEmpty)
        look([maya(camera: false)])
        XCTAssertTrue(signs().isEmpty)
        XCTAssertEqual(said, ["Turned off Maya\u{2019}s camera"])
    }

    func testRemoveStartsAfterTheYes() {
        var yes: (() -> Void)?
        door.ask = { yes = $1 }
        look([maya()])
        actions.personMenu("zoom:7", .remove)
        look([maya()])
        XCTAssertTrue(signs().isEmpty, "only asked")
        yes?()
        look([maya()])
        XCTAssertEqual(signs(), [.remove])
        yes = nil
        actions.personMenu("zoom:7", .remove)
        XCTAssertNil(yes, "not asked again while it is going")
        look([maya()], after: RoomPressWaits.patience + 0.1)
        XCTAssertEqual(toast, "Maya couldn\u{2019}t be removed. Try again.")
        XCTAssertEqual(model.toast?.text, toast, "on the page being made")
    }

    func testTurnAwayStaysInItsRowUntilTheyGo() {
        let knock = RoomKnock(id: "zoom:7", name: "Maya", detail: "")
        model.waiting = [knock]
        visit.state.door.notNow("zoom:7")
        actions.turnAway("zoom:7")
        actions.turnAway("zoom:7")
        actions.letIn("zoom:7")
        XCTAssertEqual(engine.asked, ["turn away 7"])
        var knocks = [knock]
        XCTAssertEqual(visit.state.door.sort(&knocks).map(\.id), ["zoom:7"], "still under Waiting")
        look([], waiting: [knock])
        XCTAssertEqual(model.waiting.first?.turningAway?.words, "Turning away\u{2026}")
        look([], after: RoomPressWaits.patience + 0.1, waiting: [knock])
        XCTAssertEqual(model.waiting.first?.problem, "Maya couldn\u{2019}t be turned away. Try again.")
        XCTAssertNil(model.waiting.first?.turningAway)
    }

    func testMakingAModeratorEndsWhenTheyAreOne() {
        var person = maya(id: "crew:s", name: "Omar")
        (person.pass, person.menu) = (.crew, [.makeOperator, .makeModerator, .remove])
        look([person])
        actions.personMenu("crew:s", .makeOperator)
        actions.personMenu("crew:s", .makeOperator)
        XCTAssertEqual(engine.asked, ["role s true"])
        look([person])
        XCTAssertEqual(model.people[0].waits.first?.words, "Making operator\u{2026}")
        person.menu = [.makeModerator, .remove]
        look([person])
        XCTAssertTrue(signs().isEmpty)
        XCTAssertNil(toast)
    }

    func testMuteEveryoneSaysItOnEachRowUntilTheyAreMuted() {
        let people = [maya(), maya(id: "zoom:8", name: "Ravi")]
        model.callMutable = true
        look(people)
        actions.muteEveryone()
        actions.muteEveryone()
        XCTAssertEqual(engine.asked, ["mute everyone"])
        look(people)
        XCTAssertEqual(model.mutingEveryone?.words, "Muting everyone\u{2026}")
        XCTAssertEqual(signs(0) + signs(1), [.mute, .mute])
        look([maya(mic: false), maya(id: "zoom:8", name: "Ravi")], after: RoomPressWaits.patience + 0.1)
        XCTAssertNil(model.mutingEveryone)
        XCTAssertEqual(toast, "Ravi couldn\u{2019}t be muted. Try again.")
    }

    func testTheNextRoomStartsClean() {
        visit.state.presses.begin("zoom:7", .init(kind: .mute, name: "Maya"), now: start)
        visit.leave()
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        XCTAssertFalse(visit.state.presses.has("zoom:7", .sound))
    }

    func testACardThatJustChangedItsButtonsTakesNoPress() {
        func card(_ press: IslandCardPress) -> IslandCard {
            IslandCard(key: "share", title: "", symbol: "", buttons: [.init(label: "x", press: press)])
        }
        var steady = IslandSteadyButtons()
        steady.see(card(.share(.start)), at: 10)
        XCTAssertFalse(steady.takes(at: 10.1))
        XCTAssertTrue(steady.takes(at: 10.5))
        steady.see(card(.share(.start)), at: 11)
        XCTAssertTrue(steady.takes(at: 11.1), "the same buttons")
        steady.see(card(.share(.recordWithout)), at: 12)
        XCTAssertFalse(steady.takes(at: 12.3))
        XCTAssertTrue(steady.takes(at: 12.4))
    }
}
