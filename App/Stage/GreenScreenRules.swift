//
//  GreenScreenRules.swift
//  Greenroom
//
//  Pure (Foundation only; tested by GreenScreenRulesTests). Studio-recording R67: a camera finds by itself whether
//  there is a green screen behind the person. This file holds the small decisions: which pixels are screen green
//  (`isScreenGreen`), how much of it there must be, found and lost (`GreenScreenWatch`), whether the screen fills the
//  picture (`ScreenFill`, R67.9), and the line Settings shows.
//  What is known about the screen itself is `ScreenModel`; the cutting is `PersonMatte`'s.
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

    /// Found when at least this share of the background round the person is one green...
    static let foundAt = 0.45
    /// ...and lost when it falls to this share or below. The gap is the hysteresis.
    static let lostAt = 0.2
    /// A remembered screen is taken up on the first frame at this share of its colour.
    static let rememberedAt = 0.35
    /// A screen is at least this much of the frame: less is a plant or a mug.
    static let leastOfFrame = 0.08
    /// Looks without a screen are this far apart; three in a row find one (about a quarter of a second).
    static let lookInterval: TimeInterval = 0.1
    static let looksToFind = 3
    /// How long a screen must be gone before person finding takes over.
    static let lostSeconds = 1.0
    /// Fewer samples than this and the picture says nothing.
    static let minimumSamples = 20
    /// A person mask covering less of the frame than this found nobody.
    static let minimumPersonCoverage = 0.01

    // MARK: Does the screen fill the picture (R67.9)

    /// Going plain: this share of everything clearly not the person must be green. A 5% strip of room fails it.
    static let fillsAt = 0.97
    /// ...and this share of each of the top, left and right edges, the person included. Staying plain asks less, so a
    /// picture near the limit never goes to and fro.
    static let edgeFillsAt = 0.85, edgeStaysAt = 0.75
    /// How long the answer must hold, without a break, to go plain and to come back.
    static let plainAfter: TimeInterval = 2, guardedAfter: TimeInterval = 1
    /// The change is faded in over this long.
    static let plainFade: TimeInterval = 0.5
    /// The picture is asked whether the screen fills it this often.
    static let coverageInterval: TimeInterval = 0.1

    /// The top edge, and the left and right edges down to two thirds (below that the person's arms often reach the side).
    static func fillsEdges(bgra: [UInt8], width: Int, height: Int, share: Double) -> Bool {
        guard width > 0, height > 0, bgra.count >= width * height * 4 else { return false }
        let bandX = max(1, width / 16), bandY = max(1, height / 16)
        func green(_ xs: Range<Int>, _ ys: Range<Int>) -> Bool {
            var n = 0
            for y in ys {
                for x in xs {
                    let i = (y * width + x) * 4
                    if isScreenGreen(r: bgra[i + 2], g: bgra[i + 1], b: bgra[i]) { n += 1 }
                }
            }
            return Double(n) >= Double(xs.count * ys.count) * share
        }
        let sides = 0..<max(1, height * 2 / 3)
        return green(0..<width, 0..<bandY) && green(0..<bandX, sides) && green((width - bandX)..<width, sides)
    }

    /// Everything round the person is screen green. Pixels close to the person are left out: Vision's edge is loose and
    /// a small copy mixes the two there. Nobody found says nothing.
    static func fillsAround(bgra: [UInt8], width: Int, height: Int, person: Plane) -> Bool {
        guard width > 0, height > 0, bgra.count >= width * height * 4, person.coverage >= minimumPersonCoverage else { return false }
        var outside = Plane(width: width, height: height)
        for y in 0..<height { for x in 0..<width where person.sample(x: x, y: y, in: width, height) <= 128 { outside[x, y] = 255 } }
        let clear = eroded(outside, radius: max(2, width / 32))
        var green = 0, samples = 0
        for i in 0..<(width * height) where clear.bytes[i] > 128 {
            samples += 1
            if isScreenGreen(r: bgra[i * 4 + 2], g: bgra[i * 4 + 1], b: bgra[i * 4]) { green += 1 }
        }
        return samples >= minimumSamples && Double(green) >= Double(samples) * fillsAt
    }

    // MARK: Which pixels are screen green

    /// Screen green by hue (a green band), saturation (not a pale wall) and value (not a shadow): one rule, 0...255 each.
    static func isScreenGreen(r: UInt8, g: UInt8, b: UInt8) -> Bool {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let hi = max(rf, gf, bf), lo = min(rf, gf, bf)
        guard hi >= 0.12, gf == hi, hi > 0 else { return false }
        let delta = hi - lo
        guard delta / hi >= 0.3 else { return false }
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

    // MARK: Shrinking a mask

    /// The plane with every bright region (above half) shrunk by `radius` pixels, as 0 or 255: a pixel stays bright when
    /// no dark pixel is within `radius` of it across and down (a square). Outside the picture counts as bright, so a
    /// person cut by the frame's edge stays whole there. One pass along the rows and one down the columns, each way, so
    /// it costs the same at any radius.
    static func eroded(_ plane: Plane, radius: Int) -> Plane {
        let w = plane.width, h = plane.height
        guard w > 0, h > 0, radius > 0 else { return plane }
        // 1 where the row has no dark pixel within `radius`.
        var row = [UInt8](repeating: 0, count: w * h)
        var out = Plane(width: w, height: h)
        row.withUnsafeMutableBufferPointer { row in
            plane.bytes.withUnsafeBufferPointer { source in
                for y in 0..<h {
                    let at = y * w
                    var since = radius + 1
                    for x in 0..<w {
                        since = source[at + x] <= 128 ? 0 : since + 1
                        row[at + x] = since > radius ? 1 : 0
                    }
                    since = radius + 1
                    for x in stride(from: w - 1, through: 0, by: -1) {
                        since = source[at + x] <= 128 ? 0 : since + 1
                        if since <= radius { row[at + x] = 0 }
                    }
                }
            }
            // The same down the columns, a row at a time so memory is read in order.
            var since = [Int](repeating: radius + 1, count: w)
            since.withUnsafeMutableBufferPointer { since in
                out.bytes.withUnsafeMutableBufferPointer { o in
                    for y in 0..<h {
                        for x in 0..<w {
                            since[x] = row[y * w + x] == 0 ? 0 : since[x] + 1
                            o[y * w + x] = since[x] > radius ? 255 : 0
                        }
                    }
                    for x in 0..<w { since[x] = radius + 1 }
                    for y in stride(from: h - 1, through: 0, by: -1) {
                        for x in 0..<w {
                            since[x] = row[y * w + x] == 0 ? 0 : since[x] + 1
                            if since[x] <= radius { o[y * w + x] = 0 }
                        }
                    }
                }
            }
        }
        return out
    }
}

