import XCTest

final class HandNoticeRulesTests: XCTestCase {
    private let ana = RaisedHand(id: 1, name: "Ana"), ben = RaisedHand(id: 2, name: "Ben"), chen = RaisedHand(id: 3, name: "Chen")

    func testAHandIsToldOnceWhileItStaysUp() {
        var s = HandNoticeState()
        XCTAssertEqual(s.update(raised: []), .none)
        XCTAssertEqual(s.update(raised: [ana]), .show([ana]))
        XCTAssertEqual(s.update(raised: [ana]), .none)
        s.closed()
        XCTAssertEqual(s.update(raised: [ana]), .none, "dismissed, still up")
        XCTAssertEqual(s.update(raised: []), .none)
        XCTAssertEqual(s.update(raised: [ana]), .show([ana]), "up again is a new question")
    }

    func testHandsShareOneMessage() {
        var s = HandNoticeState()
        _ = s.update(raised: [ben])
        XCTAssertEqual(s.update(raised: [ana, ben]), .show([ben, ana]))
        XCTAssertEqual(s.update(raised: [ana]), .show([ana]))
        XCTAssertEqual(s.update(raised: []), .hide)
    }

    func testADismissedHandDoesNotComeBackWithTheNextOne() {
        var s = HandNoticeState()
        _ = s.update(raised: [ana])
        s.closed()
        XCTAssertEqual(s.update(raised: [ana, ben]), .show([ben]))
    }

    func testWords() {
        XCTAssertEqual(HandNoticeWords.title([ana]), "Ana raised a hand")
        XCTAssertEqual(HandNoticeWords.title([RaisedHand(id: 9, name: "")]), "Someone raised a hand")
        XCTAssertEqual(HandNoticeWords.title([ana, ben]), "Ana and Ben raised their hands")
        XCTAssertEqual(HandNoticeWords.title([ana, ben, chen]), "Ana and 2 others raised their hands")
        XCTAssertEqual(HandNoticeWords.lower(count: 1), "Lower hand")
        XCTAssertEqual(HandNoticeWords.lower(count: 2), "Lower all")
        XCTAssertNil(HandNoticeWords.badge(0))
        XCTAssertEqual(HandNoticeWords.badge(100), "99+")
        XCTAssertEqual(HandNoticeWords.spoken(1), "1 hand raised")
    }
}
