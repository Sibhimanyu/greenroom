import CoreGraphics
import XCTest

/// One model (R29): Zoom gets the plain camera and, while sharing, a separate share. The pure rules.
final class ChannelRulesTests: XCTestCase {
    private func plan(nothing: Bool = false, _ state: ChannelRules.ShareChannelState = .idle) -> ChannelRules.Plan {
        ChannelRules.plan(sharesNothing: nothing, shareChannel: state)
    }

    func testSharingRunsTheShareChannel() {
        // Spec: studio-recording R29.2
        XCTAssertEqual(plan(), ChannelRules.Plan(runsShareChannel: true, refusalSentence: nil))
        XCTAssertTrue(plan(.running).runsShareChannel)
    }

    func testNothingSharedHasNoShareChannel() {
        // Spec: studio-recording R29.3
        XCTAssertFalse(plan(nothing: true).runsShareChannel)
        XCTAssertFalse(plan(nothing: true, .running).runsShareChannel, "share turned off mid-take stops the share")
        XCTAssertNil(plan(nothing: true, .refused("host-only")).refusalSentence)
    }

    func testRefusalSharesNothingAndSaysWhy() {
        // Spec: studio-recording R29.7
        let p = plan(.refused("other-sharing"))
        XCTAssertFalse(p.runsShareChannel, "no retry loop, and never the Stage in its place")
        XCTAssertEqual(p.refusalSentence, "Someone else is sharing, and this meeting allows one sharer. Nothing is shared with the meeting. Your recording still has your screen.")
    }

    func testEveryRefusalReasonHasItsOwnWords() {
        // Spec: studio-recording R29.7
        let keys = ["other-sharing", "host-only", "disabled", "no-licence", "ended", "anything"]
        XCTAssertEqual(Set(keys.map(ChannelRules.refusalSentence(reason:))).count, keys.count)
        for k in keys { XCTAssertTrue(ChannelRules.refusalSentence(reason: k).hasSuffix("Nothing is shared with the meeting. Your recording still has your screen.")) }
    }

    func testCameraPictureIsAlwaysThePlainCamera() {
        // Spec: studio-recording R29.1
        XCTAssertEqual(ChannelRules.cameraPicture(cameraInFrame: true), .rawCamera)
        XCTAssertEqual(ChannelRules.cameraPicture(cameraInFrame: false), .offCard)
    }

    func testARefusalIsForgottenWhenWhatIsSharedChangesKind() {
        // Spec: studio-recording R29.7
        let refused = ChannelRules.ShareChannelState.refused("ended")
        XCTAssertEqual(ChannelRules.stateAfterShareChange(refused, old: .display, new: .nothing), .idle)
        XCTAssertEqual(ChannelRules.stateAfterShareChange(refused, old: .nothing, new: .window), .idle)
        XCTAssertEqual(ChannelRules.stateAfterShareChange(refused, old: .display, new: .display), refused)
        XCTAssertEqual(ChannelRules.stateAfterShareChange(.running, old: .display, new: .window), .running)
    }

    func testARefusalOnlyCountsWhileSomethingIsShared() {
        // Spec: studio-recording R29.7
        XCTAssertTrue(ChannelRules.recordsRefusal(sharesNothing: false))
        XCTAssertFalse(ChannelRules.recordsRefusal(sharesNothing: true))
    }

    func testShareFrameSizeKeepsTheShapeAndNeverEnlarges() {
        // Spec: studio-recording R19.8
        XCTAssertEqual(ChannelRules.shareFrameSize(screen: CGSize(width: 3456, height: 2234)), CGSize(width: 1670, height: 1080))
        XCTAssertEqual(ChannelRules.shareFrameSize(screen: CGSize(width: 3840, height: 2160)), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(ChannelRules.shareFrameSize(screen: CGSize(width: 1280, height: 720)), CGSize(width: 1280, height: 720))
        XCTAssertEqual(ChannelRules.shareFrameSize(screen: CGSize(width: 801, height: 601)), CGSize(width: 800, height: 600))
        XCTAssertEqual(ChannelRules.shareFrameSize(screen: .zero), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(ChannelRules.shareFrameRate, 15)
    }

    // Spec: studio-recording R100.1
    func testTheShareSentToZoomIsAlways1920By1080() {
        XCTAssertEqual(ChannelRules.shareSendSize, CGSize(width: 1920, height: 1080))
    }
}
