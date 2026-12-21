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

    func testRightCodePairs() {
        var a = LabPairingRules.Attempts()
        XCTAssertEqual(a.submit("123 456", expected: "123456"), .paired)
    }

    func testThreeWrongTriesCloseTheWindow() {
        var a = LabPairingRules.Attempts()
        XCTAssertEqual(a.submit("000000", expected: "123456"), .wrong(triesLeft: 2))
        XCTAssertEqual(a.submit("000001", expected: "123456"), .wrong(triesLeft: 1))
        XCTAssertEqual(a.submit("000002", expected: "123456"), .windowClosed)
        XCTAssertTrue(a.isClosed)
        // Closed stays closed, even for the right code.
        XCTAssertEqual(a.submit("123456", expected: "123456"), .windowClosed)
    }

    func testIncompleteCodeIsNeverRight() {
        var a = LabPairingRules.Attempts()
        XCTAssertEqual(a.submit("", expected: ""), .wrong(triesLeft: 2))
    }

    func testWindowExpiresAfterFiveMinutes() {
        let opened = Date(timeIntervalSince1970: 1000)
        var a = LabPairingRules.Attempts(openedAt: opened)
        XCTAssertEqual(a.submit("123456", expected: "123456", now: opened.addingTimeInterval(299)), .paired)
        var b = LabPairingRules.Attempts(openedAt: opened)
        XCTAssertEqual(b.submit("123456", expected: "123456", now: opened.addingTimeInterval(301)), .windowExpired)
    }

    func testMessagesAndBlockReason() {
        XCTAssertNil(LabPairingRules.message(for: .paired))
        XCTAssertEqual(LabPairingRules.message(for: .wrong(triesLeft: 1)), "That code did not match. One try left.")
        XCTAssertNotNil(LabPairingRules.pairBlockReason(typed: "12", closed: false))
        XCTAssertNotNil(LabPairingRules.pairBlockReason(typed: "123456", closed: true))
        XCTAssertNil(LabPairingRules.pairBlockReason(typed: "123456", closed: false))
    }
}
