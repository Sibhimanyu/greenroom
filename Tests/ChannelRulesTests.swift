import CoreGraphics
import XCTest

/// Camera and screen as separate Zoom channels: the pure routing rules.
final class ChannelRulesTests: XCTestCase {
    private func plan(_ separate: Bool, nothing: Bool = false, send: Bool = false,
                      _ state: ChannelRules.ShareChannelState = .idle) -> ChannelRules.Plan {
        ChannelRules.plan(separateChannels: separate, sharesNothing: nothing, sendProgramToMeeting: send, shareChannel: state)
    }

    func testOffIsTodaysSinglePicture() {
        // Spec: studio-recording R19.1, R19.5
        let p = plan(false)
        XCTAssertEqual(p.cameraCarries, .stage)
        XCTAssertFalse(p.runsShareChannel)
        XCTAssertTrue(p.offersSendToMeeting)
        XCTAssertNil(p.sendHiddenReason)
        XCTAssertNil(p.fallbackSentence)
        XCTAssertEqual(plan(false, send: true).cameraCarries, .program)
    }

    func testOnAndSharingSplitsTheChannels() {
        // Spec: studio-recording R19.2, R19.5
        let p = plan(true)
        XCTAssertEqual(p.cameraCarries, .cameraOnly)
        XCTAssertTrue(p.runsShareChannel)
        XCTAssertFalse(p.offersSendToMeeting)
        XCTAssertNotNil(p.sendHiddenReason)
        XCTAssertEqual(plan(true, send: true).cameraCarries, .cameraOnly, "send is hidden, so it is not applied")
        XCTAssertTrue(plan(true, .running).runsShareChannel)
    }

    func testOnWithNothingSharedHasNoShareChannel() {
        // Spec: studio-recording R19.3
        let p = plan(true, nothing: true, send: true)
        XCTAssertEqual(p.cameraCarries, .stage)
        XCTAssertFalse(p.runsShareChannel)
        XCTAssertFalse(p.offersSendToMeeting)
    }

    func testRefusalFallsBackToTheSinglePictureWithOneSentence() {
        // Spec: studio-recording R19.6
        let p = plan(true, .refused("other-sharing"))
        XCTAssertEqual(p.cameraCarries, .stage)
        XCTAssertFalse(p.runsShareChannel, "no retry loop")
        XCTAssertTrue(p.offersSendToMeeting)
        XCTAssertEqual(p.fallbackSentence, "Someone else is sharing, and this meeting allows one sharer. Everyone gets the single picture instead.")
        XCTAssertEqual(plan(true, send: true, .refused("x")).cameraCarries, .program)
    }

    func testRefusalDoesNotMatterWhenNothingIsShared() {
        // Spec: studio-recording R19.3, R19.6
        XCTAssertNil(plan(true, nothing: true, .refused("host-only")).fallbackSentence)
    }

    func testEveryRefusalReasonHasItsOwnWords() {
        // Spec: studio-recording R19.6
        let keys = ["other-sharing", "host-only", "disabled", "no-licence", "ended", "anything"]
        XCTAssertEqual(Set(keys.map(ChannelRules.fallbackSentence(reason:))).count, keys.count)
        for k in keys { XCTAssertTrue(ChannelRules.fallbackSentence(reason: k).hasSuffix("Everyone gets the single picture instead.")) }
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
}
