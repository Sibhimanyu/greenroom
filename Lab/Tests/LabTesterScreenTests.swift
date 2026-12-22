import XCTest

/// Identify and gaze.skipped on the host side (PROTOCOL.md 6.9, 6.10) and the calibration plan the helper's timeline implies.
final class LabTesterScreenTests: XCTestCase {
    func testIdentifyWire() throws {
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(LabWire.identify(testerLabel: "Tester 2").utf8)) as? NSDictionary)
        XCTAssertEqual(o, ["type": "identify", "tester_label": "Tester 2"] as NSDictionary)
        let long = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(LabWire.identify(testerLabel: String(repeating: "x", count: 200)).utf8)) as? NSDictionary)
        XCTAssertEqual((long["tester_label"] as? String)?.count, 60)
    }

    func testGazeSkippedIsReadFromTheRelay() {
        let parsed = LabAgentMessage.parse(#"{"type":"gaze.skipped","calibration_id":"c7"}"#)
        guard case .relayed(let m)? = parsed, case .gazeSkipped(let id) = m else { return XCTFail("\(String(describing: parsed))") }
        XCTAssertEqual(id, "c7")
    }

    func testThePlanIsTheHelpersOrderAndWaitsForTheIntro() {
        XCTAssertEqual(LabGazePlan.points.count, 9)
        XCTAssertEqual(LabGazePlan.points[0].x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(LabGazePlan.points[1].x, 0.08, accuracy: 1e-9)
        // 3 s intro + 0.6 s lead-in + 9 dots of 1.5 s + 5 s slack
        XCTAssertEqual(LabGazePlan.timeoutSeconds(), 3.0 + 0.6 + 13.5 + 5, accuracy: 1e-9)
    }
}
