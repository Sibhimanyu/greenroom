import XCTest

// Spec: studio-recording R70
final class ShareSurfaceRulesTests: XCTestCase {
    typealias R = ShareSurfaceRules

    // MARK: One plan per kind (R70.1)

    func testEveryKindHasOnePlanAndTheOldFlagAgrees() {
        for kind in ShareTarget.Kind.allCases {
            let plan = R.plan(kind: kind)
            XCTAssertEqual(plan.capturesScreen, kind.capturesScreen, "\(kind)")
            XCTAssertEqual(plan.drawsPage, kind == .whiteboard, "\(kind)")
            XCTAssertEqual(plan.marksApply, plan.capturesScreen, "marks belong to the real screen only: \(kind)")
            XCTAssertEqual(plan.plateHasPicture, kind != .nothing, "\(kind)")
        }
    }

    func testWhiteboardAndWholeScreenAreOppositeSurfaces() {
        XCTAssertEqual(R.plan(kind: .display).content, .capture)
        XCTAssertEqual(R.plan(kind: .window).content, .capture)
        XCTAssertEqual(R.plan(kind: .app).content, .capture)
        XCTAssertEqual(R.plan(kind: .whiteboard).content, .page)
        XCTAssertEqual(R.plan(kind: .nothing).content, .none)
    }

    // MARK: What the board hands every reader (R70.2): both directions, off, and a missing picture

    func testCaptureShowsTheCaptureNeverThePage() {
        let p = R.plan(kind: .display)
        XCTAssertEqual(R.picked(p, hasCapture: true, hasPage: true), .capture)
        XCTAssertEqual(R.picked(p, hasCapture: false, hasPage: true), .nothing)
    }

    func testWhiteboardShowsThePageNeverTheCapture() {
        let p = R.plan(kind: .whiteboard)
        XCTAssertEqual(R.picked(p, hasCapture: true, hasPage: true), .page)
        // The desktop must never stand in for a page that is not there yet (the owner's report).
        XCTAssertEqual(R.picked(p, hasCapture: true, hasPage: false), .nothing)
    }

    func testNothingSharedShowsNothingWhateverIsHeld() {
        XCTAssertEqual(R.picked(R.plan(kind: .nothing), hasCapture: true, hasPage: true), .nothing)
    }

    func testSwitchingEitherWayChangesWhatIsPicked() {
        let kinds: [ShareTarget.Kind] = [.display, .whiteboard, .window, .nothing, .whiteboard, .display]
        let seen = kinds.map { R.picked(R.plan(kind: $0), hasCapture: true, hasPage: true) }
        XCTAssertEqual(seen, [.capture, .page, .capture, .nothing, .page, .capture])
    }

    // MARK: The plate redraws on a change of what is shared (R70.2)

    func testPlateRedrawsWhenTheContentChangesEvenWithTheSameCounter() {
        let a = R.PlateKey(seq: 5, marks: nil, content: .capture)
        XCTAssertFalse(R.plateNeedsRedraw(last: a, now: a))
        XCTAssertTrue(R.plateNeedsRedraw(last: a, now: R.PlateKey(seq: 5, marks: nil, content: .page)))
        XCTAssertTrue(R.plateNeedsRedraw(last: a, now: R.PlateKey(seq: 6, marks: nil, content: .capture)))
        XCTAssertTrue(R.plateNeedsRedraw(last: nil, now: a))
    }

    // MARK: The whiteboard window (R70.3 to R70.6)

    private func state(wb: Bool = true, live: Bool = true, closed: Bool = false, open: Bool = false) -> R.WindowState {
        R.WindowState(shareIsWhiteboard: wb, sessionLive: live, ownerClosed: closed, isOpen: open)
    }

    func testOpensWhenTheMeetingIsLiveWithTheWhiteboardChosen() {
        XCTAssertEqual(R.windowAction(state()), .open)
    }

    func testNeverOpensBeforeAMeeting() {
        XCTAssertEqual(R.windowAction(state(live: false)), .none)
    }

    func testOpensWhenWhiteboardIsChosenDuringALiveMeeting() {
        // Same rule: share just became the whiteboard, the session was already live, nothing open.
        XCTAssertEqual(R.windowAction(state(wb: true, live: true, open: false)), .open)
    }

    func testClosesWhenTheShareChangesAwayOrTheMeetingEnds() {
        XCTAssertEqual(R.windowAction(state(wb: false, open: true)), .close)
        XCTAssertEqual(R.windowAction(state(live: false, open: true)), .close)
        XCTAssertEqual(R.windowAction(state(wb: false, live: false, open: true)), .close)
    }

    func testOpenWindowIsLeftAloneWhileWanted() {
        XCTAssertEqual(R.windowAction(state(open: true)), .none)
    }

    func testOwnerClosingItIsRespectedUntilTheShareOrMeetingChanges() {
        XCTAssertEqual(R.windowAction(state(closed: true)), .none, "does not pop back open on the next event")
        XCTAssertTrue(R.ownerClosedAfter(true, shareIsWhiteboard: true, sessionLive: true))
        XCTAssertFalse(R.ownerClosedAfter(true, shareIsWhiteboard: false, sessionLive: true))
        XCTAssertFalse(R.ownerClosedAfter(true, shareIsWhiteboard: true, sessionLive: false))
        XCTAssertFalse(R.ownerClosedAfter(false, shareIsWhiteboard: true, sessionLive: true))
    }

    func testStartNeverTakesFocusButAChoiceDoes() {
        XCTAssertFalse(R.opensActive(.sessionCameLive))
        XCTAssertTrue(R.opensActive(.chosen))
    }

    // MARK: Where it opens (R70.5)

    private let display = CGRect(x: 0, y: 25, width: 1440, height: 875)

    func testDefaultIsSixteenByNineCentredOnTheDisplay() {
        let f = R.frame(layoutFrame: nil, visible: display)
        XCTAssertEqual(f.width / f.height, 16.0 / 9.0, accuracy: 0.02)
        XCTAssertEqual(f.midX, display.midX, accuracy: 1)
        XCTAssertEqual(f.midY, display.midY, accuracy: 1)
        XCTAssertEqual(f.width, (1440 * R.defaultWidthFraction).rounded(), accuracy: 1)
        XCTAssertTrue(display.contains(f))
    }

    func testASmallDisplayShrinksTheWindowToFit() {
        let tiny = CGRect(x: 0, y: 0, width: 600, height: 300)
        let f = R.frame(layoutFrame: nil, visible: tiny)
        XCTAssertTrue(tiny.contains(f))
        XCTAssertEqual(f.width / f.height, 16.0 / 9.0, accuracy: 0.02)
    }

    func testALayoutPlaceWinsAndIsKeptOnTheDisplay() {
        let place = CGRect(x: 100, y: 100, width: 800, height: 450)
        XCTAssertEqual(R.frame(layoutFrame: place, visible: display), place)
        let off = CGRect(x: 1300, y: 800, width: 800, height: 450)
        let f = R.frame(layoutFrame: off, visible: display)
        XCTAssertTrue(display.contains(f))
        XCTAssertEqual(f.size, off.size)
    }

    func testATinyLayoutPlaceIsIgnored() {
        let f = R.frame(layoutFrame: CGRect(x: 0, y: 0, width: 100, height: 50), visible: display)
        XCTAssertGreaterThanOrEqual(f.width, R.minSize.width)
    }
}
