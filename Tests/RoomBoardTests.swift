import XCTest
import AppKit

/// The room's own whiteboard: a view in the room's window, never a window of its own.
@MainActor
final class RoomBoardTests: XCTestCase {
    private func drag(_ view: AnnotationCanvasView, _ points: [CGPoint]) {
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, points[0]))
        points.dropFirst().forEach { view.mouseDragged(with: event(.leftMouseDragged, $0)) }
        view.mouseUp(with: event(.leftMouseUp, points[points.count - 1]))
    }

    private func wait(_ seconds: TimeInterval = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    func testBoardHasNoWindowAndKeepsItsDrawingForTheVisit() {
        let drawing = ScreenAnnotationController()
        var pages = 0
        drawing.onBoardPage = { pages += 1 }
        let windows = NSApp?.windows.count ?? 0

        drawing.beginRoomBoard()
        let board = drawing.roomBoard!
        XCTAssertTrue(drawing.isActive)
        XCTAssertNil(board.window)
        XCTAssertEqual(NSApp?.windows.count ?? 0, windows)
        XCTAssertEqual(drawing.model.tool, .pen)

        drag(board, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200)])
        XCTAssertEqual(drawing.model.marks.count, 1)
        wait()
        XCTAssertNotNil(drawing.boardPage)
        XCTAssertGreaterThan(pages, 0)

        drawing.end()
        XCTAssertNil(drawing.roomBoard)
        XCTAssertNil(drawing.boardPage)
        XCTAssertFalse(drawing.isActive)

        drawing.beginRoomBoard()
        XCTAssertEqual(drawing.model.marks.count, 1, "what was drawn stays for this visit")
        drawing.end()

        drawing.forgetRoomBoard()
        drawing.beginRoomBoard()
        XCTAssertTrue(drawing.model.marks.isEmpty, "the next visit starts clean")
        drawing.end()
    }

    func testClearCanBeUndone() {
        let drawing = ScreenAnnotationController()
        drawing.beginRoomBoard()
        drag(drawing.roomBoard!, [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 90)])
        drag(drawing.roomBoard!, [CGPoint(x: 20, y: 80), CGPoint(x: 90, y: 20)])
        drawing.clearRoomDrawing()
        XCTAssertTrue(drawing.model.marks.isEmpty)
        XCTAssertTrue(drawing.canUndoRoomDrawing)
        drawing.undoRoomDrawing()
        XCTAssertEqual(drawing.model.marks.count, 2)
        drawing.undoRoomDrawing()
        XCTAssertEqual(drawing.model.marks.count, 1)
        drawing.end()
    }

    func testEscDoesNotCloseTheBoard() {
        let drawing = ScreenAnnotationController()
        drawing.beginRoomBoard()
        XCTAssertNil(drawing.roomBoard?.onDone)
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                   context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                   isARepeat: false, keyCode: 53)!
        drawing.roomBoard?.keyDown(with: esc)
        XCTAssertNotNil(drawing.roomBoard)
        drawing.end()
    }

    /// A stroke is kept in the board's own space, whatever size the board is shown at.
    func testStrokesKeepTheirPlaceAtAnySize() {
        let drawing = ScreenAnnotationController()
        drawing.beginRoomBoard()
        let board = drawing.roomBoard!
        for width in [1280.0, 640.0, 320.0] {
            board.frame = CGRect(x: 0, y: 0, width: width, height: width * 9 / 16)
            board.setBoundsSize(ScreenAnnotationController.roomBoardSize)
            XCTAssertEqual(board.convert(CGPoint(x: width / 2, y: width * 9 / 32), from: board.superview).x, 640, accuracy: 0.5)
        }
        drawing.end()
    }

    func testTheBoardNeverFoldsTheRoomAndSaysNothingWhenItStops() {
        var flow = RoomShareFlow()
        var m = RoomModel(room: SavedRoom(name: "Room"))
        let board = RoomShareWatch.Facts(asked: true, board: true, live: true)
        _ = flow.follow(&m, board, refused: nil, needsRoom: false, at: 0)
        XCTAssertEqual(flow.sharing.stand, .room)
        XCTAssertNil(flow.follow(&m, RoomShareWatch.Facts(), refused: nil, needsRoom: false, at: 1).words)
        // A screen folds; the whiteboard brings the room back up.
        _ = flow.follow(&m, RoomShareWatch.Facts(asked: true, live: true), refused: nil, needsRoom: false, at: 2)
        XCTAssertEqual(flow.sharing.stand, .bar)
        XCTAssertNil(flow.follow(&m, board, refused: nil, needsRoom: false, at: 3).words)
        XCTAssertEqual(flow.sharing.stand, .room)
    }

    func testTheBoardGoesOnTheAudienceScreenOnlyWhenAsked() {
        let there: Set<RoomAudiencePart> = [.sharedScreen, .code]
        var show = RoomAudienceShow(wanted: [.sharedScreen, .code]), now = RoomAudienceNow()
        RoomAudienceRules.follow(&now, show.wanted, there, board: true)
        XCTAssertFalse(RoomAudienceRules.shown(show.wanted, there, now).contains(.sharedScreen))
        RoomAudienceRules.press(.code, &show, &now, there: there)
        XCTAssertTrue(show.wanted.contains(.sharedScreen), "another tile does not change what a screen share does")
        RoomAudienceRules.press(.sharedScreen, &show, &now, there: there)
        RoomAudienceRules.follow(&now, show.wanted, there, board: true)
        XCTAssertTrue(RoomAudienceRules.shown(show.wanted, there, now).contains(.sharedScreen))
        // Gone, then held for a moment: it does not flash up.
        now = RoomAudienceNow()
        RoomAudienceRules.follow(&now, show.wanted, there, board: true)
        RoomAudienceRules.follow(&now, show.wanted, there)
        XCTAssertFalse(RoomAudienceRules.shown(show.wanted, there, now).contains(.sharedScreen))
        RoomAudienceRules.follow(&now, show.wanted, [.code])
        RoomAudienceRules.follow(&now, show.wanted, there)
        XCTAssertTrue(RoomAudienceRules.shown(show.wanted, there, now).contains(.sharedScreen), "a real share goes up as before")
    }

    /// How long one picture of the board takes: what a guest waits for on top of the 1/30 s gathering.
    func testPictureOfTheBoardIsQuick() {
        let drawing = ScreenAnnotationController()
        drawing.beginRoomBoard()
        for i in 0..<100 {
            let y = CGFloat(i % 50) * 12 + 20
            drag(drawing.roomBoard!, (0..<30).map { CGPoint(x: CGFloat($0) * 40 + 20, y: y + CGFloat($0 % 3) * 4) })
        }
        let start = Date()
        for _ in 0..<10 {
            _ = AnnotationMarksRenderer.page(of: drawing.model.marks, over: CGRect(origin: .zero, size: ScreenAnnotationController.roomBoardSize),
                                             laser: drawing.model.laser, laserColor: drawing.model.color, time: 0)
        }
        let each = -start.timeIntervalSinceNow / 10
        print("BOARD PICTURE: \(Int(each * 1000)) ms with 100 strokes")
        XCTAssertLessThan(each, 0.2)
        drawing.end()
    }

    func testNoWhitePenOnTheBoard() {
        let drawing = ScreenAnnotationController()
        XCTAssertFalse(ScreenAnnotationController.roomBoardColors.contains(.white))
        drawing.model.color = .white
        drawing.beginRoomBoard()
        XCTAssertNotEqual(drawing.model.color, .white)
        drawing.end()
        XCTAssertEqual(drawing.model.color, .white, "their own choice is back over a screen")
        drawing.beginRoomBoard()
        let picked = ScreenAnnotationController.roomBoardColors[2]
        drawing.model.color = picked
        drawing.end()
        XCTAssertEqual(drawing.model.color, picked, "a colour picked on the board is the newer choice")
    }

    func testBoardFillsThePictureWhenAlone() {
        let size = CGSize(width: 960, height: 540)
        let box = CGRect(x: 0.02, y: 0.04, width: 0.76, height: 0.93)
        XCTAssertEqual(RoomBoardPlace.frame(box: box, alone: true, in: size), CGRect(origin: .zero, size: size))
        XCTAssertEqual(RoomBoardPlace.frame(box: nil, alone: false, in: size), CGRect(origin: .zero, size: size))
        let beside = RoomBoardPlace.frame(box: box, alone: false, in: size)
        XCTAssertEqual(beside.width / beside.height, 16.0 / 9, accuracy: 0.001)
        XCTAssertEqual(beside.midX, (box.midX) * size.width, accuracy: 0.001)
        XCTAssertLessThanOrEqual(beside.maxX, box.maxX * size.width + 0.001)
    }
}
