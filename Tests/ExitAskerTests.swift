import XCTest

// Spec: studio-recording R65.1; session-phase follow-up
// The End/Stop question through ExitAsker's interface: a fake host that fires the timer and the dismissals by hand.

@MainActor
private final class FakeExitHost: ExitAskHost {
    var clock = Date(timeIntervalSince1970: 1_000)
    var changes: [ExitAskState?] = []
    var timers: [(after: TimeInterval, action: @MainActor () -> Void, live: Bool, id: Int)] = []
    var watches: [(dismiss: @MainActor () -> Void, live: Bool)] = []

    func exitAskChanged(_ state: ExitAskState?) { changes.append(state) }
    func exitAskNow() -> Date { clock }
    func scheduleExitAsk(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void {
        let id = timers.count
        timers.append((seconds, action, true, id))
        return { [unowned self] in self.timers[id].live = false }
    }
    func watchForExitDismissal(_ dismiss: @escaping @MainActor () -> Void) -> () -> Void {
        let id = watches.count
        watches.append((dismiss, true))
        return { [unowned self] in self.watches[id].live = false }
    }
    func fireLiveTimers() { for t in timers where t.live { t.action() } }
}

@MainActor
final class ExitAskerTests: XCTestCase {
    private let words = EndConfirm.words(.endForAll)

    private func make() -> (ExitAsker, FakeExitHost) {
        let host = FakeExitHost()
        return (ExitAsker(host: host), host)
    }

    func testFirstPressArmsAndSecondPressAnswers() {
        let (a, h) = make()
        XCTAssertFalse(a.press(.end, words: words))
        XCTAssertTrue(a.isArmed(.end))
        XCTAssertEqual(h.changes.last??.words, words)
        XCTAssertTrue(a.press(.end, words: words))
        XCTAssertFalse(a.isArmed(.end))
        XCTAssertNil(h.changes.last!)
        // Answering leaves nothing listening or waiting.
        XCTAssertTrue(h.timers.allSatisfy { !$0.live })
        XCTAssertTrue(h.watches.allSatisfy { !$0.live })
    }

    func testAnswerNeedsTheSameQuestion() {
        let (a, h) = make()
        defer { withExtendedLifetime(h) {} }
        _ = a.press(.stopTake, words: words)
        // A different button's press re-arms its own question; it does not answer the other.
        XCTAssertFalse(a.press(.end, words: words))
        XCTAssertTrue(a.isArmed(.end))
        XCTAssertFalse(a.isArmed(.stopTake))
    }

    func testTimeoutWithdrawsTheQuestionAfterTheAskedWait() {
        let (a, h) = make()
        _ = a.press(.end, words: words)
        XCTAssertEqual(h.timers.last?.after, EndConfirm.timeout)
        h.fireLiveTimers()
        XCTAssertNil(a.state)
        XCTAssertNil(h.changes.last!)
    }

    func testTheRecordingPillUsesTheIslandsWait() {
        let (a, h) = make()
        a.arm(.stopRecording, words: words)
        XCTAssertEqual(h.timers.last?.after, IslandRules.confirmTimeout)
        XCTAssertEqual(a.state?.timeout, IslandRules.confirmTimeout)
    }

    func testEscOrAClickElsewhereWithdrawsIt() {
        let (a, h) = make()
        _ = a.press(.end, words: words)
        h.watches.last!.dismiss()
        XCTAssertNil(a.state)
        // And a press after that arms afresh rather than answering.
        XCTAssertFalse(a.press(.end, words: words))
    }

    func testALateDismissalFromAnOlderArmingNeverWithdrawsANewerOne() {
        let (a, h) = make()
        a.arm(.end, words: words)
        let stale = h.watches.last!.dismiss
        a.arm(.end, words: words)
        stale()
        XCTAssertTrue(a.isArmed(.end))
        h.watches.last!.dismiss()
        XCTAssertFalse(a.isArmed(.end))
    }

    func testArmingAgainReplacesTheTimerAndTheWatch() {
        let (a, h) = make()
        a.arm(.end, words: words)
        a.arm(.stopTake, words: words)
        XCTAssertEqual(h.timers.filter(\.live).count, 1)
        XCTAssertEqual(h.watches.filter(\.live).count, 1)
        XCTAssertTrue(a.isArmed(.stopTake))
    }

    func testDisarmWithNothingArmedSaysNothing() {
        let (a, h) = make()
        a.disarm()
        XCTAssertTrue(h.changes.isEmpty)
    }

    func testStartedAtIsTheMomentItWasArmed() {
        let (a, h) = make()
        h.clock = Date(timeIntervalSince1970: 5_000)
        a.arm(.end, words: words)
        XCTAssertEqual(a.state?.startedAt, Date(timeIntervalSince1970: 5_000))
    }

    // Spec: session-phase follow-up (weak hosts)
    func testAHostThatIsGoneMakesEveryCallAQuietNoOp() {
        var host: FakeExitHost? = FakeExitHost()
        let a = ExitAsker(host: host!)
        host = nil
        XCTAssertFalse(a.press(.end, words: words))
        XCTAssertTrue(a.isArmed(.end))
        a.disarm()
        XCTAssertFalse(a.isArmed(.end))
    }
}
