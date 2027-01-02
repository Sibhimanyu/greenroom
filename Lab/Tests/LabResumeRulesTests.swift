import XCTest

final class LabResumeRulesTests: XCTestCase {
    func testAStopByTheTesterReadsAsStoppedSharing() {
        XCTAssertEqual(LabResumeRules.interrupted(machine: "Lab-01", source: "screen", code: "user_stopped"), "Lab-01 stopped sharing. Resuming\u{2026}")
        XCTAssertEqual(LabResumeRules.resumed(machine: "Lab-01", source: "screen", stoppedCode: "user_stopped"), "Lab-01 stopped sharing. Resumed")
    }

    func testOtherStopsNameTheSource() {
        for (source, code) in [("screen", "failed"), ("camera", "interrupted"), ("mic", "failed"), ("sound", "something_new")] {
            XCTAssertEqual(LabResumeRules.interrupted(machine: "Lab-01", source: source, code: code), "Lab-01: \(source) interrupted. Resuming\u{2026}")
            XCTAssertEqual(LabResumeRules.resumed(machine: "Lab-01", source: source, stoppedCode: code), "Lab-01: \(source) back")
        }
        XCTAssertEqual(LabResumeRules.resumed(machine: "Lab-01", source: "camera", stoppedCode: nil), "Lab-01: camera back")
    }

    func testNetworkRestored() {
        XCTAssertEqual(LabResumeRules.networkRestored(machine: "Lab-01", detail: "Wi-Fi was turned off; turned back on", offSeconds: 12),
                       "Lab-01: Wi-Fi was turned off. It came back after 12 s.")
        XCTAssertEqual(LabResumeRules.networkRestored(machine: "Lab-01", detail: "", offSeconds: nil), "Lab-01: Wi-Fi restored")
    }

    func testASwitchBackIsShownLikeARestore() {
        XCTAssertTrue(LabResumeRules.networkKinds.contains("network_switched_back"))
        XCTAssertEqual(LabResumeRules.networkRestored(machine: "Lab-01", detail: "Tried to join another network; back on Lab", offSeconds: 9),
                       "Lab-01: Tried to join another network. Back on Lab after 9 s.")
    }

    func testTheThreeLinesOfAgent016Decode() {
        let lost = #"{"type":"device.lost","device":"screen","reason":"The screen capture stopped: The user stopped the stream","code":"user_stopped","resuming":true}"#
        XCTAssertEqual(LabAgentMessage.parse(lost), .relayed(.deviceLost(device: "screen", reason: "The screen capture stopped: The user stopped the stream",
                                                                         code: "user_stopped", resuming: true)))
        let back = #"{"type":"device.connected","device":"screen","detail":"Display 1, 1920\u00d71080","code":"resumed"}"#
        XCTAssertEqual(LabAgentMessage.parse(back), .relayed(.deviceConnected(device: "screen", detail: "Display 1, 1920\u{00D7}1080", code: "resumed")))
        let network = #"{"type":"device.notice","kind":"network_restored","detail":"Wi-Fi was turned off; turned back on","off_seconds":12}"#
        XCTAssertEqual(LabAgentMessage.parse(network), .notice(kind: "network_restored", detail: "Wi-Fi was turned off; turned back on", offSeconds: 12, ageSeconds: nil))
        XCTAssertEqual(LabAgentMessage.parse(network.replacingOccurrences(of: "12}", with: "12,\"age_s\":90}")),
                       .notice(kind: "network_restored", detail: "Wi-Fi was turned off; turned back on", offSeconds: 12, ageSeconds: 90))
    }

    func testAnOlderAgentSendsNeitherField() {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.lost","device":"mic","reason":"denied"}"#),
                       .relayed(.deviceLost(device: "mic", reason: "denied", code: nil, resuming: false)))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.connected","device":"mic"}"#),
                       .relayed(.deviceConnected(device: "mic", detail: nil, code: nil)))
    }

    func testTheNewFieldsSurviveEncoding() {
        for message in [HostMessage.deviceLost(device: "camera", reason: "gone", code: "failed", resuming: true),
                        .deviceConnected(device: "camera", detail: nil, code: "resumed")] {
            XCTAssertEqual(LabAgentMessage.parse(LabWire.host(message)), .relayed(message))
        }
    }

    func testTheLogNamesTheMachineAndSourceAndExports() {
        let events = [LabEventRules.captureStopped(source: "screen", code: "user_stopped", at: 10, device: "d1"),
                      LabEventRules.captureResumed(source: "screen", at: 20, device: "d1"),
                      LabEventRules.networkRestored(detail: "Wi-Fi was turned off; turned back on", offSeconds: 12, at: 30, device: "d1")]
        let rows = LabLogExport.rows(takes: [("Take 1", events, [])], deviceNames: ["d1": "Lab-01"])
        XCTAssertEqual(rows.map(\.event), ["capture.stopped", "capture.resumed", "network.restored"])
        XCTAssertEqual(rows.map(\.text), ["Lab-01 stopped sharing the screen", "Lab-01: screen resumed",
                                          "Lab-01: Wi-Fi was turned off. It came back after 12 s."])
        XCTAssertEqual(rows.map(\.actor), ["tester", "tester", "tester"])
        XCTAssertEqual(rows[0].detail, "user_stopped")
        XCTAssertEqual(LabEventRules.decodeList(LabEventRules.encodeList(events)!), events)
    }
}
