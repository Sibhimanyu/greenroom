//
//  LabGazeRules.swift
//
//  EXPERIMENTAL gaze estimation from the tester's webcam (docs/specs/lab.md R44). The maths, with no Vision and no files:
//
//    1. `features`: from the face landmarks of one camera frame (pupils, eye outlines, head yaw/pitch/roll, face box) to a
//       10-number description of where the eyes and head point.
//    2. `trainingRows`: during calibration the tester looked at known dots; the frames inside a dot's window (minus the
//       first 400 ms, while the eyes are still travelling) pair features with a screen position.
//    3. `LabRidgeModel.fit`: ridge regression from features to 0..1 screen position (two outputs), pure Swift.
//    4. `estimate`: predict every frame, drop frames with no face or low confidence, smooth (median, then exponential), and
//       report the leave-one-dot-out error in percent of the screen's width.
//
//  This is the BASIC method, used when the appearance models are not installed (`LabGazeNet.swift`,
//  `LabGazeCalibration.swift`): it is many centimetres out. Also here: the dots, the calibration events and the file both
//  methods write. Foundation only; tested in Lab/Tests/LabGazeRulesTests.swift.
//
import Foundation

/// One calibration dot as logged (`gaze.calibration`): where it was and when it was on, ms on the take clock.
struct LabGazeDot: Equatable {
    var x: Double
    var y: Double
    var startMs: Int
    var endMs: Int
}

/// One analysed camera frame: `features` is nil when no face (or too small a face) was found.
struct LabGazeFrame: Equatable {
    var t: Int
    var features: [Double]?
    var confidence: Double
}

struct LabGazeSample: Equatable {
    var t: Int
    var x: Double
    var y: Double
    var confidence: Double
}

struct LabGazeResult: Equatable {
    var samples: [LabGazeSample]
    /// Percent of the screen's width, mean over the calibration frames. Nil when nothing could be fitted.
    var calibrationErrorPercent: Double?
    var calibrationFrames: Int
}

/// Features are in a fixed order so a saved model could be read back: left pupil (x, y), right pupil (x, y) each relative to
/// its eye's outline, head yaw, pitch, roll (radians), face box centre (x, y) and size.
enum LabGazeRules {
    static let featureCount = 10
    static let skipMs = 400
    static let minimumConfidence = 0.3
    static let minimumTrainingRows = 24
    static let defaultLambda = 1.0

    // MARK: Features

    /// A pupil's place inside its eye's outline, 0 to 1 on each axis (left to right, top to bottom of the outline).
    static func relativePupil(pupil: CGPoint, eye: [CGPoint]) -> (x: Double, y: Double)? {
        guard eye.count >= 4, let minX = eye.map(\.x).min(), let maxX = eye.map(\.x).max(),
              let minY = eye.map(\.y).min(), let maxY = eye.map(\.y).max(), maxX - minX > 1e-6 else { return nil }
        // An eye's outline is flat: give it a floor so a half-closed eye does not blow the ratio up.
        let height = max(maxY - minY, (maxX - minX) * 0.2)
        let cy = (minY + maxY) / 2
        let x = (Double(pupil.x - minX) / Double(maxX - minX)).clamped(-0.25, 1.25)
        let y = (0.5 + Double(pupil.y - cy) / Double(height)).clamped(-0.5, 1.5)
        return (x, y)
    }

    static func features(leftPupil: CGPoint?, leftEye: [CGPoint], rightPupil: CGPoint?, rightEye: [CGPoint],
                         yaw: Double, pitch: Double, roll: Double, faceBox: CGRect) -> [Double]? {
        guard let lp = leftPupil, let rp = rightPupil,
              let l = relativePupil(pupil: lp, eye: leftEye), let r = relativePupil(pupil: rp, eye: rightEye),
              faceBox.width > 0, faceBox.height > 0 else { return nil }
        return [l.x, l.y, r.x, r.y, yaw, pitch, roll, Double(faceBox.midX), Double(faceBox.midY), Double(max(faceBox.width, faceBox.height))]
    }

    // MARK: Calibration (host side)

