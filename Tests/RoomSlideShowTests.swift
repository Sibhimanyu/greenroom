//
//  RoomSlideShowTests.swift
//  A slide show in a second window is offered, never switched to, on made-up window lists.
//

import XCTest

final class RoomSlideShowTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let editorFrame = CGRect(x: 100, y: 100, width: 900, height: 600)

    private func editor(_ id: CGWindowID = 1) -> SlideShowFollow.Window { .init(id: id, pid: 50, layer: 0, frame: editorFrame) }
    private func play(_ id: CGWindowID = 2, pid: pid_t = 50) -> SlideShowFollow.Window { .init(id: id, pid: pid, layer: 0, frame: screen) }

    private func look(_ onScreen: [SlideShowFollow.Window], also hidden: [SlideShowFollow.Window] = []) -> RoomSlideShow.Look {
        RoomSlideShow.Look(onScreen: onScreen, all: onScreen + hidden, displays: [screen])
    }

    /// A room that has been sharing the editor window for a while.
    private func watching() -> RoomSlideShow {
        var show = RoomSlideShow()
        for _ in 0..<10 { XCTAssertFalse(show.look(shared: 1, first: nil, look([editor()]))) }
        XCTAssertNil(show.offer)
        return show
    }

    func testAShowIsOfferedOnTheSecondLookAndAskedOnlyOnce() {
        var show = watching()
        _ = show.look(shared: 1, first: nil, look([play()], also: [editor()]))
        XCTAssertNil(show.offer, "a window that flashes by is not asked about")
        _ = show.look(shared: 1, first: nil, look([play()], also: [editor()]))
        XCTAssertEqual(show.offer, 2)
        show.keep()
        for _ in 0..<20 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        XCTAssertNil(show.offer)
    }

    func testAnotherAppsFullScreenWindowIsNeverOffered() {
        var show = watching()
        for _ in 0..<5 { _ = show.look(shared: 1, first: nil, look([play(2, pid: 99)], also: [editor()])) }
        XCTAssertNil(show.offer)
    }

    func testAShowThatEndsUnansweredTakesItsQuestionWithIt() {
        var show = watching()
        for _ in 0..<2 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        _ = show.look(shared: 1, first: nil, look([editor()]))
        XCTAssertNil(show.offer)
    }

    func testAfterShowItTheShareGoesBackWhenTheShowsWindowGoes() {
        var show = watching()
        for _ in 0..<2 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        XCTAssertEqual(show.accept(), 2)
        XCTAssertFalse(show.look(shared: 2, first: 1, look([play()], also: [editor()])))
        XCTAssertTrue(show.look(shared: 2, first: 1, look([editor()])))
        XCTAssertFalse(show.look(shared: 2, first: 1, look([])), "nothing to go back to")
    }

    func testAShowOnlyPutAwayGoesBackAfterThreeSecondsAndIsOfferedAgainIfItReturns() {
        var show = watching()
        for _ in 0..<2 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        _ = show.accept()
        let away = look([editor()], also: [play()])
        for _ in 1..<RoomSlideShow.awayLooks { XCTAssertFalse(show.look(shared: 2, first: 1, away)) }
        XCTAssertTrue(show.look(shared: 2, first: 1, away))
        for _ in 0..<3 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        XCTAssertEqual(show.offer, 2)
    }

    func testAShowOnAnotherDesktopIsStillRunning() {
        var show = watching()
        for _ in 0..<2 { _ = show.look(shared: 1, first: nil, look([play()], also: [editor()])) }
        _ = show.accept()
        for _ in 0..<20 { XCTAssertFalse(show.look(shared: 2, first: 1, look([], also: [editor(), play()]))) }
    }

    func testTheSharedWindowReplacedByANewOneIsOfferedAndAnOldOneIsNot() {
        let old = SlideShowFollow.Window(id: 3, pid: 50, layer: 0, frame: editorFrame)
        var show = RoomSlideShow()
        for _ in 0..<10 { _ = show.look(shared: 1, first: nil, look([editor(), old])) }
        XCTAssertFalse(show.closed(look([old])), "another window that was already open is not a show")

        var again = watching()
        XCTAssertTrue(again.closed(look([play()])))
        XCTAssertEqual(again.offer, 2)
        _ = again.look(shared: 0, first: nil, look([play()]))
        XCTAssertEqual(again.offer, 2, "it stays while its window does")
        _ = again.look(shared: 0, first: nil, look([]))
        XCTAssertNil(again.offer)
    }
}
