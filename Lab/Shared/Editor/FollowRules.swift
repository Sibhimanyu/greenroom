//
//  FollowRules.swift
//  Greenroom
//
//  Follow person (docs/specs/editor-layers.md R20 to R27): the editor can crop a camera continuously to one person. Every decision
//  is here, pure (Foundation only; Tests/FollowRulesTests.swift): which detections are the followed person (identity gate),
//  which are people on the slides behind them (a person who does not move while the followed one does; a person inside a large
//  bright rectangle that matches the screen layer), what to do when the person is lost (hold the framing, then ease out to the
//  whole camera), the crop that keeps the body with headroom, and the smoothing (dead zone + critically damped) so it never
//  jitters. The Vision work that feeds this (`FollowAnalyzer.swift`) only supplies boxes and small pictures of them.
//
//  Boxes and crops are fractions of the camera's own picture, top-left origin (x to the right, y down), like `NormRect`.
//  Time is the recording clock (seconds from the take's first frame).
//

import Foundation

// MARK: - Plain values

struct FollowBox: Codable, Equatable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    var midX: Double { x + w / 2 }
    var midY: Double { y + h / 2 }
    var area: Double { max(0, w) * max(0, h) }
    var maxX: Double { x + w }
    var maxY: Double { y + h }

    func intersectionArea(_ o: FollowBox) -> Double {
        let iw = min(maxX, o.maxX) - max(x, o.x), ih = min(maxY, o.maxY) - max(y, o.y)
        return iw > 0 && ih > 0 ? iw * ih : 0
    }

    func contains(px: Double, py: Double) -> Bool { px >= x && px <= maxX && py >= y && py <= maxY }
}

/// One person found in a picture: the box and a small colour histogram of the body (`FollowRules.histogram`).
struct FollowDetection: Equatable {
    var box: FollowBox
    var appearance: [Double]
}

/// A large bright rectangle in the camera picture (`FollowRules.brightRegion`): a projected slide or a monitor.
struct BrightRegion: Equatable {
    var box: FollowBox
    var meanLuma: Double
}

/// What the take's screen layer shows at the same time: its shape and its average brightness.
struct ScreenSample: Equatable {
    var aspect: Double
    var meanLuma: Double
}

/// One moment of a follow run, before smoothing.
struct FollowFrame: Equatable {
    enum Status: Equatable { case tracking, holding, lost }
    var t: Double
    var box: FollowBox?
    var status: Status
}

/// A crop of the camera picture at a time. Saved as one flat array `[t, x, y, w, h]`: a long take has thousands.
struct FollowKey: Codable, Equatable {
    var t: Double
    var x: Double, y: Double, w: Double, h: Double

    init(t: Double, x: Double, y: Double, w: Double, h: Double) { self.t = t; self.x = x; self.y = y; self.w = w; self.h = h }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        t = try c.decode(Double.self); x = try c.decode(Double.self); y = try c.decode(Double.self)
        w = try c.decode(Double.self); h = try c.decode(Double.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        for v in [t, x, y, w, h] { try c.encode((v * 100_000).rounded() / 100_000) }
    }
}

/// What a Follow edit saves: the person picked, the shape the crops were made for, and the crops themselves (so playback and
/// export never run Vision again). `done` is false while the analysis has not finished (or was stopped).
struct FollowTrack: Codable, Equatable {
    var seedT: Double
    var seed: FollowBox
    /// The camera's picture size in pixels, and the box shape and width the crops were made for.
    var sourceW: Double
    var sourceH: Double
    var aspect: Double
    var outputWidth: Double
    var keys: [FollowKey] = []
    /// Where they were lost: [start, end] pairs.
    var lost: [[Double]] = []
    var done = false
}

