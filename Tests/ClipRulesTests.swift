import XCTest

/// Clipping's words and when it can work (App/Recording/ClipRules.swift). The Mac's console and the co-host page say the same sentences.
final class ClipRulesTests: XCTestCase {
    private typealias R = ClipRules

    func testOnlyOneTwoAndFiveMinutes() {
        XCTAssertEqual(R.lengths, [1, 2, 5])
        for m in [1, 2, 5] { XCTAssertTrue(R.isAllowed(minutes: m)) }
        for m in [0, 3, 4, 10, -1] { XCTAssertFalse(R.isAllowed(minutes: m)) }
    }

    func testRecordingOrAnArmedBufferCanClip() {
        XCTAssertEqual(R.availability(hasSession: true, recording: true, bufferArmed: false), .ready)
        XCTAssertEqual(R.availability(hasSession: true, recording: false, bufferArmed: true), .ready)
        XCTAssertEqual(R.availability(hasSession: true, recording: true, bufferArmed: true), .ready)
    }

    func testNothingToClipFromSaysWhy() {
        let off = R.availability(hasSession: true, recording: false, bufferArmed: false)
        XCTAssertFalse(off.available)
        XCTAssertEqual(off.reason, "The clip buffer isn\u{2019}t running. Start recording to clip.")
        let none = R.availability(hasSession: false, recording: false, bufferArmed: false)
        XCTAssertEqual(none.reason, "No session running. Start the session first.")
        // No session beats everything, even a stale recording flag.
        XCTAssertFalse(R.availability(hasSession: false, recording: true, bufferArmed: true).available)
    }

    func testEveryOutcomeHasItsSentence() {
        XCTAssertEqual(R.sentence(.marked("2 min")), "Clipped the last 2 min. It\u{2019}s in Recordings after the session.")
        XCTAssertEqual(R.sentence(.cutFromBuffer("5 min")), "Clipped the last 5 min. It\u{2019}s saved with this session.")
        XCTAssertEqual(R.sentence(.keptWholeBuffer(minutes: 2)), "Clipped the whole buffer. It couldn\u{2019}t be trimmed to 2 min, so all of it was kept.")
        XCTAssertEqual(R.sentence(.bufferOff), R.bufferOffReason)
        XCTAssertEqual(R.sentence(.noSession), R.noSessionReason)
        XCTAssertEqual(R.sentence(.notReady), "The recording hasn\u{2019}t written a picture yet. Try again in a moment.")
        XCTAssertEqual(R.sentence(.failed("Disk full.")), "Couldn\u{2019}t clip. Disk full.")
    }

    func testWhichOutcomesCountAsDone() {
        XCTAssertTrue(ClipOutcome.marked("1 min").succeeded)
        XCTAssertTrue(ClipOutcome.cutFromBuffer("1 min").succeeded)
        XCTAssertTrue(ClipOutcome.keptWholeBuffer(minutes: 1).succeeded)
        for o in [ClipOutcome.bufferOff, .noSession, .notReady, .failed("x")] { XCTAssertFalse(o.succeeded) }
    }

    func testTheButtonWords() {
        XCTAssertEqual(R.buttonTitle(minutes: 2), "Last 2 min")
        XCTAssertEqual(R.menuTitle(minutes: 5), "Clip last 5 min")
    }
}
