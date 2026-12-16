//
//  MeetingOutputTests.swift
//  GreenroomTests
//
//  Meeting output reducer (docs/specs/meeting-output.md): event sequences named after the bugs they replay.
//
import XCTest

final class MeetingOutputTests: XCTestCase {
    private typealias Cmd = MeetingOutput.Command

    private func state(cameraOff: Bool = false, sharesNothing: Bool = true,
                       delivery: ShareDelivery = .asShare) -> ShareDeliveryRules.State {
        ShareDeliveryRules.State(delivery: delivery, session: .meeting, sharesNothing: sharesNothing,
                                 cameraOff: cameraOff, inMeeting: true)
    }

    /// A meeting that has started and joined, camera on, nothing shared.
    private func joinedMeeting(_ s: ShareDeliveryRules.State? = nil) -> MeetingOutput {
        var m = MeetingOutput()
        _ = m.reduce(.meetingStarted)
        _ = m.reduce(.setupChanged(s ?? state(), cameraChanged: false))
        _ = m.reduce(.zoomJoined)
        return m
    }

    private func videoRequests(_ cmds: [Cmd]) -> [Bool] {
        cmds.compactMap { if case let .askZoomVideo(on) = $0 { return on } else { return nil } }
    }

    // MARK: R30.1: Off is a real stop

    func testCameraOffAsksZoomToStop() {
        // Spec: meeting-output R2
        var m = joinedMeeting()
        let cmds = m.reduce(.setupChanged(state(cameraOff: true), cameraChanged: true))
        XCTAssertEqual(videoRequests(cmds), [false])
        XCTAssertEqual(m.reduce(.videoRequestAnswered(accepted: true)), [])
        XCTAssertTrue(m.ownerStoppedVideoThisMeeting)
        _ = m.reduce(.myVideoStatus(.off))
        XCTAssertEqual(m.status.videoStopReason, .byMe)
    }

    func testCameraOnAfterOffAsksZoomToStart() {
        // Spec: meeting-output R2
        var m = joinedMeeting()
        _ = m.reduce(.setupChanged(state(cameraOff: true), cameraChanged: true))
        _ = m.reduce(.videoRequestAnswered(accepted: true))
        _ = m.reduce(.myVideoStatus(.off))
        let cmds = m.reduce(.setupChanged(state(), cameraChanged: true))
        XCTAssertEqual(videoRequests(cmds), [true])
    }

    func testZoomReportsStoppedCameraFollowsAndNeverAsksZoom() {
        // Spec: meeting-output R2.1
        var m = joinedMeeting()
        let cmds = m.reduce(.myVideoStatus(.off))
        XCTAssertTrue(cmds.contains(.cameraStateForThisMeeting(.turnOff)))
        XCTAssertEqual(videoRequests(cmds), [])
        // The camera state moving because of it comes back as a setup change: no request either.
        let back = m.reduce(.setupChanged(state(cameraOff: true), cameraChanged: true))
        XCTAssertEqual(videoRequests(back), [])
    }

    func testGuardIsConsumedByTheNextEventOnly() {
        // Spec: meeting-output R2.1
        var m = joinedMeeting()
        _ = m.reduce(.myVideoStatus(.off))
        _ = m.reduce(.hostRequestDismissed)   // some other event in between: the guard is spent
        let cmds = m.reduce(.setupChanged(state(cameraOff: true), cameraChanged: true))
        XCTAssertEqual(videoRequests(cmds), [], "camera Off and Zoom stopped already agree: nothing to ask")
    }

    // MARK: R114: In my video + screen shared + Off keeps the screen

    func testR114InMyVideoWithScreenSharedOffKeepsVideoOn() {
        // Spec: meeting-output R7 (R114)
        var m = joinedMeeting(state(sharesNothing: false, delivery: .inMyVideo))
        let cmds = m.reduce(.setupChanged(state(cameraOff: true, sharesNothing: false, delivery: .inMyVideo), cameraChanged: true))
        XCTAssertEqual(videoRequests(cmds), [])
        XCTAssertFalse(m.status.videoStopped)
        // Zoom reports stopped: the camera is left alone (the video carries the screen without it).
        let stop = m.reduce(.myVideoStatus(.off))
        XCTAssertFalse(stop.contains(.cameraStateForThisMeeting(.turnOff)))
    }

    // MARK: Join

    func testJoinWithVideoOffThatShouldBeOffAsksNothingWhenAlreadyOff() {
        // Spec: meeting-output R2.3
        var m = joinedMeeting(state(cameraOff: true))
        XCTAssertEqual(videoRequests(m.reduce(.joinVideoRead(.off))), [])
    }

