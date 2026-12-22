//
//  HelperGazeRules.swift
//
//  Gaze calibration on the tester's screen (docs/specs/lab-ux.md "Gaze calibration", PROTOCOL.md 6.9): an intro card with a
//  3-2-1 count, the screen dimmed, one dot at a time with a white centre that shrinks over its dwell, a 300 ms glide between
//  points, "4 of 9" at the bottom, a done card, and Esc to skip. This file is the timeline and the words, pure, so the
//  sequencing and the timestamps are tested without a screen or a clock. The overlay only draws what `GazeRunTracker.advance`
//  says; the controller only calls it from a timer.
//
//  A run is: intro (3 s), a short lead-in (the first dot up, not counted: the tester finds it), then each dot for `dwellMs`
//  back to back. The glide to the next dot happens inside the first 300 ms of its dwell, which the host skips anyway
//  (`LabGazeRules.skipMs` is 400 ms, while the eyes are still travelling). The times reported to the host are the dots'
//  (when each one came up and went), never the intro's or the done card's.
//
import CoreGraphics
import Foundation

/// What the overlay draws for the dot right now.
struct GazeDisplay: Equatable {
    /// Where the dot is, 0 to 1 (already part-way along a glide).
    var x: Double
    var y: Double
    /// 0 to 1 through the dot's time: the white centre shrinks as it goes.
    var progress: Double
    /// The first dot before its time starts: drawn the same, only not counted.
    var leadIn: Bool
    /// Zero-based place in the run, and how many there are ("4 of 9" is index 3, total 9).
    var index: Int
    var total: Int
}

/// The dimmed screen: the dot on it (nil once the run is over and the done card is up), how many there are, and whether Esc works.
struct CalibrationScene: Equatable {
    var dot: GazeDisplay?
    var total: Int
    var canSkip: Bool
}

struct CalibrationIntroCard: Equatable {
    /// The 3-2-1 count.
    var secondsLeft: Int
    var canSkip: Bool
}

enum GazeRules {
    static let introMs = 3000
    static let leadInMs = 600
    static let glideMs = 300
    static let doneCardMs = 1200
    /// The dim comes up and lifts in this long.
    static let dimMs = 200
    static let dimAlpha = 0.7
    static let dwellRange = 500...5000
    static let maxPoints = 25
    /// Points sit this far in from the screen's edge.
    static let inset = 0.08

    /// Centre, the four corners (clockwise from the top left), then the four edge middles (clockwise from the top), each inset 8 %.
    static let standardPoints: [UnitPoint] = {
        let lo = inset, hi = 1 - inset
        return [(0.5, 0.5), (lo, lo), (hi, lo), (hi, hi), (lo, hi), (0.5, lo), (hi, 0.5), (0.5, hi), (lo, 0.5)].map { UnitPoint(x: $0.0, y: $0.1) }
    }()

    /// The dot: a 28 pt lime fill, a 3 pt deep-green ring outside it, a soft lime halo, and a white centre that shrinks.
    /// Lime is a fill here, never text (DESIGN.md). The dim is black at 70 %.
    enum Dot {
        static let lime = 0x78C000, deep = 0x00401C, white = 0xFFFFFF
        static let diameter: CGFloat = 28, ringWidth: CGFloat = 3, haloWidth: CGFloat = 6, haloAlpha = 0.2
        static let centreStart: CGFloat = 10, centreEnd: CGFloat = 3
    }

    /// The white centre's diameter at `progress` (0 to 1 through the dwell).
    static func centreDiameter(progress: Double) -> CGFloat {
        let p = CGFloat(min(max(progress, 0), 1))
        return Dot.centreStart + (Dot.centreEnd - Dot.centreStart) * p
    }

    /// 0 to 1, slow at both ends.
    static func easeInOut(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    /// The dot's place `intoDotMs` after its dwell began: the glide from the previous point for the first 300 ms, then still.
    static func position(from previous: UnitPoint?, to point: UnitPoint, intoDotMs: Int) -> UnitPoint {
        guard let previous else { return point }
        let t = easeInOut(Double(intoDotMs) / Double(glideMs))
        return UnitPoint(x: previous.x + (point.x - previous.x) * t, y: previous.y + (point.y - previous.y) * t)
    }

    // MARK: Words

    static let introTitle = "Follow the dot"
    static let introBody = "So your observer can see where you look.\nLook at each dot until it moves. Keep your head still.\nIt takes about 15 seconds."
    /// Under the first dot, before it counts.
    static let leadInLine = "Look at the dot"
    static let skipHint = "Esc to skip"
    static let doneLine = "Thanks, all done."

    /// "4 of 9", with the Esc hint when Esc works.
    static func counterLine(index: Int, total: Int, canSkip: Bool, leadIn: Bool = false) -> String {
        (leadIn ? leadInLine : "\(index + 1) of \(total)") + (canSkip ? " \u{00B7} \(skipHint)" : "")
    }
}

/// A calibration run asked for: the points cleaned (finite, inside 0 to 1), the dwell inside 500 to 5000 ms.
struct GazeSequence: Equatable {
    var points: [UnitPoint]
    var dwellMs: Int

