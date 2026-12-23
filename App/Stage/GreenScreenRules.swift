//
//  GreenScreenRules.swift
//  Greenroom
//
//  Pure (Foundation only; tested by GreenScreenRulesTests). Studio-recording R67: a camera finds by itself whether
//  there is a green screen behind the person. When there is, the person mask comes from the key; when there is not,
//  from person finding (Vision), as before. This file holds the decisions and the small arithmetic, never a picture:
//
//   - which pixels are screen green (`isScreenGreen`) and how much of the background is (`summarize`), measured on a
//     ~64x36 copy about once a second (`measureInterval`);
//   - found / lost with hysteresis (`GreenScreenWatch`: about 2 s each way, found >= 0.6, lost <= 0.35);
//   - how often person finding runs as a guard while keying (`personFindingInterval`, about 5 a second);
//   - how the key's alpha and the guard's person mask become one mask (`combine`).
//
//  The drawing side (Core Image) is `GreenScreenKey` / `GreenScreenTracker`.
//

import Foundation

enum GreenScreenRules {

    // MARK: The quiet note in Settings (R67.4)

    /// The lines Settings > Devices shows under the camera's look: one per camera whose green screen is found
    /// now (`found[slot]`), none when none is. With one camera slot the line is plain; with two it names the camera.
    static func noteLines(found: [Bool]) -> [String] {
        if found.count <= 1 { return found.first == true ? ["Green screen in use"] : [] }
        return found.enumerated().filter { $0.element }.map { "Camera \($0.offset + 1): green screen in use" }
    }

    // MARK: Numbers (R67.1)

    /// Found when at least this share of the background is screen green...
    static let foundAt = 0.6
    /// ...and lost when it falls to this share or below. The gap is the hysteresis.
    static let lostAt = 0.35
    /// How long a camera must hold to one side before switching.
    static let switchSeconds = 2.0
    /// The check runs about once a second per camera, never per frame.
    static let measureInterval: TimeInterval = 1.0
    /// The measuring copy.
    static let measureWidth = 64, measureHeight = 36
    /// Fewer background samples than this and the picture says nothing.
    static let minimumSamples = 20
    /// With no person mask, the frame's border band: this share of the width and height on each side.
    static let borderBand = 0.12
    /// A person mask covering less of the frame than this found nobody.
    static let minimumPersonCoverage = 0.01

    /// R67.3, R67.5: person finding runs every frame until a green screen is in use, then as a guard about 5 a second.
    static func personFindingInterval(keying: Bool) -> TimeInterval { keying ? 0.2 : 0 }

    // MARK: Which pixels are screen green

    /// Screen green by hue (a green band), saturation (not a pale wall) and value (not a shadow): one rule, 0...255 each.
    static func isScreenGreen(r: UInt8, g: UInt8, b: UInt8) -> Bool {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let hi = max(rf, gf, bf), lo = min(rf, gf, bf)
        guard hi >= 0.2, gf == hi, hi > 0 else { return false }
        let delta = hi - lo
        guard delta / hi >= 0.35 else { return false }
        let hue = 60 * (2 + (bf - rf) / delta)      // green is the largest, so the hue is 60...180
        return hue >= 75 && hue <= 165
    }

    // MARK: A grey picture

    /// An 8-bit grey picture: a mask.
    struct Plane: Equatable {
        let width: Int, height: Int
        var bytes: [UInt8]
        init(width: Int, height: Int, fill: UInt8 = 0) {
            self.width = width; self.height = height
            bytes = [UInt8](repeating: fill, count: max(0, width * height))
        }
        init(width: Int, height: Int, bytes: [UInt8]) { self.width = width; self.height = height; self.bytes = bytes }
        subscript(x: Int, y: Int) -> UInt8 {
            get { bytes[y * width + x] }
            set { bytes[y * width + x] = newValue }
        }
        /// The value at a position given in another picture's pixels (nearest).
        func sample(x: Int, y: Int, in w: Int, _ h: Int) -> UInt8 {
            let sx = min(width - 1, max(0, x * width / max(1, w)))
            let sy = min(height - 1, max(0, y * height / max(1, h)))
            return bytes[sy * width + sx]
        }
        /// Share of the picture that is person (above half).
        var coverage: Double {
            guard !bytes.isEmpty else { return 0 }
            return Double(bytes.reduce(0) { $0 + ($1 > 128 ? 1 : 0) }) / Double(bytes.count)
        }
    }

