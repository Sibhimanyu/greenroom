//
//  HelperGazeRules.swift
//
//  The calibration dots of the experimental gaze estimate (docs/specs/lab.md R44, PROTOCOL.md 6.9): which dot is up at which
//  moment, and what to report back. The overlay only draws what `GazeRunTracker.advance` says; the controller only calls it
//  from a timer. Pure, so the sequencing and the timestamps are tested without a screen or a clock.
//
//  A run is a lead-in (the first dot up, not counted: the tester finds it), then each dot for `dwellMs`, back to back. The
//  host skips the first 400 ms of every dot itself, while the eyes are still travelling.
//
import Foundation

/// What the overlay draws right now.
struct GazeDisplay: Equatable {
    var x: Double
    var y: Double
    /// 0 to 1 through the dot's time (the ring closes in as it goes).
    var progress: Double
    /// The first dot before its time starts: drawn the same, only not counted.
    var leadIn: Bool
}

enum GazeRules {
    static let leadInMs = 800
    static let dwellRange = 500...5000
    static let maxPoints = 25

    /// The look of a dot. Ink disc, white ring, lime centre: high contrast on any background (DESIGN.md: lime is a fill, never text).
    enum Palette {
        static let ink = 0x101828, ring = 0xFFFFFF, centre = 0x78C000
    }

    /// Dot radius in points for a display this wide: big enough to find at a glance.
    static func dotRadius(displayWidth: Double) -> Double { max(22, (displayWidth * 0.012).rounded()) }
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

    var totalMs: Int { GazeRules.leadInMs + points.count * dwellMs }
}

/// One dot as it was shown, on the host-time clock (seconds).
struct GazeShownDot: Equatable {
    var x: Double
    var y: Double
    var start: Double
    var end: Double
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

    /// Moves the run to `now` (host-time seconds): what to draw (nil when it is over), and the dot times it learns on the way.
    /// A dot starts the first time `advance` finds it current and ends the first time it finds a later moment.
    mutating func advance(now: Double) -> GazeDisplay? {
        let elapsed = Int(((now - startedAt) * 1000).rounded(.down))
        let dwell = sequence.dwellMs
        if elapsed < GazeRules.leadInMs {
            let p = sequence.points[0]
            return GazeDisplay(x: p.x, y: p.y, progress: 0, leadIn: true)
        }
        let into = elapsed - GazeRules.leadInMs
        let index = into / dwell
        if index >= sequence.points.count {
            closeOpenDot(at: now)
            finished = true
            return nil
        }
        if starts[index] == nil {
            // The dot before this one ends where this one begins (even if the timer was late).
            if index > 0 { ends[index - 1] = ends[index - 1] ?? now }
            starts[index] = now
        }
        let p = sequence.points[index]
        return GazeDisplay(x: p.x, y: p.y, progress: Double(into - index * dwell) / Double(dwell), leadIn: false)
    }

    /// The run is cut short (a new calibration, capture stop, link loss): the dot on screen ends now.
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
