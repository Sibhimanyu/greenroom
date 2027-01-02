import XCTest

/// The permissions: what is asked, in which order, and what the control room says. The window is HelperSetupFlowTests.
final class HelperSetupRulesTests: XCTestCase {
    private let nothing = HelperPermissions()
    private let required = HelperPermissions(screen: true, camera: true, mic: true)
    private let everything = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)

    func testTheOrderAskedAndWhichAreRequired() {
        XCTAssertEqual(SetupPermission.allCases, [.camera, .microphone, .screen, .accessibility, .inputMonitoring])
        XCTAssertEqual(SetupRules.requiredMissing(nothing), SetupPermission.allCases, "a tester's laptop needs all five")
        XCTAssertEqual(SetupRules.requiredMissing(required), [.accessibility, .inputMonitoring])
        XCTAssertEqual(SetupRules.requiredMissing(required, thisMac: true), [])
        XCTAssertEqual(SetupPermission.allCases.filter(\.needsSwitch), [.screen, .accessibility, .inputMonitoring])
        XCTAssertTrue(SetupPermission.screen.settingsURL.hasSuffix("?Privacy_ScreenCapture"))
        XCTAssertTrue(SetupPermission.inputMonitoring.settingsURL.hasSuffix("?Privacy_ListenEvent"))
    }

    func testTheControlRoomsLine() {
        XCTAssertNil(SetupRules.hostNotice(nil))
        XCTAssertNil(SetupRules.hostNotice(everything))
        XCTAssertEqual(SetupRules.hostNotice(HelperPermissions(mic: true, accessibility: true, input: true)),
                       "Needs permission on this Mac: Camera, Screen Recording")
    }

    func testNames() {
        XCTAssertEqual(SetupRules.cleanName("  Grace's Mac\n", current: "x"), "Grace's Mac")
        XCTAssertNil(SetupRules.cleanName("   ", current: "x"))
        XCTAssertNil(SetupRules.cleanName("x", current: "x"))
        XCTAssertEqual(SetupRules.cleanName(String(repeating: "a", count: 90), current: "")?.count, 60)
    }
}
