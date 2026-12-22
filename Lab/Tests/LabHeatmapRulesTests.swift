import XCTest

final class LabHeatmapRulesTests: XCTestCase {
    private func ev(_ kind: LabEventKind, _ t: Int, id: String, title: String = "") -> LabEvent {
        var p = LabEventPayload(); p.taskID = id; p.title = title
        return LabEventRules.make(kind, at: t, payload: p)
    }

    func testGridFollowsTheScreenShape() {
        XCTAssertEqual(LabHeatmapRules.gridSize(aspect: 16.0 / 9).columns, 64)
        XCTAssertEqual(LabHeatmapRules.gridSize(aspect: 16.0 / 9).rows, 36)
        XCTAssertEqual(LabHeatmapRules.gridSize(aspect: 1.0).rows, 64)
        XCTAssertEqual(LabHeatmapRules.gridSize(aspect: .nan).rows, 36)
    }

    func testBinningExactCells() {
        let cells = LabHeatmapRules.bin([LabHeatPoint(x: 0.6, y: 0.1, weight: 3)], columns: 4, rows: 2)
        XCTAssertEqual(cells[2], 3)      // column 2 (0.6 * 4), row 0
        XCTAssertEqual(cells.reduce(0, +), 3)
        XCTAssertEqual(LabHeatmapRules.bin([LabHeatPoint(x: 1, y: 1, weight: 1)], columns: 4, rows: 2)[7], 1, "1.0 lands in the last cell")
    }

    func testBlurSpreadsAndKeepsTheTotalAwayFromEdgesAndPeaksAtTheSource() {
        var cells = [Float](repeating: 0, count: 21 * 21)
        cells[10 * 21 + 10] = 1
        let blurred = LabHeatmapRules.blur(cells, columns: 21, rows: 21, sigma: 2)
        XCTAssertEqual(blurred.reduce(0, +), 1, accuracy: 0.001)
        XCTAssertEqual(blurred.firstIndex(of: blurred.max()!), 10 * 21 + 10)
        XCTAssertGreaterThan(blurred[10 * 21 + 12], 0)
        XCTAssertEqual(blurred[10 * 21 + 12], blurred[10 * 21 + 8], accuracy: 1e-6, "symmetric")
        XCTAssertEqual(LabHeatmapRules.blur(cells, columns: 21, rows: 21, sigma: 0), cells)
    }

    func testNormaliseScalesThePeakToOneAndEmptyStaysEmpty() {
        XCTAssertEqual(LabHeatmapRules.normalise([0, 2, 4]), [0, 0.5, 1])
        XCTAssertEqual(LabHeatmapRules.normalise([0, 0]), [0, 0])
        XCTAssertTrue(LabHeatmapRules.grid(points: [], aspect: 16.0 / 9, sigma: 2).isEmpty)
        let g = LabHeatmapRules.grid(points: [LabHeatPoint(x: 0.5, y: 0.5, weight: 1)], aspect: 16.0 / 9, sigma: 2)
        XCTAssertEqual(g.values.max(), 1)
        XCTAssertEqual(g.values.count, 64 * 36)
    }

    func testClicksWeighOneEachAndFilterByRange() {
        let clicks = [LabPointerClick(t: 100, x: 0.1, y: 0.1, button: "left"), LabPointerClick(t: 5000, x: 0.9, y: 0.9, button: "left")]
        XCTAssertEqual(LabHeatmapRules.clickPoints(clicks).map(\.weight), [1, 1])
        let range = LabHeatRange(id: "t", title: "T", startMs: 4000, endMs: 6000)
        XCTAssertEqual(LabHeatmapRules.clickPoints(clicks, range: range).map(\.x), [0.9])
        XCTAssertTrue(range.contains(4000)); XCTAssertFalse(range.contains(6000))
    }

