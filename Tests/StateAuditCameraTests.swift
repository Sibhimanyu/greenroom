import XCTest

/// Spec: studio-recording R30, the state audit: trivial states thought through (nothing shown that cannot apply,
/// no dead ends, nothing leaking between meetings).
final class StateAuditCameraTests: XCTestCase {
    // MARK: R30.15 Stop Share

    // Spec: studio-recording R30.15
    func testStopShareIsShareOffWhileSharingThroughGreenroom() {
        XCTAssertTrue(ShareStopRules.stopsGreenroomShare(sharesNothing: false))
        XCTAssertFalse(ShareStopRules.stopsGreenroomShare(sharesNothing: true))
    }
}
