import XCTest

final class LabControlModeRulesTests: XCTestCase {
    func testWhatTakingControlOpens() {
        XCTAssertTrue(LabControlOpens.opensFullScreen(.fullScreen, optionHeld: false))
        XCTAssertFalse(LabControlOpens.opensFullScreen(.fullScreen, optionHeld: true))
        XCTAssertFalse(LabControlOpens.opensFullScreen(.window, optionHeld: false))
        XCTAssertTrue(LabControlOpens.opensFullScreen(.window, optionHeld: true))
    }

    private func captured() -> LabCaptureRules {
        var r = LabCaptureRules()
        XCTAssertEqual(r.clickedInside(), .captured)
        return r
    }

    func testAClickCapturesOnce() {
        var r = LabCaptureRules()
        XCTAssertFalse(r.captured)
        XCTAssertEqual(r.clickedInside(), .captured)
        XCTAssertEqual(r.clickedInside(), .none)
        XCTAssertEqual(r.release(), .released)
        XCTAssertEqual(r.release(), .none)
    }

    func testControlOptionPressedAndReleasedGivesTheKeyboardBack() {
        var r = captured()
        XCTAssertEqual(r.flags([.control]), .none)
        XCTAssertEqual(r.flags([.control, .option]), .none, "not until it is let go")
        XCTAssertTrue(r.captured)
        XCTAssertEqual(r.flags([.option]), .released)
        XCTAssertFalse(r.captured)
        var both = captured()
        _ = both.flags([.control, .option])
        XCTAssertEqual(both.flags([]), .released, "both let go at once")
    }

    func testAChordWithControlOptionGoesToTheTester() {
        var r = captured()
        _ = r.flags([.control, .option])
        r.used()                       // a key, or a mouse button
        XCTAssertEqual(r.flags([.control]), .none)
        XCTAssertEqual(r.flags([]), .none)
        XCTAssertTrue(r.captured)
        _ = r.flags([.control, .option])
        XCTAssertEqual(r.flags([.control, .option, .command]), .none)
        XCTAssertEqual(r.flags([.control, .option]), .none, "it is armed again when only the two are down")
        XCTAssertTrue(r.captured)
    }

    func testOneModifierAloneDoesNothing() {
        var r = captured()
        XCTAssertEqual(r.flags([.control]), .none)
        XCTAssertEqual(r.flags([]), .none)
        XCTAssertTrue(r.captured)
    }

    func testNothingHappensUncaptured() {
        var r = LabCaptureRules()
        XCTAssertEqual(r.flags([.control, .option]), .none)
        XCTAssertEqual(r.flags([]), .none)
        XCTAssertFalse(r.captured)
    }

    func testTheFirstTimeHint() {
        XCTAssertEqual(LabCaptureRules.hint(machine: "Lab-01"), "Your keyboard goes to Lab-01. Press \u{2303}\u{2325} to get it back. In full screen, hold Esc or press \u{2303}\u{2318}F to leave.")
    }

    func testSendKeysAreKeysTheDeviceKnows() {
        for key in LabSendKey.allCases {
            XCTAssertNotNil(HelperKeys.code(forName: key.stroke.name), key.title)
            XCTAssertEqual(HelperKeys.flags(from: key.stroke.modifiers).rawValue != 0, !key.stroke.modifiers.isEmpty, key.title)
        }
        XCTAssertEqual(LabSendKey.forceQuit.stroke, LabKeyStroke("Escape", ["alt", "command"]))
        XCTAssertEqual(LabSendKey.screenshot.stroke, LabKeyStroke("3", ["shift", "command"]))
        XCTAssertEqual(LabSendKey.lockScreen.symbols, "\u{2303}\u{2318}Q")
    }

    func testTypingTextAsKeys() {
        XCTAssertEqual(LabTypeRules.strokes(for: "aB 1!\n").strokes,
                       [LabKeyStroke("a"), LabKeyStroke("b", ["shift"]), LabKeyStroke("Space"), LabKeyStroke("1"), LabKeyStroke("1", ["shift"]), LabKeyStroke("Return")])
        let url = "https://fernkettle.test/a?b=1&c=%20#x_y"
        XCTAssertTrue(LabTypeRules.strokes(for: url).unsupported.isEmpty)
        for s in LabTypeRules.strokes(for: url).strokes { XCTAssertNotNil(HelperKeys.code(forName: s.name), s.name) }
        XCTAssertNil(LabTypeRules.blockReason("hello"))
        XCTAssertNotNil(LabTypeRules.blockReason(""))
        XCTAssertNotNil(LabTypeRules.blockReason(String(repeating: "a", count: LabTypeRules.maxLength + 1)))
        XCTAssertTrue(LabTypeRules.blockReason("caf\u{00E9} \u{20B9}")!.contains("\u{00E9}"))
        XCTAssertEqual(LabTypeRules.strokes(for: "\u{00E9}\u{00E9}").unsupported, ["\u{00E9}"])
    }
}
