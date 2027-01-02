import XCTest

/// A room's life without a camera or a call: room A, then room B, with a stand-in for the engine.
@MainActor final class RoomVisitTests: XCTestCase {

    /// Does what the engine does to its own facts, and nothing else.
    final class FakeRoomEngine: RoomEngine {
        var roomFacts = RoomEngineFacts()
        var openings: [RoomOpening] = []
        var takes = 0
        var closes = 0
        var retired: [UUID] = []
        var startFailure: String?
        var takeFailureForgotten = 0
        var refuses = false
        var appCountdown = 3
        var appBackground = RoomBackground()

        func openRoom(_ opening: RoomOpening) -> Bool {
            guard !refuses, !roomFacts.isOpen else { return false }
            openings.append(opening)
            roomFacts.isOpen = true
            return true
        }
        func closeRoom() {
            closes += 1
            // A take that is rolling is saved first: the room goes once that is done.
            if roomFacts.isRecording { roomFacts.isRecording = false; roomFacts.isStopping = true; return }
            if !roomFacts.takeBusy && !roomFacts.isStopping { roomFacts.isOpen = false; roomFacts.isLive = false }
        }
        var hushed = 0
        var isSavingRecording = false
        func hushRoom() { hushed += 1 }
        func recordTake() { takes += 1; roomFacts.isRecording = true }
        func forgetTakeFailure() { takeFailureForgotten += 1 }
        func takeStartFailure() -> String? { defer { startFailure = nil }; return startFailure }
        func retireLink(_ room: UUID) { retired.append(room) }

        func up() { roomFacts.isLive = true; roomFacts.isSettled = true }
        func saved() { roomFacts.isStopping = false; roomFacts.isOpen = false; roomFacts.isLive = false }
    }

