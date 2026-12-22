import XCTest

/// The set-up window's rules: what is asked, in which order, which step shows, when it opens, and what the control room says.
final class HelperSetupRulesTests: XCTestCase {
    private let nothing = HelperPermissions()
    private let required = HelperPermissions(screen: true, camera: true, mic: true)
    private let everything = HelperPermissions(screen: true, camera: true, mic: true, accessibility: true, input: true)

    func testTheOrderAskedAndWhichAreRequired() {
        XCTAssertEqual(SetupPermission.allCases, [.camera, .microphone, .screen, .accessibility, .inputMonitoring])
        XCTAssertEqual(SetupPermission.allCases.filter(\.required), [.camera, .microphone, .screen])
        XCTAssertEqual(SetupPermission.allCases.filter(\.needsSwitch), [.screen, .accessibility, .inputMonitoring])
        XCTAssertTrue(SetupPermission.screen.settingsURL.hasSuffix("?Privacy_ScreenCapture"))
        XCTAssertTrue(SetupPermission.inputMonitoring.settingsURL.hasSuffix("?Privacy_ListenEvent"))
    }

    func testRowStates() {
        XCTAssertEqual(SetupRules.rowState(.camera, nothing, waiting: nil), .needed)
        XCTAssertEqual(SetupRules.rowState(.camera, nothing, waiting: .camera), .waiting)
        XCTAssertEqual(SetupRules.rowState(.camera, required, waiting: .camera), .allowed, "allowed wins over waiting")
    }

    func testStepsAllowPairReady() {
        XCTAssertEqual(SetupRules.step(nothing, paired: false, skippedOptional: false), .allow)
        XCTAssertEqual(SetupRules.step(required, paired: false, skippedOptional: false), .allow, "the optional two are offered")
        XCTAssertEqual(SetupRules.step(required, paired: false, skippedOptional: true), .pair)
        XCTAssertEqual(SetupRules.step(nothing, paired: false, skippedOptional: true), .allow, "skip never skips a required one")
        XCTAssertEqual(SetupRules.step(everything, paired: nil, skippedOptional: false), .pair)
        XCTAssertEqual(SetupRules.step(everything, paired: true, skippedOptional: false), .ready)
    }

    func testWhenItOpens() {
        XCTAssertFalse(SetupRules.opensAtStart(required, paired: true), "paired and allowed: no window")
        XCTAssertTrue(SetupRules.opensAtStart(required, paired: false))
        XCTAssertTrue(SetupRules.opensAtStart(HelperPermissions(camera: true, mic: true), paired: true))
        XCTAssertFalse(SetupRules.opensAtStart(everything, paired: nil), "unknown is not unpaired")
        XCTAssertTrue(SetupRules.opensOnRequest(required, paired: true), "asked for, with an optional one missing")
        XCTAssertFalse(SetupRules.opensOnRequest(everything, paired: true))
    }

    func testAllowAllWalksInOrderAndNeverAsksTwice() {
        var asked: Set<SetupPermission> = []
        var order: [SetupPermission] = []
        while let next = SetupRules.next(nothing, asked: asked) { order.append(next); asked.insert(next) }
        XCTAssertEqual(order, SetupPermission.allCases)
        XCTAssertEqual(SetupRules.next(required, asked: []), .accessibility)
        XCTAssertNil(SetupRules.next(everything, asked: []))
        XCTAssertFalse(SetupRules.walkMovesOn(from: .screen, nothing, refused: true), "a switch is waited for")
        XCTAssertTrue(SetupRules.walkMovesOn(from: .camera, nothing, refused: true))
        XCTAssertTrue(SetupRules.walkMovesOn(from: .screen, required, refused: false))
    }

    func testTheControlRoomsLine() {
        XCTAssertNil(SetupRules.hostNotice(nil))
        XCTAssertNil(SetupRules.hostNotice(everything))
        XCTAssertEqual(SetupRules.hostNotice(HelperPermissions(mic: true, accessibility: true, input: true)),
                       "Needs permission on this Mac: Camera, Screen Recording")
    }

    func testNames() {
        XCTAssertEqual(SetupRules.cleanName("  Shree's Mac\n", current: "x"), "Shree's Mac")
        XCTAssertNil(SetupRules.cleanName("   ", current: "x"))
        XCTAssertNil(SetupRules.cleanName("x", current: "x"))
        XCTAssertEqual(SetupRules.cleanName(String(repeating: "a", count: 90), current: "")?.count, 60)
        XCTAssertEqual(SetupRules.pairInstruction(deviceName: "Lab-04"), "On the control-room Mac, open Greenroom Lab, press + Add machine, then Pair next to \u{201C}Lab-04\u{201D}.")
    }
}
