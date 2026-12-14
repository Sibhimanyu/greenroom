import XCTest

// Spec: studio-recording R17.3; session-phase follow-up
// The plan of a meeting start: refusals in order, which steps run, and what a failed or abandoned start unwinds.
final class MeetingStartRulesTests: XCTestCase {

    private func facts(_ mode: MeetingStartRules.Mode = .create, guest: Bool = false, sdk: Bool = true,
                       ownApp: Bool = true, morePermission: Bool = false, hosting: Bool = true,
                       number: Bool = true) -> MeetingStartRules.Facts {
        .init(mode: mode, isGuestJoin: guest, sdkReady: sdk, routeUsesGreenroomApp: ownApp,
              needsMorePermission: morePermission, hostingReady: hosting, hasMeetingNumber: number)
    }

    func testNothingRefusedWhenReady() {
        XCTAssertNil(MeetingStartRules.refusal(facts(.create)))
        XCTAssertNil(MeetingStartRules.refusal(facts(.join)))
    }

    func testSDKNotReadyComesFirst() {
        XCTAssertEqual(MeetingStartRules.refusal(facts(.create, sdk: false, morePermission: true, hosting: false)), .sdkNotReady)
    }

    func testPermissionGapRefusesAHostStartOnTheGreenroomApp() {
        XCTAssertEqual(MeetingStartRules.refusal(facts(.create, morePermission: true)), .needsMorePermission)
        XCTAssertEqual(MeetingStartRules.refusal(facts(.join, morePermission: true)), .needsMorePermission)
    }

    func testPermissionGapIgnoredForYourOwnZoomAppsAndForAGuestJoin() {
        XCTAssertNil(MeetingStartRules.refusal(facts(.create, ownApp: false, morePermission: true)))
        XCTAssertNil(MeetingStartRules.refusal(facts(.join, guest: true, morePermission: true)))
    }

    func testCreateNeedsHosting() {
        XCTAssertEqual(MeetingStartRules.refusal(facts(.create, hosting: false)), .cannotCreate)
    }

    func testJoinNeedsAMeetingUnlessItCameByLink() {
        XCTAssertEqual(MeetingStartRules.refusal(facts(.join, number: false)), .noMeetingChosen)
        XCTAssertNil(MeetingStartRules.refusal(facts(.join, guest: true, number: false)))
    }

    func testRecordModeIsNeverRefusedHere() {
        XCTAssertNil(MeetingStartRules.refusal(facts(.record, sdk: false)))
    }

    // MARK: Plan

    func testHostStartRunsEveryStepInOrder() {
        let plan = MeetingStartRules.plan(mode: .create, isGuestJoin: false, arranges: true, autoRecord: true)
        XCTAssertEqual(plan.steps, [.workspace, .picture, .localRecording, .meeting, .confirmMeeting, .goLive, .cues,
                                    .autoRecord, .tiling, .settle])
    }

    func testAGuestJoinNeverTouchesTheHostsZoomRecordingSetting() {
        let plan = MeetingStartRules.plan(mode: .join, isGuestJoin: true, arranges: false, autoRecord: false)
        XCTAssertFalse(plan.steps.contains(.localRecording))
        XCTAssertFalse(plan.steps.contains(.autoRecord))
    }

    func testPictureAlwaysComesBeforeTheMeetingAndTheMeetingBeforeLive() {
        for guest in [false, true] {
            for auto in [false, true] {
                let steps = MeetingStartRules.plan(mode: .join, isGuestJoin: guest, arranges: true, autoRecord: auto).steps
                let at = { (s: MeetingStartRules.Step) in steps.firstIndex(of: s)! }
                XCTAssertLessThan(at(.picture), at(.meeting))
                XCTAssertLessThan(at(.meeting), at(.confirmMeeting))
                XCTAssertLessThan(at(.confirmMeeting), at(.goLive))
                XCTAssertLessThan(at(.goLive), at(.cues))
                XCTAssertEqual(steps.last, .settle)
            }
        }
    }

    // MARK: Ending

    func testCancelAndEndWhileStartingAreAbandoned() {
        XCTAssertEqual(MeetingStartRules.endAction(isCancellation: true, stopping: false), .abandon)
        XCTAssertEqual(MeetingStartRules.endAction(isCancellation: false, stopping: true), .abandon)
        XCTAssertEqual(MeetingStartRules.endAction(isCancellation: false, stopping: false), .fail)
    }

    func testAFailureUnwindsEverythingAndAnAbandonNothing() {
        let fail = MeetingStartRules.unwind(.fail)
        XCTAssertTrue(fail.showsFailureOnIsland && fail.notifies && fail.restoresHome && fail.tearsDown)
        let abandon = MeetingStartRules.unwind(.abandon)
        XCTAssertFalse(abandon.showsFailureOnIsland || abandon.notifies || abandon.restoresHome || abandon.tearsDown)
    }
}
