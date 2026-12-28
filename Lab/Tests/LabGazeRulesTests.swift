import XCTest

final class LabGazeRulesTests: XCTestCase {
    /// A made-up face whose features are an exact linear function of where it looks (x, y in 0..1).
    private func features(x: Double, y: Double) -> [Double] {
        [0.30 + 0.40 * x, 0.50 + 0.20 * y, 0.31 + 0.38 * x, 0.50 + 0.22 * y, 0.05 * (x - 0.5), 0.04 * (y - 0.5), 0.0, 0.5, 0.5, 0.4]
    }

    private func dots() -> [LabGazeDot] {
        LabGazeRules.calibrationPoints.enumerated().map { i, p in
            LabGazeDot(x: p.x, y: p.y, startMs: 1000 + i * 1500, endMs: 1000 + (i + 1) * 1500)
        }
    }

    /// Frames at 10 fps through the calibration, with garbage during each dot's first 400 ms (the eyes still travelling).
    private func calibrationFrames() -> [LabGazeFrame] {
        var frames: [LabGazeFrame] = []
        for d in dots() {
            for t in stride(from: d.startMs, to: d.endMs, by: 100) {
                let settled = t >= d.startMs + 400
                frames.append(LabGazeFrame(t: t, features: settled ? features(x: d.x, y: d.y) : features(x: 0.5, y: 0.5), confidence: 0.9))
            }
        }
        return frames
    }

    // MARK: Ridge

    func testRidgeRecoversAKnownLinearMapping() throws {
        var rows: [[Double]] = [], targets: [[Double]] = []
        for i in 0..<60 {
            let a = Double(i % 7) / 7, b = Double(i % 5) / 5, c = Double(i % 3) / 3
            rows.append([a, b, c]); targets.append([0.2 + 0.5 * a - 0.1 * b, 0.7 - 0.3 * c + 0.2 * a])
        }
        let model = try XCTUnwrap(LabRidgeModel.fit(features: rows, targets: targets, lambda: 1e-6))
        for (r, t) in zip(rows, targets) {
            let p = model.predict(r)
            XCTAssertEqual(p[0], t[0], accuracy: 1e-3); XCTAssertEqual(p[1], t[1], accuracy: 1e-3)
        }
        let unseen = model.predict([0.5, 0.5, 0.5])
        XCTAssertEqual(unseen[0], 0.2 + 0.25 - 0.05, accuracy: 1e-3)
    }

    func testRidgeShrinksWithLambdaAndToleratesAConstantFeature() throws {
        let rows = (0..<30).map { [Double($0) / 30, 0.5] }          // second feature never moves
        let targets = (0..<30).map { [Double($0) / 30, 0.0] }
        let loose = try XCTUnwrap(LabRidgeModel.fit(features: rows, targets: targets, lambda: 1e-6))
        let tight = try XCTUnwrap(LabRidgeModel.fit(features: rows, targets: targets, lambda: 1000))
        XCTAssertEqual(loose.predict([0.8, 0.5])[0], 0.8, accuracy: 1e-3)
        XCTAssertLessThan(abs(tight.weights[0][0]), abs(loose.weights[0][0]))
        XCTAssertNil(LabRidgeModel.fit(features: [], targets: [], lambda: 1))
        XCTAssertNil(LabRidgeModel.fit(features: [[1, 2]], targets: [[1], [2]], lambda: 1))
    }

    func testSolveFindsTheAnswerAndRefusesASingularSystem() {
        let x = LabRidgeModel.solve([[2, 1], [1, 3]], [5, 10])
        XCTAssertEqual(x?[0] ?? 0, 1, accuracy: 1e-9); XCTAssertEqual(x?[1] ?? 0, 3, accuracy: 1e-9)
        XCTAssertNil(LabRidgeModel.solve([[1, 2], [2, 4]], [1, 2]))
    }

    // MARK: Features

