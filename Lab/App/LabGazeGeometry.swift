//
//  LabGazeGeometry.swift
//
//  EXPERIMENTAL gaze (docs/specs/lab.md R44): the geometry around the appearance model, pure Swift. The standard gaze data
//  normalisation (Sugano et al. 2014, Zhang et al. 2018), written here from the published method:
//
//    1. `pose`: the head's rotation and position from six landmarks (the four eye corners and the two sides of the nose)
//       and a six-point face model, by minimising the reprojection error (Levenberg-Marquardt).
//    2. `normalise`: a virtual camera that looks straight at the face from a fixed distance, with the head's roll taken out;
//       `warp` draws what it sees, a 224 px crop.
//    3. `screenPoint`: the model's gaze angles, turned back into the real camera, meet the plane of the screen.
//
//  Camera coordinates: x to the picture's right, y down, z away from the camera. Millimetres. Pixels have their origin at
//  the top left. Tested in Lab/Tests/LabGazeGeometryTests.swift.
//
import Foundation

/// A 3 by 3 matrix, row by row.
struct LabMat3: Equatable {
    var m: [Double]

    static let identity = LabMat3(m: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    init(m: [Double]) { self.m = m }
    init(rows a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) { m = [a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z] }

    subscript(r: Int, c: Int) -> Double { m[r * 3 + c] }
    var transposed: LabMat3 { LabMat3(m: [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]) }

    static func * (a: LabMat3, b: LabMat3) -> LabMat3 {
        var out = [Double](repeating: 0, count: 9)
        for r in 0..<3 { for c in 0..<3 { out[r * 3 + c] = a.m[r * 3] * b.m[c] + a.m[r * 3 + 1] * b.m[3 + c] + a.m[r * 3 + 2] * b.m[6 + c] } }
        return LabMat3(m: out)
    }

    static func * (a: LabMat3, v: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.m[0] * v.x + a.m[1] * v.y + a.m[2] * v.z, a.m[3] * v.x + a.m[4] * v.y + a.m[5] * v.z,
              a.m[6] * v.x + a.m[7] * v.y + a.m[8] * v.z)
    }

    var inverse: LabMat3? {
        let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
        let A = e * i - f * h, B = f * g - d * i, C = d * h - e * g
        let det = a * A + b * B + c * C
        guard abs(det) > 1e-12 else { return nil }
        return LabMat3(m: [A, c * h - b * i, b * f - c * e, B, a * i - c * g, c * d - a * f, C, b * g - a * h, a * e - b * d].map { $0 / det })
    }

    /// The rotation about the axis `v`, by its length in radians (Rodrigues).
    static func rotation(_ v: SIMD3<Double>) -> LabMat3 {
        let angle = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
        guard angle > 1e-12 else { return .identity }
        let k = v / angle, c = cos(angle), s = sin(angle), t = 1 - c
        return LabMat3(m: [
            c + k.x * k.x * t, k.x * k.y * t - k.z * s, k.x * k.z * t + k.y * s,
            k.y * k.x * t + k.z * s, c + k.y * k.y * t, k.y * k.z * t - k.x * s,
            k.z * k.x * t - k.y * s, k.z * k.y * t + k.x * s, c + k.z * k.z * t,
        ])
    }
}

/// A pinhole camera without distortion.
struct LabGazeCamera: Equatable {
    var focal: Double
    var cx: Double
    var cy: Double

    /// A webcam of unknown make: the benchmark's assumption, a focal length of 600 px on a picture 640 px wide.
    static func assumed(width: Int, height: Int) -> LabGazeCamera {
        LabGazeCamera(focal: 600 * Double(width) / 640, cx: Double(width) / 2, cy: Double(height) / 2)
    }

    var matrix: LabMat3 { LabMat3(m: [focal, 0, cx, 0, focal, cy, 0, 0, 1]) }

    func project(_ p: SIMD3<Double>) -> SIMD2<Double> { SIMD2(focal * p.x / p.z + cx, focal * p.y / p.z + cy) }
}

