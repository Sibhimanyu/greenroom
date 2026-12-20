import XCTest

// Spec: docs/specs/stage-mode.md S10.25 (notes only while a recording is happening).
final class NotesRulesTests: XCTestCase {
    func testNotesNeedAnOpenTake() {
        XCTAssertNil(NotesRules.block(.recording))
        XCTAssertNil(NotesRules.block(.paused), "a paused take is still open")
        for phase in [RecordingPhase.idle, .countdown, .saving] {
            XCTAssertEqual(NotesRules.block(phase), "Notes open when the recording starts.", "\(phase)")
        }
    }

    func testClosingNotesIsAlwaysAllowedOpeningNeedsATake() {
        XCTAssertNil(NotesRules.openBlock(.idle, isOpen: true))
        XCTAssertEqual(NotesRules.openBlock(.idle, isOpen: false), NotesRules.startRecordingReason)
        XCTAssertNil(NotesRules.openBlock(.recording, isOpen: false))
    }

    func testUnsentWordsAreKeptWhenTheTakeCloses() {
        XCTAssertTrue(NotesRules.keepsUnsent(was: .recording, now: .saving, draft: "ask Ana"))
        XCTAssertTrue(NotesRules.keepsUnsent(was: .paused, now: .idle, draft: "x"))
        XCTAssertFalse(NotesRules.keepsUnsent(was: .recording, now: .saving, draft: "  \n"), "nothing typed")
        XCTAssertFalse(NotesRules.keepsUnsent(was: .recording, now: .paused, draft: "x"), "still open")
        XCTAssertFalse(NotesRules.keepsUnsent(was: .idle, now: .idle, draft: "x"), "no take was open")
    }
}
