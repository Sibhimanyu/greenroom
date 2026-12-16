import XCTest

final class RecordSelfViewRulesTests: XCTestCase {
    typealias R = RecordSelfViewRules

    func testDefaultIsBubbleShown() {
        XCTAssertEqual(R.Choice().shown, .bubble)
    }

    func testOfferedOnlyInPlainRecordWithThePillAndACamera() {
        XCTAssertTrue(R.offered(session: .record, pillUp: true, cameraOn: true))
        XCTAssertFalse(R.offered(session: .stage, pillUp: true, cameraOn: true))
        XCTAssertFalse(R.offered(session: .meeting, pillUp: true, cameraOn: true))
        XCTAssertFalse(R.offered(session: .record, pillUp: false, cameraOn: true), "between takes")
        XCTAssertFalse(R.offered(session: .record, pillUp: true, cameraOn: false))
    }

    func testPresentationFollowsChoiceOnlyWhenOffered() {
        XCTAssertEqual(R.presentation(.init(form: .window, hidden: false), offered: true), .window)
        XCTAssertNil(R.presentation(.init(form: .window, hidden: true), offered: true))
        XCTAssertNil(R.presentation(.init(form: .bubble, hidden: false), offered: false))
    }

    func testToggleKeepsTheForm() {
        let c = R.Choice(form: .window, hidden: false)
        XCTAssertEqual(c.toggled(), R.Choice(form: .window, hidden: true))
        XCTAssertEqual(c.toggled().toggled(), c)
    }

    func testOpenAsWindowAndClosingIt() {
        let w = R.Choice().openedAsWindow()
        XCTAssertEqual(w, R.Choice(form: .window, hidden: false))
        let closed = w.windowClosed()
        XCTAssertEqual(closed, R.Choice(form: .window, hidden: true))
        XCTAssertEqual(closed.toggled().shown, .window, "the Me cell brings the window back")
    }

    func testCellWords() {
        XCTAssertEqual(R.cellHelp(hidden: true), "Show me")
        XCTAssertEqual(R.cellHelp(hidden: false), "Hide me")
        XCTAssertNotEqual(R.cellSymbol(hidden: true), R.cellSymbol(hidden: false))
        XCTAssertTrue(R.cellOffered(session: .record, cameraOn: true))
        XCTAssertFalse(R.cellOffered(session: .stage, cameraOn: true))
        XCTAssertFalse(R.cellOffered(session: .record, cameraOn: false))
    }

    func testBubbleSizeIsClamped() {
        XCTAssertEqual(R.clampedBubbleSize(10), 120)
        XCTAssertEqual(R.clampedBubbleSize(900), 360)
        XCTAssertEqual(R.clampedBubbleSize(200), 200)
        XCTAssertEqual(R.clampedBubbleSize(.nan), R.bubbleDefaultSize)
    }

    func testRestoredFrameStaysOnScreen() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        XCTAssertEqual(R.restoredBubbleFrame(saved: nil, in: area), R.defaultBubbleFrame(in: area))
        let off = R.restoredBubbleFrame(saved: CGRect(x: 5000, y: -300, width: 200, height: 200), in: area)
        XCTAssertEqual(off, CGRect(x: 800, y: 0, width: 200, height: 200))
        let big = R.restoredBubbleFrame(saved: CGRect(x: 0, y: 0, width: 900, height: 900), in: area)
        XCTAssertEqual(big.width, 360)
        XCTAssertEqual(big.width, big.height)
    }

    // MARK: A workspace's Self view piece

    func testAnExplicitPassPlacesTheWindowShownEvenIfHidden() {
        XCTAssertEqual(R.workspaceChoice(explicitPass: true), R.Choice(form: .window, hidden: false))
    }

    func testAFillInPassChangesNothing() {
        XCTAssertNil(R.workspaceChoice(explicitPass: false))
    }

    func testPlacedHoldsTheSelfViewUpBeforeThePill() {
        XCTAssertFalse(R.offered(session: .record, pillUp: false, cameraOn: true))
        XCTAssertTrue(R.offered(session: .record, pillUp: false, cameraOn: true, placed: true))
    }

    func testPlacedNeverOffersWithoutCameraOrOutsidePlainRecord() {
        XCTAssertFalse(R.offered(session: .record, pillUp: false, cameraOn: false, placed: true))
        XCTAssertFalse(R.offered(session: .stage, pillUp: false, cameraOn: true, placed: true))
        XCTAssertFalse(R.offered(session: .meeting, pillUp: true, cameraOn: true, placed: true))
    }

    func testTheSessionChoiceOverridesTheSavedOneWithoutChangingIt() {
        let saved = R.Choice(form: .bubble, hidden: true)
        let session = R.workspaceChoice(explicitPass: true)
        XCTAssertEqual(R.effective(saved: saved, session: session).shown, .window)
        XCTAssertEqual(R.effective(saved: saved, session: nil), saved, "no Self view piece: exactly as before")
        XCTAssertEqual(R.effective(saved: R.Choice(), session: nil).shown, .bubble)
    }
}
