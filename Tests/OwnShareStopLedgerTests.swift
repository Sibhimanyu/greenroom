import XCTest

/// Spec: studio-recording R90. Who ended the owner's share decides whether the warning appears.
final class OwnShareStopLedgerTests: XCTestCase {
    // Spec: studio-recording R90.1
    func testOwnerStopThenEndedIsExpectedAndQuiet() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 100)
        let ending = ledger.ended(now: 100.4, someoneElseSharing: false)
        XCTAssertEqual(ending, .askedByOwner)
        XCTAssertFalse(ending.warns)
        XCTAssertNil(ending.refusalKey)
    }

    // Spec: studio-recording R90.1
    func testOwnerStopWinsEvenIfSomeoneElseIsSharingNow() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 5)
        XCTAssertEqual(ledger.ended(now: 5.1, someoneElseSharing: true), .askedByOwner)
    }

    // Spec: studio-recording R90.2
    func testEndedWithoutARequestWarnsAsZoomEnded() {
        var ledger = OwnShareStopLedger()
        let ending = ledger.ended(now: 10, someoneElseSharing: false)
        XCTAssertEqual(ending, .endedByZoom)
        XCTAssertTrue(ending.warns)
        XCTAssertEqual(ending.refusalKey, "ended")
    }

    // Spec: studio-recording R90.3
    func testAnotherSharerStartingIsSaidAsSomeoneElseSharing() {
        var ledger = OwnShareStopLedger()
        let ending = ledger.ended(now: 10, someoneElseSharing: true)
        XCTAssertEqual(ending, .takenByAnotherSharer)
        XCTAssertTrue(ending.warns)
        XCTAssertEqual(ending.refusalKey, "other-sharing")
    }

    // Spec: studio-recording R90.4
    func testARequestIsUsedOnce() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 1)
        _ = ledger.ended(now: 1.1, someoneElseSharing: false)
        XCTAssertEqual(ledger.ended(now: 1.2, someoneElseSharing: false), .endedByZoom)
    }

    // Spec: studio-recording R90.4
    func testARequestThatNeverCompletesIsForgotten() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 0)
        XCTAssertEqual(ledger.ended(now: OwnShareStopLedger.patience + 1, someoneElseSharing: false), .endedByZoom)
    }

    // Spec: studio-recording R90.4
    func testARequestJustInsideThePatienceCounts() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 0)
        XCTAssertEqual(ledger.ended(now: OwnShareStopLedger.patience, someoneElseSharing: false), .askedByOwner)
    }

    // Spec: studio-recording R90.5
    func testAShareStartingForgetsAStaleRequest() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 0)
        ledger.shareStarted()
        XCTAssertEqual(ledger.ended(now: 1, someoneElseSharing: false), .endedByZoom)
    }

    // Spec: studio-recording R90.1
    func testTwoRequestsBeforeTheEndAreOneStop() {
        var ledger = OwnShareStopLedger()
        ledger.stopRequested(now: 0)
        ledger.stopRequested(now: 0.2)
        XCTAssertEqual(ledger.ended(now: 0.3, someoneElseSharing: false), .askedByOwner)
        XCTAssertEqual(ledger.ended(now: 0.4, someoneElseSharing: false), .endedByZoom)
    }

    // Spec: studio-recording R90.3
    func testTheRefusalKeysHaveSentences() {
        for ending in [OwnShareStopLedger.Ending.takenByAnotherSharer, .endedByZoom] {
            let key = ending.refusalKey ?? ""
            XCTAssertFalse(ChannelRules.refusalSentence(reason: key).isEmpty)
        }
        XCTAssertTrue(ChannelRules.refusalSentence(reason: "ended").hasPrefix("Zoom ended your screen share."))
    }

    // MARK: R90.7 one truth for "am I sharing with the meeting"

    // Spec: studio-recording R90.7, R114.3
    func testSharingIsTheChosenTargetUnlessZoomRefusedOrEndedIt() {
        func status(nothing: Bool, _ channel: ChannelRules.ShareChannelState) -> OwnShareStatus {
            OwnShareStatus.make(targetSharesNothing: nothing, delivery: .asShare, channel: channel, zoomReportsOwnShare: false)
        }
        XCTAssertTrue(status(nothing: false, .idle).isGreenroomShare)
        XCTAssertTrue(status(nothing: false, .running).isGreenroomShare)
        XCTAssertFalse(status(nothing: false, .refused("ended")).isGreenroomShare)
        XCTAssertFalse(status(nothing: true, .running).isGreenroomShare)
    }

    // Spec: studio-recording R90.7
    func testTheShareMenuTicksNothingAfterZoomEndedTheShareAndOffersShareAgain() {
        var s = PresentMenu.State()
        s.kind = .display
        s.zoomEndedIt = true
        let entries = PresentMenu.entries(s, PresentMenu.Actions())
        let text = entries.map { "\($0)" }.joined()
        XCTAssertTrue(text.contains(PresentMenu.shareAgainTitle))
        XCTAssertFalse(text.contains(PresentMenu.stopSharingTitle))
        // studio-recording R145: the recording still has the screen, so it can be turned off.
        XCTAssertTrue(text.contains(PresentMenu.stopCapturingTitle))
        var off: Bool?
        var actions = PresentMenu.Actions(); actions.setShared = { off = !$0 }
        PresentMenu.entries(s, actions).entry(titled: PresentMenu.stopCapturingTitle)?.action?()
        XCTAssertEqual(off, true)
        var nothing = s; nothing.kind = .nothing
        XCTAssertNil(PresentMenu.entries(nothing, actions).entry(titled: PresentMenu.stopCapturingTitle))
        s.zoomEndedIt = false
        XCTAssertNil(PresentMenu.entries(s, actions).entry(titled: PresentMenu.stopCapturingTitle))
        let live = PresentMenu.entries(s, PresentMenu.Actions()).map { "\($0)" }.joined()
        XCTAssertTrue(live.contains(PresentMenu.stopSharingTitle))
    }

    // Spec: studio-recording R90.7
    func testDrawNeedsARealShare() {
        XCTAssertTrue(ShareStopRules.canDraw(pictureUp: true, sharing: true))
        XCTAssertFalse(ShareStopRules.canDraw(pictureUp: true, sharing: false))
        XCTAssertFalse(ShareStopRules.canDraw(pictureUp: false, sharing: true))
    }
}
