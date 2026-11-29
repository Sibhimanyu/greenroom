import XCTest
@testable import GreenroomTests

/// R20 (docs/specs/zoom-setup-assist.md): a Zoom window opened FROM a check line shows the line's purpose,
/// never the guided flow's step 1.
final class ZoomPurposeRulesTests: XCTestCase {
    private let hid = "hostingAppIdIdIdIdId1", mid = "meetingAppIdIdIdIdId1"
    private let two = ["user:read:settings:admin", "user:update:settings:admin"]
    private var ids: ZoomAppIDs { ZoomAppIDs(meeting: mid, hosting: hid) }

    // MARK: Purpose from the button (R20)

    func testWhichButtonsMakeAPurpose() {
        XCTAssertEqual(ZoomPurpose.from(.openScopesPage, missingScopes: two), .addScopes(two))
        XCTAssertNil(ZoomPurpose.from(.openScopesPage, missingScopes: []), "nothing missing: nothing to add")
        XCTAssertEqual(ZoomPurpose.from(.openAppCredentials(.s2s), missingScopes: []), .copyKeys(.s2s))
        XCTAssertEqual(ZoomPurpose.from(.openAppCredentials(.sdk), missingScopes: []), .copyKeys(.sdk))
        XCTAssertEqual(ZoomPurpose.from(.openApp(.s2s), missingScopes: []), .activate)
        XCTAssertNil(ZoomPurpose.from(.openApp(.sdk), missingScopes: []))
        XCTAssertNil(ZoomPurpose.from(.checkAgain, missingScopes: two))
        XCTAssertNil(ZoomPurpose.from(.showGuide(.s2sScopes), missingScopes: two))
    }

    func testNoPurposeWithoutAKnownAppID() {
        XCTAssertNil(ZoomPurposeRules.start(.openScopesPage, missingScopes: two, ids: ZoomAppIDs()))
        XCTAssertNotNil(ZoomPurposeRules.start(.openScopesPage, missingScopes: two, ids: ids))
        XCTAssertNil(ZoomPurposeRules.start(.openAppCredentials(.sdk), missingScopes: [], ids: ZoomAppIDs(hosting: hid)))
    }

    // MARK: The step (R20)

    private func scopes(_ names: [String]) -> ZoomPurposeState {
        ZoomPurposeRules.start(.openScopesPage, missingScopes: names, ids: ids)!
    }

    func testTwoMissingScopesOnTheScopesPage() {
        let step = ZoomPurposeRules.step(scopes(two), address: .s2s(hid, .scopes))
        XCTAssertEqual(step.title, "Add 2 permissions to the Hosting app")
        XCTAssertEqual(step.why, "Missing: user:read:settings:admin, user:update:settings:admin. Click Add scopes, search each name, tick it, click Done, then Save.")
        XCTAssertNil(step.number)
        XCTAssertEqual(step.barTitle, "Add 2 permissions to the Hosting app")
        XCTAssertEqual(step.label, "Add them for me")
        XCTAssertEqual(step.secondary, "Check again")
        XCTAssertEqual(step.copyable, two)
        XCTAssertEqual(step.cta, .doThisStep(ZoomSetupFlow.scopesPlan(missing: two)))
    }

    func testOneMissingScopeSaysPermissionInTheSingular() {
        XCTAssertEqual(ZoomPurposeRules.step(scopes([two[0]]), address: .s2s(hid, .scopes)).title, "Add 1 permission to the Hosting app")
    }

    func testAwayFromTheScopesPageTheButtonOpensIt() {
        let step = ZoomPurposeRules.step(scopes(two), address: nil)
        XCTAssertEqual(step.cta, .goTo(.s2s(hid, .scopes), "Open Scopes"))
        XCTAssertNil(step.label)
        XCTAssertEqual(step.copyable, two)
    }

    func testNeverTheCreateTheMeetingAppStep() {
        for address in [nil, .createdApps, .s2s(hid, .scopes), .s2s(hid, .activation)] as [ZoomMarketplacePage?] {
            XCTAssertNotEqual(ZoomPurposeRules.step(scopes(two), address: address).title, "Create the meeting app")
        }
    }

    func testKeysAndActivationPurposes() {
        let keys = ZoomPurposeRules.start(.openAppCredentials(.s2s), missingScopes: [], ids: ids)!
        var step = ZoomPurposeRules.step(keys, address: .s2s(hid, .credentials))
        XCTAssertEqual(step.title, "Copy the keys from the Hosting app")
        XCTAssertEqual(step.label, "Copy them for me")
        XCTAssertEqual(step.cta, .doThisStep(ZoomSetupFlow.keysPlan(.hosting, [.accountID, .clientID, .clientSecret])))
        let sdk = ZoomPurposeRules.start(.openAppCredentials(.sdk), missingScopes: [], ids: ids)!
        step = ZoomPurposeRules.step(sdk, address: .general(mid, .information))
        XCTAssertEqual(step.title, "Copy the keys from the Meeting app")
        XCTAssertEqual(step.cta, .doThisStep(ZoomSetupFlow.keysPlan(.meeting, [.clientID, .clientSecret])))
        let on = ZoomPurposeRules.start(.openApp(.s2s), missingScopes: [], ids: ids)!
        step = ZoomPurposeRules.step(on, address: .s2s(hid, .activation))
        XCTAssertEqual(step.title, "Turn on the Hosting app")
        XCTAssertEqual(step.label, "Turn it on for me")
        XCTAssertEqual(step.cta, .doThisStep(ZoomSetupFlow.activatePlan))
        XCTAssertEqual(ZoomPurposeRules.step(on, address: .createdApps).cta, .goTo(.s2s(hid, .activation), "Open Activation"))
    }

