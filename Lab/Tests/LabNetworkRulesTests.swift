import XCTest

final class LabNetworkRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let locked = LabNetworkReport(ssid: "Lab", saved: ["Lab", "Studio"], locked: true, labSSID: "Lab")
    private func time(_: Date) -> String { "2:30 PM" }

    func testTheReportDecodes() {
        let text = #"{"type":"device.network","ssid":"Lab","saved":["Lab","Studio"],"locked":true,"lab_ssid":"Lab"}"#
        XCTAssertEqual(LabAgentMessage.parse(text), .network(locked))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.network","saved":[],"locked":false,"allowed_until":1000600}"#),
                       .network(LabNetworkReport(allowedUntil: 1_000_600)))
    }

    func testTheRequestsAreTheseAndCarryNoPassword() {
        XCTAssertEqual(LabWire.network(.allow(minutes: 10)), #"{"minutes":10,"type":"network.allow_changes"}"#)
        XCTAssertEqual(LabWire.network(.lockNow), #"{"off":true,"type":"network.allow_changes"}"#)
        XCTAssertEqual(LabWire.network(.switchTo("Studio 5G")), #"{"ssid":"Studio 5G","type":"network.switch"}"#)
    }

    func testALockedMachineSaysSoAndOffersTenMinutes() {
        XCTAssertEqual(LabNetworkRules.lockLine(locked, now: now, time: time), "Locked to Lab")
        XCTAssertEqual(LabNetworkRules.lockSymbol(locked, now: now), "lock.fill")
        XCTAssertEqual(LabNetworkRules.lockRequest(locked, now: now)?.request, .allow(minutes: 10))
        XCTAssertEqual(LabNetworkRules.choices(locked), ["Studio"])
    }

    func testWhileAllowedItOffersLockNowUntilTheTimeIsUp() {
        var report = locked
        report.locked = false
        report.allowedUntil = 1_000_600
        XCTAssertEqual(LabNetworkRules.lockLine(report, now: now, time: time), "Tester can change Wi-Fi until 2:30 PM")
        XCTAssertEqual(LabNetworkRules.lockRequest(report, now: now)?.request, .lockNow)
        XCTAssertFalse(LabNetworkRules.isAllowed(report, now: Date(timeIntervalSince1970: 1_000_600)))
    }

    func testAMachineWhoseLockIsOffOffersNeither() {
        let report = LabNetworkReport(saved: ["Lab"])
        XCTAssertEqual(LabNetworkRules.lockLine(report, now: now, time: time), "Not locked")
        XCTAssertNil(LabNetworkRules.lockRequest(report, now: now))
        XCTAssertEqual(LabNetworkRules.current(report), "Not known")
    }

    func testTheConfirmWords() {
        XCTAssertEqual(LabNetworkRules.switchTitle(machine: "Lab-02", ssid: "Studio"), "Switch Lab-02 to Studio?")
        XCTAssertEqual(LabNetworkRules.switchMessage, "It comes back by itself if it can\u{2019}t reach this Mac.")
    }

    func testEveryNetworkNoticeIsShownAndNoZeroSeconds() {
        for kind in ["network_restored", "network_switched_back", "network_switched", "network_switch_failed"] {
            XCTAssertTrue(LabResumeRules.networkKinds.contains(kind), kind)
        }
        XCTAssertEqual(LabResumeRules.networkRestored(machine: "Lab-02", detail: "Switched to Studio", offSeconds: 0), "Lab-02: Switched to Studio")
    }

    func testRequestsAreLoggedAndExport() {
        let events = [LabEventRules.network(.allow(minutes: 10), at: 10, device: "d1"),
                      LabEventRules.network(.switchTo("Studio"), at: 20, device: "d1"),
                      LabEventRules.network(.lockNow, at: 30, device: "d1")]
        let rows = LabLogExport.rows(takes: [("Take 1", events, [])], deviceNames: ["d1": "Lab-02"])
        XCTAssertEqual(rows.map(\.event), ["network.allow", "network.switch", "network.lock"])
        XCTAssertEqual(rows.map(\.text), ["Lab-02: tester may change Wi-Fi for 10 min", "Lab-02: asked to switch Wi-Fi to Studio", "Lab-02: Wi-Fi locked again"])
        XCTAssertEqual(rows.map(\.actor), ["observer", "observer", "observer"])
        XCTAssertEqual(LabEventRules.decodeList(LabEventRules.encodeList(events)!), events)
    }
}