    // MARK: Measuring (R67.1)

    /// What one look at the background found.
    struct Summary: Equatable {
        /// 0...1: the share of the background samples that are screen green.
        var greenFraction: Double
        /// How many background samples there were.
        var samples: Int
    }

    /// The background of a small BGRA copy (rows packed, 4 bytes a pixel): outside the person mask when one found somebody,
    /// else the frame's border band.
    static func summarize(bgra: [UInt8], width: Int, height: Int, personMask: Plane?) -> Summary {
        guard width > 0, height > 0, bgra.count >= width * height * 4 else { return Summary(greenFraction: 0, samples: 0) }
        let useMask = (personMask?.coverage ?? 0) >= minimumPersonCoverage
        let bandX = max(1, Int((Double(width) * borderBand).rounded())), bandY = max(1, Int((Double(height) * borderBand).rounded()))
        var green = 0, samples = 0
        for y in 0..<height {
            for x in 0..<width {
                if useMask, let personMask {
                    guard personMask.sample(x: x, y: y, in: width, height) < 64 else { continue }
                } else {
                    guard x < bandX || x >= width - bandX || y < bandY || y >= height - bandY else { continue }
                }
                samples += 1
                let i = (y * width + x) * 4
                if isScreenGreen(r: bgra[i + 2], g: bgra[i + 1], b: bgra[i]) { green += 1 }
            }
        }
        return Summary(greenFraction: samples == 0 ? 0 : Double(green) / Double(samples), samples: samples)
    }

    // MARK: The mask (R67.2, R67.3)

    /// One mask from the key and the guard. `key` is the key's alpha: 255 keeps (not green), 0 removes (screen green).
    /// Inside the screen's reach (between its green pixels along the row or the column) the key decides, united with the
    /// green clothes the guard found (`greenClothes`) so they never cut the person; outside it (the frame edges the screen does not cover) the guard alone
    /// decides, because there the key would keep the whole room. No guard: the key alone inside the reach, nothing outside.
    /// `clothes` comes from the frame the guard was found on; nil works it out here, for a guard found on this very frame.
    static func combine(key: Plane, personGuard: Plane?, clothes: Plane? = nil) -> Plane {
        let w = key.width, h = key.height
        var out = Plane(width: w, height: h)
        guard w > 0, h > 0 else { return out }
        // Where is the screen: green pixels (alpha low), counted per row and per column; stray ones are noise.
        let minRow = max(3, w / 40), minCol = max(3, h / 40)
        var rowCount = [Int](repeating: 0, count: h), colCount = [Int](repeating: 0, count: w)
        var rowMin = [Int](repeating: w, count: h), rowMax = [Int](repeating: -1, count: h)
        var colMin = [Int](repeating: h, count: w), colMax = [Int](repeating: -1, count: w)
        for y in 0..<h {
            for x in 0..<w where key.bytes[y * w + x] < 128 {
                rowCount[y] += 1; colCount[x] += 1
                if x < rowMin[y] { rowMin[y] = x }
                if x > rowMax[y] { rowMax[y] = x }
                if y < colMin[x] { colMin[x] = y }
                if y > colMax[x] { colMax[x] = y }
            }
        }
        let full = personGuard.map { resized($0, w, h) } ?? Plane(width: w, height: h)
        let held = clothes ?? personGuard.map { greenClothes(key: key, personGuard: $0) } ?? Plane(width: w, height: h)
        for y in 0..<h {
            let rowOn = rowCount[y] >= minRow
            for x in 0..<w {
                let reach = (rowOn && x >= rowMin[y] && x <= rowMax[y])
                    || (colCount[x] >= minCol && y >= colMin[x] && y <= colMax[x])
                let i = y * w + x
                out.bytes[i] = reach ? max(key.bytes[i], held.bytes[i]) : full.bytes[i]
            }
        }
        return out
    }

    /// The green clothes: where the guard's person was screen green ON THE SAME FRAME, as 0 or 255. Both must be of one frame:
    /// the guard is up to 0.2 s old while keying, and an old guard laid over a newer key puts the screen's green back
    /// wherever a hand has just been. The guard is shrunk first (Vision's mask is coarse and loose at the edge), then only
    /// pieces wide enough to be clothing stay, so the gaps between fingers and a rim round the head never count.
    static func greenClothes(key: Plane, personGuard: Plane) -> Plane {
        let w = key.width, h = key.height
        var out = eroded(resized(personGuard, w, h), radius: max(2, w / 100))
        for i in 0..<(w * h) where key.bytes[i] >= 128 { out.bytes[i] = 0 }
        let wide = max(2, w / 60)
        return inverted(eroded(inverted(eroded(out, radius: wide)), radius: wide))
    }