    private var home: URL!
    private var engine: FakeRoomEngine!
    private var visit: RoomVisit!
    private var a: UUID!
    private var b: UUID!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("visit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        engine = FakeRoomEngine()
        var library = RoomLibrary(folder: home, firstName: "Room A")
        a = library.rooms[0].id
        b = library.add(name: "Room B").id
        visit = RoomVisit(engine: engine, library: library)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    /// Choose, leave, come back, quit and open again: the same parts the live store calls, over the real file.
    func testARoomComesBackAsItWasLeft() throws {
        func seen(_ uuid: String, _ size: Double) -> ScreenSeen {
            ScreenSeen(identity: ScreenIdentity(uuid: uuid, name: uuid, serial: UInt32(size)), x: size, size: size)
        }
        let laptop = seen("lap", 1)
        func world(_ extras: [ScreenSeen]) -> ScreenWorld { ScreenWorld(screens: [laptop] + extras, roomScreen: "lap") }
        let tv = seen("tv", 200), desk = seen("desk", 100)

        // The first visit: everything is chosen in the room.
        try open(a)
        var setup = try XCTUnwrap(visit.library.room(a)).setup ?? RoomSetup()
        var screens = RoomScreens()
        screens.handle(setup.opening)
        screens.handle(.world(world([tv, desk]), at: 0))
        XCTAssertEqual(screens.question, "desk", "left to right")
        screens.handle(.show("tv", .audience(layout: "room")))
        screens.handle(.show("desk", .mine([.everyone, .recording], own: nil)))
        visit.library.keep(a) { $0.took(screens) }
        var audience = setup.audience
        var now = RoomAudienceNow()
        RoomAudienceRules.press(.chat, &audience, &now, there: [.chat, .code])
        visit.library.keep(a) { $0.audience = audience }
        visit.library.keep(a) { $0.chose(.sideBySide); $0.alwaysIncludeMe = true }
        visit.library.update(a) { $0.questionsOn = true; $0.remotePeople = .askToComeIn; $0.cameraUID = "cam" }
        setup = try XCTUnwrap(visit.library.room(a)?.setup)
        XCTAssertEqual(setup.uses, RoomScreenUses(audience: true, second: true, pieces: [.everyone, .recording]))

        // Turned off is for now only.
        screens.handle(.turnOff(.audience))
        visit.library.keep(a) { $0.took(screens) }
        XCTAssertEqual(visit.library.room(a)?.setup, setup)
        visit.leave()
        engine.saved()
        visit.leave()

        func comeBack(_ visit: RoomVisit, _ message: String) throws {
            XCTAssertTrue(visit.open(a), message)
            XCTAssertTrue(visit.start(try XCTUnwrap(visit.library.room(a))), message)
            XCTAssertEqual(engine.openings.last?.cameraUID, "cam", message)
            let room = try XCTUnwrap(visit.library.room(a))
            XCTAssertEqual(room.setup, setup, message)
            XCTAssertTrue(room.questionsOn, message)
            XCTAssertEqual(room.remotePeople, .askToComeIn, message)
            XCTAssertEqual(room.setup?.audience.wanted, [.room, .chat], message)
            XCTAssertEqual(room.setup?.recordingLayout, .sideBySide, message)
            XCTAssertEqual(room.setup?.separateRecording, true, message)
            var screens = RoomScreens()
            screens.handle(try XCTUnwrap(room.setup).opening)
            screens.handle(.world(world([tv, desk]), at: 0))
            // Each display is confirmed with what it showed before; nothing is up until the press.
            XCTAssertNil(screens.on, message)
            while let ask = screens.ask { screens.handle(.show(ask.id, try XCTUnwrap(ask.last))) }
            XCTAssertEqual(screens.on, "tv", message)
            XCTAssertEqual(screens.peopleOn, "desk", message)
            XCTAssertEqual(screens.ticked(for: "desk"), [.everyone, .recording], message)
            XCTAssertNil(screens.question, message)
        }
        try comeBack(visit, "the next visit")
        visit.leave()
        engine.saved()
        visit.leave()

        // Quit: nothing is left but the file.
        engine = FakeRoomEngine()
        try comeBack(RoomVisit(engine: engine, library: RoomLibrary(folder: home, firstName: "Room A")), "after a quit")
    }

    func testANewVisitStartsWithNothingAboutHelpers() throws {
        try open(a)
        visit.state.helpers.draft = "maya@x.com"
        visit.state.helpers.canRun = true
        visit.state.helpers.copied = "h1"
        _ = visit.state.helpers.send("maya@x.com", to: ["maya@x.com"], invites: [])
        let before = visit.state.helpers.token
        visit.leave()
        engine.saved()
        visit.leave()
        try open(a)
        XCTAssertNotEqual(visit.state.helpers.token, before, "an answer to the last visit lands nowhere")
        XCTAssertEqual(visit.state.helpers.draft, "")
        XCTAssertFalse(visit.state.helpers.canRun)
        XCTAssertNil(visit.state.helpers.copied)
        XCTAssertTrue(visit.state.helpers.outgoing.isEmpty)
    }

    func testAFileThatCantBePlayedIsKeptAndNeverCalledSaved() throws {
        try open(a)
        let file = home.appendingPathComponent("Room A take/take.mp4")
        visit.keep(file.deletingLastPathComponent())
        XCTAssertEqual(visit.took(file, seconds: 0), .nothing)
        XCTAssertNil(visit.state.saved)
        XCTAssertEqual(visit.library.room(a)?.sessionIDs, ["Room A take"])
        XCTAssertEqual(visit.took(file, seconds: 12), .saved)
        XCTAssertTrue(visit.state.saved?.take.line.hasSuffix(", " + RoomsClock.mmss(12)) == true)
        visit.leave()
        XCTAssertEqual(visit.took(file, seconds: 0), .onRooms)
        XCTAssertEqual(visit.listSaved?.take.failed, true)
    }

    func testWhatWasAskedInOneRoomIsNotAnsweredInTheNext() throws {
        try open(a)
        let asked = visit.openID
        XCTAssertTrue(visit.isStillOpen(asked))
        visit.leave()
        XCTAssertFalse(visit.isStillOpen(asked))
        try open(b)
        XCTAssertFalse(visit.isStillOpen(asked))
    }

    func testAQuestionsActionsGoWithItsRoom() throws {
        try open(a)
        visit.state.deleting = { XCTFail("asked in a room that has gone") }
        visit.state.stoppingAndDeleting = { XCTFail("asked in a room that has gone") }
        visit.leave()
        XCTAssertNil(visit.state.deleting)
        XCTAssertNil(visit.state.stoppingAndDeleting)
    }

    private func open(_ id: UUID) throws {
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(try XCTUnwrap(visit.library.room(id))))
        engine.up()
    }

    private func file(_ take: String) -> URL { home.appendingPathComponent(take).appendingPathComponent("talk.mp4") }
    private func takes(_ id: UUID) -> [String] { visit.library.room(id)?.sessionIDs ?? [] }
    private func step() -> RoomVisit.Step { visit.engineChanged(access: .none, undetermined: false) }

    /// Everything a visit can hold, set to something.
    private func fill() {
        visit.state.add = .participant; visit.state.tab = .feedback; visit.state.cardOpen = true
        visit.state.guests = .dropped; visit.state.guestsWhy = "why"; visit.state.person = "zoom:1"
        visit.state.menuOpen = true; visit.state.linkCopied = true
        visit.state.sharedLaptop = "Maya"; visit.state.lostLaptop = ("Maya", Date(), [2])
        visit.state.toast = RoomToast(text: "t", button: "OK"); visit.state.recordingCardOpen = true
        visit.state.notice = RoomCameraTrouble.missing.card; visit.state.deleting = {}
    }

    private func assertFresh(file: StaticString = #filePath, line: UInt = #line) {
        let now = visit.state, new = RoomVisitState()
        for (was, is_) in zip(Mirror(reflecting: new).children, Mirror(reflecting: now).children)
        where !["engineAsked", "door", "trouble", "battery", "lateVideo", "phone"].contains(was.label ?? "") {
            XCTAssertEqual(String(describing: was.value), String(describing: is_.value), was.label ?? "", file: file, line: line)
        }
    }