    /// Nine dots, a snake across the screen: three rows, left to right then right to left, kept off the very edge.
    static let calibrationPoints: [UnitPoint] = [
        (0.1, 0.1), (0.5, 0.1), (0.9, 0.1), (0.9, 0.5), (0.5, 0.5), (0.1, 0.5), (0.1, 0.9), (0.5, 0.9), (0.9, 0.9),
    ].map { UnitPoint(x: $0.0, y: $0.1) }
    static let calibrationDwellMs = 1500
    /// How long the host waits for the device's answer: the dots, the lead-in and some slack.
    static func calibrationTimeoutSeconds(points: Int = calibrationPoints.count, dwellMs: Int = calibrationDwellMs) -> Double {
        Double(800 + points * dwellMs) / 1000 + 5
    }

    /// One `gaze.calibration` event per dot shown. `ms` turns a host-clock time into take-clock milliseconds (nil: outside the take).
    static func events(device: String, shown: [LabGazeShownDot], ms: (Double) -> Int?) -> [LabEvent] {
        shown.compactMap { d in
            guard let start = ms(d.startHost), let end = ms(d.endHost) else { return nil }
            return LabEventRules.gazeCalibration(device: device, x: d.x, y: d.y, startMs: start, endMs: max(start, end))
        }
    }

    // MARK: Calibration windows

    /// The dots the take's `gaze.calibration` events describe, in order of time.
    static func dots(from events: [LabEvent]) -> [LabGazeDot] {
        events.filter { $0.kind == .gazeCalibration }.compactMap { e in
            guard let x = e.payload.x, let y = e.payload.y else { return nil }
            return LabGazeDot(x: x, y: y, startMs: e.t, endMs: e.payload.endMs ?? e.t)
        }.sorted { $0.startMs < $1.startMs }
    }

    struct TrainingRow: Equatable {
        var features: [Double]
        var x: Double
        var y: Double
        var dot: Int
    }

    /// The frames that count for calibration: a face was found, and the frame is inside a dot's window past `skipMs`.
    static func trainingRows(frames: [LabGazeFrame], dots: [LabGazeDot], skipMs: Int = LabGazeRules.skipMs) -> [TrainingRow] {
        var rows: [TrainingRow] = []
        for f in frames {
            guard let features = f.features, f.confidence >= minimumConfidence, features.count == featureCount else { continue }
            for (i, d) in dots.enumerated() where f.t >= d.startMs + skipMs && f.t < d.endMs {
                rows.append(TrainingRow(features: features, x: d.x, y: d.y, dot: i))
                break
            }
        }
        return rows
    }

    // MARK: Estimate

    /// `aspect` is the screen's width over its height (it makes a vertical miss comparable to a horizontal one).
    static func estimate(frames: [LabGazeFrame], dots: [LabGazeDot], aspect: Double, lambda: Double = defaultLambda) -> LabGazeResult {
        guard let fit = fit(frames: frames, dots: dots, aspect: aspect, lambda: lambda) else {
            return LabGazeResult(samples: [], calibrationErrorPercent: nil, calibrationFrames: trainingRows(frames: frames, dots: dots).count)
        }
        let smoothed = smooth(frames.compactMap { predict($0, with: fit.model) })
        return LabGazeResult(samples: smoothed, calibrationErrorPercent: fit.errorPercent, calibrationFrames: fit.frames)
    }

    /// A calibration's model and its leave-one-dot-out error.
    struct Fit: Equatable {
        var model: LabRidgeModel
        var errorPercent: Double
        var frames: Int
    }

    /// Nil when too few frames saw the face at too few dots (`LabGazeCheck.minimumDots`).
    static func fit(frames: [LabGazeFrame], dots: [LabGazeDot], aspect: Double, lambda: Double = defaultLambda) -> Fit? {
        let observations = frames.map { LabGazeObservation(t: $0.t, confidence: $0.confidence, features: $0.features) }
        guard let made = LabGazeCalibration.basic(observations, dots: dots, aspect: aspect, lambda: lambda),
              case .ridge(let model) = made.model else { return nil }
        return Fit(model: model, errorPercent: made.errorPercent, frames: made.frames)
    }