enum LabGazeGeometry {
    /// The face model: an average adult, from published anthropometric distances (outer eye corners about 90 mm apart, inner
    /// about 32 mm, the nose about 35 mm wide and 40 mm below the eyes). In the landmarks' order, left to right in the
    /// picture: the first eye's outer and inner corner, the second eye's inner and outer corner, the nose's two sides.
    static let faceModel: [SIMD3<Double>] = [
        SIMD3(-45, 0, 5), SIMD3(-16, 0, 0), SIMD3(16, 0, 0), SIMD3(45, 0, 5), SIMD3(-17.5, 40, -8), SIMD3(17.5, 40, -8),
    ]

    // MARK: The six landmarks

    /// The outermost left and right points of each eye's outline and of the nose region, eyes in picture order. Nil when an
    /// outline has too few points.
    static func six(eyes: [[SIMD2<Double>]], nose: [SIMD2<Double>]) -> [SIMD2<Double>]? {
        guard eyes.count == 2, eyes.allSatisfy({ $0.count >= 4 }), nose.count >= 4 else { return nil }
        func meanX(_ p: [SIMD2<Double>]) -> Double { p.reduce(0) { $0 + $1.x } / Double(p.count) }
        func ends(_ p: [SIMD2<Double>]) -> [SIMD2<Double>] { [p.min { $0.x < $1.x }!, p.max { $0.x < $1.x }!] }
        let ordered = eyes.sorted { meanX($0) < meanX($1) }
        return ends(ordered[0]) + ends(ordered[1]) + ends(nose)
    }

    /// How open an eye is: its height across the line between its corners, over its width.
    static func openness(_ eye: [SIMD2<Double>]) -> Double {
        guard eye.count >= 4, let a = eye.min(by: { $0.x < $1.x }), let b = eye.max(by: { $0.x < $1.x }) else { return 0 }
        let axis = b - a, width = (axis.x * axis.x + axis.y * axis.y).squareRoot()
        guard width > 1e-6 else { return 0 }
        let across = eye.map { (($0.x - a.x) * -axis.y + ($0.y - a.y) * axis.x) / width }
        return (across.max()! - across.min()!) / width
    }

    /// Both eyes flatter than this are closed: there is nothing to read.
    static let closedEyeOpenness = 0.08

    static func eyesClosed(_ eyes: [[SIMD2<Double>]]) -> Bool { !eyes.isEmpty && eyes.allSatisfy { openness($0) < closedEyeOpenness } }

    // MARK: Head pose

    struct Pose: Equatable {
        var rotation: LabMat3
        var translation: SIMD3<Double>
        /// Root mean square reprojection error, as a share of the distance between the outer eye corners in the picture.
        var misfit: Double
    }

    /// A pose this far off the landmarks, or this near or far, is not a face the model can be trusted with.
    static let largestMisfit = 0.12
    static let distanceRange = 150.0...2500.0

    static func pose(points: [SIMD2<Double>], camera: LabGazeCamera, model: [SIMD3<Double>] = faceModel) -> Pose? {
        guard points.count == model.count, points.count >= 4 else { return nil }
        let span = points[3] - points[0], eyeSpan = (span.x * span.x + span.y * span.y).squareRoot()
        let modelSpan = model[3].x - model[0].x
        guard eyeSpan > 8, modelSpan > 0 else { return nil }
        let roll = atan2(span.y, span.x)
        let mean = points.reduce(SIMD2(0, 0), +) / Double(points.count)
        let middle = model.reduce(SIMD3(0, 0, 0), +) / Double(model.count)
        let depth = camera.focal * modelSpan / eyeSpan
        let centre = SIMD3((mean.x - camera.cx) / camera.focal * depth, (mean.y - camera.cy) / camera.focal * depth, depth)

        func residuals(_ p: [Double]) -> [Double]? {
            let r = LabMat3.rotation(SIMD3(p[0], p[1], p[2])), t = SIMD3(p[3], p[4], p[5])
            var out: [Double] = []
            out.reserveCapacity(points.count * 2)
            for (i, m) in model.enumerated() {
                let c = r * m + t
                guard c.z > 1 else { return nil }
                let q = camera.project(c)
                out.append(q.x - points[i].x); out.append(q.y - points[i].y)
            }
            return out
        }

        // Starts turned a little each way, so that the mirror-image minimum is not the only one tried.
        var best: (p: [Double], cost: Double)?
        for yaw in [0.0, -0.5, 0.5] {
            for pitch in [0.0, 0.35] {
                let start = LabMat3.rotation(SIMD3(0, 0, roll)) * LabMat3.rotation(SIMD3(pitch, 0, 0)) * LabMat3.rotation(SIMD3(0, yaw, 0))
                let v = rotationVector(start)
                let t = centre - start * middle
                guard let found = levenbergMarquardt([v.x, v.y, v.z, t.x, t.y, t.z], residuals: residuals) else { continue }
                if found.cost < (best?.cost ?? .infinity) { best = found }
            }
        }
        guard let best else { return nil }
        let p = best.p
        return Pose(rotation: .rotation(SIMD3(p[0], p[1], p[2])), translation: SIMD3(p[3], p[4], p[5]),
                    misfit: (best.cost / Double(points.count)).squareRoot() / eyeSpan)
    }