    func testPointerWeighsDwellTimeCappedAtTwoSeconds() {
        let samples = [LabHeatmapRules.Sample(t: 0, x: 0.1, y: 0.1), .init(t: 500, x: 0.2, y: 0.2), .init(t: 10_500, x: 0.3, y: 0.3)]
        let w = LabHeatmapRules.dwellPoints(samples).map(\.weight)
        XCTAssertEqual(w[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(w[1], 2.0, accuracy: 1e-9, "ten idle seconds count for two")
        XCTAssertEqual(w[2], 0.1, accuracy: 1e-9, "the last one counts one sample interval")
    }

    func testDwellIsClippedToTheRange() {
        let samples = [LabHeatmapRules.Sample(t: 0, x: 0.1, y: 0.1), .init(t: 1500, x: 0.2, y: 0.2), .init(t: 3000, x: 0.3, y: 0.3)]
        let range = LabHeatRange(id: "t", title: "T", startMs: 1000, endMs: 2000)
        let points = LabHeatmapRules.dwellPoints(samples, range: range)
        XCTAssertEqual(points.map(\.x), [0.1, 0.2])
        XCTAssertEqual(points[0].weight, 0.5, accuracy: 1e-9, "only 1.0 to 1.5 s of the first")
        XCTAssertEqual(points[1].weight, 0.5, accuracy: 1e-9, "only 1.5 to 2.0 s of the second")
    }

    func testRangesAreTheWholeTakeThenEachTask() {
        let events = [ev(.taskStart, 1000, id: "a", title: "Find the cart"), ev(.taskEnd, 5000, id: "a"),
                      ev(.taskStart, 6000, id: "b", title: "Check out"), ev(.taskStart, 9000, id: "c", title: "Pay")]
        let ranges = LabHeatmapRules.ranges(events: events, totalMs: 20_000)
        XCTAssertEqual(ranges.map(\.title), ["Whole take", "Find the cart", "Check out", "Pay"])
        XCTAssertEqual(ranges[1].startMs, 1000); XCTAssertEqual(ranges[1].endMs, 5000)
        XCTAssertEqual(ranges[2].endMs, 9000, "a task with no end runs to the next one's start")
        XCTAssertEqual(ranges[3].endMs, 20_000, "the last runs to the end of the take")
        XCTAssertEqual(LabHeatmapRules.ranges(events: [], totalMs: 10).map(\.id), ["whole"])
    }

    func testTheRampIsClearAtZeroOpaqueEnoughAtTheTopAndNeverGreenOrAmber() {
        XCTAssertEqual(LabHeatmapRules.color(0).a, 0)
        XCTAssertEqual(LabHeatmapRules.color(0.02).a, 0)
        XCTAssertGreaterThan(LabHeatmapRules.color(1).a, 0.8)
        var last = 0.0
        for i in 0...20 {
            let c = LabHeatmapRules.color(Double(i) / 20)
            XCTAssertGreaterThanOrEqual(c.a, last - 1e-9, "alpha never falls as the heat rises")
            last = c.a
            if c.a > 0.1 { XCTAssertFalse(c.g > c.r && c.g > c.b, "not green: brand green means something else") }
        }
        XCTAssertEqual(LabHeatmapRules.color(5), LabHeatmapRules.color(1))
    }

    func testExportNamesAndCaptionsSaySoWhenGazeIsExperimental() {
        let whole = LabHeatRange.whole
        XCTAssertEqual(LabHeatmapRules.exportName(take: "Take 2", device: "Pixel", mode: .clicks, range: whole), "Take 2 Pixel Clicks heatmap.png")
        let task = LabHeatRange(id: "task-0-a", title: "Find/the cart", startMs: 0, endMs: 1)
        let gaze = LabHeatmapRules.exportName(take: "Take 2", device: "Pixel", mode: .gaze, range: task)
        XCTAssertEqual(gaze, "Take 2 Pixel Gaze (Experimental) Find-the cart heatmap.png")
        XCTAssertTrue(LabHeatmapRules.caption(take: "Take 2", device: "Pixel", mode: .gaze, range: whole).hasSuffix("Experimental"))
        XCTAssertFalse(LabHeatmapRules.caption(take: "Take 2", device: "Pixel", mode: .clicks, range: whole).contains("Experimental"))
    }

    func testTheGazeNoteWarnsWithoutACalibrationOrWithALargeError() {
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: nil, hasGaze: true).isWarning)
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: 3, hasGaze: false).isWarning)
        let ok = LabHeatmapRules.gazeNote(calibrationErrorPercent: 7.4, hasGaze: true)
        XCTAssertFalse(ok.isWarning)
        XCTAssertTrue(ok.text.hasPrefix("Calibration error about 7% of the screen"))
        XCTAssertTrue(LabHeatmapRules.gazeNote(calibrationErrorPercent: 15.1, hasGaze: true).isWarning)
        XCTAssertFalse(LabHeatmapRules.gazeNote(calibrationErrorPercent: 15, hasGaze: true).isWarning)
    }

    func testEmptyGridWordsAndExperimentalFlag() {
        XCTAssertTrue(LabHeatmapMode.gaze.isExperimental)
        XCTAssertFalse(LabHeatmapMode.pointer.isExperimental)
        XCTAssertEqual(LabHeatmapRules.emptyWords(.clicks), "No clicks in this range.")
    }
}
