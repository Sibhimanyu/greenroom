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

    func testBluetoothShowsOnlyWhenOfferedAndKnown() {
        let on = LabDeviceLevels(bluetooth: true)
        XCTAssertEqual(LabBluetoothRules.state(["bluetooth"], on), true)
        XCTAssertEqual(LabBluetoothRules.state(["bluetooth"], LabDeviceLevels(bluetooth: false)), false)
        XCTAssertNil(LabBluetoothRules.state(["power.lock"], on), "not advertised")
        XCTAssertNil(LabBluetoothRules.state(["bluetooth"], LabDeviceLevels(volume: 1, muted: false)), "not said yet")
        XCTAssertNil(LabBluetoothRules.state(["bluetooth"], nil))
        XCTAssertFalse(on.isEmpty)
    }

    func testBluetoothSummaryForSeveralMachines() {
        XCTAssertEqual(LabBluetoothRules.summary([true]), "On now")
        XCTAssertEqual(LabBluetoothRules.summary([true, true, true]), "All 3 are on")
        XCTAssertEqual(LabBluetoothRules.summary([false, false]), "All 2 are off")
        XCTAssertEqual(LabBluetoothRules.summary([true, false, true]), "2 on, 1 off")
    }

    func testBluetoothOnTheWire() throws {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.levels","bluetooth":false}"#),
                       .relayed(.deviceLevels(volume: nil, muted: nil, brightness: nil, bluetooth: false)))
        let set = HostMessage.deviceSetBluetooth(on: true)
        XCTAssertEqual(try JSONDecoder().decode(HostMessage.self, from: Data(LabWire.host(set).utf8)), set)
        XCTAssertTrue(LabWire.host(set).contains("\"device.set_bluetooth\""))
    }
}
