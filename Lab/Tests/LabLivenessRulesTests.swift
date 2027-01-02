import XCTest

final class LabLivenessRulesTests: XCTestCase {
    func testThresholds() {
        XCTAssertEqual(LabLivenessRules.state(silence: 0), .alive)
        XCTAssertEqual(LabLivenessRules.state(silence: 4.9), .alive)
        XCTAssertEqual(LabLivenessRules.state(silence: 5), .notResponding)
        XCTAssertEqual(LabLivenessRules.state(silence: 14.9), .notResponding)
        XCTAssertEqual(LabLivenessRules.state(silence: 15), .dead)
        XCTAssertFalse(LabLivenessRules.stalled(sinceLastCheck: LabLivenessRules.checkInterval))
        XCTAssertTrue(LabLivenessRules.stalled(sinceLastCheck: 30), "a sleeping host Mac does not blame the device")
    }

    func testLabels() {
        XCTAssertEqual(LabLivenessRules.seconds(since: 100, now: 112.8), 12)
        XCTAssertEqual(LabLivenessRules.seconds(since: 100, now: 99), 0)
        XCTAssertEqual(LabLivenessRules.label(seconds: 12, linked: true), "Not responding \u{00B7} 12 s")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(LabLivenessRules.lost("Lab-01", since: Date(timeIntervalSince1970: 12 * 3600 + 11 * 60 + 40), calendar: utc),
                       "Lab-01 has not been heard since 12:11\u{00A0}PM")
        XCTAssertEqual(LabLivenessRules.label(seconds: 20, linked: false), "Reconnecting \u{00B7} 20 s")
    }

    func testCardState() {
        var i = LabMachineState.Input()
        i.reachable = true; i.linked = true
        XCTAssertEqual(LabMachineState.resolve(i), .running)
        i.silentSeconds = 6
        XCTAssertEqual(LabMachineState.resolve(i), .notResponding(seconds: 6))
        XCTAssertEqual(LabMachineState.resolve(i).dot, .warning)
        i.linked = false; i.problem = "The link was lost."; i.silentSeconds = 16
        XCTAssertEqual(LabMachineState.resolve(i), .reconnecting(seconds: 16))
        i.reachable = false
        XCTAssertEqual(LabMachineState.resolve(i), .offline)
        i.reachable = true; i.recordingMs = 1000
        XCTAssertEqual(LabMachineState.resolve(i), .recording(ms: 1000), "the take goes on")
    }

    func testNoStaleNumbersWhileSilent() {
        var facts = LabMachineFacts()
        facts.wifi = "good"; facts.batteryPercent = 80
        XCTAssertEqual(LabMachineText.statusLine(facts: facts, roundTripMs: 9, offlineWords: nil, silent: true), "\u{2014}")
    }

    func testBenignSourceReasons() {
        for reason in ["", "none", "stopped", "idle", "unsupported"] {
            XCTAssertTrue(LabSourceRules.isBenign(source: "sound", reason: reason), reason)
        }
        XCTAssertTrue(LabSourceRules.isBenign(source: "mic", reason: "none"))
        XCTAssertTrue(LabSourceRules.isBenign(source: "speaker", reason: "stopped"))
        XCTAssertFalse(LabSourceRules.isBenign(source: "sound", reason: "denied"))
        XCTAssertFalse(LabSourceRules.isBenign(source: "camera", reason: "unavailable"))
        XCTAssertFalse(LabSourceRules.isBenign(source: "screen", reason: "stopped"))
        XCTAssertFalse(LabSourceRules.isBenign(source: "helper", reason: ""))
    }
}