    // MARK: Check again (R20)

    private func line(_ id: String, _ status: ZoomCheckStatus, missing: [String] = []) -> ZoomCheckLine {
        ZoomCheckLine(id: id, title: id, status: status, detail: status == .passed ? "Fine" : "Not yet",
                      actions: missing.map { ZoomCheckButton(action: .copyScope($0)) })
    }

    func testCheckAgainWithNothingMissingIsDoneAndOffersClose() {
        let done = ZoomPurposeRules.checked(scopes(two), lines: [line("sdk", .passed), line("account", .passed), line("scope", .passed)])
        XCTAssertTrue(done.finished)
        let step = ZoomPurposeRules.step(done, address: .s2s(hid, .activation))
        XCTAssertEqual(step.title, "Done. Greenroom has the permissions.")
        XCTAssertEqual(step.label, "Close")
        XCTAssertNil(step.secondary)
        XCTAssertTrue(step.copyable.isEmpty)
    }

    func testCheckAgainWithSomeStillMissingKeepsThePurposeWithThoseNames() {
        let after = ZoomPurposeRules.checked(scopes(two), lines: [line("scope", .failed, missing: [two[1]])])
        XCTAssertFalse(after.finished)
        XCTAssertEqual(after.purpose, .addScopes([two[1]]))
        let step = ZoomPurposeRules.step(after, address: .s2s(hid, .scopes))
        XCTAssertEqual(step.title, "Add 1 permission to the Hosting app")
        XCTAssertEqual(step.status, "Zoom still shows 1 missing. Add it and check again.")
    }

    func testACheckThatCouldNotRunChangesNothingButSaysSo() {
        let after = ZoomPurposeRules.checked(scopes(two), lines: [])
        XCTAssertFalse(after.finished)
        XCTAssertEqual(after.purpose, .addScopes(two))
        XCTAssertEqual(ZoomPurposeRules.step(after, address: nil).status, "Greenroom could not run the check.")
    }

    func testKeysAndActivationAreDoneWhenTheirLinePasses() {
        let keys = ZoomPurposeRules.start(.openAppCredentials(.sdk), missingScopes: [], ids: ids)!
        XCTAssertTrue(ZoomPurposeRules.checked(keys, lines: [line("sdk", .passed)]).finished)
        let failing = ZoomPurposeRules.checked(keys, lines: [line("sdk", .failed)])
        XCTAssertFalse(failing.finished)
        XCTAssertEqual(failing.note, "Zoom still says: Not yet")
        let on = ZoomPurposeRules.start(.openApp(.s2s), missingScopes: [], ids: ids)!
        XCTAssertTrue(ZoomPurposeRules.checked(on, lines: [line("sdk", .failed), line("account", .passed)]).finished)
        XCTAssertEqual(ZoomPurposeRules.step(ZoomPurposeRules.checked(on, lines: [line("account", .passed)]), address: nil).title,
                       "Done. The app is on.")
    }

    // MARK: The purpose ends (R20)

    func testItEndsWhenThePersonLeavesTheApp() {
        var s = scopes(two)
        XCTAssertNotNil(s.after(page: .createdApps), "before it has arrived the old page is ignored")
        s = s.after(page: .s2s(hid, .scopes))!
        XCTAssertTrue(s.arrived)
        XCTAssertNotNil(s.after(page: .s2s(hid, .activation)), "Continue lands on Activation: same app")
        XCTAssertNotNil(s.after(page: nil), "a page being loaded is not leaving")
        XCTAssertNil(s.after(page: .createdApps))
        XCTAssertNil(s.after(page: .general(mid, .embed)))
        XCTAssertNil(s.after(page: .s2s("otherAppIdIdIdIdId12", .scopes)))
        XCTAssertNil(s.after(page: .signIn))
    }

    func testTheMeetingAppPurposeFollowsTheMeetingApp() {
        let s = ZoomPurposeRules.start(.openAppCredentials(.sdk), missingScopes: [], ids: ids)!.after(page: .general(mid, .information))!
        XCTAssertNotNil(s.after(page: .general(mid, .embed)))
        XCTAssertNil(s.after(page: .s2s(hid, .credentials)))
    }
}
