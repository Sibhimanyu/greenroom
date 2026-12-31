import XCTest

/// "Leave it running": the room folds into the small bar, sharing or not, and stays there until it is opened.
final class RoomLeaveRunningStandTests: XCTestCase {
    private func left() -> RoomSharing {
        var s = RoomSharing()
        s.leaveRunning()
        _ = s.follow(sharing: false, roomOpen: true)
        return s
    }

    func testTheBarStandsForARoomLeftRunningWithNothingShared() {
        let s = left()
        XCTAssertEqual(s.stand, .bar)
        XCTAssertTrue(s.leftRunning)
        XCTAssertFalse(s.sharesScreen, "nothing is frosted")
    }

    func testAShareStartedAndStoppedFromItLeavesTheBarUp() {
        var s = left()
        XCTAssertFalse(s.follow(sharing: true, roomOpen: true))
        XCTAssertTrue(s.sharesScreen)
        XCTAssertEqual(s.stand, .bar)
        s.youStopped()
        XCTAssertFalse(s.follow(sharing: false, roomOpen: true), "you stopped it: nothing to say")
        XCTAssertEqual(s.stand, .bar)
        XCTAssertFalse(s.sharesScreen)
        _ = s.follow(sharing: true, roomOpen: true)
        XCTAssertTrue(s.follow(sharing: false, roomOpen: true), "lost by itself: said, on the bar")
        XCTAssertEqual(s.stand, .bar)
    }

    func testLeftWhileSharingBesideTheBarItStaysWhenTheShareEnds() {
        var s = RoomSharing()
        _ = s.follow(sharing: true, roomOpen: true)
        s.openRoom()
        s.leaveRunning()
        _ = s.follow(sharing: true, roomOpen: true)
        XCTAssertEqual(s.stand, .bar)
        s.youStopped()
        _ = s.follow(sharing: false, roomOpen: true)
        XCTAssertEqual(s.stand, .bar)
    }

    func testOpeningTheRoomEndsIt() {
        var s = left()
        s.openRoom()
        XCTAssertEqual(s.stand, .room)
        XCTAssertFalse(s.leftRunning)

        var sharing = left()
        _ = sharing.follow(sharing: true, roomOpen: true)
        sharing.openRoom()
        XCTAssertEqual(sharing.stand, .beside, "the share goes on: Fold is offered")
        _ = sharing.follow(sharing: false, roomOpen: true)
        XCTAssertEqual(sharing.stand, .room)
    }

    func testClosingTheRoomTakesTheBarAway() {
        var s = left()
        _ = s.follow(sharing: false, roomOpen: false)
        XCTAssertEqual(s.stand, .room)
        XCTAssertFalse(s.leftRunning)
    }

    func testOnlySomethingNewOpensARoomLeftRunning() {
        var s = RoomSharing()
        s.leaveRunning()
        XCTAssertFalse(s.wantsRoom([.page(.roomSettings)]), "the page it was left on stays as it was")
        XCTAssertFalse(s.wantsRoom([.page(.roomSettings)]))
        XCTAssertTrue(s.wantsRoom([.page(.roomSettings), .sheet]))
        XCTAssertFalse(s.wantsRoom([]))
        XCTAssertTrue(s.wantsRoom([.page(.roomSettings)]), "gone and asked for again")
    }

    func testOtherwiseAnythingOnlyTheRoomShowsOpensIt() {
        var s = RoomSharing()
        XCTAssertFalse(s.wantsRoom([]))
        XCTAssertTrue(s.wantsRoom([.phone]))
    }

    func testTheBoardDoesNotBringALeftRoomBack() {
        var s = left()
        s.toBoard()
        XCTAssertEqual(s.stand, .bar)
        XCTAssertFalse(s.sharesScreen)
    }

    func testAShareOnItsOwnBehavesAsBefore() {
        var s = RoomSharing()
        _ = s.follow(sharing: true, roomOpen: true)
        XCTAssertEqual(s.stand, .bar)
        XCTAssertFalse(s.leftRunning)
        s.youStopped()
        _ = s.follow(sharing: false, roomOpen: true)
        XCTAssertEqual(s.stand, .room)
    }
}

/// The window's own ways of closing, over the stand-ins: what each answer does.
@MainActor final class RoomLeaveRunningCloseTests: XCTestCase {
    private var world: RoomWorld!
    private var folded = 0
    private var back = 0

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
        folded = 0
        back = 0
        world.closer.leaveRunning = { [unowned self] in folded += 1 }
        world.closer.backOnScreen = { [unowned self] in back += 1 }
    }

    override func tearDown() async throws { world.remove() }

    private func maya() {
        world.engine.roomLaptopAsked = true
        world.line.join(1, "Maya")
        world.beat.run()
    }

    private func turn() { while !world.turns.isEmpty { world.turns.removeFirst()() } }

    func testLeaveItRunningKeepsTheWindowAndFolds() {
        maya()
        world.choice = .leave
        XCTAssertFalse(world.closer.mayCloseWindow(), "the window folds; it is not closed")
        XCTAssertEqual(folded, 0, "not from inside the window's own delegate")
        turn()
        XCTAssertEqual(folded, 1)
        XCTAssertNotNil(world.visit.openID)
        XCTAssertFalse(world.visit.state.closeAnswered)
    }

    func testEndAndStayDoNotFold() {
        maya()
        world.choice = .stay
        XCTAssertFalse(world.closer.mayCloseWindow())
        world.choice = .end
        XCTAssertTrue(world.closer.mayCloseWindow())
        turn()
        XCTAssertEqual(folded, 0)
        XCTAssertNil(world.visit.openID)
    }

    func testATakeAloneFoldsWithoutAsking() {
        world.engine.recordTake()
        XCTAssertFalse(world.closer.mayCloseWindow())
        turn()
        XCTAssertEqual(folded, 1)
        XCTAssertEqual(world.windowAsked, 0)
        XCTAssertNotNil(world.visit.openID)
    }

    func testAWindowClosedUnaskedFoldsWhenATakeHoldsTheRoom() {
        world.engine.recordTake()
        world.closer.windowClosed()
        turn()
        XCTAssertEqual(folded, 1)
    }

    func testAWindowClosedUnaskedAnsweredLeaveFolds() {
        maya()
        world.choice = .leave
        world.closer.windowClosed()
        turn()
        XCTAssertEqual(folded, 1)
    }

    func testAWindowClosedUnaskedAnsweredStayComesBack() {
        maya()
        world.choice = .stay
        world.closer.windowClosed()
        turn()
        XCTAssertEqual([folded, back], [0, 1])
    }

    func testARoomThatIsClosingIsNotFolded() {
        maya()
        world.engine.recordTake()
        world.actions.askToClose()
        world.actions.confirmClose()
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        turn()
        XCTAssertEqual(folded, 0)
    }

    func testTheWordsSendNobodyToTheDock() {
        let asked = RoomSessionRules.closeQuestion(recording: true, here: RoomPeopleHere())
        XCTAssertEqual(asked.text, "Your recording is saved first. Or keep it running in the small bar.")
        XCTAssertEqual(asked.choices, [.end, .leave, .stay])
    }
}
