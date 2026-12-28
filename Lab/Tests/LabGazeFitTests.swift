import XCTest

/// The per-person fit, the honest error, the camera's delay and the fixation filter (R44), on made-up numbers.
final class LabGazeFitTests: XCTestCase {
    static let dots = LabGazeRules.calibrationPoints.enumerated().map {
        LabGazeDot(x: $0.element.x, y: $0.element.y, startMs: 1000 + $0.offset * 1500, endMs: 1000 + ($0.offset + 1) * 1500)
    }

    /// What a model would give for a place on the screen: a skewed, shifted copy of it.
    static func point(_ x: Double, _ y: Double) -> SIMD2<Double> { SIMD2(0.3 + 0.7 * x + 0.05 * y, -0.2 + 0.9 * y) }

    /// Frames at 10 a second while the eyes follow the dots: they take 250 ms to reach a new dot, and the camera shows
    /// them `lag` ms late. `noise` is added in turn, without chance.
    static func observations(lag: Int = 0, noise: Double = 0) -> [LabGazeObservation] {
        stride(from: 0, to: dots.last!.endMs + 800, by: 100).enumerated().map { i, t in
            let looked = dots.last { $0.startMs + 250 <= t - lag } ?? LabGazeDot(x: 0.5, y: 0.5, startMs: 0, endMs: 0)
            var p = point(looked.x, looked.y)
            p.x += noise * sin(Double(i) * 1.7); p.y += noise * cos(Double(i) * 2.3)
            return LabGazeObservation(t: t, confidence: 1, point: p)
        }
    }

    private func rows(_ observations: [LabGazeObservation], delay: Int = 0) -> [LabGazeRow] {
        LabGazeCalibration.rows(observations, dots: Self.dots, delayMs: delay) { $0.point.map { [$0.x, $0.y] } }
    }

    func testTheFitFindsTheWayBackFromTheModelsTwoNumbers() throws {
        let inputs = LabGazeRules.calibrationPoints.map { Self.point($0.x, $0.y) }
        let fit = try XCTUnwrap(LabGazeKernelFit.fit(inputs: inputs, targets: LabGazeRules.calibrationPoints.map { SIMD2($0.x, $0.y) }))
        for (x, y) in [(0.1, 0.1), (0.5, 0.5), (0.3, 0.7), (0.8, 0.2)] {
            let p = fit.predict(Self.point(x, y))
            XCTAssertEqual(p.x, x, accuracy: 0.02)
            XCTAssertEqual(p.y, y, accuracy: 0.02)
        }
        XCTAssertNil(LabGazeKernelFit.fit(inputs: [SIMD2(0, 0)], targets: [SIMD2(0, 0)]))
    }

    func testAnAxisThatNeverMovedDoesNotExplodeLater() throws {
        // Every dot gave the same second number (the scale floors at a share of the spread of the whole recording).
        let inputs = [0.1, 0.3, 0.5, 0.7, 0.9].map { SIMD2($0, 0.4) }
        let fit = try XCTUnwrap(LabGazeKernelFit.fit(inputs: inputs, targets: inputs, spread: [SIMD2(0.5, 0.1), SIMD2(0.5, 0.9)]))
        XCTAssertEqual(fit.scale.y, 0.25 * 0.4, accuracy: 1e-9)
        XCTAssertLessThan(abs(fit.predict(SIMD2(0.5, 0.9)).x - 0.5), 0.5)
    }

