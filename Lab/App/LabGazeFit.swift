//
//  LabGazeFit.swift
//
//  EXPERIMENTAL gaze (docs/specs/lab.md R44): the per-person calibration on the appearance model's two numbers, and what is
//  said about it. Pure Swift.
//
//    - `LabGazeKernelFit`: kernel ridge (a linear part and a soft RBF part) from where the gaze ray meets the screen plane
//      to where the person was looking.
//    - `leaveOneDotOut`: the honest error. Each dot in turn is left out of the fit and predicted.
//    - `estimateDelay`: how far the camera runs behind the dots, only when the calibration clearly shows it.
//    - `LabGazeFixation`: each fixation gets its median, so the map does not shimmer.
//
//  Settings are the ones chosen on the benchmark's development people. Tested in Lab/Tests/LabGazeFitTests.swift.
//
import Foundation

/// One calibration frame: what was measured (`x`), where the dot was (`y`), which dot.
struct LabGazeRow: Equatable {
    var x: [Double]
    var y: SIMD2<Double>
    var dot: Int
}

struct LabGazeKernelFit: Equatable {
    static let gamma = 0.03 / 2
    static let linear = 1.0 / 2
    static let lambda = 0.03
    static let clip = 6.0
    /// An input that barely moved during the dots has its scale floored at this share of its spread over the recording.
    static let spreadFloor = 0.25

    var mean: SIMD2<Double>
    var scale: SIMD2<Double>
    var centre: SIMD2<Double>
    var offset: SIMD2<Double>
    var support: [SIMD2<Double>]
    var alpha: [SIMD2<Double>]

    /// `spread`: every input seen in the recording (no positions needed); the training inputs when empty.
    static func fit(inputs: [SIMD2<Double>], targets: [SIMD2<Double>], spread: [SIMD2<Double>] = []) -> LabGazeKernelFit? {
        let n = inputs.count
        guard n >= 3, targets.count == n else { return nil }
        let mean = inputs.reduce(SIMD2(0, 0), +) / Double(n)
        let own = deviation(inputs), all = deviation(spread.isEmpty ? inputs : spread)
        var scale = SIMD2(max(own.x, spreadFloor * all.x), max(own.y, spreadFloor * all.y))
        if !(scale.x > 1e-6) { scale.x = 1 }
        if !(scale.y > 1e-6) { scale.y = 1 }
        var z = inputs.map { standardise($0, mean: mean, scale: scale) }
        let centre = z.reduce(SIMD2(0, 0), +) / Double(n)
        z = z.map { $0 - centre }
        let offset = targets.reduce(SIMD2(0, 0), +) / Double(n)
        var k = [Double](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in 0...i {
                let v = kernel(z[i], z[j]) + (i == j ? lambda : 0)
                k[i * n + j] = v; k[j * n + i] = v
            }
        }
        guard let alpha = cholesky(k, n: n, rhs: targets.map { $0 - offset }) else { return nil }
        return LabGazeKernelFit(mean: mean, scale: scale, centre: centre, offset: offset, support: z, alpha: alpha)
    }

    func predict(_ x: SIMD2<Double>) -> SIMD2<Double> {
        let z = Self.standardise(x, mean: mean, scale: scale) - centre
        var out = offset
        for i in support.indices { out += Self.kernel(z, support[i]) * alpha[i] }
        return out
    }

    private static func standardise(_ x: SIMD2<Double>, mean: SIMD2<Double>, scale: SIMD2<Double>) -> SIMD2<Double> {
        let z = (x - mean) / scale
        return SIMD2(min(clip, max(-clip, z.x)), min(clip, max(-clip, z.y)))
    }

    private static func kernel(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let d = a - b
        return exp(-gamma * (d.x * d.x + d.y * d.y)) + linear * (a.x * b.x + a.y * b.y)
    }

    private static func deviation(_ v: [SIMD2<Double>]) -> SIMD2<Double> {
        let n = Double(max(1, v.count))
        let mean = v.reduce(SIMD2(0, 0), +) / n
        let sq = v.reduce(SIMD2(0, 0)) { $0 + ($1 - mean) * ($1 - mean) } / n
        return SIMD2(sq.x.squareRoot(), sq.y.squareRoot())
    }

