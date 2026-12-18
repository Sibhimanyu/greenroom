import XCTest
@testable import GreenroomTests

/// docs/specs/stage-webrtc.md S22: a server restart drops the in-memory rooms; the Mac makes them again under the same code.
final class StageRecoveryRulesTests: XCTestCase {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    func testBackoffIsAtOnceThenOneTwoFiveThenFifteen() {
        XCTAssertEqual((0..<8).map { StageRecoveryRules.delay(attempt: $0) }, [0, 1, 2, 5, 15, 15, 15, 15])
        XCTAssertEqual(StageRecoveryRules.delay(attempt: -3), 0)
    }

    func testAMissingRoomIsMadeAgain() {
        for status in [403, 404, 410] { XCTAssertTrue(StageRecoveryRules.roomIsGone(status: status), "\(status)") }
        for status in [0, 200, 429, 500, 502, 503] { XCTAssertFalse(StageRecoveryRules.roomIsGone(status: status), "\(status)") }
    }

    func testPresenterBodyAsksToKeepARoomThatExistsOnlyWhenResuming() throws {
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: StageRecoveryRules.presenterBody(code: "483920", resume: false)) as? [String: Any])
        XCTAssertEqual(plain["code"] as? String, "483920")
        XCTAssertNil(plain["resume"])
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: StageRecoveryRules.presenterBody(code: "483920", resume: true)) as? [String: Any])
        XCTAssertEqual(again["code"] as? String, "483920")
        XCTAssertEqual(again["resume"] as? Bool, true)
    }

    func testDecodesWhatTheServiceSaidAboutThePresenterRoom() {
        XCTAssertEqual(StageRecoveryRules.decodePresenterMade(data(#"{"presenterCode":"483920","existed":false}"#)), .init(code: "483920", existed: false))
        XCTAssertEqual(StageRecoveryRules.decodePresenterMade(data(#"{"presenterCode":"483920","existed":true}"#)), .init(code: "483920", existed: true))
        // an older service does not say
        XCTAssertEqual(StageRecoveryRules.decodePresenterMade(data(#"{"presenterCode":"483920"}"#)), .init(code: "483920", existed: nil))
        XCTAssertNil(StageRecoveryRules.decodePresenterMade(data(#"{"presenterCode":"12"}"#)))
        XCTAssertNil(StageRecoveryRules.decodePresenterMade(data("nope")))
    }

    func testDecodesWhatTheServiceSaidAboutTheCohostRoom() {
        XCTAssertEqual(StageRecoveryRules.decodeCohostMade(data(#"{"ok":true,"created":true}"#)).existed, false)
        XCTAssertEqual(StageRecoveryRules.decodeCohostMade(data(#"{"ok":true,"created":false}"#)).existed, true)
        XCTAssertNil(StageRecoveryRules.decodeCohostMade(data(#"{"ok":true}"#)).existed)
    }

    func testANewRoomForgetsOldNumbersAndKnocksAnExistingOneKeepsThem() {
        let fresh = StageRecoveryRules.Made(code: "483920", existed: false)
        let kept = StageRecoveryRules.Made(code: "483920", existed: true)
        let unsaid = StageRecoveryRules.Made(code: "483920", existed: nil)
        XCTAssertEqual(StageRecoveryRules.presenterResend(fresh), .init(resetSequence: true, clearKnocks: true, sendSnapshot: false, readListing: false))
        XCTAssertEqual(StageRecoveryRules.presenterResend(unsaid), StageRecoveryRules.presenterResend(fresh))
        XCTAssertEqual(StageRecoveryRules.presenterResend(kept), .init(resetSequence: false, clearKnocks: false, sendSnapshot: false, readListing: false))
    }

    func testTheCohostSnapshotGoesUpAgainWhateverTheAnswer() {
        XCTAssertEqual(StageRecoveryRules.cohostResend(.init(code: nil, existed: false)), .init(resetSequence: true, clearKnocks: true, sendSnapshot: true, readListing: true))
        XCTAssertEqual(StageRecoveryRules.cohostResend(.init(code: nil, existed: true)), .init(resetSequence: false, clearKnocks: false, sendSnapshot: true, readListing: true))
    }

    func testTheHeldCodeStaysOnScreenWhileTheRoomIsBeingMadeAgain() {
        XCTAssertEqual(StageRecoveryRules.shownCode(held: "483920", recovering: true, teamCode: "483920"), "483920")
        XCTAssertEqual(StageRecoveryRules.shownCode(held: nil, recovering: true, teamCode: "483920"), "483920")
        XCTAssertNil(StageRecoveryRules.shownCode(held: nil, recovering: false, teamCode: "483920"))
    }

    func testLogLinesSayTheTryTheAnswerAndTheWait() {
        XCTAssertEqual(StageRecoveryRules.logLine(what: "Presenter", attempt: 0, status: 404, waiting: 0),
                       "Presenter: making the room again (try 1), the service said 404, trying again at once")
        XCTAssertEqual(StageRecoveryRules.logLine(what: "Co-host", attempt: 3, status: 0, waiting: 5),
                       "Co-host: making the room again (try 4), no answer from the service, trying again in 5 s")
        XCTAssertEqual(StageRecoveryRules.logLine(what: "Presenter", attempt: 1, status: nil, waiting: nil), "Presenter: making the room again (try 2)")
    }
}