    func testTheHonestErrorLeavesEachDotOut() throws {
        let clean = try XCTUnwrap(LabGazeCheck.kernelError(rows(Self.observations()), aspect: 1.6))
        let noisy = try XCTUnwrap(LabGazeCheck.kernelError(rows(Self.observations(noise: 0.08)), aspect: 1.6))
        XCTAssertLessThan(clean, 2)
        XCTAssertGreaterThan(noisy, clean + 2)
        // A dot the others cannot reach is an error, however well the fit would do on it when trained on it.
        var odd = rows(Self.observations())
        odd = odd.map { r in r.dot == 4 ? LabGazeRow(x: [0.95, 0.9], y: r.y, dot: r.dot) : r }
        XCTAssertGreaterThan(try XCTUnwrap(LabGazeCheck.kernelError(odd, aspect: 1.6)), clean + 3)
        XCTAssertNil(LabGazeCheck.kernelError(rows(Self.observations()).filter { $0.dot < 4 }, aspect: 1.6), "four dots are too few")
    }

    private func delay(lag: Int, noise: Double) -> LabGazeCheck.Delay {
        let o = Self.observations(lag: lag, noise: noise)
        return LabGazeCheck.estimateDelay(aspect: 1.6) { self.rows(o, delay: $0) }
    }

    func testACameraThatRunsBehindIsFound() {
        // A frame counts 400 ms after its dot, which already covers 150 ms of delay after the eyes' travel.
        for lag in [350, 450, 550] {
            let found = delay(lag: lag, noise: 0.01)
            XCTAssertGreaterThanOrEqual(found.ms, lag - 200, "lag \(lag)")
            XCTAssertLessThanOrEqual(found.ms, lag + 50, "lag \(lag)")
            XCTAssertGreaterThan(found.gain, LabGazeCheck.delayShare)
        }
    }

    func testNoDelayIsClaimedWithoutAClearGain() {
        XCTAssertEqual(delay(lag: 0, noise: 0), .none)
        XCTAssertEqual(delay(lag: 0, noise: 0.02), .none)
        XCTAssertEqual(delay(lag: 100, noise: 0.02), .none, "inside what the skipped 400 ms already covers")
        XCTAssertEqual(delay(lag: 0, noise: 0.15), .none, "noise alone is not a delay")
    }

    private func samples(_ points: [(Double, Double)], every: Int = 100) -> [LabGazeSample] {
        points.enumerated().map { LabGazeSample(t: $0.offset * every, x: $0.element.0, y: $0.element.1, confidence: 1) }
    }

    func testEachFixationGetsItsMedian() {
        let input = samples([(0.20, 0.2), (0.22, 0.2), (0.21, 0.21), (0.19, 0.2), (0.8, 0.8), (0.81, 0.8), (0.79, 0.81), (0.8, 0.79)])
        let out = LabGazeFixation.filter(input)
        XCTAssertEqual(out.map(\.t), input.map(\.t))
        XCTAssertEqual(Set(out[0..<4].map(\.x)).count, 1)
        XCTAssertEqual(out[0].x, 0.205, accuracy: 0.011)
        XCTAssertEqual(out[7].x, 0.8, accuracy: 0.011)
        XCTAssertNotEqual(out[3].x, out[4].x, "the jump is not averaged over")
        // A gap ends a stretch, and everything ends up on the screen.
        let gap = [LabGazeSample(t: 0, x: 1.2, y: -0.1, confidence: 1), LabGazeSample(t: 2000, x: 0.5, y: 0.5, confidence: 1)]
        XCTAssertEqual(LabGazeFixation.filter(gap).map(\.x), [1, 0.5])
        XCTAssertEqual(LabGazeFixation.filter([]), [])
    }

    func testTheLiveFilterOnlyLooksBack() {
        var filter = LabGazeLiveFixation()
        let out = samples([(0.20, 0.2), (0.22, 0.2), (0.21, 0.2), (0.8, 0.8), (0.8, 0.8), (0.8, 0.8)]).map { filter.add($0) }
        XCTAssertEqual(out[2].x, 0.21, accuracy: 0.011)
        XCTAssertEqual(out[5].x, 0.8, accuracy: 1e-9)
        let later = filter.add(LabGazeSample(t: 5000, x: 0.3, y: 0.3, confidence: 1))
        XCTAssertEqual(later.x, 0.3, accuracy: 1e-9)
    }
}
