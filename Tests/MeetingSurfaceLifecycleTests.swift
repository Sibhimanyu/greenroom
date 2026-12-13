import XCTest

/// Spec: docs/specs/studio-recording.md R56 (floating surfaces follow the lifecycle, never settling inputs).
/// Each walk plays the events the app sends in order and checks that the Bar is never the surface (so never
/// drawn) at a moment it should not be, and that window reports mean nothing except while live.
final class MeetingSurfaceLifecycleTests: XCTestCase {
    typealias M = MeetingSurface

    /// Feeds a window report the way `MeetingSurfaceOwner.syncWindowFacts` does: events from the model, applied.
    private func report(_ m: inout M, _ facts: M.WindowFacts) {
        for e in m.events(for: facts) { m.apply(e) }
    }

    func testStartingAndIdleAndEndedHearNoWindowReports() {
        let facts: [M.WindowFacts] = [.missing, .showing,
                                      .init(exists: true, minimised: true), .init(exists: true, covered: true),
                                      .init(exists: true, elsewhere: true)]
        var ending = M(); ending.apply(.startBegan); ending.apply(.wentLiveOnBar); ending.apply(.sessionEnded)
        var starting = M(); starting.apply(.startBegan)
        for f in facts {
            XCTAssertTrue(M().events(for: f).isEmpty)
            XCTAssertTrue(starting.events(for: f).isEmpty, "starting")
            XCTAssertTrue(ending.events(for: f).isEmpty, "ended")
        }
    }

    /// Start with the layout placing a Meeting window: the window is not there yet at go-live. It is opening,
    /// not gone, so the Bar is never the surface (before: the missing window read as closed and the Bar flashed).
    func testStartOnTheWindowNeverShowsTheBarWhileItOpens() {
        var m = M()
        m.apply(.startBegan)
        XCTAssertEqual(m.surface, .bar)   // the Bar is not installed while starting
        m.apply(.wentLiveOnWindow)
        XCTAssertTrue(m.windowOpening)
        report(&m, .missing)              // install's sync, the window not built yet
        m.apply(.morphFinished)
        XCTAssertEqual(m.surface, .window)
        XCTAssertEqual(m.visible, [.window])
        report(&m, .missing)              // a second look, still not built
        XCTAssertEqual(m.surface, .window)
        report(&m, .showing)              // built
        XCTAssertFalse(m.windowOpening)
        XCTAssertEqual(m.surface, .window)
        report(&m, .missing)              // now gone for real
        XCTAssertEqual(m.surface, .bar)
    }

    func testStartOnTheBarNeverShowsTheWindowAndIgnoresReports() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnBar); m.apply(.morphFinished)
        report(&m, .missing)
        report(&m, .showing)
        XCTAssertEqual(m.surface, .bar)
        XCTAssertFalse(m.windowOpening)
    }

    func testStartThenClosingTheWindowLandsOnTheBar() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
        report(&m, .showing)
        m.apply(.windowClosedByPerson)
        XCTAssertEqual(m.surface, .bar)
        m.apply(.morphFinished)
        XCTAssertEqual(m.visible, [.bar], "R18.9: never zero surfaces")
    }

    func testReopeningTheWindowIsOpeningNotGone() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnBar); m.apply(.morphFinished)
        m.apply(.expand)                  // the Bar's Meeting button
        XCTAssertTrue(m.windowOpening)
        report(&m, .missing)              // the follow loop has not built it yet
        XCTAssertEqual(m.surface, .window)
        report(&m, .showing)
        XCTAssertEqual(m.surface, .window)
    }

    func testAWindowThatNeverOpensFallsBackToTheBarOnTheOneShot() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
        report(&m, .missing)
        m.apply(.windowOpenTimedOut)
        XCTAssertEqual(m.surface, .bar)
    }

    func testTheOneShotDoesNothingOnceTheWindowIsSeenOrWhileNotLive() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
        report(&m, .showing)
        m.apply(.windowOpenTimedOut)
        XCTAssertEqual(m.surface, .window)
        var starting = M(); starting.apply(.startBegan)
        starting.apply(.windowOpenTimedOut)
        XCTAssertEqual(starting.surface, .bar)
        XCTAssertFalse(starting.windowOpening)
    }

    func testStopFromTheBar() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnBar); m.apply(.morphFinished)
        m.apply(.sessionEnded)
        XCTAssertNil(m.surface)
        XCTAssertTrue(m.visible.isEmpty, "the Bar is hidden throughout ending")
        report(&m, .showing); report(&m, .missing)   // the window going away says nothing
        XCTAssertEqual(m, M())
    }

    func testStopFromTheWindowViaTheCloseSheet() {
        for answer in [M.Event.closeEnd, .closeLeave] {
            var m = M()
            m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
            report(&m, .showing)
            m.apply(.closeRequested)
            m.apply(answer)
            XCTAssertNil(m.surface, "\(answer)")
            report(&m, .missing)
            XCTAssertNil(m.surface, "\(answer): the closing window does not bring the Bar back")
        }
    }

    func testAFailedStartEndsWithNothingAndNoReportsMatter() {
        var m = M()
        m.apply(.startBegan)
        report(&m, .missing)
        m.apply(.sessionEnded)
        XCTAssertEqual(m, M())
        XCTAssertNil(m.surface)
    }

    func testLeavingWhileMinimisedEndsWithNothing() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
        report(&m, .showing)
        report(&m, .init(exists: true, minimised: true))
        XCTAssertEqual(m.surface, .bar)
        m.apply(.closeLeave)
        XCTAssertNil(m.surface)
        report(&m, .init(exists: true, minimised: false))   // the restore on the way out
        XCTAssertNil(m.surface)
    }

    func testTheHostEndingTheMeetingRemotelyFromWindowOrBar() {
        for start in [M.Event.wentLiveOnWindow, .wentLiveOnBar] {
            var m = M()
            m.apply(.startBegan); m.apply(start); m.apply(.morphFinished)
            report(&m, .showing)
            m.apply(.sessionEnded)
            XCTAssertNil(m.surface, "\(start)")
            XCTAssertTrue(m.visible.isEmpty)
            report(&m, .missing)
            XCTAssertEqual(m, M())
        }
    }

    /// Why the settle stays (R56.4): a window dragged over or away flaps its covered fact; the model holds both
    /// surfaces up for 0.5 s so the Bar does not flicker. It starts only in a live meeting, never in a start or an end.
    func testSettleOnlyExistsWhileLive() {
        var m = M()
        m.apply(.startBegan); m.apply(.wentLiveOnWindow); m.apply(.morphFinished)
        report(&m, .showing)
        report(&m, .init(exists: true, covered: true))
        XCTAssertTrue(m.isSettling)
        m.apply(.sessionEnded)
        XCTAssertFalse(m.isSettling)
        XCTAssertNil(m.surface)
    }
}
