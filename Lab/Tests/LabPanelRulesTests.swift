import XCTest

/// The session's side panel (CR47, docs/specs/lab-crew.md): its segments, and the live heatmap's choices.
final class LabPanelRulesTests: XCTestCase {
    func testFourSegmentsInOrderAndCrewFirst() {
        XCTAssertEqual(LabPanelTab.allCases.map(\.title), ["Crew", "Test", "Heatmap", "Laptop"])
        XCTAssertEqual(LabPanelTab.allCases.first, .crew)
    }

    func testClicksPointerAndGazeInAnyMix() {
        var show = LabHeatShow()
        XCTAssertTrue(show.kinds.isEmpty)
        show.set(.gaze, true)
        show.set(.clicks, true)
        XCTAssertEqual(show.ordered, [.clicks, .gaze])
        XCTAssertTrue(show.readsInput)
        show.set(.clicks, false)
        XCTAssertFalse(show.readsInput)
        XCTAssertEqual(LabHeatShow.kindsOffered, [.clicks, .pointer, .gaze])
    }

    func testEachKindHasItsOwnColour() {
        XCTAssertEqual(Set(LabHeatShow.kindsOffered.map { LabHeatShow.tint($0).description }).count, 3)
    }

    func testTheLastThirtySecondsOrSinceTheStart() {
        XCTAssertEqual(LabHeatSince.allCases.map(\.title), ["Last 30 seconds", "Since the start"])
        XCTAssertEqual(LabHeatSince.recent.fromMs(nowMs: 100_000), 70_000)
        XCTAssertEqual(LabHeatSince.start.fromMs(nowMs: 100_000), Int.min)
    }

    func testWhatIsSaidUnderEachSwitch() {
        XCTAssertEqual(LabHeatShow.line(.clicks, clicks: 1, gaze: nil), "1 click")
        XCTAssertEqual(LabHeatShow.line(.clicks, clicks: 6, gaze: nil), "6 clicks")
        XCTAssertEqual(LabHeatShow.line(.pointer, clicks: 0, gaze: nil), "Where it rests")
        XCTAssertEqual(LabHeatShow.line(.gaze, clicks: 0, gaze: .good), "Calibrated, good")
        XCTAssertEqual(LabHeatShow.line(.gaze, clicks: 0, gaze: nil), "Not calibrated. Calibrate gaze in Test.")
    }

    func testOldSessionFilesStillRead() throws {
        let old = try JSONDecoder().decode(LabSessionOptions.self, from: Data(#"{"recordCamera":false}"#.utf8))
        XCTAssertFalse(old.recordCamera)
        XCTAssertTrue(old.recordMic)
    }

    func testOnlyTheLaptopsOwnPowerModesAreShown() {
        XCTAssertEqual(LabPowerMode.offered(["auto", "low"]).map(\.title), ["Low power", "Automatic"])
        XCTAssertEqual(LabPowerMode.offered(nil), [])
    }
}
