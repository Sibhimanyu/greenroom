import XCTest

final class LabOverlayRulesTests: XCTestCase {
    private func shows(awake: Bool = false, hovering: Bool = false, menuOpen: Bool = false, captured: Bool = false, voiceOver: Bool = false) -> Bool {
        LabOverlayRules.showsControls(awake: awake, hovering: hovering, menuOpen: menuOpen, captured: captured, voiceOver: voiceOver)
    }

    func testControlsLeaveThePictureWhenIdle() {
        XCTAssertFalse(shows())
        XCTAssertTrue(shows(awake: true))
        XCTAssertTrue(shows(hovering: true))
        XCTAssertTrue(shows(menuOpen: true))
        XCTAssertTrue(shows(voiceOver: true))
    }

    func testNothingSitsUnderTheTestersPointerWhileCaptured() {
        XCTAssertFalse(shows(awake: true, hovering: true, captured: true))
        XCTAssertTrue(shows(captured: true, voiceOver: true))
    }

    func testTheHintStopsAfterThreeWindows() {
        XCTAssertTrue(LabOverlayRules.offersHint(dismissed: false, seen: 2))
        XCTAssertFalse(LabOverlayRules.offersHint(dismissed: false, seen: 3))
        XCTAssertFalse(LabOverlayRules.offersHint(dismissed: true, seen: 0))
    }

    func testRecordingWords() {
        XCTAssertEqual(LabOverlayRules.recordingWords(starting: true, paused: false, ms: 0), "Starting\u{2026}")
        XCTAssertEqual(LabOverlayRules.recordingWords(starting: false, paused: false, ms: 252_000), "Recording \(LabConsoleRules.clock(ms: 252_000))")
        XCTAssertEqual(LabOverlayRules.recordingWords(starting: false, paused: true, ms: 252_000), "Paused \(LabConsoleRules.clock(ms: 252_000))")
    }
}