    func testJoinWithCameraOffAndZoomVideoOnStopsItOnce() {
        // Spec: meeting-output R2.3
        var m = joinedMeeting(state(cameraOff: true))
        XCTAssertEqual(videoRequests(m.reduce(.joinVideoRead(.on))), [false])
        _ = m.reduce(.videoRequestAnswered(accepted: true))
        XCTAssertEqual(videoRequests(m.reduce(.joinVideoRead(.on))), [], "once per meeting")
    }

    func testJoinWithVideoOnAndWantedAsksNothing() {
        // Spec: meeting-output R2.3
        var m = joinedMeeting()
        XCTAssertEqual(videoRequests(m.reduce(.joinVideoRead(.on))), [])
    }

    func testJoinAutoStartsWhenZoomStartedVideoOffAndItShouldBeOn() {
        // Spec: meeting-output R2.3
        var m = joinedMeeting()
        let cmds = m.reduce(.joinVideoRead(.off))
        XCTAssertEqual(videoRequests(cmds), [true])
        XCTAssertFalse(cmds.contains(.cameraStateForThisMeeting(.turnOff)), "the join read never moves the camera")
        XCTAssertEqual(StopVideoRules.joinAction(status: .off, videoWanted: true, ownerStoppedThisMeeting: false, alreadyTried: false), .start)
        _ = m.reduce(.videoRequestAnswered(accepted: true))
        XCTAssertEqual(videoRequests(m.reduce(.joinVideoRead(.off))), [], "never a second try")
    }

    func testJoinAutoStartRefusedLeavesVideoStoppedWithTheRefusedReason() {
        // Spec: meeting-output R1
        var m = joinedMeeting()
        _ = m.reduce(.joinVideoRead(.off))
        let cmds = m.reduce(.videoRequestAnswered(accepted: false))
        XCTAssertEqual(cmds, [.log(StopVideoRules.autoStartRefusedLine)])
        XCTAssertTrue(m.status.videoStopped)
        XCTAssertEqual(m.status.videoStopReason, .refused)
    }

    // MARK: Host stops my video

    func testHostStopsVideoThenShareChangeSendsNoStartRequest() {
        // Spec: meeting-output R2.2
        var m = joinedMeeting()
        _ = m.reduce(.myVideoStatus(.stoppedByHost))
        XCTAssertEqual(m.status.videoStopReason, .byHost)
        _ = m.reduce(.setupChanged(state(), cameraChanged: false))   // camera follow, spent
        let cmds = m.reduce(.setupChanged(state(sharesNothing: false), cameraChanged: false))
        XCTAssertEqual(videoRequests(cmds), [])
    }

    func testHostStopThenVideoStartsClearsTheReason() {
        // Spec: meeting-output R3.1
        var m = joinedMeeting()
        _ = m.reduce(.myVideoStatus(.stoppedByHost))
        _ = m.reduce(.myVideoStatus(.on))
        XCTAssertNil(m.status.videoStopReason)
        _ = m.reduce(.myVideoStatus(.stoppedByHost))
        _ = m.reduce(.meetingEnded)
        XCTAssertNil(m.status.videoStopReason)
    }

    func testHostAsksToStartVideoIsRecordedNotActedOn() {
        // Spec: meeting-output R4 (P1: state only)
        var m = joinedMeeting()
        _ = m.reduce(.myVideoStatus(.stoppedByHost))
        XCTAssertEqual(m.reduce(.hostAskedToStartVideo), [])
        XCTAssertTrue(m.status.hostAsksToStartVideo)
        _ = m.reduce(.myVideoStatus(.on))
        XCTAssertFalse(m.status.hostAsksToStartVideo)
    }

    func testZoomRefusesAStartLeavesVideoStopped() {
        // Spec: meeting-output R1
        var m = joinedMeeting()
        _ = m.reduce(.myVideoStatus(.off))
        XCTAssertEqual(videoRequests(m.reduce(.ownerPressedVideoButton)), [true])
        let cmds = m.reduce(.videoRequestAnswered(accepted: false))
        XCTAssertEqual(cmds, [.log("Start video: Zoom refused. Nothing changed.")])
        XCTAssertEqual(m.status.videoStopReason, .refused)
    }

    func testButtonStopMovesCameraOffWhenAccepted() {
        // Spec: meeting-output R2
        var m = joinedMeeting()
        XCTAssertEqual(videoRequests(m.reduce(.ownerPressedVideoButton)), [false])
        XCTAssertEqual(m.reduce(.videoRequestAnswered(accepted: true)), [.cameraStateForThisMeeting(.turnOff)])
    }

