import XCTest

final class LabPairingRulesTests: XCTestCase {
    func testSanitizedKeepsSixDigits() {
        XCTAssertEqual(LabPairingRules.sanitized("123 456"), "123456")
        XCTAssertEqual(LabPairingRules.sanitized("12-34-56-78"), "123456")
        XCTAssertEqual(LabPairingRules.sanitized("ab12"), "12")
        XCTAssertEqual(LabPairingRules.sanitized("\u{0661}\u{0662}"), "", "only ASCII digits count")
    }

    func testCompleteNeedsSixDigits() {
        XCTAssertFalse(LabPairingRules.isComplete("12345"))
        XCTAssertTrue(LabPairingRules.isComplete("123 456"))
    }

    func testDisplayGroupsInThrees() {
        XCTAssertEqual(LabPairingRules.display("123456"), "123 456")
        XCTAssertEqual(LabPairingRules.display("12"), "12")
    }

    func testMessagesAndBlockReason() {
        XCTAssertNil(LabPairingRules.message(for: .paired))
        XCTAssertEqual(LabPairingRules.message(for: .wrong(triesLeft: 1)), "That code did not match. One try left.")
        XCTAssertNotNil(LabPairingRules.pairBlockReason(typed: "12", closed: false))
        XCTAssertNotNil(LabPairingRules.pairBlockReason(typed: "123456", closed: true))
        XCTAssertNil(LabPairingRules.pairBlockReason(typed: "123456", closed: false))
    }

    // MARK: Asking the device to show a code

    func testWaitingMeansTypeTheCodeOnTheDevicesScreen() {
        let stage = LabPairingRules.stage(for: .waiting(expiresIn: 300))
        XCTAssertEqual(stage, .typing(onScreen: true))
        XCTAssertEqual(LabPairingRules.prompt(stage, deviceName: "Lab Mac 1"), "Type the code shown on Lab Mac 1\u{2019}s screen")
    }

    func testNoDisplayFallsBackToTheTypedCode() {
        let stage = LabPairingRules.stage(for: .noDisplay)
        XCTAssertEqual(stage, .typing(onScreen: false), "the field stays: the code comes from sudo grlab pair")
        XCTAssertEqual(LabPairingRules.prompt(stage, deviceName: "X"),
                       "This device cannot show a code on its screen (no one is signed in, or the helper is not running). On the device run: sudo grlab pair \u{2014} then type that code here.")
    }

    func testBusyRateLimitedAndFailedStopWithTheirWords() {
        XCTAssertEqual(LabPairingRules.stage(for: .busy), .stopped("That device is already showing a code for another Mac. Try again in a moment."))
        XCTAssertEqual(LabPairingRules.stage(for: .rateLimited), .stopped("Asked too often. Wait a few seconds and try again."))
        XCTAssertEqual(LabPairingRules.stage(for: .failed("Nope.")), .stopped("Nope."))
        XCTAssertEqual(LabPairingRules.prompt(.stopped("Nope."), deviceName: "X"), "Nope.")
        XCTAssertEqual(LabPairingRules.prompt(.asking, deviceName: "X"), "Asking X to show a code\u{2026}")
    }

    func testReasonsFromTheAgentMapToOutcomes() {
        XCTAssertEqual(LabPairWords.requestOutcome(reason: "no_display"), .noDisplay)
        XCTAssertEqual(LabPairWords.requestOutcome(reason: "busy"), .busy)
        XCTAssertEqual(LabPairWords.requestOutcome(reason: "rate_limited"), .rateLimited)
        guard case .failed = LabPairWords.requestOutcome(reason: "something_new") else { return XCTFail() }
        XCTAssertEqual(LabPairWords.requestOutcome(.refused(reason: "busy", triesLeft: 0)), .busy)
        guard case .failed = LabPairWords.requestOutcome(.unreachable) else { return XCTFail() }
        guard case .failed = LabPairWords.requestOutcome(.timedOut) else { return XCTFail() }
    }

    func testOnlyAnAcceptedRequestIsCancelled() {
        XCTAssertTrue(LabPairingRules.shouldCancel(stage: .typing(onScreen: true), paired: false))
        XCTAssertFalse(LabPairingRules.shouldCancel(stage: .typing(onScreen: true), paired: true), "pairing worked: nothing to cancel")
        XCTAssertFalse(LabPairingRules.shouldCancel(stage: .typing(onScreen: false), paired: false), "the typed fallback has no card to hide")
        XCTAssertFalse(LabPairingRules.shouldCancel(stage: .asking, paired: false))
        XCTAssertFalse(LabPairingRules.shouldCancel(stage: .stopped("x"), paired: false))
    }
}
