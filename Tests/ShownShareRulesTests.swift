import XCTest

// Spec: studio-recording R93
final class ShownShareRulesTests: XCTestCase {
    private let ana = ShownShareRules.Other(sourceID: 7, name: "Ana")
    private let bo = ShownShareRules.Other(sourceID: 8, name: "Bo")

    // R93.1: the own picture is there only while the feed runs AND the meeting really gets the share.
    func testOwnIsShownOnlyWhenFeedRunsAndMeetingGetsIt() {
        XCTAssertTrue(ShownShareRules.ownShown(feedRunning: true, sharesWithMeeting: true))
        XCTAssertFalse(ShownShareRules.ownShown(feedRunning: true, sharesWithMeeting: false))
        XCTAssertFalse(ShownShareRules.ownShown(feedRunning: false, sharesWithMeeting: true))
        XCTAssertFalse(ShownShareRules.ownShown(feedRunning: false, sharesWithMeeting: false))
    }

    // R93.2: someone else's share first, else your own, else none.
    /// Day 29: a room paid for twelve pictures a second of your share that no window showed.
    func testARoomMakesYourSharePictureOnlyForAViewInAWindow() {
        XCTAssertFalse(ShownShareRules.takesFrames(running: true, roomsSurface: true, viewInAWindow: false))
        XCTAssertTrue(ShownShareRules.takesFrames(running: true, roomsSurface: true, viewInAWindow: true))
        XCTAssertTrue(ShownShareRules.takesFrames(running: true, roomsSurface: false, viewInAWindow: false))
        XCTAssertFalse(ShownShareRules.takesFrames(running: false, roomsSurface: false, viewInAWindow: true))
    }

    func testDecisionOrder() {
        XCTAssertEqual(ShownShareRules.decide(other: ana, ownShown: true, preferOwn: false), .other(ana))
        XCTAssertEqual(ShownShareRules.decide(other: nil, ownShown: true, preferOwn: false), .own)
        XCTAssertEqual(ShownShareRules.decide(other: ana, ownShown: false, preferOwn: false), .other(ana))
        XCTAssertEqual(ShownShareRules.decide(other: nil, ownShown: false, preferOwn: false), .none)
    }

    // R93.3: choosing "Your screen" wins over another's share, but only while it is really shown.
    func testPreferOwnOnlyCountsWhileOwnIsShown() {
        XCTAssertEqual(ShownShareRules.decide(other: ana, ownShown: true, preferOwn: true), .own)
        XCTAssertEqual(ShownShareRules.decide(other: ana, ownShown: false, preferOwn: true), .other(ana))
        XCTAssertEqual(ShownShareRules.decide(other: nil, ownShown: false, preferOwn: true), .none)
    }

    func testOnlyNoneSaysNoOneIsSharing() {
        XCTAssertEqual(ShownShareRules.emptyMessage(.none), "No one is sharing")
        XCTAssertNil(ShownShareRules.emptyMessage(.own))
        XCTAssertNil(ShownShareRules.emptyMessage(.other(ana)))
    }

    // R93.4: the picker lists the others, then "Your screen", with the shown one ticked.
    func testChoicesListOthersThenOwn() {
        let shown = ShownShareRules.decide(other: ana, ownShown: true, preferOwn: false)
        let c = ShownShareRules.choices(others: [ana, bo], ownShown: true, shown: shown)
        XCTAssertEqual(c.map(\.title), ["Ana\u{2019}s screen", "Bo\u{2019}s screen", "Your screen"])
        XCTAssertEqual(c.map(\.selected), [true, false, false])
        XCTAssertEqual(c.last?.sourceID, ShownShareRules.ownSourceID)
    }

    func testChoicesTickOwnWhenOwnShown() {
        let c = ShownShareRules.choices(others: [], ownShown: true, shown: .own)
        XCTAssertEqual(c.map(\.title), ["Your screen"])
        XCTAssertEqual(c.map(\.selected), [true])
    }

    func testNoChoicesWhenNothingIsShared() {
        XCTAssertTrue(ShownShareRules.choices(others: [], ownShown: false, shown: .none).isEmpty)
    }

    func testOwnSourceIDIsNotAZoomSource() {
        XCTAssertEqual(ShownShareRules.ownSourceID, OwnShareTileRules.id)
        XCTAssertTrue(ShownShareRules.isOwn(ShownShareRules.ownSourceID))
        XCTAssertFalse(ShownShareRules.isOwn(7))
    }
}
