import XCTest

// Chats go straight to the recording's overlay (owner, 2026-12-15): the admit rule and the one de-dup rule.
final class ChatIntakeRulesTests: XCTestCase {
    private typealias R = ChatIntakeRules

    // Review: only a message to everyone may reach the recording (overlay and take).
    func testOnlyAMessageToEveryoneIsPublicForTheRecording() {
        XCTAssertFalse(R.isPrivateForRecording(privateTo: nil, toEveryone: true))
        XCTAssertTrue(R.isPrivateForRecording(privateTo: "Ana", toEveryone: false))
        XCTAssertTrue(R.isPrivateForRecording(privateTo: nil, toEveryone: false), "panelist-only and waiting-room chats are not for the recording")
        XCTAssertTrue(R.isPrivateForRecording(privateTo: "Ana", toEveryone: true))
    }

    func testARealIdSeenBeforeIsARepeat() {
        XCTAssertTrue(R.isRepeat(id: "a", known: ["a", "b"]))
        XCTAssertFalse(R.isRepeat(id: "c", known: ["a", "b"]))
    }

    func testAnEmptyIdIsNeverARepeat() {
        XCTAssertFalse(R.isRepeat(id: "", known: ["", "a"]), "an empty id names no message; dropping on it loses every later chat")
        XCTAssertFalse(R.isRepeat(id: "", known: [String]()))
    }

    func testNewRangeIsTheTailPastWhatWasForwarded() {
        XCTAssertEqual(R.newRange(total: 5, forwarded: 3), 3..<5)
        XCTAssertTrue(R.newRange(total: 3, forwarded: 3).isEmpty)
        XCTAssertEqual(R.newRange(total: 2, forwarded: 7), 0..<2, "a shorter list is a new meeting: start over")
        XCTAssertTrue(R.newRange(total: 0, forwarded: 4).isEmpty)
    }

    func testAnEmptyIdGetsAFreshOneAndARealIdIsKept() {
        XCTAssertEqual(R.effectiveID("m1", fresh: { "x" }), "m1")
        XCTAssertEqual(R.effectiveID("", fresh: { "x" }), "local-x")
        XCTAssertNotEqual(R.effectiveID(""), R.effectiveID(""))
    }

    func testRejectionSaysWhy() {
        XCTAssertNil(R.rejection(content: "hello", isPrivate: false))
        XCTAssertEqual(R.rejection(content: "hello", isPrivate: true), "private message")
        XCTAssertEqual(R.rejection(content: "  ", isPrivate: false), "no words")
    }

    func testPublicChatsAreAdmittedAndPrivateOnesStayOut() {
        XCTAssertEqual(OverlayRules.admit(content: "hello", isPrivate: false), "hello")
        XCTAssertNil(OverlayRules.admit(content: "hello", isPrivate: true))
    }

    func testTheReceiptLineNeverHoldsTheWords() {
        let line = R.receiptLine(id: "", isPrivate: false, fromMe: false, repeated: false, length: 12)
        XCTAssertTrue(line.contains("id empty"))
        XCTAssertTrue(line.contains("12 characters"))
    }
}
