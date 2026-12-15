import XCTest

/// The wording of the scan-to-join sheets ("Add a phone camera", "Invite a co-host").
final class ScanToJoinRulesTests: XCTestCase {
    private func status(problem: String? = nil, firewall: String? = nil, name: String? = nil, sending: Bool = false, ever: Bool = false) -> ScanStatus {
        ScanToJoinRules.phoneStatus(problem: problem, firewallLine: firewall, phoneName: name, sending: sending, everConnected: ever)
    }

    func testWaitingUntilAPhoneSends() {
        XCTAssertEqual(status().text, "Waiting for a phone\u{2026}")
        XCTAssertEqual(status(name: "iPhone", sending: false).text, "Waiting for a phone\u{2026}")
    }

    func testConnectedNamesThePhone() {
        XCTAssertEqual(status(name: "Sibhi\u{2019}s iPhone", sending: true, ever: true), .connected(name: "Sibhi\u{2019}s iPhone"))
        XCTAssertEqual(status(name: "Sibhi\u{2019}s iPhone", sending: true).text, "Sibhi\u{2019}s iPhone connected")
        XCTAssertEqual(status(name: "  ", sending: true).text, "Phone connected", "no name: a plain word, not an empty gap")
    }

    func testAPhoneThatCameAndWentSaysSo() {
        XCTAssertEqual(status(ever: true).text, "Phone stopped sending")
    }

    func testProblemsWinOverEverythingElse() {
        XCTAssertEqual(status(problem: "No network", firewall: "Firewall", name: "iPhone", sending: true), .problem("No network"))
        XCTAssertEqual(status(firewall: "Firewall", name: "iPhone", sending: true), .problem("Firewall"))
    }

    func testTheWordsAreShort() {
        XCTAssertEqual(ScanToJoinRules.addPhoneTitle, "Add a phone camera")
        XCTAssertEqual(ScanToJoinRules.coHostWaiting, "Waiting for someone to scan\u{2026}")
        XCTAssertTrue(ScanToJoinRules.phoneHelpWarning.contains("Show Details"), "the certificate hint must stay")
    }
}
