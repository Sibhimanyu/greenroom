import XCTest

/// The control stream of a Mac in a lab's session (PROTOCOL.md 18).
final class LabMemberWireTests: XCTestCase {
    func testEverythingSentIsNumberedAndTimed() {
        XCTAssertEqual(LabMemberRules.stamp(#"{"type":"identify"}"#, n: 3, atMs: 1200), #"{"at":1200,"n":3,"type":"identify"}"#)
    }

    func testWhatTheLaptopOffersBecomesWhatTheScreensRead() {
        let names = LabMemberRules.capabilities(caps: ["draw", "point", "ask", "calibrate"], commands: ["power.mode", "power.lock"])
        XCTAssertEqual(Set(names), ["power.mode", "power.lock", "system_audio", "pointer", "permissions.ask", "calibrate"])
    }

    func testWhatOnlyAMemberIsTold() {
        XCTAssertEqual(LabMemberSays.parse(#"{"type":"ready","caps":["heat"],"commands":[]}"#), .ready(caps: ["heat"], commands: []))
        XCTAssertEqual(LabMemberSays.parse(#"{"type":"bye","reason":"role"}"#), .bye("role"))
        XCTAssertEqual(LabMemberSays.parse(#"{"type":"heat.click","t":5,"x":0.5,"y":0.25}"#), .heatClick(t: 5, x: 0.5, y: 0.25))
        XCTAssertEqual(LabMemberSays.parse(#"{"type":"heat.state","input":"blocked"}"#), .heatState(blocked: true))
        XCTAssertNil(LabMemberSays.parse(#"{"type":"device.info"}"#))
    }

    func testThePointersSumIsPlacedInItsCells() {
        let points = LabMemberRules.pointer([[49, 2], [9999, 1]], columns: 48, rows: 27)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].x, 1.5 / 48, accuracy: 1e-9)
        XCTAssertEqual(points[0].y, 1.5 / 27, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(LabMemberRules.pointer([[0, 100_000]], columns: 48, rows: 27, limit: 300).count, 300)
    }

    func testWhatIsHeldIsSaidUntilItIsLetGo() {
        var held = LabHeld()
        held.key("a", down: true)
        held.button("left", down: true)
        XCTAssertEqual(held.message, #"{"buttons":["left"],"keys":["a"],"type":"control.hold"}"#)
        held.key("a", down: false)
        held.button("left", down: false)
        XCTAssertTrue(held.isEmpty)
    }
}
