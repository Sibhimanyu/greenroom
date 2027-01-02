import XCTest

/// CR44: the column's dot and words, and that only what is wrong is said.
final class LabSessionRailRulesTests: XCTestCase {
    private func state(_ connected: Bool, _ was: Bool, silent: Bool = false, recorded: Bool = false) -> (LabSessionDot, String) {
        let s = LabSessionRailRules.state(connected: connected, wasConnected: was, silent: silent, recorded: recorded, clock: "04:12")
        return (s.dot, s.words)
    }

    func testTheColumn() {
        XCTAssertTrue(state(true, true) == (.ready, ""))
        XCTAssertTrue(state(true, true, recorded: true) == (.recording, "04:12"))
        XCTAssertTrue(state(false, true, recorded: true) == (.lost, "Lost"))
        XCTAssertTrue(state(true, true, silent: true) == (.lost, "Lost"))
        XCTAssertTrue(state(false, false) == (.waiting, "Connecting"))
    }

    func testOnlyWhatIsWrong() {
        XCTAssertEqual(LabSessionRailRules.control(inControl: false, pending: false, other: nil), "No one has control")
        XCTAssertEqual(LabSessionRailRules.control(inControl: false, pending: false, other: "Lin"), "Lin has control")
        XCTAssertEqual(LabSessionRailRules.notReady(["Camera", "Input Monitoring"], inputSaid: true, inputName: "Input Monitoring").map(\.words),
                       ["Camera is not ready"])
        XCTAssertNil(LabSessionRailRules.website(wanted: false, open: false, line: nil))
        XCTAssertNil(LabSessionRailRules.website(wanted: true, open: true, line: "x"))
        XCTAssertEqual(LabSessionRailRules.website(wanted: true, open: false, line: nil), "Test website is not open")
    }
}
