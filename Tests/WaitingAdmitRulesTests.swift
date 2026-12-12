import XCTest

// Spec: docs/specs/waiting-room-admit.md
final class WaitingAdmitRulesTests: XCTestCase {
    private typealias S = WaitingAdmitState
    private let t0 = Date(timeIntervalSince1970: 1000)
    private let priya = WaitingPerson(id: 1, name: "Priya")
    private let sam = WaitingPerson(id: 2, name: "Sam")
    private let ana = WaitingPerson(id: 3, name: "Ana")

    // R2.1
    func testClickMarksAdmittingAndSecondClickIsRefused() {
        var s = S()
        XCTAssertEqual(s.begin([priya], all: false, now: t0), [1])
        XCTAssertTrue(s.isAdmitting(1))
        XCTAssertFalse(s.isAdmitting(2))
        XCTAssertEqual(s.begin([priya], all: false, now: t0 + 0.2), [], "a double click asks Zoom once")
    }

    // R2.3
    func testConfirmWhenPersonLeavesTheList() {
        var s = S()
        _ = s.begin([priya, sam], all: false, now: t0)
        s.sync(present: [2], now: t0 + 1)
        XCTAssertFalse(s.isAdmitting(1))
        XCTAssertTrue(s.isAdmitting(2))
        XCTAssertNil(s.notice)
    }

    func testConfirmByCallback() {
        var s = S()
        _ = s.begin([priya], all: false, now: t0)
        s.confirm(1)
        XCTAssertFalse(s.isAdmitting(1))
        XCTAssertNil(s.notice)
    }

    // R2.4
    func testTimeoutAfterFiveSecondsGivesPlainLine() {
        var s = S()
        _ = s.begin([priya], all: false, now: t0)
        s.sync(present: [1], now: t0 + 4.9)
        XCTAssertTrue(s.isAdmitting(1))
        XCTAssertNil(s.notice)
        s.sync(present: [1], now: t0 + 5)
        XCTAssertFalse(s.isAdmitting(1))
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit Priya. Try again.")
    }

    // R2.4, R2.5
    func testZoomRefusalSaysTheSame() {
        var s = S()
        _ = s.begin([priya], all: false, now: t0)
        s.refused([1], now: t0 + 0.1)
        XCTAssertFalse(s.isAdmitting(1))
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit Priya. Try again.")
    }

    func testNoticeGoesAfterSixSecondsOrOnRetry() {
        var s = S()
        _ = s.begin([priya], all: false, now: t0)
        s.refused([1], now: t0)
        s.sync(present: [1], now: t0 + 5.9)
        XCTAssertNotNil(s.notice)
        s.sync(present: [1], now: t0 + 6)
        XCTAssertNil(s.notice)
        s.refused([1], now: t0 + 10)
        _ = s.begin([priya], all: false, now: t0 + 11)
        XCTAssertNil(s.notice)
    }

    // R2.2
    func testAdmitAllCountsDownAndClears() {
        var s = S()
        let everyone = [priya, sam, ana]
        XCTAssertEqual(Set(s.begin(everyone, all: true, now: t0)), [1, 2, 3])
        XCTAssertTrue(s.isAdmittingAll)
        XCTAssertEqual(s.allButton(waiting: 3), .admitting(3))
        s.confirm(1)
        XCTAssertEqual(s.allButton(waiting: 2), .admitting(2))
        s.sync(present: [], now: t0 + 1)
        XCTAssertFalse(s.isAdmittingAll)
        XCTAssertEqual(s.allButton(waiting: 0), .hidden)
    }

    func testAdmitAllRefusedSaysEveryone() {
        var s = S()
        _ = s.begin([priya, sam], all: true, now: t0)
        s.refused([1, 2], now: t0)
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit everyone. Try again.")
        XCTAssertFalse(s.isAdmittingAll)
    }

    func testAdmitAllTimeoutSaysEveryoneWhenNobodyWasLetIn() {
        var s = S()
        _ = s.begin([priya, sam], all: true, now: t0)
        s.sync(present: [1, 2], now: t0 + 5)
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit everyone. Try again.")
    }

    func testPartialAdmitAllTimeoutNamesWhoIsLeft() {
        var s = S()
        _ = s.begin([priya, sam], all: true, now: t0)
        s.confirm(1)
        s.sync(present: [2], now: t0 + 5)
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit Sam. Try again.")
    }

    // R1.1, R1.2
    func testAdmitAllButtonShowsOnlyForTwoOrMore() {
        let s = S()
        XCTAssertEqual(s.allButton(waiting: 0), .hidden)
        XCTAssertEqual(s.allButton(waiting: 1), .hidden)
        XCTAssertEqual(s.allButton(waiting: 2), .ready(2))
        XCTAssertEqual(s.allButton(waiting: 4), .ready(4))
    }

    func testButtonWordsAndOneClickRowDoesNotMakeAdmitAll() {
        XCTAssertEqual(WaitingAdmitWords.allTitle(.ready(4)), "Admit all (4)")
        XCTAssertEqual(WaitingAdmitWords.allTitle(.admitting(4)), "Admitting 4\u{2026}")
        XCTAssertEqual(WaitingAdmitWords.rowTitle(admitting: false), "Admit")
        XCTAssertEqual(WaitingAdmitWords.rowTitle(admitting: true), "Admitting\u{2026}")
        var s = S()
        _ = s.begin([priya], all: false, now: t0)
        XCTAssertFalse(s.isAdmittingAll)
        XCTAssertEqual(s.allButton(waiting: 2), .ready(2))
    }

    func testBlankNameSaysThatPerson() {
        var s = S()
        _ = s.begin([WaitingPerson(id: 9, name: " ")], all: false, now: t0)
        s.refused([9], now: t0)
        XCTAssertEqual(s.notice, "Couldn\u{2019}t admit that person. Try again.")
    }

    // The model wakes at the earliest deadline.
    func testNextDeadline() {
        var s = S()
        XCTAssertNil(s.nextDeadline)
        _ = s.begin([priya], all: false, now: t0)
        _ = s.begin([sam], all: false, now: t0 + 2)
        XCTAssertEqual(s.nextDeadline, t0 + 5)
        s.refused([1], now: t0 + 3)
        XCTAssertEqual(s.nextDeadline, t0 + 7, "sam's timeout comes before the notice goes")
        s.confirm(2)
        XCTAssertEqual(s.nextDeadline, t0 + 3 + S.noticeLife)
    }
}
