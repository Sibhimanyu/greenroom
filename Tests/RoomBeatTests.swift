import XCTest

/// The room's beat: what it does, and in which order, over the stand-ins.
@MainActor final class RoomBeatTests: XCTestCase {
    private var world: RoomWorld!

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
    }

    override func tearDown() async throws { world.remove() }

    private func up() {
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
    }

    func testARoomThatComesUpIsTakenInOnce() {
        up()
        XCTAssertTrue(world.visit.life.isUp)
        XCTAssertNotNil(world.current)
        world.engine.roomQuestionsOn = !world.engine.roomQuestionsOn
        let changed = world.engine.roomQuestionsOn
        world.beat.run()
        XCTAssertEqual(world.engine.roomQuestionsOn, changed)
    }

    func testTheNewLinkIsSaidBeforeTheOpenOne() {
        world.engine.roomLinkReplaced = true
        world.engine.roomLinkOpen = true
        up()
        XCTAssertEqual(world.current?.toast?.text, RoomMeetings.newLinkWords)
        XCTAssertTrue(world.engine.roomLinkOpen, "waits until the first line has gone")
        world.visit.state.toast = nil
        world.beat.run()
        XCTAssertEqual(world.current?.toast?.text, RoomMeetings.openWords)
    }

    func testACallThatEndsUnderTheRoomIsSaidToBeLost() {
        up()
        var ended = 0
        world.beat.callEnded = { ended += 1 }
        world.engine.callEndedUnderTheRoom = true
        world.beat.run()
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(world.visit.state.guests, .dropped)
    }

    func testTheStillOpenQuestionsAreSaidOnce() {
        world.engine.audienceCanStillAsk = true
        world.visit.library.update(world.visit.openID!) { $0.questionsOn = true }
        up()
        XCTAssertEqual(world.current?.toast?.text, RoomPeopleRules.questionsStayOpen)
        world.visit.state.toast = nil
        world.beat.run()
        XCTAssertNil(world.current?.toast)
    }

    func testAQuestionAboutTheTakeBringsTheRoomPageBack() {
        var page = RoomsPage.recordings
        world.beat.page = { page }
        world.beat.turnToRoom = { page = .room }
        up()
        world.engine.recordTake()
        world.engine.requestStopRecording()
        world.beat.run()
        XCTAssertEqual(page, .room)
    }
}
