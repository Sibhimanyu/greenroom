import XCTest

final class LabTileStateRulesTests: XCTestCase {
    func testALiveTileHasNoOverlay() {
        XCTAssertNil(LabTileStateRules.overlay(link: .connected, hasScreen: true, problem: nil, takeRunning: false, wasConnected: true))
    }

    func testAProblemIsAmberAndDimsAPictureThatIsThere() {
        let o = LabTileStateRules.overlay(link: .connected, hasScreen: true, problem: "Screen recording is off on this Mac.", takeRunning: false, wasConnected: true)
        XCTAssertEqual(o?.isAmber, true)
        XCTAssertEqual(o?.dimsPicture, true)
        XCTAssertEqual(o?.text, "Screen recording is off on this Mac.")
    }

    func testWaitingForTheScreenIsQuiet() {
        let o = LabTileStateRules.overlay(link: .connected, hasScreen: false, problem: nil, takeRunning: false, wasConnected: false)
        XCTAssertEqual(o?.isAmber, false)
        XCTAssertEqual(o?.text, "Waiting for the screen\u{2026}")
    }

    func testALostDeviceIsAmberAndNamesWhatHappens() {
        let o = LabTileStateRules.overlay(link: .notConnected, hasScreen: true, problem: nil, takeRunning: true, wasConnected: true)
        XCTAssertEqual(o?.isAmber, true)
        XCTAssertTrue(o?.text.contains("Reconnecting") == true)
    }

    func testANeverSeenDeviceTurnsAmberOnlyWhileATakeRuns() {
        XCTAssertEqual(LabTileStateRules.overlay(link: .notConnected, hasScreen: false, problem: nil, takeRunning: false, wasConnected: false)?.isAmber, false)
        XCTAssertEqual(LabTileStateRules.overlay(link: .notConnected, hasScreen: false, problem: nil, takeRunning: true, wasConnected: false)?.isAmber, true)
    }

    func testDotWords() {
        XCTAssertEqual(LabTileStateRules.dot(link: .connected, problem: nil), .connected)
        XCTAssertEqual(LabTileStateRules.dot(link: .connected, problem: "x"), .problem)
        XCTAssertEqual(LabTileStateRules.dot(link: .ready, problem: nil), .waiting)
        XCTAssertEqual(LabTileStateRules.dotWords(.problem), "Problem")
    }

    func testGazeStepFollowsTheDwellAfterTheIntro() {
        XCTAssertEqual(LabGazeTileRules.step(elapsed: 0, dwellMs: 1500, total: 9), 1)
        XCTAssertEqual(LabGazeTileRules.step(elapsed: 3 + 1.6, dwellMs: 1500, total: 9), 2)
        XCTAssertEqual(LabGazeTileRules.step(elapsed: 999, dwellMs: 1500, total: 9), 9)
        XCTAssertEqual(LabGazeTileRules.progressWords(step: 4, total: 9), "Calibrating gaze\u{2026} 4 of 9")
    }

    func testGazeCaptions() {
        XCTAssertNil(LabGazeTileRules.caption(.none, label: "Tester 1"))
        XCTAssertEqual(LabGazeTileRules.caption(.done, label: "Tester 1")?.text, "Gaze calibrated")
        XCTAssertEqual(LabGazeTileRules.caption(.cutShort, label: "Ana")?.text, "Ana skipped calibration")
        let rough = LabGazeTileRules.caption(.measured(errorPercent: 22), label: "Ana")
        XCTAssertEqual(rough?.isAmber, true)
        XCTAssertEqual(LabGazeTileRules.caption(.measured(errorPercent: 6), label: "Ana")?.isAmber, false)
    }
}
