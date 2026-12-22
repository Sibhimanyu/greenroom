import XCTest

/// The remaining faded buttons say why: each reason comes from the same value that fades the button.
final class FadedReasonsTests: XCTestCase {
    func testProjectorWithoutASecondScreenSaysToConnectOne() {
        let none = StageConsoleRules.projectorButton(open: false, displays: 1, mirrored: false)
        XCTAssertFalse(none.enabled)
        XCTAssertEqual(none.reason, "Connect a second screen first.")
        XCTAssertEqual(StageConsoleRules.projectorButton(open: false, displays: 2, mirrored: true).reason, StageConsoleRules.extendScreenReason)
        XCTAssertNil(StageConsoleRules.projectorButton(open: false, displays: 2, mirrored: false).reason)
        XCTAssertNil(StageConsoleRules.projectorButton(open: true, displays: 1, mirrored: false).reason)
    }

    func testRecordReasonMatchesTheDisabledFlag() {
        for (c, b, s) in [(true, false, false), (false, true, false), (false, false, true), (false, false, false)] {
            let bar = StageSessionRules.topBar(recording: false, countingDown: c, takeBusy: b, saving: s)
            XCTAssertEqual(bar.recordDisabled, bar.recordReason != nil)
        }
        XCTAssertNotNil(StageSessionRules.busyReason(takeBusy: true))
        XCTAssertNil(StageSessionRules.busyReason(takeBusy: false))
    }

    func testNoteAndWorkspaceReasons() {
        XCTAssertEqual(StageConsoleRules.noteReason(draft: "  \n"), "Type feedback first.")
        XCTAssertNil(StageConsoleRules.noteReason(draft: "a"))
        XCTAssertNotNil(WorkspaceSwitchRules.tilesReason(locked: true))
        XCTAssertNil(WorkspaceSwitchRules.tilesReason(locked: false))
        XCTAssertEqual(WorkspaceSwitchRules.tilesEnabled(locked: true), WorkspaceSwitchRules.tilesReason(locked: true) == nil)
    }
}