    /// Where a frame's eyes point, unsmoothed; nil with no face or a guess far off the screen.
    static func predict(_ f: LabGazeFrame, with model: LabRidgeModel) -> LabGazeSample? {
        guard let features = f.features, f.confidence >= minimumConfidence, features.count == featureCount else { return nil }
        let p = model.predict(features)
        guard p.count == 2, p[0] > -0.25, p[0] < 1.25, p[1] > -0.25, p[1] < 1.25 else { return nil }
        return LabGazeSample(t: f.t, x: p[0], y: p[1], confidence: f.confidence)
    }

    /// The distance between two screen positions in units of the screen's width.
    static func errorInWidths(dx: Double, dy: Double, aspect: Double) -> Double {
        let a = aspect > 0 ? aspect : 16.0 / 9
        return (dx * dx + (dy / a) * (dy / a)).squareRoot()
    }

    // MARK: Smoothing

    /// A median over `window` neighbours, then an exponential average, run separately on each stretch of samples (a gap longer
    /// than `gapMs` ends a stretch, so a look away does not drag the next look toward it). Positions end up clamped to 0...1.
    static func smooth(_ samples: [LabGazeSample], window: Int = 5, alpha: Double = 0.4, gapMs: Int = 500) -> [LabGazeSample] {
        guard !samples.isEmpty else { return [] }
        var out: [LabGazeSample] = []
        var start = 0
        while start < samples.count {
            var end = start + 1
            while end < samples.count, samples[end].t - samples[end - 1].t <= gapMs { end += 1 }
            let run = Array(samples[start..<end])
            let half = window / 2
            var ex = 0.0, ey = 0.0
            for i in run.indices {
                let lo = max(0, i - half), hi = min(run.count - 1, i + half)
                let mx = median(run[lo...hi].map(\.x)), my = median(run[lo...hi].map(\.y))
                if i == 0 { ex = mx; ey = my } else { ex += alpha * (mx - ex); ey += alpha * (my - ey) }
                out.append(LabGazeSample(t: run[i].t, x: ex.clamped(0, 1), y: ey.clamped(0, 1), confidence: run[i].confidence))
            }
            start = end
        }
        return out
    }

    static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    // MARK: The file

    /// `Take N.<Device>.gaze.json`.
    struct File: Codable, Equatable {
        struct Calibration: Codable, Equatable {
            var errorPercent: Double
            var frames: Int
            /// The leave-one-dot-out error (the same figure as `errorPercent`). Absent in files written before it, whose
            /// `errorPercent` was measured on the calibration points themselves.
            var honestErrorPercent: Double? = nil
        }
        var v = 1
        var experimental = true
        var calibration: Calibration?
        var t: [Int]
        var x: [Double]
        var y: [Double]
        var c: [Double]
        /// Added later, absent in older files: `LabGazeMethod`, the model's name, and the camera's estimated delay (already
        /// taken out of `t`) with the share it lowered the calibration error by.
        var method: String? = nil
        var model: String? = nil
        var delayMs: Int? = nil
        var delayGain: Double? = nil
    }

    /// `samples` in take time, filtered. `calibration` nil when the take could not be calibrated.
    static func file(_ samples: [LabGazeSample], calibration: LabGazeCalibration?, model: String? = nil) -> File {
        File(calibration: calibration.map { .init(errorPercent: $0.errorPercent, frames: $0.frames, honestErrorPercent: $0.errorPercent) },
             t: samples.map(\.t), x: samples.map { LabPointerRules.rounded($0.x) },
             y: samples.map { LabPointerRules.rounded($0.y) }, c: samples.map { (($0.confidence * 100).rounded()) / 100 },
             method: calibration?.method.rawValue, model: model,
             delayMs: calibration?.delayMs, delayGain: calibration.map { LabPointerRules.rounded($0.delay.gain) })
    }