    static func rotationVector(_ r: LabMat3) -> SIMD3<Double> {
        let cosine = max(-1, min(1, (r.m[0] + r.m[4] + r.m[8] - 1) / 2))
        let angle = acos(cosine)
        guard angle > 1e-9 else { return SIMD3(0, 0, 0) }
        let axis = SIMD3(r[2, 1] - r[1, 2], r[0, 2] - r[2, 0], r[1, 0] - r[0, 1])
        let n = 2 * sin(angle)
        guard abs(n) > 1e-9 else { return SIMD3(0, angle, 0) }
        return axis / n * angle
    }

    private static func levenbergMarquardt(_ start: [Double], residuals: ([Double]) -> [Double]?) -> (p: [Double], cost: Double)? {
        var p = start
        guard var r = residuals(p) else { return nil }
        var cost = r.reduce(0) { $0 + $1 * $1 }
        var lambda = 1e-3
        let n = p.count
        for _ in 0..<60 {
            var jacobian = [[Double]](repeating: [], count: n)
            for j in 0..<n {
                let h = j < 3 ? 1e-6 : 1e-3
                var up = p, down = p
                up[j] += h; down[j] -= h
                guard let a = residuals(up), let b = residuals(down) else { return (p, cost) }
                jacobian[j] = zip(a, b).map { ($0 - $1) / (2 * h) }
            }
            var gram = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
            var gradient = [Double](repeating: 0, count: n)
            for i in 0..<n {
                for j in 0..<n { gram[i][j] = zip(jacobian[i], jacobian[j]).reduce(0) { $0 + $1.0 * $1.1 } }
                gradient[i] = -zip(jacobian[i], r).reduce(0) { $0 + $1.0 * $1.1 }
            }
            var improved = false
            while lambda < 1e9 {
                var damped = gram
                for i in 0..<n { damped[i][i] += lambda * max(gram[i][i], 1e-9) }
                if let step = LabRidgeModel.solve(damped, gradient) {
                    let next = zip(p, step).map(+)
                    if let rn = residuals(next) {
                        let c = rn.reduce(0) { $0 + $1 * $1 }
                        if c < cost {
                            let small = cost - c < 1e-10 * max(cost, 1)
                            p = next; r = rn; cost = c; lambda = max(lambda / 10, 1e-7)
                            improved = !small
                            break
                        }
                    }
                }
                lambda *= 10
            }
            if !improved { break }
        }
        return (p, cost)
    }

    // MARK: Normalisation

    static let cropSize = 224
    static let normalisedFocal = 960.0
    static let normalisedDistance = 600.0

    struct Normalisation: Equatable {
        /// Turns real camera coordinates into the virtual camera's.
        var rotation: LabMat3
        /// The face's middle in real camera coordinates.
        var centre: SIMD3<Double>
        /// Takes a source pixel to a crop pixel.
        var homography: LabMat3
    }

