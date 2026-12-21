import XCTest

final class LabDeviceRulesTests: XCTestCase {
    private func device(_ id: String, _ name: String, kind: LabDeviceKind = .agent) -> LabPairedDevice {
        LabPairedDevice(id: id, name: name, kind: kind, pairedAt: 0)
    }
    private func status(reachable: Bool = true, linked: Bool = false, wired: Bool = true) -> LabAgentStatus {
        LabAgentStatus(reachable: reachable, linked: linked, system: "macOS 15", wiredUp: wired)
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
        let demo = device("x", "This Mac (demo)", kind: .demo)
        XCTAssertEqual(LabDeviceRules.detail(device: demo, status: status()), "Built into this Mac \u{00B7} macOS 15")
        XCTAssertEqual(LabDeviceRules.detail(device: device("y", "PC"), status: status(wired: false)), "macOS 15 \u{00B7} Wired link down")
        XCTAssertEqual(LabDeviceRules.detail(device: device("y", "PC"), status: nil), "Not found on the lab network")
    }

    func testAddingAndRemoving() {
        let a = device("a", "A")
        XCTAssertEqual(LabDeviceRules.adding(a, to: [a]).count, 1)
        XCTAssertEqual(LabDeviceRules.adding(device("b", "B"), to: [a]).map(\.id), ["a", "b"])
        XCTAssertEqual(LabDeviceRules.removing(id: "a", from: [a]), [])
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
