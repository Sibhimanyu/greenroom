import XCTest

/// Spec: studio-recording R30, the state audit: trivial states thought through (nothing shown that cannot apply,
/// no dead ends, nothing leaking between meetings).
final class StateAuditCameraTests: XCTestCase {
    // MARK: R30.15 Stop Share

    // Spec: studio-recording R30.15
    func testStopShareIsShareOffWhileSharingThroughGreenroom() {
        XCTAssertTrue(ShareStopRules.stopsGreenroomShare(sharesWithMeeting: true))
        XCTAssertFalse(ShareStopRules.stopsGreenroomShare(sharesWithMeeting: false))
    }

    // Spec: studio-recording R97.1
    /// Zoom ended (or refused) the Greenroom share, the target stands, and the owner then shared a display
    /// through Zoom on its own: Stop Share must stop that Zoom share, not switch the target off and leave it running.
    func testStopShareStopsZoomsOwnDisplayShareWhenZoomEndedTheGreenroomOne() {
        let sharesWithMeeting = ChannelRules.sharesWithMeeting(targetSharesNothing: false, shareChannel: .refused("ended"))
        XCTAssertFalse(sharesWithMeeting)
        XCTAssertFalse(ShareStopRules.stopsGreenroomShare(sharesWithMeeting: sharesWithMeeting))
    }
}
