import XCTest

/// Day 29: why a call ended, the warning before a time limit, and who can see a shared screen.
final class RoomCallEndTests: XCTestCase {

    private func end(_ reason: Int, error: Int = 0, failed: Bool = false, left: TimeInterval? = nil) -> RoomCallEnd {
        RoomCallEnd(MeetingEnd(failed: failed, error: error, reason: reason, byOwner: false, freeLeft: left))
    }

    func testEveryReasonHasItsWords() {
        XCTAssertEqual(end(6), .timeLimit)
        XCTAssertEqual(end(5), .anotherMeeting)
        XCTAssertEqual(end(2), .endedElsewhere)
        for error in [1, 2, 5] { XCTAssertEqual(end(0, error: error), .connectionLost) }
        XCTAssertEqual(end(0, failed: true), .connectionLost)
        XCTAssertEqual(end(0, error: 101, failed: true), .connectionLost)
        for reason in [1, 3, 4, 7, 8] { XCTAssertEqual(end(reason), .other) }
        XCTAssertEqual(end(0), .other)
        XCTAssertEqual(end(0, error: 6), .other)
        XCTAssertEqual(RoomCallEnd(nil), .other)
        XCTAssertEqual(RoomCallEnd.timeLimit.words, "Zoom\u{2019}s free time limit ended the call. The room is still open.")
        XCTAssertEqual(RoomCallEnd.other.words, "The call ended. The room is still open.")
        XCTAssertEqual(Set(RoomCallEnd.allCases.map(\.words)).count, RoomCallEnd.allCases.count)
    }

    /// A real call, 30 Dec: "2 seconds left", "0 seconds left" at .306, then Ended (error 101, end reason 0) at .666.
    func testAnEndThatSaysNothingWhenTheFreeTimeRanOutIsTheTimeLimit() {
        let zero = Date(timeIntervalSinceReferenceDate: 1000)
        var countdown = FreeCountdown()
        countdown.said(2, now: zero.addingTimeInterval(-2))
        countdown.said(0, now: zero)
        let left = countdown.left(now: zero.addingTimeInterval(0.36))
        XCTAssertEqual(end(0, error: 101, left: left), .timeLimit)
    }

    func testOnlyARunOutCountdownExplainsAnEndThatSaysNothing() {
        for reason in [0, 7, 99] { XCTAssertEqual(end(reason, error: 101, left: 5), .timeLimit) }
        XCTAssertEqual(end(0, error: 101, failed: true, left: -1), .timeLimit)
        XCTAssertEqual(end(0, error: 101, left: 6), .other)
        XCTAssertEqual(end(0, error: 101, left: 600), .other)
        XCTAssertEqual(end(0, error: 101, failed: true, left: 600), .connectionLost)
        // What the SDK does say wins.
        XCTAssertEqual(end(5, left: 0), .anotherMeeting)
        XCTAssertEqual(end(2, left: 0), .endedElsewhere)
        for reason in [1, 3, 4, 8] { XCTAssertEqual(end(reason, left: 0), .other) }
        for error in [1, 2, 5] { XCTAssertEqual(end(0, error: error, left: 0), .connectionLost) }
    }