    func testRoomBHasNothingOfRoomA() throws {
        try open(a)
        XCTAssertTrue(visit.record())
        visit.keep(file("take-a").deletingLastPathComponent())
        engine.roomFacts.seconds = 62
        visit.settle()
        XCTAssertEqual(visit.took(file("take-a")), .saved)
        XCTAssertEqual(visit.state.saved?.take.seconds, 62)
        fill()

        visit.leave()
        XCTAssertFalse(visit.record(), "no take is started in a room that has gone")
        XCTAssertEqual(engine.closes, 1)
        XCTAssertTrue(engine.roomFacts.isOpen, "a rolling take is saved before the engine lets go")
        engine.saved()
        visit.life.follow()
        XCTAssertNil(visit.openID)
        XCTAssertEqual(visit.listSaved?.file, file("take-a"))

        try open(b)
        assertFresh()
        XCTAssertNil(visit.listSaved)
        XCTAssertEqual(engine.openings.map(\.name), ["Room A", "Room B"])
        XCTAssertEqual(takes(a), ["take-a"])
        XCTAssertEqual(takes(b), [])
    }

    func testOpeningAndClosingFast() throws {
        for _ in 0..<20 {
            for id in [a!, b!] {
                XCTAssertTrue(visit.open(id))
                XCTAssertFalse(visit.open(id == a ? b : a), "one room at a time")
                XCTAssertTrue(visit.start(try XCTUnwrap(visit.library.room(id))))
                // Left before the picture is up.
                visit.leave()
                XCTAssertNil(visit.openID)
                XCTAssertFalse(engine.roomFacts.isOpen)
            }
        }
        XCTAssertEqual(engine.openings.count, 40)
        XCTAssertEqual(engine.takes, 0)
    }

    func testACloseWhileATakeIsStartingIsAskedAgain() throws {
        try open(a)
        engine.roomFacts.takeBusy = true
        visit.leave()
        XCTAssertNil(visit.openID, "the room has gone, whatever the engine is at")
        XCTAssertTrue(engine.roomFacts.isOpen)
        XCTAssertEqual(engine.closes, 1, "asked, and refused while the take starts")
        engine.roomFacts.takeBusy = false
        visit.life.follow()
        XCTAssertEqual(engine.closes, 2)
        XCTAssertEqual(visit.life.state, .closed)
    }

    func testARoomOpenedWhileTheLastOneIsStillBeingSaved() throws {
        try open(a)
        XCTAssertTrue(visit.record())
        visit.keep(file("take-a").deletingLastPathComponent())
        engine.roomFacts.seconds = 30
        visit.settle()
        visit.leave()
        engine.saved()
        visit.life.follow()
        engine.roomFacts.lastRoomBusy = true

        XCTAssertTrue(visit.open(b))
        XCTAssertFalse(visit.start(try XCTUnwrap(visit.library.room(b))), "the engine is not asked yet")
        XCTAssertEqual(step(), .carryOn)
        XCTAssertEqual(engine.openings.count, 1)

        // Room A's file lands now, with B on screen.
        XCTAssertEqual(visit.took(file("take-a")), .elsewhere)
        XCTAssertNil(visit.state.saved)
        XCTAssertEqual(visit.state.toast?.text, RoomRecordingRules.savedElsewhere("Room A"))
        XCTAssertEqual(takes(a), ["take-a"])
        XCTAssertEqual(takes(b), [])

        engine.roomFacts.lastRoomBusy = false
        XCTAssertEqual(step(), .start)
        XCTAssertTrue(visit.start(try XCTUnwrap(visit.library.room(b))))
        XCTAssertEqual(engine.openings.map(\.name), ["Room A", "Room B"])
    }

    func testAFileThatLandsWithNoRoomOpenIsSaidOnRooms() throws {
        try open(a)
        visit.keep(file("take-a").deletingLastPathComponent())
        visit.leave()
        XCTAssertEqual(visit.took(file("take-a")), .onRooms)
        XCTAssertEqual(visit.listSaved?.take.line, "Room A")
        XCTAssertEqual(takes(a), ["take-a"])
        XCTAssertEqual(visit.took(file("someone-elses")), .nothing)
    }

    func testARoomThatDidNotOpenSaysWhy() throws {
        engine.refuses = true
        XCTAssertTrue(visit.open(a))
        XCTAssertTrue(visit.start(try XCTUnwrap(visit.library.room(a))))
        XCTAssertEqual(visit.state.notice?.title, "Greenroom is busy")
        XCTAssertFalse(visit.state.engineAsked)
        XCTAssertEqual(step(), .carryOn, "not asked again until the person presses Try again")
        visit.leave()

        engine.refuses = false
        try open(a)
        XCTAssertNil(visit.state.notice)
        engine.startFailure = "The camera stopped."
        XCTAssertEqual(step(), .carryOn)
        XCTAssertEqual(visit.state.notice?.text, "The camera stopped.")
    }

    func testADeletedOpenRoomGoesOnceItHasClosed() throws {
        try open(b)
        visit.state.deleteOnLeave = b
        XCTAssertNotNil(visit.library.room(b))
        visit.leave()
        XCTAssertNil(visit.library.room(b))
        XCTAssertEqual(engine.retired, [b!])
    }
}