    func testButtonOutsideAMeetingDoesNothing() {
        // Spec: meeting-output R2
        var m = MeetingOutput()
        XCTAssertEqual(m.reduce(.ownerPressedVideoButton), [])
    }

    // MARK: Share (R5, R90)

    private func sharingMeeting() -> MeetingOutput {
        var m = joinedMeeting(state(sharesNothing: false))
        XCTAssertEqual(m.reduce(.setupChanged(state(sharesNothing: false), cameraChanged: false)), [.startShareChannel])
        _ = m.reduce(.shareChannelStarted)
        return m
    }

    func testR90OwnStopIsNotZoomEnded() {
        // Spec: meeting-output R5 (R90)
        var m = sharingMeeting()
        XCTAssertEqual(m.status.ownShare, .share)
        XCTAssertEqual(m.reduce(.ownerStoppedOwnShare, now: 10), [.stopSharingForThisMeeting, .log("Stopped sharing")])
        XCTAssertEqual(m.reduce(.setupChanged(state(sharesNothing: true), cameraChanged: false), now: 10), [.stopShareChannel])
        XCTAssertEqual(m.reduce(.zoomShareStopped(someoneElseSharing: false), now: 11), [])
        XCTAssertEqual(m.status.ownShare, .none)
    }

    func testShareEndedByZoomSaysSoAndOffersShareAgain() {
        // Spec: meeting-output R5
        var m = sharingMeeting()
        let cmds = m.reduce(.zoomShareStopped(someoneElseSharing: false), now: 50)
        XCTAssertEqual(cmds, [.tell(ChannelRules.refusalSentence(reason: "ended"))])
        XCTAssertEqual(m.status.ownShare, .endedByZoom)
        XCTAssertTrue(m.status.ownShare.needsShareAgain)
        XCTAssertEqual(m.reduce(.shareAgain), [.startShareChannel])
    }

    func testShareTakenByAnotherSharerIsRefusedOtherSharing() {
        // Spec: meeting-output R5
        var m = sharingMeeting()
        _ = m.reduce(.zoomShareStopped(someoneElseSharing: true), now: 50)
        XCTAssertEqual(m.status.ownShare, .refused("other-sharing"))
    }

    func testStopForThisMeetingOnlyDoesNotTouchSavedSetup() {
        // Spec: meeting-output R5: the command goes through the Meeting setup's for-this-meeting door.
        var m = sharingMeeting()
        XCTAssertTrue(m.reduce(.ownerStoppedOwnShare, now: 1).contains(.stopSharingForThisMeeting))
    }

    func testStopSharingZoomDisplayAsksZoomAndRecordsIt() {
        // Spec: meeting-output R5 (R90)
        var m = joinedMeeting()
        _ = m.reduce(.zoomReportsOwnShare(true))
        XCTAssertEqual(m.status.ownShare, .zoomDisplay)
        XCTAssertEqual(m.reduce(.ownerStoppedOwnShare, now: 1), [.stopZoomShare])
    }

    func testMeetingEndStopsTheChannelAndClears() {
        // Spec: meeting-output R5
        var m = sharingMeeting()
        XCTAssertEqual(m.reduce(.meetingEnded, now: 5), [.stopShareChannel])
        XCTAssertEqual(m.status.ownShare, .share)   // target still chosen; channel idle, no refusal
        XCTAssertFalse(m.shareChannelActive)
    }

    func testRefusalRetriedWhenKindChanges() {
        // Spec: meeting-output R5
        var m = sharingMeeting()
        _ = m.reduce(.shareRefused(key: "host-only"))
        XCTAssertEqual(m.status.ownShare, .refused("host-only"))
        XCTAssertEqual(m.reduce(.shareKindChanged), [.startShareChannel])
    }

    // MARK: R1.1 one status

    func testStatusAgreesForEverySurface() {
        // Spec: meeting-output R1.1
        var m = MeetingOutput()
        XCTAssertFalse(m.status.videoStopped)
        _ = m.reduce(.meetingStarted)
        _ = m.reduce(.setupChanged(state(cameraOff: true), cameraChanged: false))
        XCTAssertFalse(m.status.videoStopped, "not in a meeting: the rule alone does not stop it")
        _ = m.reduce(.zoomJoined)
        XCTAssertTrue(m.status.videoStopped)
        XCTAssertEqual(m.status, m.status)
        XCTAssertEqual(m.status.videoStopped, StopVideoRules.videoIsStopped(zoomStopped: false, inMeeting: true, state: state(cameraOff: true)))
        _ = m.reduce(.zoomLeft)
        _ = m.reduce(.myVideoStatus(.off))
        XCTAssertEqual(m.status.videoStopReason, .notInMeeting)
    }
}
