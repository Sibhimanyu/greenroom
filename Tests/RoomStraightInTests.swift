import XCTest

/// "Let people in automatically", over the stand-in call and door: who comes in by themselves, who is still asked
/// about, and that the room keeps the setting.
@MainActor final class RoomStraightInTests: XCTestCase {
    private var home: URL!
    private var engine: FakeRoom!
    private var visit: RoomVisit!
    private var door: RoomEntrance!
    private var actions = RoomActions()
    private var room: SavedRoom!
    private var said: [String] = []
    private var now = Date(timeIntervalSince1970: 1_000)
    /// The call: who is in it and who is at its door.
    private var inCall: [(UInt32, String)] = []
    private var atDoor: [(UInt32, String)] = []
    private var model: RoomModel!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("straight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoom()
        visit = RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Hall"))
        XCTAssertTrue(visit.open(visit.library.rooms[0].id))
        engine.up()
        engine.roomFacts.isCall = true
        room = visit.library.rooms[0]
        room.autoAdmit = true
        said = []; inCall = []; atDoor = []
        door = RoomEntrance(engine: engine, visit: visit)
        door.shown = { [unowned self] in model }
        door.accountReady = { true }
        door.sayBriefly = { [unowned self] in said.append($0) }
        actions = RoomActions()
        door.wire(&actions)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    /// One beat: the page made from the call, then whoever comes in by themselves.
    @discardableResult
    private func beat(_ after: TimeInterval = 0.5, direct: [(String, String)] = [], extra: [RoomKnock] = [],
                      joined: Bool = true, sheet: RoomSheet? = nil) -> RoomModel {
        now += after
        var facts = RoomScreenFacts()
        facts.isCall = engine.roomFacts.isCall
        facts.onCallAndJoined = joined && facts.isCall
        facts.callGuests = inCall.map { .init(id: $0.0, name: $0.1) }
        facts.callWaiting = atDoor.map { .init(id: $0.0, name: $0.1) }
        var m = RoomModel(room: room)
        m.knocks = extra
        if facts.isCall { m.knocks += atDoor.map { RoomKnock(id: "zoom:\($0.0)", name: $0.1, detail: "Waiting to come in") } }
        m.knocks += direct.map { RoomKnock(id: "direct:\($0.0)", name: $0.1, detail: "Waiting to come in") }
        m.sheet = sheet
        m.waiting = visit.state.door.sort(&m.knocks)
        door.comeStraightIn(&m, facts: facts, now: now)
        model = m
        return m
    }

    /// The call moves those who were asked for.
    private func arrive() {
        let asked = Set(engine.asked.compactMap { $0.hasPrefix("admit ") ? UInt32($0.dropFirst(6)) : nil })
        inCall += atDoor.filter { asked.contains($0.0) && !engine.gone.contains($0.0) }
        atDoor.removeAll { asked.contains($0.0) && !engine.gone.contains($0.0) }
    }

    private var admits: [String] { engine.asked.filter { $0.hasPrefix("admit ") } }

    func testEarlyWaitersComeInAtOnceInTheOrderTheyCameAndNoCardIsPutUp() {
        atDoor = [(1, "Priya"), (2, "Omar")]
        let m = beat()
        XCTAssertEqual(admits, ["admit 1", "admit 2"])
        XCTAssertEqual(m.knocks, [])
        XCTAssertEqual(said, [], "said when they are in, not when asked")
        arrive()
        beat()
        XCTAssertEqual(said, ["Priya and Omar joined"])
        XCTAssertEqual(admits.count, 2, "asked once")
    }

    func testAFloodOfFortyComesInAndIsSaidOnOneLine() {
        atDoor = (1...40).map { (UInt32($0), "Guest \($0)") }
        XCTAssertEqual(beat().knocks, [])
        XCTAssertEqual(admits, (1...40).map { "admit \($0)" })
        XCTAssertEqual(beat().knocks, [], "the call has not moved them yet")
        XCTAssertEqual(admits.count, 40)
        arrive()
        beat()
        XCTAssertEqual(said, ["Guest 1, Guest 2 and 38 more joined"])
    }

    func testArrivalsCloseTogetherAreOneLine() {
        atDoor = [(1, "Priya")]; beat(); arrive(); beat()
        atDoor = [(2, "Omar")]; beat(); arrive(); beat()
        XCTAssertEqual(said, ["Priya joined", "Priya and Omar joined"])
        atDoor = [(3, "Li")]; beat(10); arrive(); beat()
        XCTAssertEqual(said.last, "Li joined")
        XCTAssertEqual(RoomStraightIn.joined(["Priya", "Omar", "a", "b", "c"]), "Priya, Omar and 3 more joined")
    }

    func testTurnedOnMidRoomThoseWaitingComeInAndOffTheNextAsks() {
        room.autoAdmit = nil
        atDoor = [(1, "Priya"), (2, "Omar")]
        XCTAssertEqual(beat().knocks.count, 2)
        XCTAssertEqual(admits, [])
        visit.state.door.notNow("zoom:2")
        room.autoAdmit = true
        beat()
        XCTAssertEqual(admits, ["admit 1", "admit 2"], "told Not now is still only waiting")
        arrive(); beat()
        room.autoAdmit = nil
        atDoor = [(3, "Li")]
        XCTAssertEqual(beat().knocks.map(\.name), ["Li"])
        XCTAssertEqual(admits.count, 2)
    }

    func testSomeoneTurnedAwayIsAskedAboutWhenTheyComeBack() {
        room.autoAdmit = nil
        atDoor = [(1, "Maya")]
        beat()
        actions.turnAway("zoom:1")
        atDoor = []
        room.autoAdmit = true
        beat()
        atDoor = [(9, "maya ")]
        let m = beat()
        XCTAssertEqual(m.knocks.map(\.id), ["zoom:9"])
        XCTAssertEqual(admits, [])
        // Let in by hand: what was held is over.
        actions.letIn("zoom:9")
        atDoor = []; beat()
        atDoor = [(12, "Maya")]
        beat()
        XCTAssertEqual(admits, ["admit 9", "admit 12"])
    }

    func testSomeoneRemovedIsAskedAbout() {
        inCall = [(1, "Ravi")]
        beat()
        visit.state.door.refused("Ravi")   // what Remove keeps
        inCall = []
        beat(30)
        atDoor = [(8, "Ravi")]
        XCTAssertEqual(beat().knocks.map(\.name), ["Ravi"])
        XCTAssertEqual(admits, [])
    }

    func testSomeonePutBackInTheWaitingRoomStaysThere() {
        inCall = [(1, "Ravi"), (2, "Priya")]
        beat()
        inCall = [(2, "Priya")]; atDoor = [(1, "Ravi")]   // the same number
        XCTAssertEqual(beat().knocks.map(\.id), ["zoom:1"])
        inCall = []; atDoor = [(1, "Ravi"), (31, "Priya")]   // a new one, gone and there at once
        XCTAssertEqual(beat().knocks.map(\.name), ["Ravi", "Priya"])
        atDoor = [(1, "Ravi"), (31, "Priya")]
        beat(60)
        XCTAssertEqual(admits, [])
    }

    func testSomeoneWhoLeftAndComesAgainLaterComesStraightIn() {
        inCall = [(1, "Ravi"), (2, "Priya")]
        beat()
        inCall = [(2, "Priya")]
        beat()
        atDoor = [(7, "Ravi")]
        beat(20)
        XCTAssertEqual(admits, ["admit 7"])
    }

    func testHelpersPresentersAndPhonesAreNeverLetInByThemselves() {
        let helper = RoomKnock(id: "door:2001:9f", name: "Asha", detail: "")
        let others = [RoomKnock(id: "laptop:a", name: "Ravi", detail: ""), RoomKnock(id: "crew:b", name: "Ben", detail: ""), helper]
        let m = beat(extra: others)
        XCTAssertEqual(m.knocks.map(\.id), ["laptop:a", "crew:b", "door:2001:9f"])
        XCTAssertEqual(engine.asked, [])
        XCTAssertEqual(engine.directAsked, [])
    }

    func testGuestsOfTheLinkComeInWithNoCall() {
        engine.roomFacts.isCall = false
        engine.directAnswer = .done
        let m = beat(direct: [("a", "Priya"), ("b", "Omar")])
        XCTAssertEqual(engine.directAsked, ["direct:a", "direct:b"])
        XCTAssertEqual(m.knocks, [])
        XCTAssertEqual(said, ["Priya and Omar joined"])
    }

    func testAGuestOfTheLinkWhoComesByTheCallBringsItUp() {
        engine.roomFacts.isCall = false
        engine.directAnswer = .needsCall
        beat(direct: [("a", "Priya")])
        XCTAssertEqual(engine.asked, ["add call"])
        XCTAssertEqual(said, [], "said when they get there")
    }

    func testARefusalPutsThemAtTheDoorWithWhy() {
        engine.gone = [1]
        atDoor = [(1, "Maya"), (2, "Ravi")]
        let m = beat()
        XCTAssertEqual(m.knocks.map(\.name), ["Maya"])
        XCTAssertEqual(m.knocks.first?.detail, RoomStraightIn.refusedDetail)
        XCTAssertEqual(visit.state.toast?.text, RoomLetAll.said(failed: ["Maya"]))
        visit.state.toast = nil
        XCTAssertEqual(beat().knocks.map(\.name), ["Maya"])
        XCTAssertEqual(admits, ["admit 1", "admit 2"], "not asked again and again")
        XCTAssertNil(visit.state.toast)
    }

    func testAnAskingTheCallNeverActsOnIsShownToo() {
        atDoor = [(1, "Maya")]
        beat()
        XCTAssertEqual(beat(RoomStraightIn.patience + 1).knocks.map(\.name), ["Maya"])
        XCTAssertEqual(visit.state.toast?.text, RoomLetAll.said(failed: ["Maya"]))
        XCTAssertEqual(admits, ["admit 1"])
    }

    func testNobodyComesInBeforeThisMacIsInTheCall() {
        atDoor = [(1, "Maya")]
        XCTAssertEqual(beat(joined: false).knocks.map(\.name), ["Maya"], "asked about as ever until this Mac can act")
        XCTAssertEqual(admits, [])
        beat()
        XCTAssertEqual(admits, ["admit 1"])
    }

    func testNobodyComesInBeforeTheRoomIsUpOrOnceEndWasPressed() {
        atDoor = [(1, "Maya")]
        engine.roomFacts.isSettled = false
        engine.roomFacts.isLive = false
        beat()
        engine.up(); engine.roomFacts.isCall = true
        beat(sheet: .endCall(title: "End the call?", text: ""))
        engine.roomFacts.isStopping = true
        beat()
        engine.roomFacts.isStopping = false
        visit.state.closeAsked = true
        beat()
        XCTAssertEqual(admits, [])
        XCTAssertEqual(model.knocks.map(\.name), ["Maya"])
        visit.state.closeAsked = false
        visit.leave()
        beat()
        XCTAssertEqual(admits, [])
    }

    func testReopeningForgetsWhoWasHeldAndKeepsTheSetting() {
        var library = visit.library
        let id = library.rooms[0].id
        XCTAssertNil(library.rooms[0].autoAdmit, "off for a room there is")
        library.update(id) { $0.autoAdmit = true }
        visit.library = library
        visit.state.door.refused("Maya")
        visit.leave()
        XCTAssertTrue(visit.open(id))
        XCTAssertEqual(visit.library.room(id)?.autoAdmit, true)
        XCTAssertEqual(visit.state.straightIn, RoomStraightIn())
        XCTAssertFalse(visit.state.door.wasTurnedAway("Maya"))
    }

    func testADuplicateASharedRoomAndASavedFileKeepIt() throws {
        var library = visit.library
        let id = library.rooms[0].id
        library.update(id) { $0.autoAdmit = true }
        XCTAssertEqual(library.duplicate(id)?.autoAdmit, true)
        let kept = try JSONDecoder().decode(SavedRoom.self, from: JSONEncoder().encode(library.room(id)!))
        XCTAssertEqual(kept.autoAdmit, true)
        let card = RoomWebCard.make(library.room(id)!)
        XCTAssertEqual(card.fields["autoAdmit"], .bool(true))
        XCTAssertEqual(RoomWebCard.changes(name: nil, fields: card.fields, in: SavedRoom(name: "Other"))
            .filter { $0.kind == .autoAdmit }, [.autoAdmit(true)])
        XCTAssertEqual(RoomWebCard.make(SavedRoom(name: "New")).fields["autoAdmit"], .bool(false))
    }

    func testTheOperatorsPageIsToldAndShowsNoDoor() {
        atDoor = [(1, "Maya")]
        let web = RoomWebControls.make(beat(), hostName: "Ada", share: nil)
        XCTAssertEqual(web.straightIn, true)
        XCTAssertNil(web.door)
        room.autoAdmit = nil
        XCTAssertNil(RoomWebControls.make(beat(), hostName: "Ada", share: nil).straightIn)
    }

    func testDescribingItSaysIt() {
        for words in ["let people in automatically", "let everyone come straight in"] {
            XCTAssertEqual(RoomWordRules.heard(words)[.autoAdmit], "on", words)
        }
    }
}