    /// Solves the symmetric positive definite system for both outputs at once.
    static func cholesky(_ matrix: [Double], n: Int, rhs: [SIMD2<Double>]) -> [SIMD2<Double>]? {
        var l = matrix
        for j in 0..<n {
            var d = l[j * n + j]
            for k in 0..<j { d -= l[j * n + k] * l[j * n + k] }
            guard d > 1e-12 else { return nil }
            let root = d.squareRoot()
            l[j * n + j] = root
            for i in (j + 1)..<max(n, j + 1) {
                var s = l[i * n + j]
                for k in 0..<j { s -= l[i * n + k] * l[j * n + k] }
                l[i * n + j] = s / root
            }
        }
        var x = rhs
        for i in 0..<n {
            for k in 0..<i { x[i] -= l[i * n + k] * x[k] }
            x[i] /= l[i * n + i]
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            for k in (i + 1)..<max(n, i + 1) { x[i] -= l[k * n + i] * x[k] }
            x[i] /= l[i * n + i]
        }
        return x
    }
}

enum LabGazeCheck {
    /// A calibration must have seen the face at this many dots.
    static let minimumDots = 5

    /// The honest error: the fit without each dot in turn, measured on that dot's frames. Percent of the screen's width, the
    /// mean over the dots (so a dot with more frames does not count for more). Nil when there are too few dots.
    /// `predict` fits on the first rows and answers for the second.
    static func leaveOneDotOut(_ rows: [LabGazeRow], aspect: Double,
                               fit: (_ train: [LabGazeRow], _ test: [LabGazeRow]) -> [SIMD2<Double>]?) -> Double? {
        let dots = Set(rows.map(\.dot)).sorted()
        guard dots.count >= minimumDots else { return nil }
        var total = 0.0
        for dot in dots {
            let test = rows.filter { $0.dot == dot }, train = rows.filter { $0.dot != dot }
            guard let predicted = fit(train, test), predicted.count == test.count else { return nil }
            var sum = 0.0
            for (p, r) in zip(predicted, test) {
                // A guess off the screen is shown at its edge, so it is measured there.
                sum += LabGazeRules.errorInWidths(dx: p.x.clamped(0, 1) - r.y.x, dy: p.y.clamped(0, 1) - r.y.y, aspect: aspect)
            }
            total += sum / Double(test.count)
        }
        return total / Double(dots.count) * 100
    }

    static func kernelError(_ rows: [LabGazeRow], aspect: Double, spread: [SIMD2<Double>] = []) -> Double? {
        leaveOneDotOut(rows, aspect: aspect) { train, test in
            guard let m = LabGazeKernelFit.fit(inputs: train.map { SIMD2($0.x[0], $0.x[1]) }, targets: train.map(\.y), spread: spread) else { return nil }
            return test.map { m.predict(SIMD2($0.x[0], $0.x[1])) }
        }
    }

    // MARK: The camera's delay

    static let largestDelayMs = 600
    static let delayStepMs = 50
    /// A delay is believed only when it lowers the leave-one-dot-out error by this share, and by this much in percent of the
    /// screen's width. Thirteen delays are tried on the same nine dots, so a smaller gain is mostly luck.
    static let delayShare = 0.10
    static let delayPoints = 0.3
    static let rowsPerDot = 4

    struct Delay: Equatable {
        var ms: Int
        /// The share the error fell by; 0 when no delay is used.
        var gain: Double
        static let none = Delay(ms: 0, gain: 0)
    }