struct FollowTuning: Equatable {
    // identity
    /// A candidate may be this many of the last box's widths away, plus `speed` more for each second since it was seen.
    var jumpBase = 0.5
    var jumpPerSecond = 1.5
    var sizeRatio = 1.7
    var minAppearance = 0.45
    // not-a-person-on-the-slides
    var stillWindow = 3.0
    var stillRange = 0.012
    var movingRange = 0.04
    var slideInside = 0.7
    var slideMinArea = 0.06
    var slideMinFill = 0.55
    // lost
    /// Seconds after the last sighting that the last framing is held.
    var holdFor = 2.0
    /// Seconds the ease out to the whole camera takes after the hold.
    var easeOutFor = 1.2
    // crop
    var headroom = 0.12
    var footroom = 0.06
    var sideMargin = 0.18
    /// Of the body's height from the top: the least the crop keeps (the waist).
    var waist = 0.55
    /// The picture in its box may be enlarged by this much past the source's real pixels, no more.
    var maxUpscale = 1.6
    // smoothing
    var smoothTime = 0.55
    var deadX = 0.07
    var deadY = 0.08
    var deadSize = 0.10
}

// MARK: - Rules

enum FollowRules {
    // MARK: Appearance

    static let bins = 4

    /// A normalised colour histogram (4 x 4 x 4 bins) of the middle of a body box in a BGRA picture: the torso, not the
    /// background at the sides. Empty when the box has no pixels.
    static func histogram(bgra: [UInt8], width: Int, height: Int, box: FollowBox) -> [Double] {
        guard width > 0, height > 0, bgra.count >= width * height * 4 else { return [] }
        let x0 = max(0, Int((box.x + box.w * 0.25) * Double(width))), x1 = min(width, Int((box.maxX - box.w * 0.25) * Double(width)))
        let y0 = max(0, Int((box.y + box.h * 0.1) * Double(height))), y1 = min(height, Int((box.y + box.h * 0.6) * Double(height)))
        guard x1 > x0, y1 > y0 else { return [] }
        var counts = [Double](repeating: 0, count: bins * bins * bins)
        var total = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = (y * width + x) * 4
                let b = Int(bgra[i]) * bins / 256, g = Int(bgra[i + 1]) * bins / 256, r = Int(bgra[i + 2]) * bins / 256
                counts[(r * bins + g) * bins + b] += 1
                total += 1
            }
        }
        return total > 0 ? counts.map { $0 / total } : []
    }

    /// 0 (nothing alike) to 1 (the same). Two empty or unequal histograms count as alike enough: no evidence either way.
    static func intersection(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 1 }
        return zip(a, b).reduce(0) { $0 + min($1.0, $1.1) }
    }

    // MARK: Bright rectangles (a projected slide)

    /// The largest bright, roughly rectangular region of a brightness grid (values 0 to 1, row by row from the top), or nil
    /// when there is none big and full enough to be a screen.
    static func brightRegion(luma: [Double], width: Int, height: Int, threshold: Double = 0.7,
                             tuning: FollowTuning = FollowTuning()) -> BrightRegion? {
        guard width > 1, height > 1, luma.count >= width * height else { return nil }
        var seen = [Bool](repeating: false, count: width * height)
        var best: (cells: Int, minX: Int, maxX: Int, minY: Int, maxY: Int, sum: Double)?
        for start in 0..<(width * height) where !seen[start] && luma[start] >= threshold {
            var stack = [start]; seen[start] = true
            var cells = 0, minX = width, maxX = 0, minY = height, maxY = 0, sum = 0.0
            while let i = stack.popLast() {
                let x = i % width, y = i / width
                cells += 1; sum += luma[i]
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                    let n = ny * width + nx
                    if !seen[n] && luma[n] >= threshold { seen[n] = true; stack.append(n) }
                }
            }
            if cells > (best?.cells ?? 0) { best = (cells, minX, maxX, minY, maxY, sum) }
        }
        guard let b = best else { return nil }
        let boxCells = (b.maxX - b.minX + 1) * (b.maxY - b.minY + 1)
        let box = FollowBox(x: Double(b.minX) / Double(width), y: Double(b.minY) / Double(height),
                            w: Double(b.maxX - b.minX + 1) / Double(width), h: Double(b.maxY - b.minY + 1) / Double(height))
        guard box.area >= tuning.slideMinArea, Double(b.cells) / Double(boxCells) >= tuning.slideMinFill else { return nil }
        return BrightRegion(box: box, meanLuma: b.sum / Double(b.cells))
    }

    /// Whether a bright rectangle is the screen. With the take's screen layer: the shape is near the layer's (a projection is
    /// seen at an angle, so a wide margin) and the brightness is near the layer's picture. Without one: a wide, large
    /// rectangle by shape alone.
    static func isScreenLike(_ region: BrightRegion, screen: ScreenSample?, cameraAspect: Double) -> Bool {
        let aspect = region.box.h > 0 ? (region.box.w / region.box.h) * cameraAspect : 0
        guard aspect > 0 else { return false }
        if let screen, screen.aspect > 0 {
            let ratio = aspect / screen.aspect
            return ratio > 0.6 && ratio < 1.7 && abs(region.meanLuma - screen.meanLuma) <= 0.35
        }
        return aspect > 1.2 && aspect < 2.4 && region.box.area >= 0.1
    }

    /// A detection that sits inside a screen-like bright region.
    static func isOnSlide(_ box: FollowBox, regions: [BrightRegion], screen: ScreenSample?, cameraAspect: Double,
                          tuning: FollowTuning = FollowTuning()) -> Bool {
        guard box.area > 0 else { return false }
        return regions.contains { region in
            isScreenLike(region, screen: screen, cameraAspect: cameraAspect)
                && box.intersectionArea(region.box) / box.area >= tuning.slideInside
        }
    }

    // MARK: Identity

    /// Whether `candidate` can be the person last seen as `last` at `lastT`, `t` now: close enough in place for the time between
    /// (in widths of the last box), in size, and in colour.
    static func isSamePerson(_ candidate: FollowDetection, as last: FollowDetection, lastT: Double, t: Double,
                             tuning: FollowTuning = FollowTuning()) -> Bool {
        score(candidate, against: last, lastT: lastT, t: t, tuning: tuning) != nil
    }

    /// Higher is closer; nil when it cannot be the same person.
    static func score(_ candidate: FollowDetection, against last: FollowDetection, lastT: Double, t: Double,
                      tuning: FollowTuning = FollowTuning()) -> Double? {
        let width = max(last.box.w, 0.02)
        let dx = candidate.box.midX - last.box.midX, dy = candidate.box.midY - last.box.midY
        let distance = (dx * dx + dy * dy).squareRoot() / width
        guard distance <= tuning.jumpBase + tuning.jumpPerSecond * max(0, t - lastT) else { return nil }
        let ratio = candidate.box.h / max(last.box.h, 0.001)
        guard ratio <= tuning.sizeRatio, ratio >= 1 / tuning.sizeRatio else { return nil }
        let colour = intersection(candidate.appearance, last.appearance)
        guard colour >= tuning.minAppearance else { return nil }
        return colour - distance * 0.3
    }

    // MARK: The followed person, moment by moment

    /// Follows one person through the detections of a take. Feed it every moment in time order with `step`.
    struct Tracker {
        var tuning = FollowTuning()
        private(set) var last: FollowDetection
        private(set) var lastT: Double
        /// The other people seen, by where they stand: each one's movement over the time they were seen.
        private var others: [Side] = []
        private var followed = Side(firstT: 0, lastT: 0, box: FollowBox(x: 0, y: 0, w: 0, h: 0))

        struct Side {
            var firstT: Double
            var lastT: Double
            var box: FollowBox
            var minX: Double, maxX: Double, minY: Double, maxY: Double

            init(firstT: Double, lastT: Double, box: FollowBox) {
                self.firstT = firstT; self.lastT = lastT; self.box = box
                minX = box.midX; maxX = box.midX; minY = box.midY; maxY = box.midY
            }

            mutating func add(_ box: FollowBox, t: Double) {
                self.box = box; lastT = t
                minX = min(minX, box.midX); maxX = max(maxX, box.midX)
                minY = min(minY, box.midY); maxY = max(maxY, box.midY)
            }

            var range: Double { max(maxX - minX, maxY - minY) }
            var span: Double { lastT - firstT }
        }

        init(seed: FollowDetection, at t: Double, tuning: FollowTuning = FollowTuning()) {
            self.tuning = tuning
            last = seed; lastT = t
            followed = Side(firstT: t, lastT: t, box: seed.box)
        }

        /// Whether `side` has stood still for the whole window while the followed person moved.
        private func isStillWhileFollowedMoves(_ side: Side) -> Bool {
            side.span >= tuning.stillWindow && side.range <= tuning.stillRange
                && followed.span >= tuning.stillWindow && followed.range >= tuning.movingRange
        }

        private mutating func note(_ detections: [FollowDetection], at t: Double) {
            for d in detections {
                // A detection that is the followed person is not "another".
                if isSamePerson(d, as: last, lastT: lastT, t: t, tuning: tuning),
                   hypot(d.box.midX - last.box.midX, d.box.midY - last.box.midY) < max(last.box.w, 0.02) * 0.6 { continue }
                if let i = others.indices.min(by: { dist(others[$0].box, d.box) < dist(others[$1].box, d.box) }),
                   dist(others[i].box, d.box) < max(others[i].box.w, 0.02) * 0.6, t - others[i].lastT < 2 {
                    others[i].add(d.box, t: t)
                } else {
                    others.append(Side(firstT: t, lastT: t, box: d.box))
                }
            }
            others.removeAll { t - $0.lastT > 4 }
        }

        private func dist(_ a: FollowBox, _ b: FollowBox) -> Double { hypot(a.midX - b.midX, a.midY - b.midY) }

        /// One moment. `detections` are the people found by a fresh detection (nil between detections); `tracked` is the
        /// object tracker's box for the followed person. A person on the slides, one who stood still while the followed one
        /// moved, and one who is not close to the last sighting are never taken. Returns the box, or nil when nobody fits
        /// (the caller holds the last framing, `FollowRules.frames`).
        mutating func step(t: Double, detections: [FollowDetection]?, tracked: FollowDetection?,
                           regions: [BrightRegion], screen: ScreenSample?, cameraAspect: Double) -> FollowDetection? {
            if let detections { note(detections, at: t) }
            var pool: [FollowDetection] = []
            if let tracked { pool.append(tracked) }
            pool += detections ?? []
            var best: (d: FollowDetection, score: Double)?
            for d in pool {
                guard let s = Self.score(d, against: last, lastT: lastT, t: t, tuning: tuning) else { continue }
                // Right next to where the followed person stood a moment ago: it is them, even in front of a bright slide.
                let near = hypot(d.box.midX - last.box.midX, d.box.midY - last.box.midY) < max(last.box.w, 0.02) * 0.6
                if !near {
                    if isOnSlide(d.box, regions: regions, screen: screen, cameraAspect: cameraAspect, tuning: tuning) { continue }
                    if others.contains(where: { isStillWhileFollowedMoves($0) && dist($0.box, d.box) < max($0.box.w, 0.02) * 0.6 }) { continue }
                }
                if best == nil || s > best!.score { best = (d, s) }
            }
            guard let chosen = best?.d else { return nil }
            // Keep the colour fresh a little, so a slow change of light does not lose them.
            var next = chosen
            if !last.appearance.isEmpty, last.appearance.count == chosen.appearance.count {
                next.appearance = zip(last.appearance, chosen.appearance).map { $0 * 0.8 + $1 * 0.2 }
            }
            followed.add(chosen.box, t: t)
            last = next; lastT = t
            return chosen
        }

        static func score(_ d: FollowDetection, against last: FollowDetection, lastT: Double, t: Double, tuning: FollowTuning) -> Double? {
            FollowRules.score(d, against: last, lastT: lastT, t: t, tuning: tuning)
        }
        private func isSamePerson(_ d: FollowDetection, as last: FollowDetection, lastT: Double, t: Double, tuning: FollowTuning) -> Bool {
            FollowRules.isSamePerson(d, as: last, lastT: lastT, t: t, tuning: tuning)
        }
    }

    /// The people to offer when one must be clicked: those not on the slides and not standing still while another moves.
    /// `movement` is how far (as the range of the centre over a few seconds) each candidate moved, by index; nil when unknown.
    static func offered(_ candidates: [FollowDetection], movement: [Double?], regions: [BrightRegion], screen: ScreenSample?,
                        cameraAspect: Double, tuning: FollowTuning = FollowTuning()) -> [FollowDetection] {
        let moving = movement.contains { ($0 ?? 0) >= tuning.movingRange }
        return candidates.enumerated().filter { index, d in
            if isOnSlide(d.box, regions: regions, screen: screen, cameraAspect: cameraAspect, tuning: tuning) { return false }
            if moving, index < movement.count, let m = movement[index], m <= tuning.stillRange { return false }
            return true
        }.map(\.element)
    }

    /// The candidate a click at (x, y) of the camera picture lands in (the smallest box when boxes overlap).
    static func pick(at x: Double, _ y: Double, in candidates: [FollowDetection]) -> FollowDetection? {
        candidates.filter { $0.box.contains(px: x, py: y) }.min { $0.box.area < $1.box.area }
    }

    // MARK: Lost

    /// The moments of a run with the lost person handled: while nobody fits, the last box is held for `holdFor` seconds, then
    /// the person is lost (the crop eases out to the whole camera). `found` is the box found at each time, nil when none.
    static func frames(found: [(t: Double, box: FollowBox?)], tuning: FollowTuning = FollowTuning()) -> [FollowFrame] {
        var out: [FollowFrame] = []
        var lastBox: FollowBox?, lastSeen = -Double.infinity
        for (t, box) in found {
            if let box {
                lastBox = box; lastSeen = t
                out.append(FollowFrame(t: t, box: box, status: .tracking))
            } else if let held = lastBox, t - lastSeen <= tuning.holdFor {
                out.append(FollowFrame(t: t, box: held, status: .holding))
            } else {
                out.append(FollowFrame(t: t, box: nil, status: .lost))
            }
        }
        return out
    }

    /// The stretches of a run where the person was lost, as (start, end).
    static func lostSpans(_ frames: [FollowFrame]) -> [(start: Double, end: Double)] {
        var spans: [(Double, Double)] = []
        var open: Double?
        for f in frames {
            if f.status == .lost { if open == nil { open = f.t } }
            else if let o = open { spans.append((o, f.t)); open = nil }
        }
        if let o = open, let end = frames.last?.t { spans.append((o, end)) }
        return spans.map { (start: $0.0, end: $0.1) }
    }

    // MARK: The crop

    /// A crop of the source (fractions) for a body box. `aspect` is the shape of the box the picture goes in (width over height,
    /// in pixels), `source` the camera's pixel size and `outputWidth` the pixel width of that box in the saved picture.
    /// Keeps the head to at least the waist, the whole body with headroom when it fits; never smaller than the zoom limit
    /// allows; inside the picture.
    static func crop(for body: FollowBox, source: (w: Double, h: Double), aspect: Double, outputWidth: Double,
                     tuning: FollowTuning = FollowTuning()) -> FollowBox {
        guard source.w > 0, source.h > 0, aspect > 0 else { return FollowBox(x: 0, y: 0, w: 1, h: 1) }
        // Fractions of the width for a given fraction of the height keep the pixel shape: w = h * (srcH * aspect / srcW).
        let k = source.h * aspect / source.w
        var h = body.h * (1 + tuning.headroom + tuning.footroom)
        var w = h * k
        let wantW = body.w * (1 + 2 * tuning.sideMargin)
        if w < wantW { w = wantW; h = w / k }
        // The zoom limit: the crop is at least this many source pixels wide.
        let minW = outputWidth > 0 ? outputWidth / tuning.maxUpscale / source.w : 0
        if w < minW { w = minW; h = w / k }
        // No bigger than the picture.
        if h > 1 { h = 1; w = h * k }
        if w > 1 { w = 1; h = w / k }
        // Vertical: centre on the wanted span, but the top and the waist must stay in.
        let wantTop = body.y - body.h * tuning.headroom, wantBottom = body.maxY + body.h * tuning.footroom
        var top = (wantTop + wantBottom) / 2 - h / 2
        let waistY = body.y + body.h * tuning.waist
        top = min(top, body.y - min(body.h * 0.03, 0.02))          // the top of the head stays in
        top = max(top, waistY - h)                                  // the waist stays in
        top = min(max(top, 0), 1 - h)
        var left = body.midX - w / 2
        left = min(max(left, 0), 1 - w)
        return FollowBox(x: left, y: top, w: w, h: h)
    }

    /// The whole camera in a box of this shape: the largest crop of that shape, centred.
    static func wholeCamera(source: (w: Double, h: Double), aspect: Double) -> FollowBox {
        guard source.w > 0, source.h > 0, aspect > 0 else { return FollowBox(x: 0, y: 0, w: 1, h: 1) }
        let k = source.h * aspect / source.w
        if k >= 1 { let h = 1 / k; return FollowBox(x: 0, y: (1 - h) / 2, w: 1, h: h) }
        return FollowBox(x: (1 - k) / 2, y: 0, w: k, h: 1)
    }

    /// A saved crop made for one box shape, adapted to the box's shape now (the box can be resized after the analysis): the
    /// smallest crop of the new shape that holds the old one about its centre, inside the picture.
    /// With `outputWidth` (the box's pixel width in the saved picture) the zoom limit holds for the new shape too.
    static func adapted(_ crop: FollowBox, source: (w: Double, h: Double), aspect: Double, outputWidth: Double = 0,
                        tuning: FollowTuning = FollowTuning()) -> FollowBox {
        guard source.w > 0, source.h > 0, aspect > 0, crop.w > 0, crop.h > 0 else { return crop }
        let k = source.h * aspect / source.w
        var w = max(crop.w, crop.h * k, outputWidth > 0 ? outputWidth / tuning.maxUpscale / source.w : 0), h = w / k
        if h > 1 { h = 1; w = h * k }
        if w > 1 { w = 1; h = w / k }
        return FollowBox(x: min(max(crop.midX - w / 2, 0), 1 - w), y: min(max(crop.midY - h / 2, 0), 1 - h), w: w, h: h)
    }

    // MARK: Smoothing

    /// A crop that follows a target without jitter: the target is only taken up when it moved past the dead zone (so small
    /// moves never pan), then the crop eases toward it, critically damped (no overshoot).
    struct Smoother {
        var tuning = FollowTuning()
        private(set) var current: FollowBox
        private var anchor: FollowBox
        private var vx = 0.0, vy = 0.0, vw = 0.0

        init(start: FollowBox, tuning: FollowTuning = FollowTuning()) {
            self.tuning = tuning
            current = start; anchor = start
        }

        /// Moves `dt` seconds toward `target`. `ease` more than 1 slows the move (the ease out to the whole camera).
        mutating func step(toward target: FollowBox, dt: Double, shapeK k: Double, ease: Double = 1) -> FollowBox {
            let dx = abs(target.midX - anchor.midX) / max(anchor.w, 0.01)
            let dy = abs(target.midY - anchor.midY) / max(anchor.h, 0.01)
            let ds = abs(target.w - anchor.w) / max(anchor.w, 0.01)
            if dx > tuning.deadX || dy > tuning.deadY || ds > tuning.deadSize { anchor = target }
            let smooth = max(tuning.smoothTime * ease, 0.01)
            let (cx, nvx) = Self.damp(current.midX, anchor.midX, vx, smooth, dt)
            let (cy, nvy) = Self.damp(current.midY, anchor.midY, vy, smooth, dt)
            let (cw, nvw) = Self.damp(current.w, anchor.w, vw, smooth, dt)
            vx = nvx; vy = nvy; vw = nvw
            var w = min(max(cw, 0.01), 1), h = w / k
            if h > 1 { h = 1; w = h * k }
            current = FollowBox(x: min(max(cx - w / 2, 0), 1 - w), y: min(max(cy - h / 2, 0), 1 - h), w: w, h: h)
            return current
        }

        /// Critically damped spring (no overshoot): returns the new value and velocity.
        static func damp(_ current: Double, _ target: Double, _ velocity: Double, _ smoothTime: Double, _ dt: Double) -> (Double, Double) {
            let omega = 2 / smoothTime, x = omega * dt
            let e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
            let change = current - target
            let temp = (velocity + omega * change) * dt
            return (target + (change + temp) * e, (velocity - omega * temp) * e)
        }
    }

    // MARK: The plan: frames to crop keys

    /// The crops of a whole run, `fps` keys a second, smoothed, from the whole camera at `start` (so the crop eases in) and
    /// simplified (a key that a straight line between its neighbours already gives is dropped).
    static func plan(frames: [FollowFrame], start: Double, source: (w: Double, h: Double), aspect: Double, outputWidth: Double,
                     fps: Double = 10, tuning: FollowTuning = FollowTuning()) -> [FollowKey] {
        guard let end = frames.last?.t, end > start, fps > 0 else { return [] }
        let whole = wholeCamera(source: source, aspect: aspect)
        let k = source.h * aspect / source.w
        var smoother = Smoother(start: whole, tuning: tuning)
        var raw: [FollowKey] = []
        var target = whole
        var index = 0
        var lostSince: Double?
        let dt = 1 / fps
        var t = start
        while t <= end + 1e-9 {
            while index + 1 < frames.count, frames[index + 1].t <= t { index += 1 }
            let f = frames[min(index, frames.count - 1)]
            var ease = 1.0
            switch f.status {
            case .tracking, .holding:
                lostSince = nil
                if let box = f.box { target = crop(for: box, source: source, aspect: aspect, outputWidth: outputWidth, tuning: tuning) }
            case .lost:
                if lostSince == nil { lostSince = t }
                target = whole
                ease = max(1, tuning.easeOutFor / max(tuning.smoothTime, 0.01))
            }
            let c = smoother.step(toward: target, dt: dt, shapeK: k, ease: ease)
            raw.append(FollowKey(t: t, x: c.x, y: c.y, w: c.w, h: c.h))
            t += dt
        }
        return simplified(raw)
    }

    /// Drops every key the straight line between its neighbours gives within `tolerance` (a fraction of the picture).
    static func simplified(_ keys: [FollowKey], tolerance: Double = 0.0015) -> [FollowKey] {
        guard keys.count > 2 else { return keys }
        var out = [keys[0]]
        var anchor = 0
        var i = 2
        while i < keys.count {
            // Can every key between anchor and i be dropped?
            var ok = true
            for j in (anchor + 1)..<i where !within(keys[j], keys[anchor], keys[i], tolerance) { ok = false; break }
            if !ok { out.append(keys[i - 1]); anchor = i - 1 }
            i += 1
        }
        out.append(keys[keys.count - 1])
        return out
    }

    private static func within(_ k: FollowKey, _ a: FollowKey, _ b: FollowKey, _ tol: Double) -> Bool {
        let u = b.t > a.t ? (k.t - a.t) / (b.t - a.t) : 1
        func lerp(_ p: Double, _ q: Double) -> Double { p + (q - p) * u }
        return abs(lerp(a.x, b.x) - k.x) <= tol && abs(lerp(a.y, b.y) - k.y) <= tol
            && abs(lerp(a.w, b.w) - k.w) <= tol && abs(lerp(a.h, b.h) - k.h) <= tol
    }

    // MARK: Reading the keys at a time

    /// The crop at `t` by straight-line blending between keys (sorted by time): the first before the first key, the last after
    /// the last. Binary search, so a long run costs the same per frame as a short one.
    static func crop(at t: Double, in keys: [FollowKey]) -> FollowBox? {
        guard let first = keys.first, let last = keys.last else { return nil }
        if t <= first.t { return FollowBox(x: first.x, y: first.y, w: first.w, h: first.h) }
        if t >= last.t { return FollowBox(x: last.x, y: last.y, w: last.w, h: last.h) }
        var lo = 0, hi = keys.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if keys[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = keys[lo], b = keys[hi]
        let u = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
        func lerp(_ p: Double, _ q: Double) -> Double { p + (q - p) * u }
        return FollowBox(x: lerp(a.x, b.x), y: lerp(a.y, b.y), w: lerp(a.w, b.w), h: lerp(a.h, b.h))
    }

    /// Where a box of the camera picture lands on the canvas, when the picture fills a layer's box (the viewer's overlay of the
    /// people found). `layer` is the layer's box on the canvas (fractions); `layerAspect` its pixel shape; `crop` the part of the
    /// source in view (the whole picture when nil).
    static func placed(_ box: FollowBox, in layer: FollowBox, layerAspect: Double, source: (w: Double, h: Double),
                       crop: FollowBox? = nil) -> FollowBox {
        guard source.w > 0, source.h > 0, layerAspect > 0 else { return layer }
        let view = adapted(crop ?? FollowBox(x: 0, y: 0, w: 1, h: 1), source: source, aspect: layerAspect)
        func map(_ v: Double, origin: Double, size: Double, layerOrigin: Double, layerSize: Double) -> Double {
            layerOrigin + (v - origin) / size * layerSize
        }
        return FollowBox(x: map(box.x, origin: view.x, size: view.w, layerOrigin: layer.x, layerSize: layer.w),
                         y: map(box.y, origin: view.y, size: view.h, layerOrigin: layer.y, layerSize: layer.h),
                         w: box.w / view.w * layer.w, h: box.h / view.h * layer.h)
    }

    /// A click on the canvas back to the camera picture (the inverse of `placed` for a point).
    static func sourcePoint(canvasX: Double, canvasY: Double, in layer: FollowBox, layerAspect: Double,
                            source: (w: Double, h: Double), crop: FollowBox? = nil) -> (x: Double, y: Double)? {
        guard layer.w > 0, layer.h > 0, source.w > 0, source.h > 0, layerAspect > 0 else { return nil }
        let view = adapted(crop ?? FollowBox(x: 0, y: 0, w: 1, h: 1), source: source, aspect: layerAspect)
        let u = (canvasX - layer.x) / layer.w, v = (canvasY - layer.y) / layer.h
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
        return (view.x + u * view.w, view.y + v * view.h)
    }
}