    func testAWithdrawnOrEarlierCountdownDoesNotCount() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        var countdown = FreeCountdown()
        XCTAssertNil(countdown.left(now: now))
        countdown.said(60, now: now)
        XCTAssertEqual(countdown.left(now: now.addingTimeInterval(58)), 2)
        countdown.clear()
        XCTAssertNil(countdown.ends)
        XCTAssertNil(countdown.left(now: now.addingTimeInterval(120)))
    }

    func testOnlyALostConnectionIsDrawnAsOne() {
        for end in RoomCallEnd.allCases {
            XCTAssertEqual(end.symbol == "wifi.slash", end == .connectionLost, "\(end)")
            let line = RoomGuests.dropped.problem(after: end)
            XCTAssertEqual(line?.text, end.words)
            XCTAssertEqual(line?.symbol, end.symbol)
            XCTAssertEqual(line?.button, "Restart call")
            XCTAssertEqual(line?.isMain, true)
        }
        XCTAssertEqual(RoomGuests.failed.problem?.isMain, false)
    }

    func testWhyItWouldNotStartAgain() {
        XCTAssertTrue(RoomCallWords.whyNotRestarted("x (ZoomSDKError_TooFrequentCall).", plain: "p").contains("moment before"))
        XCTAssertTrue(RoomCallWords.whyNotRestarted("Zoom refused the join (code 29).", plain: "p").contains("isn\u{2019}t allowed"))
        XCTAssertFalse(RoomCallWords.whyNotRestarted("Zoom refused the join (code 100).", plain: "p").contains("100"))
        XCTAssertEqual(RoomCallWords.whyNotRestarted("anything else", plain: "p"), "p")
    }

    // MARK: The warning

    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func warning(left: TimeInterval?, at now: Date? = nil) -> RoomCallWarning {
        var warning = RoomCallWarning()
        warning.follow(isCall: true, endsAt: left.map { (now ?? start).addingTimeInterval($0) }, now: now ?? start)
        return warning
    }

    func testNoLimitNoWarning() {
        XCTAssertFalse(warning(left: nil).isUp)
        XCTAssertFalse(warning(left: 20 * 60).isUp)
        XCTAssertNil(warning(left: nil).notice(others: true, link: "l", chatOff: false, copied: false))
    }

    func testOncePerCallAndAgainAfterANewOne() {
        var warning = RoomCallWarning()
        let ends = start.addingTimeInterval(600)
        warning.follow(isCall: true, endsAt: ends, now: start)
        XCTAssertFalse(warning.isUp)
        warning.follow(isCall: true, endsAt: ends, now: start.addingTimeInterval(300))
        XCTAssertTrue(warning.isUp)
        warning.close()
        warning.follow(isCall: true, endsAt: ends, now: start.addingTimeInterval(360))
        XCTAssertFalse(warning.isUp)
        warning.follow(isCall: false, endsAt: nil, now: ends)
        warning.follow(isCall: true, endsAt: ends.addingTimeInterval(200), now: ends)
        XCTAssertTrue(warning.isUp)
    }

    func testTheMinutesAreTheOnesLeft() {
        XCTAssertEqual(RoomCallWarning.words(300), "Zoom\u{2019}s free plan ends this call in about 5 minutes.")
        XCTAssertEqual(RoomCallWarning.words(170), "Zoom\u{2019}s free plan ends this call in about 3 minutes.")
        XCTAssertEqual(RoomCallWarning.words(60), "Zoom\u{2019}s free plan ends this call in about a minute.")
        XCTAssertEqual(RoomCallWarning.words(20), "Zoom\u{2019}s free plan ends this call in less than a minute.")
    }

    func testOnePressOneLine() {
        var warning = warning(left: 300)
        var sent: [String] = []
        let send = { (line: String) -> Bool in sent.append(line); return true }
        XCTAssertEqual(warning.notice(others: true, link: "https://example.test/j/1", chatOff: false, copied: false)?.press, .tell)
        XCTAssertTrue(sent.isEmpty)   // never without a press
        warning.tell(link: "https://example.test/j/1", now: start, send: send)
        warning.tell(link: "https://example.test/j/1", now: start, send: send)
        XCTAssertEqual(sent, ["Zoom will end this call in about 5 minutes. Open the same link to join again: https://example.test/j/1"])
        XCTAssertEqual(warning.notice(others: true, link: "l", chatOff: false, copied: false)?.press, .sent)
        warning.follow(isCall: true, endsAt: start.addingTimeInterval(300), now: start.addingTimeInterval(4))
        XCTAssertFalse(warning.isUp)
    }

    func testNotSentIsSaidAndOfferedAgain() {
        var warning = warning(left: 300)
        warning.tell(link: "l", now: start) { _ in false }
        let notice = warning.notice(others: true, link: "l", chatOff: false, copied: false)
        XCTAssertEqual(notice?.press, .tell)
        XCTAssertEqual(notice?.text.hasSuffix(" Not sent."), true)
        var count = 0
        warning.tell(link: "l", now: start) { _ in count += 1; return true }
        XCTAssertEqual(count, 1)
        XCTAssertFalse(warning.failed)
    }

    func testWhatIsOfferedInEachCase() {
        var warning = warning(left: 300)
        XCTAssertNil(warning.notice(others: false, link: "l", chatOff: false, copied: false)?.press)
        XCTAssertNil(warning.notice(others: true, link: nil, chatOff: false, copied: false)?.press)
        XCTAssertEqual(warning.notice(others: true, link: "l", chatOff: true, copied: false)?.press, .copyLink(copied: false))
        XCTAssertNotNil(warning.notice(others: false, link: nil, chatOff: false, copied: false))
        var count = 0
        warning.tell(link: nil, now: start) { _ in count += 1; return true }
        warning.close()
        warning.tell(link: "l", now: start) { _ in count += 1; return true }
        XCTAssertEqual(count, 0)
    }

    // MARK: Where it shows

    private func model() -> RoomModel { RoomModel(room: SavedRoom(name: "Hall")) }

    func testTheWarningTakesTheHouseNoticeAndTheBar() {
        var m = model()
        m.callEnding = RoomCallEnding(text: "soon", press: .tell)
        m.toast = RoomToast(text: "news", button: "OK")
        XCTAssertEqual(RoomNotice.current(m), .callEnding(RoomCallEnding(text: "soon", press: .tell)))
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .callEnding(RoomCallEnding(text: "soon", press: .tell)))
    }

    func testTheCallIsOnAgain() {
        var m = model()
        m.callOnAgain = true
        XCTAssertEqual(RoomNotice.current(m), .callOnAgain)
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .callOnAgain)
    }

    // MARK: Who can see your screen

    func testWhoSeesTheScreen() {
        XCTAssertFalse(RoomScreenViewers().any)   // the call gone, you alone
        XCTAssertTrue(RoomScreenViewers(call: true).any)   // brought back
        XCTAssertFalse(RoomScreenViewers(call: true, callRefused: true).any)
        XCTAssertTrue(RoomScreenViewers(directGuests: 1).any)
        XCTAssertTrue(RoomScreenViewers(presenters: 1).any)
        XCTAssertTrue(RoomScreenViewers(audienceScreen: true).any)
    }

    func testThePressSaysWhatItDoes() {
        var m = model()
        m.iAmSharing = true
        XCTAssertEqual(m.stopShareWords, "Stop sharing")
        m.screenUnseen = true
        XCTAssertEqual(m.stopShareWords, "Remove screen")
        XCTAssertEqual(m.stopShareTip, "Take your screen out of the picture")
    }
}