    /// `rows(d)`: the calibration rows when a frame stamped t is taken to show the eyes at t − d.
    static func estimateDelay(aspect: Double, spread: [SIMD2<Double>] = [], rows: (Int) -> [LabGazeRow]) -> Delay {
        let base = rows(0)
        let dots = Set(base.map(\.dot))
        guard let atZero = kernelError(base, aspect: aspect, spread: spread) else { return .none }
        var errors: [(ms: Int, error: Double)] = []
        for d in stride(from: delayStepMs, through: largestDelayMs, by: delayStepMs) {
            let r = rows(d)
            // A delay that loses dots is not comparable.
            guard dots.allSatisfy({ dot in r.lazy.filter { $0.dot == dot }.count >= rowsPerDot }),
                  let e = kernelError(r, aspect: aspect, spread: spread) else { continue }
            errors.append((d, e))
        }
        guard let least = errors.map(\.error).min(), atZero - least >= max(delayShare * atZero, delayPoints) else { return .none }
        // The smallest delay that does about as well as the best one.
        guard let pick = errors.first(where: { $0.error <= least * 1.03 }) else { return .none }
        return Delay(ms: pick.ms, gain: (atZero - pick.error) / atZero)
    }
}

/// The fixation filter: a median of three, then runs of points whose spread (width plus height) stays under the threshold,
/// each given its median.
enum LabGazeFixation {
    static let threshold = 0.08
    static let gapMs = 500

    /// A whole take at once. Samples in time order; a gap longer than `gapMs` ends a stretch. Positions end up in 0...1.
    static func filter(_ samples: [LabGazeSample]) -> [LabGazeSample] {
        var out: [LabGazeSample] = []
        out.reserveCapacity(samples.count)
        var start = 0
        while start < samples.count {
            var end = start + 1
            while end < samples.count, samples[end].t - samples[end - 1].t <= gapMs, samples[end].t >= samples[end - 1].t { end += 1 }
            out += run(Array(samples[start..<end]))
            start = end
        }
        return out
    }

    private static func run(_ a: [LabGazeSample]) -> [LabGazeSample] {
        let m: [SIMD2<Double>] = a.indices.map { i in
            let three = [a[max(0, i - 1)], a[i], a[min(a.count - 1, i + 1)]]
            return SIMD2(LabGazeRules.median(three.map(\.x)), LabGazeRules.median(three.map(\.y)))
        }
        var out = a
        var i = 0
        while i < m.count {
            var j = i + 1, lo = m[i], hi = m[i]
            while j < m.count {
                let l = SIMD2(min(lo.x, m[j].x), min(lo.y, m[j].y)), h = SIMD2(max(hi.x, m[j].x), max(hi.y, m[j].y))
                if (h.x - l.x) + (h.y - l.y) > threshold { break }
                lo = l; hi = h; j += 1
            }
            let x = LabGazeRules.median(m[i..<j].map(\.x)).clamped(0, 1), y = LabGazeRules.median(m[i..<j].map(\.y)).clamped(0, 1)
            for k in i..<j { out[k].x = x; out[k].y = y }
            i = j
        }
        return out
    }
}

/// The same filter as the samples arrive: it can only look back.
struct LabGazeLiveFixation {
    private var recent: [LabGazeSample] = []
    private var group: [SIMD2<Double>] = []
    private var lo = SIMD2(0.0, 0.0), hi = SIMD2(0.0, 0.0)

    mutating func add(_ s: LabGazeSample) -> LabGazeSample {
        if let last = recent.last, s.t - last.t > LabGazeFixation.gapMs || s.t < last.t { recent = []; group = [] }
        recent.append(s)
        if recent.count > 3 { recent.removeFirst() }
        let m = SIMD2(LabGazeRules.median(recent.map(\.x)), LabGazeRules.median(recent.map(\.y)))
        let l = SIMD2(min(lo.x, m.x), min(lo.y, m.y)), h = SIMD2(max(hi.x, m.x), max(hi.y, m.y))
        if group.isEmpty || (h.x - l.x) + (h.y - l.y) > LabGazeFixation.threshold {
            group = [m]; lo = m; hi = m
        } else {
            group.append(m); lo = l; hi = h
            // A long look does not need all of its past to know where it is.
            if group.count > 50 { group.removeFirst() }
        }
        var out = s
        out.x = LabGazeRules.median(group.map(\.x)).clamped(0, 1)
        out.y = LabGazeRules.median(group.map(\.y)).clamped(0, 1)
        return out
    }
}
