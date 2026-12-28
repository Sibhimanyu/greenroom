//
//  LabHeatLiveRules.swift
//
//  Heatmaps over a moving picture: in the player (up to the playhead, "So far" or "Last N s") and over a live machine
//  (the current recording, or the last five minutes when nothing records). Points are binned into one bucket per second
//  once, so a frame only sums the seconds in its range. Grid, blur and colours are `LabHeatmapRules`.
//  Foundation only; tested in Lab/Tests/LabHeatLiveRulesTests.swift.
//
import Foundation

/// One thing that happened on a screen, at a time: a click (weight 1, `durationMs` 0) or a position that was held.
struct LabHeatEvent: Equatable {
    var t: Int
    var x: Double
    var y: Double
    /// How long the position was held; 0 for a click.
    var durationMs: Int = 0

    /// What it weighs seen at `nowMs`: a click counts 1, a position the seconds held so far.
    func weight(atMs nowMs: Int) -> Double {
        durationMs == 0 ? 1 : Double(max(0, min(durationMs, nowMs - t))) / 1000
    }
}

/// Which part of the past a map shows.
enum LabHeatRange: Hashable {
    case soFar
    case last(seconds: Int)

    static let choices: [LabHeatRange] = [.soFar, .last(seconds: 5), .last(seconds: 10), .last(seconds: 30)]

    var title: String {
        switch self {
        case .soFar: return "So far"
        case .last(let s): return "Last \(s) s"
        }
    }

    /// The first time counted, seen at `nowMs`.
    func fromMs(nowMs: Int) -> Int {
        switch self {
        case .soFar: return 0
        case .last(let s): return max(0, nowMs - s * 1000)
        }
    }
}

/// Events in one bucket per second.
struct LabHeatTimeline: Equatable {
    private(set) var seconds: [[LabHeatEvent]] = []

    init(_ events: [LabHeatEvent] = []) {
        for e in events where e.t >= 0 {
            let s = e.t / 1000
            while seconds.count <= s { seconds.append([]) }
            seconds[s].append(e)
        }
    }

    var isEmpty: Bool { seconds.isEmpty }

    /// When the first thing happened.
    var firstMs: Int? { seconds.first { !$0.isEmpty }?.map(\.t).min() }

    /// Events between `fromMs` and `nowMs` (both ends in), weighed as of `nowMs`.
    func points(fromMs: Int, nowMs: Int) -> [LabHeatPoint] {
        guard !seconds.isEmpty, nowMs >= 0, nowMs >= fromMs else { return [] }
        let first = max(0, fromMs / 1000), last = min(seconds.count - 1, nowMs / 1000)
        guard first <= last else { return [] }
        var out: [LabHeatPoint] = []
        for s in first...last {
            for e in seconds[s] where e.t >= fromMs && e.t <= nowMs {
                let w = e.weight(atMs: nowMs)
                if w > 0 { out.append(LabHeatPoint(x: e.x, y: e.y, weight: w)) }
            }
        }
        return out
    }

    func points(_ range: LabHeatRange, nowMs: Int) -> [LabHeatPoint] { points(fromMs: range.fromMs(nowMs: nowMs), nowMs: nowMs) }

    // MARK: Building

    static func clicks(_ clicks: [LabPointerClick]) -> [LabHeatEvent] {
        clicks.map { LabHeatEvent(t: $0.t, x: $0.x, y: $0.y) }
    }

    /// Each sample is held until the next, at most `LabHeatmapRules.dwellCapMs`.
    static func held(_ samples: [LabHeatmapRules.Sample], lastSampleMs: Int = 100) -> [LabHeatEvent] {
        samples.indices.map { i in
            let s = samples[i]
            let next = i + 1 < samples.count ? samples[i + 1].t : s.t + lastSampleMs
            return LabHeatEvent(t: s.t, x: s.x, y: s.y, durationMs: max(1, min(next - s.t, LabHeatmapRules.dwellCapMs)))
        }
    }
}

/// What is happening on a live machine's screen, on the host clock (ms). Kept as long as the map can show it: from the
/// running recording's start, or five minutes, whichever reaches further back.
struct LabLiveHeat: Equatable {
    static let keepMs = 5 * 60 * 1000

    private(set) var clicks: [LabPointerClick] = []
    private(set) var pointer: [LabHeatmapRules.Sample] = []
    private(set) var gaze: [LabHeatmapRules.Sample] = []

    mutating func click(atMs t: Int, x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        clicks.append(LabPointerClick(t: t, x: x, y: y, button: "left"))
    }

    mutating func pointer(atMs t: Int, x: Double, y: Double) {
        guard x.isFinite, y.isFinite, LabPointerRules.shouldKeep(lastKeptMs: pointer.last?.t, atMs: t) else { return }
        pointer.append(.init(t: t, x: x, y: y))
    }

    mutating func gaze(atMs t: Int, x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        gaze.append(.init(t: t, x: x, y: y))
    }

    /// The first time kept and shown: the recording's start while one runs, else five minutes ago.
    static func scopeStartMs(nowMs: Int, recordingSinceMs: Int?) -> Int { recordingSinceMs ?? nowMs - keepMs }

    mutating func trim(nowMs: Int, recordingSinceMs: Int?) {
        let cut = min(nowMs - Self.keepMs, recordingSinceMs ?? Int.max)
        clicks.removeAll { $0.t < cut }
        pointer.removeAll { $0.t < cut }
        gaze.removeAll { $0.t < cut }
    }

    func points(_ mode: LabHeatmapMode, nowMs: Int, recordingSinceMs: Int?) -> [LabHeatPoint] {
        let from = Self.scopeStartMs(nowMs: nowMs, recordingSinceMs: recordingSinceMs)
        let events: [LabHeatEvent]
        switch mode {
        case .off: return []
        case .clicks: events = LabHeatTimeline.clicks(clicks.filter { $0.t >= from })
        case .pointer: events = LabHeatTimeline.held(pointer.filter { $0.t >= from })
        case .gaze: events = LabHeatTimeline.held(gaze.filter { $0.t >= from })
        }
        return events.compactMap { e in
            let w = e.weight(atMs: nowMs)
            return e.t <= nowMs && w > 0 ? LabHeatPoint(x: e.x, y: e.y, weight: w) : nil
        }
    }
}
