import XCTest

final class MeetingCollapseRulesTests: XCTestCase {

    // MARK: Show on my share

    func testOnlyAWholeDisplayShareLetsWindowsThrough() {
        let registry: Set<Int> = [12, 40]
        XCTAssertEqual(ShowOnShare.exceptionIDs(kind: .display, registry: registry), registry)
        XCTAssertEqual(ShowOnShare.exceptionIDs(kind: .display, registry: []), [])
        XCTAssertNil(ShowOnShare.exceptionIDs(kind: .app, registry: registry))
        XCTAssertNil(ShowOnShare.exceptionIDs(kind: .window, registry: registry))
        XCTAssertNil(ShowOnShare.exceptionIDs(kind: .other, registry: registry))
    }

    func testShowOnShareAvailabilityHelpAndMarking() {
        XCTAssertTrue(ShowOnShare.isAvailable(.display))
        XCTAssertFalse(ShowOnShare.isAvailable(.app))
        XCTAssertEqual(ShowOnShare.help(kind: .window, on: true), "Works when you share a whole display")
        XCTAssertTrue(ShowOnShare.help(kind: .display, on: true).contains("in the picture"))
        XCTAssertTrue(ShowOnShare.help(kind: .display, on: false).contains("stay out"))
        XCTAssertTrue(ShowOnShare.marksWindow(on: true, kind: .display))
        XCTAssertFalse(ShowOnShare.marksWindow(on: true, kind: .app))
        XCTAssertFalse(ShowOnShare.marksWindow(on: false, kind: .display))
    }

    // MARK: The Mini is gone

    func testALayoutNamingTheMiniDoesNotDecode() {
        let decoder = JSONDecoder()
        XCTAssertThrowsError(try decoder.decode([MeetingView].self, from: Data("[\"mini\"]".utf8)))
        XCTAssertThrowsError(try decoder.decode([MeetingView].self, from: Data("[\"nonsense\"]".utf8)))
        XCTAssertEqual(try decoder.decode([MeetingView].self, from: Data("[\"gallery\"]".utf8)), [.gallery])
        XCTAssertEqual(MeetingView.allCases.count, 9)
    }

    // MARK: Other desktops

    func testTheMeetingWindowOnAnotherDesktopTakesYouThere() {
        XCTAssertTrue(MeetingSurfaces.meetingWindowElsewhere(visible: true, miniaturized: false, onActiveSpace: false))
        // In view already: nothing to switch to.
        XCTAssertFalse(MeetingSurfaces.meetingWindowElsewhere(visible: true, miniaturized: false, onActiveSpace: true))
        // Shrunk to the bar or minimised: it comes up here, the pop-outs stay.
        XCTAssertFalse(MeetingSurfaces.meetingWindowElsewhere(visible: false, miniaturized: false, onActiveSpace: false))
        XCTAssertFalse(MeetingSurfaces.meetingWindowElsewhere(visible: true, miniaturized: true, onActiveSpace: false))
    }

    func testThePopOutChatFoldsIntoTheWindowOnceTheWindowIsInView() {
        XCTAssertTrue(MeetingSurfaces.foldsPopOutChat(windowShowing: true, popOutOpen: true, arranged: false))
        // Still on another desktop: the pop-out is the chat here.
        XCTAssertFalse(MeetingSurfaces.foldsPopOutChat(windowShowing: false, popOutOpen: true, arranged: false))
        XCTAssertFalse(MeetingSurfaces.foldsPopOutChat(windowShowing: true, popOutOpen: false, arranged: false))
        // A layout's chat is a placed piece, never folded away.
        XCTAssertFalse(MeetingSurfaces.foldsPopOutChat(windowShowing: true, popOutOpen: true, arranged: true))
    }

    // MARK: What the views a layout places draw

    func testNoLayoutKeepsTheViewsControls() {
        XCTAssertEqual(MeetingSurfacePlan.decide(layoutActive: false).viewsChrome, .full)
    }

    func testALayoutMakesTheViewsContentOnly() {
        let p = MeetingSurfacePlan.decide(layoutActive: true)
        XCTAssertEqual(p.viewsChrome, .contentOnly)
        XCTAssertFalse(p.viewsChrome.showsControls)
    }
}
