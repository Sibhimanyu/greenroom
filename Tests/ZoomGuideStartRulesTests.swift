import XCTest
@testable import GreenroomTests

/// R21 (docs/specs/zoom-setup-assist.md): the guided flow never starts at a part the setup page shows Done.
final class ZoomGuideStartRulesTests: XCTestCase {
    private let mid = "meetingAppIdIdIdIdId1", hid = "hostingAppIdIdIdIdId1"
    private var ids: ZoomAppIDs { ZoomAppIDs(meeting: mid, hosting: hid) }

    private func facts(sdk: Int = 2, s2s: Int = 3, check: ZoomGuideCheckState = .notRun, hostingFix: Bool = false) -> ZoomGuideFlowFacts {
        ZoomGuideFlowFacts(sdkFilled: sdk, s2sFilled: s2s, check: check, hostingAppNeedsFix: hostingFix)
    }

    func testSeedKnowsTheRememberedIDs() {
        let e = ZoomGuideStartRules.seed(ids: ids)
        XCTAssertEqual(e.app(.meeting).id, mid)
        XCTAssertEqual(e.app(.hosting).id, hid)
        XCTAssertNil(ZoomGuideStartRules.seed(ids: ZoomAppIDs(hosting: hid)).app(.meeting).id)
        XCTAssertEqual(ZoomGuideStartRules.seed(ids: ZoomAppIDs()), Evidence())
    }

    func testDoneAppsNeedAllKeysAndAKnownID() {
        XCTAssertEqual(ZoomGuideStartRules.doneApps(facts(), ids: ids), [.meeting, .hosting])
        XCTAssertEqual(ZoomGuideStartRules.doneApps(facts(s2s: 2), ids: ids), [.meeting], "partly filled is not done")
        XCTAssertEqual(ZoomGuideStartRules.doneApps(facts(), ids: ZoomAppIDs(hosting: hid)), [.hosting], "no ID: its steps need the address")
        XCTAssertEqual(ZoomGuideStartRules.doneApps(facts(sdk: 0, s2s: 0), ids: ids), [])
        // A flagged fix does not unmake the keys: the check's fix step takes over (below).
        XCTAssertEqual(ZoomGuideStartRules.doneApps(facts(hostingFix: true), ids: ids), [.meeting, .hosting])
    }

    private func line(_ id: String, _ status: ZoomCheckStatus, missing: [String] = []) -> ZoomCheckLine {
        ZoomCheckLine(id: id, title: id, status: status, actions: missing.map { ZoomCheckButton(action: .copyScope($0)) })
    }

    /// The owner's screen: Meeting app Done, Hosting app Needs a fix (two scopes missing), a fresh session.
    private func fresh(_ f: ZoomGuideFlowFacts, lines: [ZoomCheckLine] = []) -> SetupFacts {
        var e = ZoomGuideStartRules.seed(ids: ids)
        e.signedIn = true
        return SetupFacts(evidence: e, checks: ZoomGuideStartRules.seedChecks(lines: lines),
                          doneApps: ZoomGuideStartRules.doneApps(f, ids: ids))
    }

    func testAFreshSessionDoesNotStartAtCreateTheMeetingAppWhenItIsDone() {
        let lines = [line("sdk", .passed), line("account", .passed), line("scope", .failed, missing: ["user:read:settings:admin"])]
        let step = ZoomSetupFlow.step(for: fresh(facts(hostingFix: true), lines: lines))
        XCTAssertNotEqual(step.number, 1)
        XCTAssertNotEqual(step.title, "Create the meeting app")
        XCTAssertEqual(step.app, .hosting)
        XCTAssertEqual(step.title, "Add the permissions", "the last check's fix is where the flow lands")
    }

    func testAFreshSessionWithNothingKnownStillStartsAtStepOne() {
        XCTAssertEqual(ZoomSetupFlow.step(for: SetupFacts()).number, 1)
        XCTAssertEqual(ZoomSetupFlow.step(for: fresh(facts(sdk: 0, s2s: 0))).number, 2, "the ID is known, so only the app's own steps are left")
    }

    func testBothDoneGoesStraightToTheCheck() {
        let step = ZoomSetupFlow.step(for: fresh(facts()))
        XCTAssertNil(step.number)
        XCTAssertEqual(step.cta, .checkAgain)
    }

    func testAValidCheckFixStillWinsOverDone() {
        var f = fresh(facts())
        f.evidence.tick = 5
        f.checks = [.hosting: AppCheck(passed: false, fixes: [.scopes], at: 5), .meeting: AppCheck(passed: true, fixes: [], at: 5)]
        let step = ZoomSetupFlow.step(for: f)
        XCTAssertEqual(step.number, 6)
        XCTAssertEqual(step.title, "Add the permissions")
    }

    func testShowMeWhereLandsOnTheScopes() {
        XCTAssertEqual(ZoomGuideFlowRules.part(for: .s2sScopes), .hostingApp)
        XCTAssertTrue(ZoomConnect.opensManual(.s2sScopes))
    }
}