    static func file(_ result: LabGazeResult) -> File {
        File(calibration: result.calibrationErrorPercent.map { .init(errorPercent: $0, frames: result.calibrationFrames, honestErrorPercent: $0) },
             t: result.samples.map(\.t), x: result.samples.map { LabPointerRules.rounded($0.x) },
             y: result.samples.map { LabPointerRules.rounded($0.y) }, c: result.samples.map { (($0.confidence * 100).rounded()) / 100 },
             method: LabGazeMethod.vision.rawValue)
    }

    static func samples(_ file: File) -> [LabHeatmapRules.Sample] {
        guard file.t.count == file.x.count, file.t.count == file.y.count else { return [] }
        return file.t.indices.map { LabHeatmapRules.Sample(t: file.t[$0], x: file.x[$0], y: file.y[$0]) }
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}

/// Ridge regression with standardised inputs: `y = W z + b`, `z = (x - mean) / scale`. Small and dense; the system solved is
/// `featureCount` square.
struct LabRidgeModel: Equatable {
    var mean: [Double]
    var scale: [Double]
    /// One row per output.
    var weights: [[Double]]
    var intercept: [Double]

    static func fit(features: [[Double]], targets: [[Double]], lambda: Double) -> LabRidgeModel? {
        guard let first = features.first, !targets.isEmpty, features.count == targets.count, let outputs = targets.first?.count, outputs > 0 else { return nil }
        let d = first.count, n = Double(features.count)
        guard d > 0, features.allSatisfy({ $0.count == d }), targets.allSatisfy({ $0.count == outputs }) else { return nil }
        var mean = [Double](repeating: 0, count: d)
        for row in features { for j in 0..<d { mean[j] += row[j] / n } }
        var scale = [Double](repeating: 0, count: d)
        for row in features { for j in 0..<d { scale[j] += (row[j] - mean[j]) * (row[j] - mean[j]) / n } }
        scale = scale.map { $0.squareRoot() > 1e-9 ? $0.squareRoot() : 1 }      // a feature that never moves contributes nothing
        let z = features.map { row in (0..<d).map { (row[$0] - mean[$0]) / scale[$0] } }
        var meanY = [Double](repeating: 0, count: outputs)
        for t in targets { for k in 0..<outputs { meanY[k] += t[k] / n } }

        // (ZtZ + lambda I) w = Zt y
        var gram = [[Double]](repeating: [Double](repeating: 0, count: d), count: d)
        for row in z { for i in 0..<d { for j in 0..<d { gram[i][j] += row[i] * row[j] } } }
        for i in 0..<d { gram[i][i] += lambda }
        var weights: [[Double]] = []
        for k in 0..<outputs {
            var rhs = [Double](repeating: 0, count: d)
            for (r, row) in z.enumerated() { for i in 0..<d { rhs[i] += row[i] * (targets[r][k] - meanY[k]) } }
            guard let w = solve(gram, rhs) else { return nil }
            weights.append(w)
        }
        return LabRidgeModel(mean: mean, scale: scale, weights: weights, intercept: meanY)
    }

    func predict(_ x: [Double]) -> [Double] {
        guard x.count == mean.count else { return [] }
        let z = (0..<x.count).map { (x[$0] - mean[$0]) / scale[$0] }
        return weights.enumerated().map { k, w in intercept[k] + zip(w, z).reduce(0) { $0 + $1.0 * $1.1 } }
    }

    /// Gaussian elimination with partial pivoting. Nil when the matrix is singular.
    static func solve(_ matrix: [[Double]], _ rhs: [Double]) -> [Double]? {
        let n = rhs.count
        var a = matrix, b = rhs
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[pivot][col]) > 1e-12 else { return nil }
            a.swapAt(col, pivot); b.swapAt(col, pivot)
            for r in (col + 1)..<max(n, col + 1) {
                let f = a[r][col] / a[col][col]
                if f == 0 { continue }
                for c in col..<n { a[r][c] -= f * a[col][c] }
                b[r] -= f * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var s = b[i]
            for j in (i + 1)..<max(n, i + 1) { s -= a[i][j] * x[j] }
            x[i] = s / a[i][i]
        }
        return x
    }
}