    static func normalise(pose: Pose, camera: LabGazeCamera, model: [SIMD3<Double>] = faceModel) -> Normalisation? {
        let face = model.map { pose.rotation * $0 + pose.translation }
        guard face.count == 6 else { return nil }
        let eyes = face[0..<4].reduce(SIMD3(0, 0, 0), +) / 4, nose = face[4..<6].reduce(SIMD3(0, 0, 0), +) / 2
        let centre = (eyes + nose) / 2
        let distance = length(centre)
        guard distance > 1 else { return nil }
        let forward = centre / distance
        let headX = SIMD3(pose.rotation[0, 0], pose.rotation[1, 0], pose.rotation[2, 0])
        let downRaw = cross(forward, headX)
        guard length(downRaw) > 1e-9 else { return nil }
        let down = downRaw / length(downRaw)
        let rightRaw = cross(down, forward)
        let right = rightRaw / length(rightRaw)
        let rotation = LabMat3(rows: right, down, forward)
        let half = Double(cropSize) / 2
        let virtual = LabMat3(m: [normalisedFocal, 0, half, 0, normalisedFocal, half, 0, 0, 1])
        let scale = LabMat3(m: [1, 0, 0, 0, 1, 0, 0, 0, normalisedDistance / distance])
        guard let back = camera.matrix.inverse else { return nil }
        return Normalisation(rotation: rotation, centre: centre, homography: virtual * scale * rotation * back)
    }

    static func length(_ v: SIMD3<Double>) -> Double { (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot() }
    static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    // MARK: The warp

    /// The crop the virtual camera sees, `size` × `size` RGB, from a BGRA picture: each crop pixel is looked up in the
    /// source (bilinear; outside the picture is black), as `cv2.warpPerspective` does.
    static func warp(bgra: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int, homography: LabMat3,
                     size: Int = cropSize) -> [UInt8]? {
        guard let inv = homography.inverse, width > 0, height > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: size * size * 3)
        out.withUnsafeMutableBufferPointer { dst in
            for v in 0..<size {
                let y = Double(v)
                for u in 0..<size {
                    let x = Double(u)
                    let w = inv.m[6] * x + inv.m[7] * y + inv.m[8]
                    guard abs(w) > 1e-12 else { continue }
                    let sx = (inv.m[0] * x + inv.m[1] * y + inv.m[2]) / w
                    let sy = (inv.m[3] * x + inv.m[4] * y + inv.m[5]) / w
                    guard sx > -1, sy > -1, sx < Double(width), sy < Double(height) else { continue }
                    let x0 = Int(sx.rounded(.down)), y0 = Int(sy.rounded(.down))
                    let fx = sx - Double(x0), fy = sy - Double(y0)
                    var b = 0.0, g = 0.0, r = 0.0
                    for (dx, dy, weight) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
                        let px = x0 + dx, py = y0 + dy
                        guard px >= 0, py >= 0, px < width, py < height else { continue }
                        let p = bgra + py * bytesPerRow + px * 4
                        b += weight * Double(p[0]); g += weight * Double(p[1]); r += weight * Double(p[2])
                    }
                    let i = (v * size + u) * 3
                    dst[i] = UInt8(min(255, r + 0.5)); dst[i + 1] = UInt8(min(255, g + 0.5)); dst[i + 2] = UInt8(min(255, b + 0.5))
                }
            }
        }
        return out
    }

    // MARK: The gaze ray

    /// The screen the ray is met with. Its size does not change the fitted answer (the fit standardises each axis), so a
    /// nominal laptop is used; the camera is taken to sit at the middle of the top edge.
    static let nominalScreenMm = SIMD2(331.0, 207.0)

    /// The model's two angles (radians) as a direction in the virtual camera.
    static func direction(pitch: Double, yaw: Double) -> SIMD3<Double> {
        SIMD3(-cos(pitch) * sin(yaw), -sin(pitch), -cos(pitch) * cos(yaw))
    }

    /// Where the gaze meets the screen's plane, 0 to 1 on each axis from the top left of the screen (not clamped).
    static func screenPoint(pitch: Double, yaw: Double, rotation: LabMat3, centre: SIMD3<Double>,
                            screenMm: SIMD2<Double> = nominalScreenMm) -> SIMD2<Double> {
        let g = rotation.transposed * direction(pitch: pitch, yaw: yaw)
        let t = min(3000, max(0, -centre.z / min(g.z, -0.2)))
        return SIMD2(0.5 - (centre.x + g.x * t) / screenMm.x, (centre.y + g.y * t) / screenMm.y)
    }
}
