import XCTest

/// Spec: studio-recording R30, the state audit: trivial states thought through (nothing shown that cannot apply,
/// no dead ends, nothing leaking between meetings).
final class StateAuditLifecycleTests: XCTestCase {
    // MARK: R30.2 Smaller goes to the Bar whatever the share is

    private func liveWindow(sharesNothing: Bool) -> MeetingSurface {
        var m = MeetingSurface()
        for e in [MeetingSurface.Event.startBegan, .wentLiveOnWindow, .morphFinished, .settleElapsed] {
            m.apply(e, sharesNothing: sharesNothing)
        }
        return m
    }

    // Spec: studio-recording R30.2
    func testTheShrinkButtonsReachTheBarOnShareOffToo() {
        var m = liveWindow(sharesNothing: true)
        m.apply(.collapse, sharesNothing: true)
        XCTAssertEqual(m.surface, .window, "a code collapse is still refused (R11.2)")
        m.apply(.collapseByPerson, sharesNothing: true)
        XCTAssertEqual(m.surface, .bar, "Smaller, More > Shrink, Command-M and the collapse shortcut are the person's own ask")
        XCTAssertFalse(m.visible.isEmpty)
    }

    // Spec: studio-recording R30.2
    func testTheShrinkTipIsDoneOnlyWhenTheMeetingReallyShrank() {
        XCTAssertTrue(MeetingShrinkTip.markedDoneAfter(moved: true))
        XCTAssertFalse(MeetingShrinkTip.markedDoneAfter(moved: false))
    }

    // MARK: R30.8 the share ends under a recording

    // Spec: studio-recording R30.8
    func testASharedShotCutsAwayWhenTheShareEnds() {
        let live = Shot.shareAndCamera(personID: nil, corner: .bottomRight, widthFraction: 0.25)
        XCTAssertEqual(ShareEndRules.cutAfterShareEnded(live: live, shareStillExists: false, otherPeople: 2), .activeSpeaker)
        XCTAssertEqual(ShareEndRules.cutAfterShareEnded(live: live, shareStillExists: false, otherPeople: 0), .myStage,
                       "alone there is nobody to be the active speaker")
        XCTAssertNil(ShareEndRules.cutAfterShareEnded(live: live, shareStillExists: true, otherPeople: 2))
        for other in [Shot.activeSpeaker, .everyone, .myStage, .onePerson(4), .sideBySide(4, 5)] {
            XCTAssertNil(ShareEndRules.cutAfterShareEnded(live: other, shareStillExists: false, otherPeople: 2), "\(other)")
        }
    }

    // Spec: studio-recording R30.8
    func testTheWatchSeesAShareEndNotTheLackOfOne() {
        var w = ShareEndRules.Watch()
        XCTAssertFalse(w.update(shareExists: false), "never shared: nothing ended")
        XCTAssertFalse(w.update(shareExists: true))
        XCTAssertFalse(w.update(shareExists: true))
        XCTAssertTrue(w.update(shareExists: false), "the share went")
        XCTAssertFalse(w.update(shareExists: false), "and only once")
        XCTAssertTrue(ShareEndRules.shareExists(remote: true, ownSharesNothing: true))
        XCTAssertTrue(ShareEndRules.shareExists(remote: false, ownSharesNothing: false))
        XCTAssertFalse(ShareEndRules.shareExists(remote: false, ownSharesNothing: true))
        XCTAssertEqual(ShareEndRules.logLine(to: .activeSpeaker), "The share ended, so the recording cut to Active speaker.")
    }

    // MARK: R30 a shared window closes

    // Spec: studio-recording R30
    func testAWindowCountsAsClosedAfterTwoMissedLooks() {
        XCTAssertFalse(SharedWindowRules.hasClosed(missedLooks: 0))
        XCTAssertFalse(SharedWindowRules.hasClosed(missedLooks: 1), "a window moving between desktops is never gone for one look")
        XCTAssertTrue(SharedWindowRules.hasClosed(missedLooks: 2))
        XCTAssertEqual(SharedWindowRules.toast, "The shared window closed, so sharing stopped.")
    }

    // MARK: R30.14 a refused share is tried again

    // Spec: studio-recording R30.14
    func testARefusalBecauseSomeoneElseSharedIsTriedAgainWhenTheirShareEnds() {
        XCTAssertTrue(ChannelRules.retriesAfterOtherShareEnded(.refused("other-sharing")))
        XCTAssertFalse(ChannelRules.retriesAfterOtherShareEnded(.refused("host-only")), "that does not change by itself")
        XCTAssertFalse(ChannelRules.retriesAfterOtherShareEnded(.running))
        XCTAssertFalse(ChannelRules.retriesAfterOtherShareEnded(.idle))
    }

    // MARK: R30.12 the Studio shortcut

    // Spec: studio-recording R30.12
    func testTheShotsShortcutNeedsAMeeting() {
        XCTAssertEqual(ShotsShortcutRules.target(meetingLive: true), .panel)
        XCTAssertEqual(ShotsShortcutRules.target(meetingLive: false), .studioSettings)
    }

    // Spec: studio-recording R30.20
    func testTheShareLinkOpensLayoutsWithNoCameraPiece() {
        let d = SettingsTabs.destination(for: SettingsTabs.shareID)
        XCTAssertEqual(d.tab, "layout")
        XCTAssertFalse(d.selectsCamera, "the share part, not the camera piece")
        XCTAssertTrue(SettingsTabs.destination(for: SettingsTabs.cameraLookID).selectsCamera)
    }
}
