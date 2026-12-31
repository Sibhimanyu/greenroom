import XCTest

/// End, the one way to end the open room that is always seen: every way asks once, where it was pressed, and a
/// yes ends it in that turn.
@MainActor final class RoomEndTests: XCTestCase {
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

    /// The room in each state it can be ended in.
    private var states: [(String, (inout RoomModel) -> Void)] {
        [("alone", { _ in }),
         ("a call", { $0.meetingOpen = true }),
         ("a take", { $0.recording = RoomTake(seconds: 12) }),
         ("a countdown", { $0.countdown = 3 }),
         ("opening", { $0.phase = .opening }),
         ("sharing", { $0.iAmSharing = true }),
         ("drawing", { $0.iAmSharing = true; $0.drawing = RoomDrawing() }),
         ("the whiteboard", { $0.iAmSharing = true; $0.sharedKind = .whiteboard; $0.drawing = RoomDrawing() })]
    }

    private var model: RoomModel { RoomModel(room: SavedRoom(name: "Hall")) }

    func testEveryWayPressesTheOneAskInEveryState() {
        var asked = 0
        var actions = RoomActions()
        actions.askToClose = { asked += 1 }
        for (name, change) in states {
            var m = model
            change(&m)
            asked = 0
            RoomKeyRules.press(.end, in: m, actions: actions)?()
            XCTAssertEqual(asked, 1, "the key and the menu, \(name)")
            actions.openingTheRoom(for: m).askToClose()
            XCTAssertEqual(asked, 2, "the bar, \(name)")
            XCTAssertEqual(RoomEndRules.gMenu(sharing: m.iAmSharing).last, .end, "the small G, \(name)")
            XCTAssertTrue(m.moreRows().contains(.closeRoom), "More keeps it, \(name)")
        }
    }

    func testTheSmallGOffersOpenStopSharingAndEnd() {
        XCTAssertEqual(RoomEndRules.gMenu(sharing: true).map(\.title), ["Open the toolbar", "Stop sharing", "End\u{2026}"])
        XCTAssertEqual(RoomEndRules.gMenu(sharing: false).map(\.title), ["Open the toolbar", "End\u{2026}"])
    }

    func testAskedTwiceIsOneQuestionAndCancelledChangesNothing() {
        world.engine.recordTake()
        world.beat.run()
        world.actions.askToClose()
        let asked = world.current?.sheet
        XCTAssertEqual(asked, .close)
        world.actions.askToClose()
        XCTAssertEqual(world.current?.sheet, asked)
        XCTAssertEqual(world.windowAsked, 0, "never a second question")
        let before = world.engine.asked
        world.actions.cancelSheet()
        world.beat.run()
        XCTAssertNil(world.current?.sheet)
        XCTAssertNotNil(world.visit.openID)
        XCTAssertTrue(world.engine.roomFacts.isRecording)
        XCTAssertFalse(world.engine.asked.dropFirst(before.count).contains("close"))
    }

    func testAYesEndsItInThatTurn() {
        world.actions.askToClose()
        world.actions.confirmClose()
        XCTAssertNil(world.visit.openID)
        XCTAssertEqual(world.windowAsked, 0)
    }

    /// The bar asks itself, so the room stays folded; only changes not saved are answered in the room.
    func testAskedWhileSharingTheRoomStaysFolded() {
        world.actions.askToClose()
        let sheet = world.current?.sheet
        XCTAssertTrue(RoomSharing.needs(sheet: sheet.map { !$0.asksOnTheBar } ?? false, page: .room,
                                        phonePairing: false).isEmpty)
        world.actions.cancelSheet()
        world.visit.state.unsavedLayout = true
        world.actions.askToClose()
        XCTAssertEqual(world.current?.sheet, .closeInRoom)
        XCTAssertEqual(world.current?.sheet?.asksOnTheBar, false)
    }

    func testEndHasItsKeyAtTheFootOfTheRoomMenu() {
        let usual = RoomShortcutRules.usual(.end)
        XCTAssertEqual(usual.glyphs, "\u{2303}\u{2325}Z")
        XCTAssertEqual(RoomTopMenuRules.groups.last, [.end])
        XCTAssertEqual(RoomKey.end.title, "End Room\u{2026}")
        for key in RoomKey.allCases where key != .end {
            XCTAssertNotEqual(RoomShortcutRules.usual(key), usual, key.title)
        }
    }

    /// The narrowest toolbar keeps the button and gives up its word; it is on the drawing tools too.
    func testEndNeverFoldsAway() throws {
        XCTAssertEqual(RoomPillRules.levels.last?.endsAsIcon, true)
        XCTAssertLessThan(RoomPillRules.endIcon, RoomPillRules.endWord)
        let folded = RoomPillRules.levels.map { RoomPillRules.width($0, words: 55, draw: true) }
        XCTAssertEqual(folded.last, folded.min())
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/UI/Rooms/Bar/RoomControls.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("endButton(asIcon: level.endsAsIcon)\n            collapseButton"), "the pill")
        XCTAssertTrue(source.contains("endButton()\n            collapseButton"), "the drawing tools")
        XCTAssertFalse(RoomPillButton.allCases.map { "\($0)" }.contains("end"), "not one of the buttons that fold")
    }

    /// The host ends a room; only a guest or a helper leaves one, on a page of their own.
    func testNoPressShownToTheHostAboutARoomSaysLeave() {
        var words = RoomPrompt.table.flatMap { $0.prompt.presses.map(\.words) }
        words += RoomKey.allCases.map(\.title)
        for choices in [RoomSessionRules.closeQuestion(recording: true, here: RoomPeopleHere()).choices] {
            words += choices.map(\.rawValue)
        }
        words += [RoomEndRules.button, RoomEndRules.sentence] + RoomEndRules.GRow.allCases.map(\.title)
        XCTAssertTrue(words.contains("End"))
        for word in words { XCTAssertFalse(word.hasPrefix("Leave"), word) }
    }
}
