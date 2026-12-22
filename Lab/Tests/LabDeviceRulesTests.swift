import XCTest

final class LabDeviceRulesTests: XCTestCase {
    private func device(_ id: String, _ name: String) -> LabPairedDevice {
        LabPairedDevice(id: id, name: name, pairedAt: 0)
    }
    private func status(reachable: Bool = true, linked: Bool = false) -> LabAgentStatus {
        LabAgentStatus(reachable: reachable, linked: linked, system: "macOS 15")
    }

    func testThreeWords() {
        XCTAssertEqual(LabDeviceRules.link(for: nil), .notConnected)
        XCTAssertEqual(LabDeviceRules.link(for: status(reachable: false)), .notConnected)
        XCTAssertEqual(LabDeviceRules.link(for: status()), .ready)
        XCTAssertEqual(LabDeviceRules.link(for: status(linked: true)), .connected)
        XCTAssertEqual([WifiLink.connected, .ready, .notConnected].map(\.title), ["Connected", "Ready", "Not connected"])
    }

    func testRowsSortConnectedFirstThenByName() {
        let devices = [device("a", "Zed"), device("b", "Amy"), device("c", "Bob"), device("d", "Cat")]
        let rows = LabDeviceRules.rows(devices: devices, statuses: ["a": status(linked: true), "b": status(), "c": status(reachable: false)])
        XCTAssertEqual(rows.map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(rows.map(\.link), [.connected, .ready, .notConnected, .notConnected])
    }

    func testDetailLines() {
        XCTAssertEqual(LabDeviceRules.detail(status: status()), "macOS 15")
        XCTAssertEqual(LabDeviceRules.detail(status: status(reachable: false)), "Not found on the network")
        XCTAssertEqual(LabDeviceRules.detail(status: nil), "Not found on the network")
    }

    func testRemoving() {
        let a = device("a", "A")
        XCTAssertEqual(LabDeviceRules.removing(id: "a", from: [a]), [])
        XCTAssertEqual(LabDeviceRules.removing(id: "b", from: [a]), [a])
    }

    func testAtMostFourDevicesPerSession() {
        XCTAssertEqual(LabDeviceRules.maxDevicesPerSession, 4)
        var picked: [String] = []
        for id in ["a", "b", "c", "d", "e"] { picked = LabDeviceRules.selecting(id, in: picked) }
        XCTAssertEqual(picked, ["a", "b", "c", "d"])
        XCTAssertNotNil(LabDeviceRules.selectBlockReason(id: "e", selected: picked))
        XCTAssertNil(LabDeviceRules.selectBlockReason(id: "a", selected: picked), "a ticked one can always be unticked")
        XCTAssertEqual(LabDeviceRules.selecting("b", in: picked), ["a", "c", "d"])
    }
}
