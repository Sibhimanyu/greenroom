import XCTest
@testable import GreenroomTests

/// docs/specs/stage-mode.md S18: what counts as a network change, and what the connections do about it.
final class NetworkChangeRulesTests: XCTestCase {
    private func snap(_ online: Bool = true, _ addresses: Set<String> = ["192.168.1.5"], _ ip: String? = "192.168.1.5") -> NetworkChangeRules.Snapshot {
        .init(online: online, lanAddresses: addresses, lanAddress: ip)
    }

    func testTheFirstSnapshotIsNotAChange() {
        XCTAssertEqual(NetworkChangeRules.decide(old: nil, new: snap()), .none)
    }

    func testSameNetworkIsNoChange() {
        XCTAssertEqual(NetworkChangeRules.decide(old: snap(), new: snap()), .none)
    }

    func testGoingOfflineIsLostAndDoesNotReconnect() {
        let c = NetworkChangeRules.decide(old: snap(), new: snap(false, [], nil))
        XCTAssertEqual(c, .lost)
        XCTAssertFalse(c.reconnects)
    }

    func testStayingOfflineIsNothing() {
        XCTAssertEqual(NetworkChangeRules.decide(old: snap(false, [], nil), new: snap(false, ["192.168.1.5"], nil)), .none)
    }

    func testComingBackIsReturnedAndReconnects() {
        let c = NetworkChangeRules.decide(old: snap(false, [], nil), new: snap())
        XCTAssertEqual(c, .returned)
        XCTAssertTrue(c.reconnects)
    }

    func testAnotherWifiIsChangedAndReconnects() {
        let c = NetworkChangeRules.decide(old: snap(), new: snap(true, ["10.0.0.7"], "10.0.0.7"))
        XCTAssertEqual(c, .changed)
        XCTAssertTrue(c.reconnects)
    }

    func testAVPNInterfaceWithNoLANAddressIsNotAChange() {
        // A utun comes up: the path's interfaces differ, the Mac's LAN addresses do not.
        XCTAssertEqual(NetworkChangeRules.decide(old: snap(), new: snap()), .none)
    }

    func testASecondLANAddressIsChanged() {
        XCTAssertEqual(NetworkChangeRules.decide(old: snap(), new: snap(true, ["192.168.1.5", "192.168.1.9"])), .changed)
    }

    func testAddressChangeNeedsBothAddresses() {
        XCTAssertTrue(NetworkChangeRules.addressChanged(old: snap(), new: snap(true, ["10.0.0.7"], "10.0.0.7")))
        XCTAssertFalse(NetworkChangeRules.addressChanged(old: snap(), new: snap()))
        XCTAssertFalse(NetworkChangeRules.addressChanged(old: snap(), new: snap(false, [], nil)))
        XCTAssertFalse(NetworkChangeRules.addressChanged(old: nil, new: snap()))
    }

    func testOfflineReplacesTheConnectionsOwnLine() {
        XCTAssertEqual(NetworkChangeRules.line(own: "Can\u{2019}t reach it.", offline: false), "Can\u{2019}t reach it.")
        XCTAssertEqual(NetworkChangeRules.line(own: "Can\u{2019}t reach it.", offline: true), NetworkChangeRules.noNetworkLine)
    }

    func testReturnClearsOnlyItsOwnLines() {
        XCTAssertNil(NetworkChangeRules.clearing(NetworkChangeRules.noNetworkLine, own: "x"))
        XCTAssertNil(NetworkChangeRules.clearing("x", own: "x"))
        XCTAssertEqual(NetworkChangeRules.clearing("something else", own: "x"), "something else")
        XCTAssertNil(NetworkChangeRules.clearing(nil, own: "x"))
    }

    func testPhoneLineOnlyAfterAPhoneConnected() {
        XCTAssertTrue(NetworkChangeRules.tellsAboutPhones(addressChanged: true, phoneEverConnected: true))
        XCTAssertFalse(NetworkChangeRules.tellsAboutPhones(addressChanged: true, phoneEverConnected: false))
        XCTAssertFalse(NetworkChangeRules.tellsAboutPhones(addressChanged: false, phoneEverConnected: true))
    }

    func testWordsAreSentencesWithNoClass() {
        for line in [NetworkChangeRules.noNetworkLine, NetworkChangeRules.phoneAddressChangedLine] {
            XCTAssertTrue(line.hasSuffix("."))
            XCTAssertFalse(line.lowercased().contains("class"))
        }
    }
}
