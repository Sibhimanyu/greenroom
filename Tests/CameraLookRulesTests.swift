import XCTest

/// P8 / R11: the camera look (background, removal, mirror) in the camera piece's inspector.
final class CameraLookRulesTests: XCTestCase {
    // R11: the group is labelled same in every workspace; the recordings and the meeting are never flipped.
    func testSameInEveryWorkspaceAndNeverFlipped() {
        XCTAssertEqual(CameraLookRules.sameInEveryLayout, "Same in every workspace")
        XCTAssertFalse(CameraLookRules.stageMirrors)
        XCTAssertFalse(CameraLookRules.recordingsMirror)
    }

    // R11.4: one plain toggle, the same words in the inspector and on Home.
    func testMirrorToggleWords() {
        XCTAssertEqual(CameraLookRules.mirrorTitle, "Mirror my camera")
        XCTAssertEqual(CameraLookRules.mirrorHelp,
                       "Flips your camera on your screen only. The meeting and Greenroom\u{2019}s recordings always see you the right way round.")
    }
}
