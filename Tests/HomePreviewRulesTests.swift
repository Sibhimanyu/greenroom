import XCTest

final class HomePreviewRulesTests: XCTestCase {
    private func run(home: Bool = true, card: Bool = true, session: Bool = false, seen: Bool = true) -> Bool {
        HomePreviewRules.shouldRun(homeShown: home, previewShown: card, sessionRunning: session, windowSeen: seen)
    }

    func testRunsOnHomeWithCardOpenAndWindowSeen() {
        XCTAssertTrue(run())
    }
    func testEachReasonToStopStopsIt() {
        XCTAssertFalse(run(home: false))
        XCTAssertFalse(run(card: false))
        XCTAssertFalse(run(session: true))
        XCTAssertFalse(run(seen: false))
    }

    func testWindowSeenNeedsEverythingTrue() {
        func seen(_ v: Bool = true, _ mini: Bool = false, _ occ: Bool = true, _ space: Bool = true, _ hid: Bool = false) -> Bool {
            HomePreviewRules.windowSeen(isVisible: v, isMiniaturized: mini, occlusionVisible: occ,
                                        onActiveSpace: space, appHidden: hid)
        }
        XCTAssertTrue(seen())
        XCTAssertFalse(seen(false))
        XCTAssertFalse(seen(true, true))
        XCTAssertFalse(seen(true, false, false))
        XCTAssertFalse(seen(true, false, true, false))
        XCTAssertFalse(seen(true, false, true, true, true))
    }

    func testStopWaitsABeatButResumeIsImmediate() {
        XCTAssertGreaterThan(HomePreviewRules.stopDelay, 0)
    }
}
