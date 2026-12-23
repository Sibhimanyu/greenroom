import XCTest

/// The machine window's confirms, the words for `device.info`, the tester's screens and what may be sent.
final class LabMachineControlRulesTests: XCTestCase {
    func testOnlyTheDestructiveOnesAsk() {
        for command: LabCommand in [.lock, .displaySleep, .sleep, .keepAwake(true), .quitApp(bundleID: "a"), .getClipboard] {
            XCTAssertNil(LabConfirmRules.confirm(command, machine: "Lab-02"), command.name)
        }
        for command: LabCommand in [.restart, .shutDown, .logOut] {
            let ask = LabConfirmRules.confirm(command, machine: "Lab-02")
            XCTAssertTrue(ask?.title.contains("Lab-02") == true, command.name)
            XCTAssertNil(ask?.recordingWarning)
        }
        XCTAssertEqual(LabConfirmRules.confirm(.forceQuitApp(bundleID: "com.figma"), machine: "Lab-02", appName: "Figma")?.title,
                       "Force quit Figma on Lab-02?")
    }

    func testARecordingMachineAsksASecondTime() {
        let one = LabConfirmRules.confirm(.restart, machine: "Lab-02", recording: "04:12")
        XCTAssertEqual(one?.recordingWarning, "Lab-02 is being recorded (04:12). This stops and saves the recording.")
        XCTAssertEqual(one?.recordingBox, "Stop the recording and restart")
        let three = LabConfirmRules.confirm(.shutDown, machine: "Lab-02", recording: "04:12", recordedCount: 3)
        XCTAssertTrue(three?.recordingWarning?.contains("all 3 machines") == true)
        XCTAssertNil(LabConfirmRules.confirm(.forceQuitApp(bundleID: "a"), machine: "Lab-02", recording: "04:12")?.recordingWarning)
    }

    func testSignalStrengthInWords() {
        XCTAssertNil(LabMachineInfoRules.wifiWords(rssi: nil))
        XCTAssertEqual([-40, -50, -51, -65, -66, -75, -76].map { LabMachineInfoRules.wifiWords(rssi: $0) },
                       ["excellent", "excellent", "good", "good", "fair", "fair", "weak"])
    }

    func testInfoLines() {
        XCTAssertEqual(LabMachineInfoRules.batteryLine(percent: 82, charging: true, onAC: true), "82% \u{00B7} charging")
        XCTAssertEqual(LabMachineInfoRules.batteryLine(percent: 82, charging: false, onAC: false), "82% \u{00B7} on battery")
        XCTAssertEqual(LabMachineInfoRules.chipLine(chip: "Apple M3", memoryBytes: 17_179_869_184), "Apple M3 \u{00B7} 16 GB")
        XCTAssertEqual(LabMachineInfoRules.diskLine(free: 141_000_000_000, total: 256_000_000_000), "141 GB of 256 GB")
        XCTAssertNil(LabMachineInfoRules.diskLine(free: nil, total: 1))
    }

    func testDisplaysPutTheMainOneFirstAndNameThem() {
        func screen(_ id: UInt32, main: Bool, builtin: Bool) -> DisplayDetails {
            DisplayDetails(id: id, width: 1440, height: 900, pixelWidth: 2880, pixelHeight: 1800, scale: 2, main: main, builtin: builtin)
        }
        let all = LabMachineInfoRules.displays([screen(2, main: false, builtin: false), screen(1, main: true, builtin: true),
                                                screen(3, main: false, builtin: false)])
        XCTAssertEqual(all.map(\.id), [1, 2, 3])
        XCTAssertEqual(all.map(\.name), ["Built-in display", "External display", "External display 2"])
        XCTAssertEqual(all[0].menuTitle, "Built-in display (2880 \u{00D7} 1800)")
        XCTAssertTrue(LabMachineInfoRules.displays(nil).isEmpty)
    }

    func testFactsAreFilledFromTheReportAndTheHolder() {
        var system = SystemDetails()
        system.modelName = "MacBook Air"; system.batteryPercent = 40; system.screenLocked = true
        let facts = LabMachineInfoRules.facts(LabMachineFacts(), info: LabDeviceInfo(system: system), holder: nil)
        XCTAssertEqual(facts.model, "MacBook Air")
        XCTAssertEqual(facts.batteryPercent, 40)
        XCTAssertTrue(facts.locked)
        XCTAssertNil(facts.controlledBy)
        XCTAssertTrue(LabMachineInfoRules.facts(LabMachineFacts(), info: LabDeviceInfo(atLoginWindow: true), holder: nil).locked)
        XCTAssertEqual(LabMachineInfoRules.facts(LabMachineFacts(), info: nil, holder: "Control room B").controlledBy, "Control room B")
    }

    func testWhatMayBeSent() {
        XCTAssertNil(LabSendRules.typeBlockReason("caf\u{00E9} \u{20B9}"))
        XCTAssertNotNil(LabSendRules.typeBlockReason(""))
        XCTAssertNotNil(LabSendRules.typeBlockReason(String(repeating: "a", count: 4001)))
        XCTAssertNotNil(LabSendRules.clipboardBlockReason(nil))
        XCTAssertNotNil(LabSendRules.clipboardBlockReason(String(repeating: "a", count: 65 * 1024)))
        XCTAssertNil(LabSendRules.clipboardBlockReason("hello"))
        XCTAssertEqual(LabSendRules.url(" example.com/a "), "https://example.com/a")
        XCTAssertEqual(LabSendRules.url("http://fern.test"), "http://fern.test")
        for bad in ["", "two words", "file:///etc/passwd", "ftp://x.test", "https://"] { XCTAssertNil(LabSendRules.url(bad), bad) }
    }
}

final class LabInspectorRulesTests: XCTestCase {
    func testOnlyALinkedMachineWithoutTheControlsNeedsAnUpdate() {
        XCTAssertTrue(LabInspectorRules.needsUpdate(connected: true, linked: true, canListApps: false))
        XCTAssertFalse(LabInspectorRules.needsUpdate(connected: true, linked: true, canListApps: true))
        XCTAssertFalse(LabInspectorRules.needsUpdate(connected: false, linked: false, canListApps: false))
    }

    func testTheHintLeavesPointingOutWhenTheMachineCannot() {
        XCTAssertEqual(LabWindowHint.words(canPoint: true), "Press P to point, D to draw (\u{21E7}\u{2318}D in Control), \u{2303}\u{2318}F for full screen")
        XCTAssertEqual(LabWindowHint.words(canPoint: false), "Press D to draw (\u{21E7}\u{2318}D in Control), \u{2303}\u{2318}F for full screen")
    }
}
