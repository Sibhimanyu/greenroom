import XCTest

/// Closing the room, from its buttons and its window, over the stand-ins.
@MainActor final class RoomClosingTests: XCTestCase {
    private var world: RoomWorld!

    override func setUp() async throws {
        world = try RoomWorld()
        let id = try XCTUnwrap(world.visit.library.rooms.first { $0.name == "Hall" }).id
        XCTAssertTrue(world.visit.open(id))
        XCTAssertTrue(world.visit.start(try XCTUnwrap(world.visit.library.room(id))))
        world.engine.roomFacts.isLive = true
        world.engine.roomFacts.isSettled = true
        world.beat.run()
    }

    override func tearDown() async throws { world.remove() }

    private func maya() {
        world.engine.roomLaptopAsked = true
        world.line.join(1, "Maya")
        world.beat.run()
    }

    func testEndAsksEvenWithNobodyHereAndBackJustCloses() {
        world.actions.askToClose()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
        world.actions.cancelSheet()
        world.actions.showRooms()
        XCTAssertNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 0)
    }

    func testTheWindowAsksWithSomeoneHereAndStayKeepsBoth() {
        maya()
        world.choice = .stay
        XCTAssertFalse(world.closer.mayCloseWindow())
        XCTAssertNotNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 1)
    }

        func testWithOnlyAQuestionWaitingTheWindowOffersEnd() {
        world.engine.roomQuestionsWaiting = 1
        world.engine.roomQuestionsWords = RoomSessionRules.waitingWords(1, go: true)
        var offered: [RoomSessionRules.CloseChoice] = []
        world.closer.ask = { _, _, choices in
            offered = choices
            return .end
        }
        XCTAssertTrue(world.closer.mayCloseWindow())
        XCTAssertEqual(offered, [.end, .leave, .stay])
        XCTAssertNil(world.visit.openID)
    }

    func testAWindowClosedUnaskedIsAskedOnTheNextTurn() {
        maya()
        world.choice = .end
        world.closer.windowClosed()
        XCTAssertEqual(world.windowAsked, 0)
        world.turns.removeFirst()()
        XCTAssertNil(world.visit.openID)
    }

    func testARoomThatIsClosingIsNotAskedAboutAgain() {
        maya()
        world.engine.recordTake()
        world.actions.askToClose()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID, "gone at the press, with the take still being saved")
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        XCTAssertTrue(world.turns.isEmpty)
        XCTAssertEqual(world.windowAsked, 0)
    }

    // MARK: Changes not saved (the editor, "Describe changes")

    func testWithChangesNotSavedCloseAsksInTheRoomAndYesCloses() {
        world.visit.state.unsavedLayout = true
        world.actions.askToClose()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID)
    }

    func testBackAsksAboutChangesToo() {
        world.visit.state.unsavedBuilder = true
        world.actions.showRooms()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
    }

    func testTheWindowAsksOnceToDiscardWithNothingElseToLose() {
        world.visit.state.unsavedBuilder = true
        var titles: [String] = []
        world.closer.ask = { title, _, _ in titles.append(title); return .stay }
        XCTAssertFalse(world.closer.mayCloseWindow())
        XCTAssertNotNil(world.visit.openID)
        world.closer.ask = { title, _, _ in titles.append(title); return .end }
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        XCTAssertEqual(titles, ["Discard changes?", "Discard changes?"])
        XCTAssertNil(world.visit.openID)
        XCTAssertTrue(world.turns.isEmpty)
    }

    func testAWindowClosedUnaskedStillAsksToDiscard() {
        world.visit.state.unsavedLayout = true
        world.choice = .end
        world.closer.windowClosed()
        XCTAssertNotNil(world.visit.openID)
        world.turns.removeFirst()()
        XCTAssertEqual(world.windowAsked, 1)
        XCTAssertNil(world.visit.openID)
    }

    func testWithSomeoneHereTheWindowsOneQuestionSaysChangesAreLost() {
        maya()
        world.visit.state.unsavedLayout = true
        var texts: [String] = []
        world.closer.ask = { _, text, _ in texts.append(text); return .stay }
        XCTAssertFalse(world.closer.mayCloseWindow())
        XCTAssertEqual(texts.count, 1)
        XCTAssertTrue(texts[0].contains("Maya") && texts[0].hasSuffix(RoomAskFirst.unsavedLost), texts[0])
    }

    func testTheSheetSaysItInOneQuestion() {
        var model = RoomModel(room: SavedRoom(name: "Hall"))
        XCTAssertFalse(model.closeSheet.text.contains(RoomAskFirst.unsavedLost))
        model.unsaved = true
        XCTAssertEqual(model.closeSheet, RoomAskFirst.discardOnClose)
        model.meetingOpen = true
        XCTAssertNotEqual(model.closeSheet.title, "Discard changes?")
        XCTAssertTrue(model.closeSheet.text.hasSuffix(RoomAskFirst.unsavedLost))
    }

    // MARK: A room half set up, Quit, and the window coming back

    /// The page has something said on it and nothing made yet.
    private func halfSetUp() { world.visit.draft = true }

    private func closeTheRoom() {
        world.actions.askToClose()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID)
    }

    func testWithNoRoomOpenAHalfSetUpRoomIsAskedAboutAtTheWindow() {
        closeTheRoom()
        halfSetUp()
        var offered: [[RoomSessionRules.CloseChoice]] = []
        world.closer.ask = { _, _, choices in offered.append(choices); return .stay }
        XCTAssertTrue(world.visit.unsavedWork, "Quit asks too")
        XCTAssertFalse(world.closer.mayCloseWindow())
        XCTAssertTrue(world.visit.draft, "kept")
        world.closer.ask = { _, _, choices in offered.append(choices); return .discard }
        XCTAssertTrue(world.closer.mayCloseWindow())
        world.closer.windowClosed()
        XCTAssertEqual(offered, [[.discard, .stay], [.discard, .stay]])
        XCTAssertFalse(world.visit.unsavedWork)
        XCTAssertTrue(world.visit.layoutDiscarded)
        XCTAssertTrue(world.turns.isEmpty)
    }

    func testAWindowClosedUnaskedStillAsksAboutAHalfSetUpRoom() {
        closeTheRoom()
        halfSetUp()
        world.choice = .discard
        world.closer.windowClosed()
        world.turns.removeFirst()()
        XCTAssertFalse(world.visit.unsavedWork)
    }

    func testTheEditorWithNoRoomOpenIsUnsavedWorkAndOutlivesAVisit() throws {
        closeTheRoom()
        world.visit.draftLayout = true
        XCTAssertTrue(world.visit.unsavedWork)
        XCTAssertTrue(world.visit.open(try XCTUnwrap(world.visit.library.rooms.first).id))
        XCTAssertTrue(world.visit.unsavedWork)
        world.visit.draftLayout = false
        XCTAssertFalse(world.visit.unsavedWork)
    }

    func testWhileATakeKeepsTheRoomTheWindowAsksNothing() {
        world.engine.recordTake()
        halfSetUp()
        world.visit.state.unsavedLayout = true
        XCTAssertFalse(world.closer.mayCloseWindow(), "it folds into the bar instead")
        XCTAssertEqual(world.windowAsked, 0)
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.unsavedLayout)
    }

    func testClosingTheRoomKeepsANewRoomHalfSetUp() {
        halfSetUp()
        closeTheRoom()
        XCTAssertTrue(world.visit.draft)
    }

    func testQuitSaysItInItsOneQuestion() {
        let asked = RoomSessionRules.quitQuestion(recording: true, disconnects: ["Maya"], uploading: false, unsaved: true)
        XCTAssertTrue(asked.text.hasSuffix(RoomAskFirst.unsavedLost), asked.text)
        XCTAssertEqual(RoomAskFirst.discardOnQuit.title, "Discard changes?")
    }

    func testBackAndCloseDoNotAskAboutARoomThatIsClosing() {
        maya()
        world.engine.recordTake()
        world.actions.askToClose()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID, "gone at the press, with the take still being saved")
        world.actions.showRooms()
        XCTAssertFalse(world.visit.state.closeAsked, "back")
        world.actions.askToClose()
        XCTAssertFalse(world.visit.state.closeAsked, "close")
    }

    func testBackToTheListAsksWhileATakeIsStartingAsCloseDoes() {
        world.engine.roomFacts.takeBusy = true
        world.actions.showRooms()
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.visit.state.closeAsked)
    }

    func testTheNextTurnAsksNothingOfARoomThatHasGone() {
        maya()
        world.closer.windowClosed()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID)
        world.turns.removeFirst()()
        XCTAssertEqual(world.windowAsked, 0)
    }
}