    func testAPupilInTheMiddleOfAnEyeIsHalfwayAcross() throws {
        let eye = [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.3, y: 0.55), CGPoint(x: 0.4, y: 0.55), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.4, y: 0.45), CGPoint(x: 0.3, y: 0.45)]
        let mid = try XCTUnwrap(LabGazeRules.relativePupil(pupil: CGPoint(x: 0.35, y: 0.5), eye: eye))
        XCTAssertEqual(mid.x, 0.5, accuracy: 1e-9); XCTAssertEqual(mid.y, 0.5, accuracy: 1e-9)
        let left = try XCTUnwrap(LabGazeRules.relativePupil(pupil: CGPoint(x: 0.2, y: 0.5), eye: eye))
        XCTAssertEqual(left.x, 0, accuracy: 1e-9)
        XCTAssertNil(LabGazeRules.relativePupil(pupil: .zero, eye: Array(eye.prefix(2))))
    }

    func testFeaturesAreTenNumbersInOrderAndNilWithoutAPupil() throws {
        let eye = [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.3, y: 0.55), CGPoint(x: 0.4, y: 0.55), CGPoint(x: 0.5, y: 0.5)]
        let f = try XCTUnwrap(LabGazeRules.features(leftPupil: CGPoint(x: 0.35, y: 0.5), leftEye: eye, rightPupil: CGPoint(x: 0.5, y: 0.5), rightEye: eye,
                                                     yaw: 0.1, pitch: -0.2, roll: 0.3, faceBox: CGRect(x: 0.2, y: 0.3, width: 0.4, height: 0.5)))
        XCTAssertEqual(f.count, LabGazeRules.featureCount)
        XCTAssertEqual(Array(f[4...6]), [0.1, -0.2, 0.3])
        XCTAssertEqual(f[7], 0.4, accuracy: 1e-9); XCTAssertEqual(f[8], 0.55, accuracy: 1e-9); XCTAssertEqual(f[9], 0.5, accuracy: 1e-9)
        XCTAssertNil(LabGazeRules.features(leftPupil: nil, leftEye: eye, rightPupil: nil, rightEye: eye, yaw: 0, pitch: 0, roll: 0, faceBox: CGRect(x: 0, y: 0, width: 1, height: 1)))
    }

    // MARK: Calibration windows

    func testTrainingRowsSkipTheFirst400MsOfEachDotAndFramesWithoutAFace() {
        let ds = [LabGazeDot(x: 0.1, y: 0.1, startMs: 1000, endMs: 2500)]
        let frames = [LabGazeFrame(t: 1000, features: features(x: 0, y: 0), confidence: 1),     // travelling
                      LabGazeFrame(t: 1399, features: features(x: 0, y: 0), confidence: 1),     // still travelling
                      LabGazeFrame(t: 1400, features: features(x: 0.1, y: 0.1), confidence: 1),
                      LabGazeFrame(t: 1500, features: nil, confidence: 0),
                      LabGazeFrame(t: 1600, features: features(x: 0.1, y: 0.1), confidence: 0.1),   // low confidence
                      LabGazeFrame(t: 2499, features: features(x: 0.1, y: 0.1), confidence: 1),
                      LabGazeFrame(t: 2500, features: features(x: 0.9, y: 0.9), confidence: 1),     // the next dot's first instant
                      LabGazeFrame(t: 2600, features: features(x: 0.1, y: 0.1), confidence: 1)]    // after the dot
        XCTAssertEqual(LabGazeRules.trainingRows(frames: frames, dots: ds).map { $0.dot }, [0, 0])
    }

    func testDotsComeFromTheCalibrationEventsInOrder() {
        let events = [LabEventRules.gazeCalibration(device: "d", x: 0.9, y: 0.9, startMs: 3000, endMs: 4500),
                      LabEventRules.gazeCalibration(device: "d", x: 0.1, y: 0.1, startMs: 1000, endMs: 2500),
                      LabEventRules.note(id: "n", at: 10)]
        XCTAssertEqual(LabGazeRules.dots(from: events), [LabGazeDot(x: 0.1, y: 0.1, startMs: 1000, endMs: 2500), LabGazeDot(x: 0.9, y: 0.9, startMs: 3000, endMs: 4500)])
    }

    func testShownDotsBecomeEventsOnTheTakeClock() {
        let shown = [LabGazeShownDot(x: 0.1, y: 0.2, startHost: 100.5, endHost: 102), LabGazeShownDot(x: 0.5, y: 0.5, startHost: 90, endHost: 91)]
        let events = LabGazeRules.events(device: "d1", shown: shown, ms: { $0 >= 100 ? Int(($0 - 100) * 1000) : nil })
        XCTAssertEqual(events.count, 1, "a dot outside the take is left out")
        XCTAssertEqual(events[0].t, 500); XCTAssertEqual(events[0].payload.endMs, 2000)
        XCTAssertEqual(events[0].kind, .gazeCalibration); XCTAssertEqual(events[0].device, "d1")
    }

    func testNineDotsInsideTheScreenAndATimeoutLongerThanTheRun() {
        XCTAssertEqual(LabGazeRules.calibrationPoints.count, 9)
        XCTAssertTrue(LabGazeRules.calibrationPoints.allSatisfy { (0.05...0.95).contains($0.x) && (0.05...0.95).contains($0.y) })
        XCTAssertEqual(Set(LabGazeRules.calibrationPoints.map { "\($0.x),\($0.y)" }).count, 9)
        XCTAssertGreaterThan(LabGazeRules.calibrationTimeoutSeconds(), 800.0 / 1000 + 9 * 1.5)
    }

    // MARK: The estimate

    func testTheEstimateRecoversWhereAFaceLooksAndReportsASmallCalibrationError() throws {
        var frames = calibrationFrames()
        // After the calibration: the face looks at a few places the dots did not cover.
        let targets: [(Double, Double)] = [(0.3, 0.3), (0.7, 0.4), (0.25, 0.75), (0.65, 0.65)]
        var t = 20_000
        for (x, y) in targets { for _ in 0..<15 { frames.append(LabGazeFrame(t: t, features: features(x: x, y: y), confidence: 0.9)); t += 100 } }
        let result = LabGazeRules.estimate(frames: frames, dots: dots(), aspect: 16.0 / 9)
        XCTAssertLessThan(try XCTUnwrap(result.calibrationErrorPercent), 1.0)
        XCTAssertGreaterThan(result.calibrationFrames, 50)
        for (i, (x, y)) in targets.enumerated() {
            let mine = result.samples.filter { $0.t >= 20_000 + i * 1500 + 900 && $0.t < 20_000 + (i + 1) * 1500 }
            XCTAssertFalse(mine.isEmpty)
            for s in mine {
                XCTAssertEqual(s.x, x, accuracy: 0.02); XCTAssertEqual(s.y, y, accuracy: 0.02)
            }
        }
    }

    func testNoCalibrationMeansNoEstimate() {
        let frames = (0..<100).map { LabGazeFrame(t: $0 * 100, features: features(x: 0.5, y: 0.5), confidence: 1) }
        let r = LabGazeRules.estimate(frames: frames, dots: [], aspect: 1.6)
        XCTAssertTrue(r.samples.isEmpty); XCTAssertNil(r.calibrationErrorPercent)
        // Too few dots seen (the take stopped part way): not enough to fit.
        let few = Array(dots().prefix(2))
        XCTAssertTrue(LabGazeRules.estimate(frames: calibrationFrames(), dots: few, aspect: 1.6).samples.isEmpty)
    }

    func testFramesWithNoFaceOrLowConfidenceAreDropped() {
        var frames = calibrationFrames()
        frames.append(LabGazeFrame(t: 30_000, features: nil, confidence: 0))
        frames.append(LabGazeFrame(t: 30_100, features: features(x: 0.5, y: 0.5), confidence: 0.1))
        frames.append(LabGazeFrame(t: 30_200, features: features(x: 0.5, y: 0.5), confidence: 0.9))
        let r = LabGazeRules.estimate(frames: frames, dots: dots(), aspect: 16.0 / 9)
        XCTAssertEqual(r.samples.filter { $0.t >= 30_000 }.map(\.t), [30_200])
    }

    func testTheErrorIsMeasuredInScreenWidths() {
        XCTAssertEqual(LabGazeRules.errorInWidths(dx: 0.1, dy: 0, aspect: 2), 0.1, accuracy: 1e-9)
        XCTAssertEqual(LabGazeRules.errorInWidths(dx: 0, dy: 0.1, aspect: 2), 0.05, accuracy: 1e-9, "a tenth of a 2:1 screen's height is a twentieth of its width")
    }

    // MARK: Smoothing

    func testSmoothingRemovesASpikeKeepsGapsApartAndStaysOnScreen() {
        func s(_ t: Int, _ x: Double) -> LabGazeSample { LabGazeSample(t: t, x: x, y: 0.5, confidence: 1) }
        let spiky = [s(0, 0.5), s(100, 0.5), s(200, 0.95), s(300, 0.5), s(400, 0.5)]
        let out = LabGazeRules.smooth(spiky)
        XCTAssertEqual(out.count, 5)
        XCTAssertTrue(out.allSatisfy { abs($0.x - 0.5) < 0.05 }, "the one-frame spike is gone")
        let apart = LabGazeRules.smooth([s(0, 0.1), s(100, 0.1), s(5000, 0.9), s(5100, 0.9)])
        XCTAssertEqual(apart[2].x, 0.9, accuracy: 1e-9, "after a gap the average starts afresh")
        XCTAssertTrue(LabGazeRules.smooth([s(0, 1.4), s(100, 1.4)]).allSatisfy { $0.x <= 1 })
        XCTAssertTrue(LabGazeRules.smooth([]).isEmpty)
        XCTAssertEqual(LabGazeRules.median([3, 1, 2]), 2); XCTAssertEqual(LabGazeRules.median([4, 1]), 2.5)
    }

    // MARK: The file

    func testTheFileCarriesTheCalibrationErrorAndReadsBackAsSamples() throws {
        let result = LabGazeResult(samples: [LabGazeSample(t: 100, x: 0.25, y: 0.75, confidence: 0.876), LabGazeSample(t: 200, x: 0.3, y: 0.7, confidence: 0.9)],
                                   calibrationErrorPercent: 6.5, calibrationFrames: 80)
        let file = LabGazeRules.file(result)
        XCTAssertTrue(file.experimental)
        XCTAssertEqual(file.calibration, LabGazeRules.File.Calibration(errorPercent: 6.5, frames: 80, honestErrorPercent: 6.5))
        let decoded = try JSONDecoder().decode(LabGazeRules.File.self, from: JSONEncoder().encode(file))
        XCTAssertEqual(decoded, file)
        XCTAssertEqual(LabGazeRules.samples(decoded), [.init(t: 100, x: 0.25, y: 0.75), .init(t: 200, x: 0.3, y: 0.7)])
        XCTAssertNil(LabGazeRules.file(LabGazeResult(samples: [], calibrationErrorPercent: nil, calibrationFrames: 3)).calibration)
    }

    func testGazeFeedsTheHeatmapLikeThePointerDoes() throws {
        let file = LabGazeRules.File(calibration: .init(errorPercent: 5, frames: 50), t: [0, 100, 200], x: [0.5, 0.5, 0.5], y: [0.5, 0.5, 0.5], c: [1, 1, 1])
        let points = LabHeatmapRules.dwellPoints(LabGazeRules.samples(file))
        XCTAssertEqual(points.map(\.weight).reduce(0, +), 0.3, accuracy: 1e-9)
        XCTAssertGreaterThan(LabHeatmapRules.sigma(.gaze), LabHeatmapRules.sigma(.pointer), "gaze is smeared more: it is less exact")
    }
}
