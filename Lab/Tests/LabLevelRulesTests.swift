import XCTest

final class LabLevelRulesTests: XCTestCase {
    func testClampAndPercent() {
        XCTAssertEqual(LabLevelRules.clamp(-1), 0)
        XCTAssertEqual(LabLevelRules.clamp(2), 1)
        XCTAssertEqual(LabLevelRules.clamp(.nan), 0)
        XCTAssertEqual(LabLevelRules.percent(0.456), "46%")
    }

    func testAnOlderAgentHasNoSliders() {
        XCTAssertTrue(LabLevelRules.blockReason(name: "Mac", connected: true, levels: nil)!.contains("0.1.3"))
        XCTAssertNotNil(LabLevelRules.blockReason(name: "Mac", connected: true, levels: LabDeviceLevels()))
        XCTAssertTrue(LabLevelRules.blockReason(name: "Mac", connected: false, levels: nil)!.contains("not connected"))
        XCTAssertNil(LabLevelRules.blockReason(name: "Mac", connected: true, levels: LabDeviceLevels(volume: 0.5, muted: false)))
    }

    func testLevelsFromAndToTheWire() throws {
        let text = #"{"type":"device.levels","volume":0.5,"muted":true}"#
        XCTAssertEqual(LabAgentMessage.parse(text), .relayed(.deviceLevels(volume: 0.5, muted: true, brightness: nil)))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.levels"}"#), .relayed(.deviceLevels(volume: nil, muted: nil, brightness: nil)))
        for message in [HostMessage.deviceSetVolume(level: 0.25, muted: false), .deviceSetBrightness(level: 1)] {
            XCTAssertEqual(try JSONDecoder().decode(HostMessage.self, from: Data(LabWire.host(message).utf8)), message)
        }
        XCTAssertTrue(LabWire.host(.deviceSetVolume(level: 0.25, muted: false)).contains("\"device.set_volume\""))
        XCTAssertTrue(LabWire.host(.deviceSetBrightness(level: 1)).contains("\"device.set_brightness\""))
    }
}
