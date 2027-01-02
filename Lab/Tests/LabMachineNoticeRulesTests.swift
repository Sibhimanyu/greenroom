import XCTest

final class LabMachineNoticeRulesTests: XCTestCase {
    private func resolve(_ change: (inout LabMachineNoticeRules.Input) -> Void = { _ in }) -> LabMachineNoticeRules.Result {
        var i = LabMachineNoticeRules.Input(machine: "Lab-01")
        change(&i)
        return LabMachineNoticeRules.resolve(i)
    }

    func testNothingToSay() {
        XCTAssertEqual(resolve(), .init())
    }

    func testSecureInput() {
        let n = resolve { $0.secureInputActive = true }.notices
        XCTAssertEqual(n.map(\.text), ["Typing is blocked: a password field is active on Lab-01."])
        XCTAssertEqual(n.first?.tone, .amber)
        XCTAssertEqual(n.first?.actions, [])
    }

    func testLocalInput() {
        let n = resolve { $0.localInputDuringControl = true }.notices
        XCTAssertEqual(n.map(\.text), ["Lab-01\u{2019}s tester is also using the mouse."])
        XCTAssertEqual(n.first?.tone, .quiet)
    }

    func testBothInputNoticesTogether() {
        let n = resolve { $0.secureInputActive = true; $0.localInputDuringControl = true }.notices
        XCTAssertEqual(n.map(\.id), ["secureInput", "localInput"])
    }

    func testLockedOffersWakeAndStopControl() {
        let n = resolve { $0.screenLocked = true; $0.secureInputActive = true; $0.localInputDuringControl = true }.notices
        XCTAssertEqual(n.map(\.text), ["Lab-01 locked its screen"], "the lock screen's password field is not news")
        XCTAssertEqual(n.first?.actions, [.wake, .stopControl])
        XCTAssertEqual(n.first?.tone, .amber)
    }

    func testControlledByAnotherHost() {
        let n = resolve { $0.controlledByOtherHost = "Grace\u{2019}s Mac"; $0.secureInputActive = true; $0.localInputDuringControl = true }.notices
        XCTAssertEqual(n.map(\.text), ["Controlled by Grace\u{2019}s Mac. You can watch."])
        XCTAssertEqual(n.first?.tone, .quiet)
        XCTAssertEqual(n.first?.actions, [])
        XCTAssertEqual(resolve { $0.screenLocked = true; $0.controlledByOtherHost = "A" }.notices.map(\.id), ["locked", "otherHost"])
        XCTAssertEqual(resolve { $0.controlledByOtherHost = "" }.notices, [])
    }

    func testALostLinkIsTheReconnectingCoverAlone() {
        let r = resolve { $0.linkLost = true; $0.screenLocked = true; $0.secureInputActive = true; $0.controlledByOtherHost = "A" }
        XCTAssertTrue(r.reconnecting)
        XCTAssertEqual(r.notices, [])
    }

    func testControlIsBlockedOnlyByAnotherHost() {
        XCTAssertNil(LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: nil))
        XCTAssertNil(LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: ""))
        XCTAssertEqual(LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: "A"), "Controlled by A. You can watch.")
    }

    func testAMissingPermissionIsSaidWithAskOnlyWhenTheAgentCanAsk() {
        let n = resolve { $0.missing = [.camera, .screen]; $0.canAsk = true }.notices
        XCTAssertEqual(n.map(\.text), ["Camera and Screen Recording are off on Lab-01."])
        XCTAssertEqual(n.first?.actions, [.askPermission])
        XCTAssertEqual(n.first?.tone, .amber)
        XCTAssertEqual(resolve { $0.missing = [.camera] }.notices.first?.actions, [])
        XCTAssertEqual(resolve { $0.missing = [.camera] }.notices.first?.text, "Camera is off on Lab-01.")
    }

    func testAllFiveCount() {
        let none = HelperPermissions()
        XCTAssertEqual(LabPlatformCopy.missing(none, .mac).count, 5)
    }

    func testInputMonitoringIsNotSaidTwice() {
        let n = resolve { $0.missing = [.inputMonitoring]; $0.inputUnavailable = true; $0.recording = true }.notices
        XCTAssertEqual(n.map(\.id), ["noInput"])
        XCTAssertEqual(resolve { $0.missing = [.inputMonitoring] }.notices.map(\.id), ["permission"])
    }

    func testNoPermissionLineWithoutALink() {
        XCTAssertEqual(resolve { $0.missing = [.camera]; $0.linkLost = true }.notices, [])
    }

    func testTheServersMissingPermissionsAreSaidByName() {
        XCTAssertEqual(LabPlatformCopy.needs(missing: ["accessibility", "input"]), "Needs Accessibility and Input Monitoring on that laptop")
        XCTAssertEqual(LabPlatformCopy.needs(missing: ["screen", "camera", "mic"]), "Needs Screen Recording, Camera, and Microphone on that laptop")
        XCTAssertEqual(LabPlatformCopy.needs(missing: nil), "")
        XCTAssertEqual(LabLaptopRules.problem(status: 409, data: Data(#"{"code":"permissions","missing":["mic"]}"#.utf8)), .permissions(["mic"]))
    }

    func testGetClipboardIsThereOnlyWhenTheLaptopOffersIt() {
        XCTAssertTrue(LabPlatformCopy.hides(.getClipboard, .mac, LabCapabilities(["clipboard.set"])))
        XCTAssertFalse(LabPlatformCopy.hides(.getClipboard, .mac, LabCapabilities(["clipboard.get"])))
        XCTAssertFalse(LabPlatformCopy.hides(.setClipboard(""), .mac, LabCapabilities(["clipboard.set"])))
    }
}