// MARK: - What the inspector says

/// The state of a Follow person switch, for the inspector's words. Plain values; the editor derives it.
enum FollowState: Equatable {
    case off
    /// Looking for people in the picture at the playhead.
    case finding
    /// More than one found: waiting for a click in the viewer.
    case choosing(count: Int)
    case analysing(progress: Double)
    case on
    /// Done, and the person was gone for part of the stretch.
    case onWithGaps(lost: Int)
    case failed(String)
}

enum FollowWords {
    static let title = "Follow person"
    static let section = "Follow"
    static let choose = "Click the person to follow"
    static let finding = "Looking for people..."
    static let nobody = "No one found in the camera here. Move the playhead to where they are."
    static let lost = "Lost them, showing the whole camera"
    static let hint = "Crops the camera to one person, all the way through. It never zooms in past the camera's real picture by more than a little."
    static let noCamera = "Select a camera to follow someone."

    static func detail(_ state: FollowState) -> String {
        switch state {
        case .off: return "Crop the camera to one person"
        case .finding: return finding
        case .choosing(let n): return "\(choose) (\(n) found)"
        case .analysing(let p): return "Following... \(Int((min(max(p, 0), 1) * 100).rounded())) %"
        case .on: return "Cropping to them"
        case .onWithGaps(let n): return n == 1 ? "Lost them once, shown whole there" : "Lost them \(n) times, shown whole there"
        case .failed(let line): return line
        }
    }

    static func isOn(_ state: FollowState) -> Bool {
        if case .off = state { return false }
        if case .failed = state { return false }
        return true
    }

    /// The camera's whole picture is a bit different from an edit of the file: a person can cancel the analysis.
    static func canCancel(_ state: FollowState) -> Bool {
        switch state {
        case .finding, .analysing: return true
        default: return false
        }
    }
}