    /// Nil when nothing usable is left.
    init?(points: [UnitPoint], dwellMs: Int) {
        let clean = points.filter { $0.x.isFinite && $0.y.isFinite }
            .map { UnitPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            .prefix(GazeRules.maxPoints)
        guard !clean.isEmpty else { return nil }
        self.points = Array(clean)
        self.dwellMs = min(max(dwellMs, GazeRules.dwellRange.lowerBound), GazeRules.dwellRange.upperBound)
    }

    /// From the start to the last dot's end (the done card comes after).
    var totalMs: Int { GazeRules.introMs + GazeRules.leadInMs + points.count * dwellMs }
}

/// One dot as it was shown, on the host-time clock (seconds).
struct GazeShownDot: Equatable {
    var x: Double
    var y: Double
    var start: Double
    var end: Double
}

/// What the run is showing at a moment.
enum GazeFrame: Equatable {
    /// The intro card, counting 3, 2, 1.
    case intro(secondsLeft: Int)
    case dot(GazeDisplay)
    /// Every dot has been shown.
    case over
}

struct GazeRunTracker {
    let id: String
    let sequence: GazeSequence
    let startedAt: Double
    private var starts: [Double?]
    private var ends: [Double?]
    private(set) var finished = false

    init(id: String, sequence: GazeSequence, startedAt: Double) {
        self.id = id
        self.sequence = sequence
        self.startedAt = startedAt
        starts = Array(repeating: nil, count: sequence.points.count)
        ends = Array(repeating: nil, count: sequence.points.count)
    }

    /// Moves the run to `now` (host-time seconds): what to show, and the dot times it learns on the way.
    /// A dot starts the first time `advance` finds it current and ends the first time it finds a later moment.
    mutating func advance(now: Double) -> GazeFrame {
        let elapsed = Int(((now - startedAt) * 1000).rounded(.down))
        let dwell = sequence.dwellMs
        let total = sequence.points.count
        if elapsed < GazeRules.introMs {
            return .intro(secondsLeft: max(1, Int((Double(GazeRules.introMs - elapsed) / 1000).rounded(.up))))
        }
        let sinceIntro = elapsed - GazeRules.introMs
        if sinceIntro < GazeRules.leadInMs {
            let p = sequence.points[0]
            return .dot(GazeDisplay(x: p.x, y: p.y, progress: 0, leadIn: true, index: 0, total: total))
        }
        let into = sinceIntro - GazeRules.leadInMs
        let index = into / dwell
        if index >= total {
            closeOpenDot(at: now)
            finished = true
            return .over
        }
        if starts[index] == nil {
            // The dot before this one ends where this one begins (even if the timer was late).
            if index > 0 { ends[index - 1] = ends[index - 1] ?? now }
            starts[index] = now
        }
        let intoDot = into - index * dwell
        let at = GazeRules.position(from: index > 0 ? sequence.points[index - 1] : nil, to: sequence.points[index], intoDotMs: intoDot)
        return .dot(GazeDisplay(x: at.x, y: at.y, progress: Double(intoDot) / Double(dwell), leadIn: false, index: index, total: total))
    }

    /// The run is cut short (a new calibration, Esc, capture stop, link loss): the dot on screen ends now.
    mutating func cut(now: Double) { closeOpenDot(at: now) }

    private mutating func closeOpenDot(at now: Double) {
        for i in starts.indices where starts[i] != nil && ends[i] == nil { ends[i] = now }
    }

    /// The dots that were shown, in order.
    var shown: [GazeShownDot] {
        sequence.points.indices.compactMap { i in
            guard let s = starts[i], let e = ends[i] else { return nil }
            return GazeShownDot(x: sequence.points[i].x, y: sequence.points[i].y, start: s, end: max(e, s))
        }
    }

    var completed: Bool { finished && shown.count == sequence.points.count }
}