// MARK: Found and lost (R67.1)

/// One camera's green screen state: found after `looksToFind` looks in a row that see it, lost once it has been gone for
/// `lostSeconds` without a break, so a flicker never toggles it.
struct GreenScreenWatch {
    enum Change: Equatable { case found, lost }

    private(set) var isFound = false
    /// Whether anything has been looked at since it last started afresh.
    private(set) var looked = false
    private var seen = 0
    private var goneSince: TimeInterval?

    static var found: GreenScreenWatch { var w = GreenScreenWatch(); w.take(); return w }

    /// The remembered screen is there: no waiting.
    mutating func take() { isFound = true; looked = true; seen = 0; goneSince = nil }

    mutating func ingest(found: Bool, gone: Bool, now: TimeInterval) -> Change? {
        looked = true
        if isFound {
            guard gone else { goneSince = nil; return nil }
            let since = goneSince ?? now
            goneSince = since
            guard now - since >= GreenScreenRules.lostSeconds else { return nil }
            isFound = false; goneSince = nil; seen = 0
            return .lost
        }
        seen = found ? seen + 1 : 0
        guard seen >= GreenScreenRules.looksToFind else { return nil }
        isFound = true; seen = 0
        return .found
    }

    /// The camera restarted or its picture went away: forget it all.
    mutating func reset() { self = GreenScreenWatch() }
}

// MARK: Plain removal (R67.9)

/// Whether a found screen fills the picture: then the key works alone, hands and things held far from the body are
/// kept, and person finding does not run. The answer must hold for a while to change, and the change is faded.
struct ScreenFill {
    private(set) var plain = false
    /// 0: the key with person finding. 1: the key alone.
    private(set) var level: Float = 0
    private var since: TimeInterval?
    private var steppedAt: TimeInterval?

    /// Person finding has something to say: always, but for a plain picture that has finished fading.
    var findsPerson: Bool { !(plain && level >= 1) }

    /// One look at the picture. True when the answer changed.
    mutating func ingest(full: Bool, now: TimeInterval) -> Bool {
        guard full != plain else { since = nil; return false }
        let from = since ?? now
        since = from
        guard now - from >= (plain ? GreenScreenRules.guardedAfter : GreenScreenRules.plainAfter) - 0.0001 else { return false }
        plain = full
        since = nil
        return true
    }

    /// One frame of the fade.
    mutating func step(now: TimeInterval) -> Float {
        // A gap in the frames is not a jump in the picture.
        let passed = min(0.1, max(0, now - (steppedAt ?? now)))
        steppedAt = now
        let step = Float(passed / GreenScreenRules.plainFade)
        level = plain ? min(1, level + step) : max(0, level - step)
        return level
    }

    mutating func reset() { self = ScreenFill() }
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
