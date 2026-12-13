import XCTest
@testable import GreenroomTests

final class WindowFrameRulesTests: XCTestCase {
    let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)
    let page = CGSize(width: 1180, height: 760)

    func testPageGrowsOutFromHomesCentre() {
        let home = NSRect(x: 664, y: 364, width: 592, height: 352)   // centred on the 1920x1080 screen
        let f = WindowFrameRules.pageFrame(from: home, size: page, visibleFrames: [screen])
        XCTAssertEqual(f.midX, home.midX)
        XCTAssertEqual(f.midY, home.midY)
        XCTAssertEqual(f.size, page)
    }

    func testEditGrowsAboutTheMiddle() {
        let home = NSRect(x: 664, y: 364, width: 592, height: 352)
        let f = WindowFrameRules.centred(on: home, size: CGSize(width: 592, height: 502), in: screen)
        XCTAssertEqual(f.midY, home.midY)
        XCTAssertEqual(f.minX, home.minX)
        XCTAssertEqual(f.height, 502)
        // Near the bottom of the screen it is pushed up only by the overflow.
        let low = NSRect(x: 100, y: 20, width: 592, height: 352)
        let g = WindowFrameRules.centred(on: low, size: CGSize(width: 592, height: 502), in: screen)
        XCTAssertEqual(g.minY, 0)
        XCTAssertEqual(g.height, 502)
    }

    func testClampsRightOnly() {
        let right = NSRect(x: 1500, y: 400, width: 400, height: 600)
        let f = WindowFrameRules.pageFrame(from: right, size: page, visibleFrames: [screen])
        XCTAssertEqual(f.maxX, screen.maxX)
        XCTAssertEqual(f.midY, right.midY)
    }

    func testLowHomeShiftsUpByOverflowAndRoundTripsExactly() {
        // Home sits low: bottom at y=20, 352 tall (Home, 2026-11-14: the collapsed column). The page needs 408 more.
        let home = NSRect(x: 568, y: 20, width: 592, height: 352)
        let pageFrame = WindowFrameRules.pageFrame(from: home, size: page, visibleFrames: [screen])
        XCTAssertEqual(pageFrame.minY, 0)
        XCTAssertEqual(pageFrame.midX, home.midX)
        let back = WindowFrameRules.returningHome(
            remembered: home, size: home.size, current: pageFrame, movedOnPage: false,
            visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(back, home)
    }

    func testNotShiftedWhenItFits() {
        let high = NSRect(x: 568, y: 500, width: 592, height: 352)
        XCTAssertEqual(WindowFrameRules.pageFrame(from: high, size: page, visibleFrames: [screen]).midY,
                       high.midY)
    }

    func testSecondaryScreenUsesItsOwnBounds() {
        let second = NSRect(x: 1920, y: -200, width: 1440, height: 900)
        let home = NSRect(x: 2400, y: -150, width: 592, height: 352)
        let pageFrame = WindowFrameRules.pageFrame(from: home, size: page, visibleFrames: [screen, second])
        XCTAssertTrue(second.contains(pageFrame))
        let back = WindowFrameRules.returningHome(
            remembered: home, size: home.size, current: pageFrame, movedOnPage: false,
            visibleFrames: [screen, second], currentVisible: second)
        XCTAssertEqual(back, home)
    }

    func testBackRestoresRememberedOriginWhenUnmoved() {
        let home = NSRect(x: 568, y: 500, width: 592, height: 352)
        let f = WindowFrameRules.returningHome(
            remembered: home, size: home.size,
            current: NSRect(x: 370, y: 240, width: 1180, height: 760),
            movedOnPage: false, visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(f, home)
    }

    func testBackAfterMoveCentresOnThePage() {
        let home = NSRect(x: 568, y: 500, width: 592, height: 352)
        let cur = NSRect(x: 100, y: 200, width: 1180, height: 760)
        let f = WindowFrameRules.returningHome(
            remembered: home, size: home.size, current: cur,
            movedOnPage: true, visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(f.midX, cur.midX)
        XCTAssertEqual(f.midY, cur.midY)
        XCTAssertEqual(f.size, home.size)
    }

    func testBackFallsBackWhenRememberedScreenGone() {
        let home = NSRect(x: 2500, y: 400, width: 592, height: 352)
        let cur = NSRect(x: 370, y: 240, width: 1180, height: 760)
        let f = WindowFrameRules.returningHome(
            remembered: home, size: home.size, current: cur,
            movedOnPage: false, visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(f.midX, cur.midX)
        XCTAssertEqual(f.midY, cur.midY)
    }

    // Home's preview (2026-11-14): collapsed 592 wide, expanded 592 + 24 + 405.
    let collapsed = NSRect(x: 568, y: 400, width: 592, height: 352)
    let extra: CGFloat = 429

    func testCollapsedRoundTripReturnsIdenticalFrame() {
        let pageFrame = WindowFrameRules.pageFrame(from: collapsed, size: page, visibleFrames: [screen])
        let back = WindowFrameRules.returningHome(
            remembered: collapsed, size: collapsed.size, current: pageFrame, movedOnPage: false,
            visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(back, collapsed)
    }

    func testExpandedRoundTripReturnsIdenticalFrame() {
        let expanded = WindowFrameRules.expandedFrame(
            from: collapsed, size: CGSize(width: 592 + extra, height: 352), in: screen)
        let pageFrame = WindowFrameRules.pageFrame(from: expanded, size: page, visibleFrames: [screen])
        let back = WindowFrameRules.returningHome(
            remembered: expanded, size: expanded.size, current: pageFrame, movedOnPage: false,
            visibleFrames: [screen], currentVisible: screen)
        XCTAssertEqual(back, expanded)
    }

    func testExpandGrowsAboutTheCentreThenCollapseIsIdentical() {
        let size = CGSize(width: 592 + extra, height: 352)
        let expanded = WindowFrameRules.expandedFrame(from: collapsed, size: size, in: screen)
        XCTAssertEqual(expanded.midX, collapsed.midX, accuracy: 0.5)
        XCTAssertEqual(expanded.midY, collapsed.midY, accuracy: 0.5)
        let back = WindowFrameRules.collapsedFrame(restoring: collapsed, current: expanded, size: collapsed.size,
                                                   movedSinceExpand: false, in: screen)
        XCTAssertEqual(back, collapsed)
    }

    func testExpandShiftsLeftOnlyByOverflowAndCollapseRestoresExactFrame() {
        let near = NSRect(x: 1700, y: 400, width: 592, height: 352)
        let expanded = WindowFrameRules.expandedFrame(
            from: near, size: CGSize(width: 592 + extra, height: 352), in: screen)
        XCTAssertEqual(expanded.maxX, screen.maxX)
        XCTAssertEqual(expanded.minX, screen.maxX - (592 + extra))
        XCTAssertEqual(expanded.midY, near.midY)
        let back = WindowFrameRules.collapsedFrame(restoring: near, current: expanded, size: near.size,
                                                   movedSinceExpand: false, in: screen)
        XCTAssertEqual(back, near)
    }

    func testCollapseAfterMoveKeepsCurrentCentre() {
        let expanded = NSRect(x: 300, y: 200, width: 592 + extra, height: 352)
        let back = WindowFrameRules.collapsedFrame(restoring: collapsed, current: expanded, size: collapsed.size,
                                                   movedSinceExpand: true, in: screen)
        XCTAssertEqual(back.midX, expanded.midX, accuracy: 0.5)
        XCTAssertEqual(back.midY, expanded.midY, accuracy: 0.5)
        XCTAssertEqual(back.size, collapsed.size)
    }

    func testMovedDetection() {
        let a = NSRect(x: 100, y: 100, width: 500, height: 400)
        XCTAssertFalse(WindowFrameRules.moved(from: nil, to: a))
        XCTAssertFalse(WindowFrameRules.moved(from: a, to: a.offsetBy(dx: 1, dy: 0)))
        XCTAssertTrue(WindowFrameRules.moved(from: a, to: a.offsetBy(dx: 30, dy: 0)))
    }
}

final class PreviewToggleFrameTests: XCTestCase {
    let screen = NSRect(x: 0, y: 0, width: 1920, height: 1080)

    func testHideThenShowReturnsTheSameFrame() {
        // An odd width and a frame pushed against the right edge: no rounding or clamp drift.
        for expanded in [NSRect(x: 411, y: 300, width: 1101, height: 352),
                         NSRect(x: 1500, y: 300, width: 1101, height: 352)] {
            let visible = screen
            let start = WindowFrameRules.clamp(expanded, in: visible)
            let collapsedSize = CGSize(width: 592, height: start.height)
            let hidden = WindowFrameRules.collapsedFrame(restoring: nil, current: start, size: collapsedSize,
                                                         movedSinceExpand: false, in: visible)
            let shown = WindowFrameRules.expandedFrame(restoring: start, hiddenAt: hidden, from: hidden,
                                                       size: start.size, in: visible)
            XCTAssertEqual(shown, start)
        }
    }

    func testShowAfterTheWindowMovedGrowsAboutTheCentre() {
        let start = NSRect(x: 400, y: 300, width: 1100, height: 352)
        let hidden = NSRect(x: 650, y: 300, width: 600, height: 352)
        let dragged = hidden.offsetBy(dx: 100, dy: 0)
        let shown = WindowFrameRules.expandedFrame(restoring: start, hiddenAt: hidden, from: dragged,
                                                   size: start.size, in: screen)
        XCTAssertEqual(shown.midX, dragged.midX)
    }

    func testAspectGrowthAboutTheCentreStaysOnScreen() {
        let current = NSRect(x: 1400, y: 300, width: 500, height: 352)
        let grown = WindowFrameRules.aspectFrame(from: current, size: CGSize(width: 900, height: 352), in: screen)
        XCTAssertLessThanOrEqual(grown.maxX, screen.maxX)
        XCTAssertGreaterThanOrEqual(grown.minX, screen.minX)
        let mid = WindowFrameRules.aspectFrame(from: NSRect(x: 700, y: 300, width: 500, height: 352),
                                               size: CGSize(width: 900, height: 352), in: screen)
        XCTAssertEqual(mid.midX, 950)
        XCTAssertEqual(mid.width, 900)
    }

    func testAspectFromA154ContentRect() {
        let content = CGRect(x: 221, y: 0, width: 1478, height: 960)   // a ~1.54 Mac screen on the 16:9 canvas
        let crop = PreviewFrameRules.crop(content: content, presenter: false)
        let a = PreviewFrameRules.aspect(canvasAspect: 16.0 / 9.0, crop: crop)
        XCTAssertEqual(a, 1478.0 / 960.0, accuracy: 0.001)
        XCTAssertEqual(a, 1.54, accuracy: 0.01)
    }

    func testAwaitingContentOnlyForAScreenShareWithoutARect() {
        XCTAssertTrue(PreviewFrameRules.awaitingContent(capturesScreen: true, presenter: false, content: nil))
        XCTAssertFalse(PreviewFrameRules.awaitingContent(capturesScreen: true, presenter: false,
                                                         content: CGRect(x: 0, y: 0, width: 1478, height: 960)))
        XCTAssertFalse(PreviewFrameRules.awaitingContent(capturesScreen: false, presenter: false, content: nil))
        XCTAssertFalse(PreviewFrameRules.awaitingContent(capturesScreen: true, presenter: true, content: nil))
    }

    // Owner, 2026-11-29: Sessions, watching and editing fill the screen; Home comes back at its own size.
    func testPagesFillTheVisibleFrameOfTheScreenHomeIsOn() {
        let left = NSRect(x: 0, y: 0, width: 1512, height: 950)
        let right = NSRect(x: 1512, y: 0, width: 1920, height: 1050)
        let home = NSRect(x: 1700, y: 300, width: 800, height: 500)
        XCTAssertEqual(WindowFrameRules.filledPageFrame(from: home, visibleFrames: [left, right]), right)
        XCTAssertEqual(WindowFrameRules.filledPageFrame(from: home, visibleFrames: []), home)
    }

    func testOnlyRealFullScreenOrAUserZoomedHomeKeepsItsSize() {
        // Real full screen is always the person's.
        XCTAssertTrue(WindowFrameRules.keepsUserSize(fullScreen: true, zoomed: false, onPage: true, returningHome: true))
        // A page filled by Greenroom reads as zoomed: going back Home must still resize.
        XCTAssertFalse(WindowFrameRules.keepsUserSize(fullScreen: false, zoomed: true, onPage: false, returningHome: true))
        XCTAssertFalse(WindowFrameRules.keepsUserSize(fullScreen: false, zoomed: true, onPage: true, returningHome: false))
        // Home cannot be zoomed by the person, so a zoomed Home is a restored page frame: never kept.
        XCTAssertFalse(WindowFrameRules.keepsUserSize(fullScreen: false, zoomed: true, onPage: false, returningHome: false))
        XCTAssertFalse(WindowFrameRules.keepsUserSize(fullScreen: false, zoomed: false, onPage: false, returningHome: false))
    }

    // MARK: Home is never narrower than its content (R25.7)

    func testRequiredWidthIsContentsOrTheScreens() {
        XCTAssertEqual(WindowFrameRules.requiredHomeWidth(content: 820, visible: screen), 820)
        // A small screen: the window cannot be wider than it, and the card shrinks to fit instead.
        XCTAssertEqual(WindowFrameRules.requiredHomeWidth(content: 820, visible: NSRect(x: 0, y: 0, width: 700, height: 500)), 700)
        XCTAssertEqual(WindowFrameRules.requiredHomeWidth(content: 820, visible: nil), 820)
    }

    func testARestoredNarrowHomeNeedsWidening() {
        let narrow = NSRect(x: 300, y: 300, width: 592, height: 400)
        XCTAssertTrue(WindowFrameRules.homeNeedsFix(narrow, requiredWidth: 820, visibleFrames: [screen]))
        XCTAssertFalse(WindowFrameRules.homeNeedsFix(NSRect(x: 300, y: 300, width: 820, height: 400), requiredWidth: 820, visibleFrames: [screen]))
        // Sub-point differences are not a fault.
        XCTAssertFalse(WindowFrameRules.homeNeedsFix(NSRect(x: 300, y: 300, width: 819.6, height: 400), requiredWidth: 820, visibleFrames: [screen]))
    }

    func testAHomeOnNoScreenNeedsFixEvenAtTheRightWidth() {
        // The display it was on was unplugged since the last run.
        let gone = NSRect(x: 3000, y: 300, width: 820, height: 400)
        XCTAssertTrue(WindowFrameRules.homeNeedsFix(gone, requiredWidth: 820, visibleFrames: [screen]))
        // Nothing known about the screens: leave it alone.
        XCTAssertFalse(WindowFrameRules.homeNeedsFix(gone, requiredWidth: 820, visibleFrames: []))
    }

    func testWideningKeepsTheLeftEdgeAndTopAndStaysOnTheScreen() {
        let narrow = NSRect(x: 300, y: 300, width: 592, height: 400)
        let f = WindowFrameRules.fixedHomeFrame(narrow, requiredWidth: 820, visibleFrames: [screen])
        XCTAssertEqual(f.width, 820)
        XCTAssertEqual(f.minX, 300)
        XCTAssertEqual(f.maxY, narrow.maxY)
        XCTAssertEqual(f.height, 400)
        // Near the right edge it is moved left by the overflow only.
        let right = NSRect(x: 1500, y: 300, width: 592, height: 400)
        let g = WindowFrameRules.fixedHomeFrame(right, requiredWidth: 820, visibleFrames: [screen])
        XCTAssertEqual(g.maxX, screen.maxX)
        XCTAssertEqual(g.width, 820)
    }

    func testAHomeOnAGoneDisplayComesBackToTheNearestScreen() {
        let gone = NSRect(x: 3000, y: 300, width: 820, height: 400)
        let f = WindowFrameRules.fixedHomeFrame(gone, requiredWidth: 820, visibleFrames: [screen])
        XCTAssertTrue(screen.contains(f))
    }

    func testFirstLaunchWithNoSavedFrameIsLeftAlone() {
        let opened = NSRect(x: 546, y: 340, width: 820, height: 400)
        XCTAssertFalse(WindowFrameRules.homeNeedsFix(opened, requiredWidth: 820, visibleFrames: [screen]))
    }
}