    private static func resized(_ plane: Plane, _ w: Int, _ h: Int) -> Plane {
        guard plane.width != w || plane.height != h else { return plane }
        var out = Plane(width: w, height: h)
        for y in 0..<h { for x in 0..<w { out.bytes[y * w + x] = plane.sample(x: x, y: y, in: w, h) } }
        return out
    }

    private static func inverted(_ plane: Plane) -> Plane {
        Plane(width: plane.width, height: plane.height, bytes: plane.bytes.map { 255 - $0 })
    }

    /// The plane with every bright region (above half) shrunk by `radius` pixels, as 0 or 255 (a two-pass distance to the
    /// nearest dark pixel, so it costs the same at any radius; outside the picture counts as bright, so a person cut by the
    /// frame's edge stays whole there).
    static func eroded(_ plane: Plane, radius: Int) -> Plane {
        let w = plane.width, h = plane.height
        guard w > 0, h > 0, radius > 0 else { return plane }
        let far = Int32(Int16.max)
        var dist = [Int32](repeating: far, count: w * h)
        for i in 0..<(w * h) where plane.bytes[i] <= 128 { dist[i] = 0 }
        dist.withUnsafeMutableBufferPointer { d in
            for y in 0..<h { for x in 0..<w {
                var m = d[y * w + x]
                if x > 0 { m = min(m, d[y * w + x - 1] + 1) }
                if y > 0 {
                    m = min(m, d[(y - 1) * w + x] + 1)
                    if x > 0 { m = min(m, d[(y - 1) * w + x - 1] + 1) }
                    if x < w - 1 { m = min(m, d[(y - 1) * w + x + 1] + 1) }
                }
                d[y * w + x] = m
            } }
            for y in stride(from: h - 1, through: 0, by: -1) { for x in stride(from: w - 1, through: 0, by: -1) {
                var m = d[y * w + x]
                if x < w - 1 { m = min(m, d[y * w + x + 1] + 1) }
                if y < h - 1 {
                    m = min(m, d[(y + 1) * w + x] + 1)
                    if x < w - 1 { m = min(m, d[(y + 1) * w + x + 1] + 1) }
                    if x > 0 { m = min(m, d[(y + 1) * w + x - 1] + 1) }
                }
                d[y * w + x] = m
            } }
        }
        var out = Plane(width: w, height: h)
        for i in 0..<(w * h) where dist[i] > Int32(radius) { out.bytes[i] = 255 }
        return out
    }
}

// MARK: Found and lost (R67.1)

/// One camera's green screen state. Fed one `Summary` about once a second; it switches only after the picture has been
/// on the other side of the threshold for `switchSeconds` without a break, so lighting flicker never toggles it.
struct GreenScreenWatch {
    enum Change: Equatable { case found, lost }

    private(set) var isFound = false
    private var since: TimeInterval?

    static var found: GreenScreenWatch { var w = GreenScreenWatch(); w.isFound = true; return w }

    mutating func ingest(_ summary: GreenScreenRules.Summary, now: TimeInterval) -> Change? {
        guard summary.samples >= GreenScreenRules.minimumSamples else { since = nil; return nil }
        let toward = isFound ? summary.greenFraction <= GreenScreenRules.lostAt
                             : summary.greenFraction >= GreenScreenRules.foundAt
        guard toward else { since = nil; return nil }
        let start = since ?? now
        since = start
        guard now - start >= GreenScreenRules.switchSeconds else { return nil }
        isFound.toggle()
        since = nil
        return isFound ? .found : .lost
    }

    /// Nothing looks at this camera for a while: the answer stays, a half-counted change does not.
    mutating func pause() { since = nil }

    /// The camera restarted or its picture went away: forget it all.
    mutating func reset() { isFound = false; since = nil }
}

// MARK: Rate

/// Lets something run at most once per interval (an interval of 0 lets every call through).
struct IntervalGate {
    private var last: TimeInterval?

    mutating func due(now: TimeInterval, interval: TimeInterval) -> Bool {
        if let last, now - last < interval - 0.0001 { return false }
        last = now
        return true
    }

    mutating func reset() { last = nil }
}
