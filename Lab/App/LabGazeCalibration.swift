//
//  LabGazeCalibration.swift
//
//  EXPERIMENTAL gaze (docs/specs/lab.md R44): from what was seen in each camera frame to a calibrated screen position.
//
//    - `LabGazeSeen`: one frame as Vision and the geometry leave it (the old features, and the face normalised for the
//      appearance model).
//    - `LabGazeObservation`: the same after the model: where the gaze ray meets the screen plane.
//    - `LabGazeCalibration`: the per-person fit on the dots, its honest error, and the camera's delay. With a model's
//      points it is the appearance route; without, the old ten features with a ridge fit (the basic method).
//
//  Pure Swift, except that the model is behind `LabGazeNet`. Tested in Lab/Tests/LabGazeCalibrationTests.swift.
//
import Foundation

/// A face, normalised for the appearance model.
struct LabGazeFace: Equatable {
    var crop: [UInt8]
    var rotation: LabMat3
    var centre: SIMD3<Double>
}

/// One analysed camera frame.
struct LabGazeSeen: Equatable {
    var frame: LabGazeFrame
    /// Nil with no face, closed eyes, or a head pose that does not fit the landmarks.
    var face: LabGazeFace?
    /// A face was there, readable or not.
    var hasFace: Bool

    init(frame: LabGazeFrame, face: LabGazeFace? = nil, hasFace: Bool? = nil) {
        self.frame = frame
        self.face = face
        self.hasFace = hasFace ?? (face != nil || frame.features != nil)
    }
}

struct LabGazeObservation: Equatable {
    var t: Int
    var confidence: Double
    /// Where the model's gaze ray meets the screen plane (0 to 1, not calibrated).
    var point: SIMD2<Double>?
    /// The basic method's ten numbers.
    var features: [Double]?

    init(t: Int, confidence: Double, point: SIMD2<Double>? = nil, features: [Double]? = nil) {
        self.t = t; self.confidence = confidence; self.point = point; self.features = features
    }

    /// Runs the model on a frame's face.
    init(_ seen: LabGazeSeen, net: LabGazeNet?) throws {
        self.init(t: seen.frame.t, confidence: seen.frame.confidence, features: seen.frame.features)
        if let net, let face = seen.face {
            let a = try net.angles(face.crop)
            point = LabGazeGeometry.screenPoint(pitch: a.x, yaw: a.y, rotation: face.rotation, centre: face.centre)
        }
    }
}

/// What a calibration saw, kept so that the take can be calibrated again with the larger model.
struct LabGazeCapture: Equatable {
    var frames: [LabGazeSeen]
    var dots: [LabGazeDot]
    var aspect: Double
}

struct LabGazeCalibration: Equatable {
    enum Model: Equatable {
        case kernel(LabGazeKernelFit)
        case ridge(LabRidgeModel)
    }

    var method: LabGazeMethod
    var model: Model
    /// Leave one dot out, percent of the screen's width.
    var errorPercent: Double
    var frames: Int
    var delay = LabGazeCheck.Delay.none

    var delayMs: Int { delay.ms }

    /// A guess this far off the screen (in screens) says the model did not read the face.
    static let offScreen = -0.5...1.5

    /// Where a frame looks, not yet filtered or clamped; nil when there is nothing to go on.
    func predict(_ o: LabGazeObservation) -> LabGazeSample? {
        let p: SIMD2<Double>
        switch model {
        case .kernel(let fit):
            guard let point = o.point else { return nil }
            p = fit.predict(point)
        case .ridge(let ridge):
            guard let f = o.features, o.confidence >= LabGazeRules.minimumConfidence, f.count == LabGazeRules.featureCount else { return nil }
            let v = ridge.predict(f)
            guard v.count == 2 else { return nil }
            p = SIMD2(v[0], v[1])
        }
        guard Self.offScreen.contains(p.x), Self.offScreen.contains(p.y) else { return nil }
        return LabGazeSample(t: o.t, x: p.x, y: p.y, confidence: o.confidence)
    }

    /// The rows of the calibration when a frame stamped t shows the eyes at t − `delayMs`.
    static func rows(_ observations: [LabGazeObservation], dots: [LabGazeDot], delayMs: Int, value: (LabGazeObservation) -> [Double]?) -> [LabGazeRow] {
        var out: [LabGazeRow] = []
        for o in observations {
            guard let x = value(o) else { continue }
            let t = o.t - delayMs
            guard let i = dots.firstIndex(where: { t >= $0.startMs + LabGazeRules.skipMs && t < $0.endMs }) else { continue }
            out.append(LabGazeRow(x: x, y: SIMD2(dots[i].x, dots[i].y), dot: i))
        }
        return out
    }

    /// The appearance model's calibration. `spread`: the observations of the whole recording, when there is one.
    static func appearance(_ observations: [LabGazeObservation], dots: [LabGazeDot], aspect: Double, method: LabGazeMethod,
                           spread: [LabGazeObservation] = [], estimateDelay: Bool = true) -> LabGazeCalibration? {
        let all = (observations + spread).compactMap(\.point)
        func rows(_ d: Int) -> [LabGazeRow] { Self.rows(observations, dots: dots, delayMs: d) { $0.point.map { [$0.x, $0.y] } } }
        let delay = estimateDelay ? LabGazeCheck.estimateDelay(aspect: aspect, spread: all, rows: rows) : .none
        let used = rows(delay.ms)
        guard used.count >= LabGazeRules.minimumTrainingRows,
              let error = LabGazeCheck.kernelError(used, aspect: aspect, spread: all),
              let fit = LabGazeKernelFit.fit(inputs: used.map { SIMD2($0.x[0], $0.x[1]) }, targets: used.map(\.y), spread: all) else { return nil }
        return LabGazeCalibration(method: method, model: .kernel(fit), errorPercent: error, frames: used.count, delay: delay)
    }

    /// The basic method: the ten features and a ridge fit, with the same honest error.
    static func basic(_ observations: [LabGazeObservation], dots: [LabGazeDot], aspect: Double,
                      lambda: Double = LabGazeRules.defaultLambda) -> LabGazeCalibration? {
        let used = rows(observations.filter { $0.confidence >= LabGazeRules.minimumConfidence && $0.features?.count == LabGazeRules.featureCount },
                        dots: dots, delayMs: 0) { $0.features }
        guard used.count >= LabGazeRules.minimumTrainingRows,
              let model = LabRidgeModel.fit(features: used.map(\.x), targets: used.map { [$0.y.x, $0.y.y] }, lambda: lambda),
              let error = LabGazeCheck.leaveOneDotOut(used, aspect: aspect, fit: { train, test in
                  LabRidgeModel.fit(features: train.map(\.x), targets: train.map { [$0.y.x, $0.y.y] }, lambda: lambda)
                      .map { m in test.map { r in let p = m.predict(r.x); return SIMD2(p[0], p[1]) } }
              }) else { return nil }
        return LabGazeCalibration(method: .vision, model: .ridge(model), errorPercent: error, frames: used.count)
    }

    /// The model's calibration when there is a model that works, else the basic one.
    static func make(_ capture: LabGazeCapture, net: LabGazeNet?) -> LabGazeCalibration? {
        if let net, let observations = try? capture.frames.map({ try LabGazeObservation($0, net: net) }),
           let made = appearance(observations, dots: capture.dots, aspect: capture.aspect, method: net.method) {
            return made
        }
        return basic(capture.frames.map { LabGazeObservation(t: $0.frame.t, confidence: $0.frame.confidence, features: $0.frame.features) },
                     dots: capture.dots, aspect: capture.aspect)
    }
}
