//
//  LabLaneRules.swift
//
//  The watch page's timeline (docs/specs/lab-ux.md, "The session page"): under the transport, one lane each for Tasks
//  (named blocks), Speech (the tester and the control room, as bars) and Moments (glyphs for notes, take control, talk,
//  marks, device lost). Hover shows detail, a click seeks. This file turns a take's events into those lanes, and finds the
//  thing under a position. Pure: Foundation only; tested in Lab/Tests/LabLaneRulesTests.swift.
//
import Foundation

struct LabLaneBlock: Equatable, Identifiable {
    var id: String
    var title: String
    var startMs: Int
    var endMs: Int
    var outcome: LabTaskOutcome?
}

struct LabLaneBar: Equatable, Identifiable {
    enum Source: Equatable { case tester, controlRoom }
    var id: String
    var source: Source
    var startMs: Int
    var endMs: Int
}

struct LabMoment: Equatable, Identifiable {
    enum Kind: Equatable { case note, control, talk, mark, lost, gaze }
    var id: String
    var ms: Int
    var kind: Kind
    var text: String
    var symbol: String
    /// Device lost: drawn amber.
    var isWarning: Bool { kind == .lost }
}

enum LabLaneRules {
    /// Task blocks: each `task.start` to its `task.end` (or the next start, or the end of the take). The outcome is the end's.
    static func tasks(events: [LabEvent], totalMs: Int) -> [LabLaneBlock] {
        let starts = events.filter { $0.kind == .taskStart }.sorted { $0.t < $1.t }
        var out: [LabLaneBlock] = []
        for (i, s) in starts.enumerated() {
            let key = s.payload.taskID ?? s.id
            let end = events.first { $0.kind == .taskEnd && ($0.payload.taskID ?? "") == key && $0.t >= s.t }
            let next = i + 1 < starts.count ? starts[i + 1].t : nil
            let stop = max(s.t, end?.t ?? next ?? totalMs)
            out.append(LabLaneBlock(id: s.id, title: s.payload.title ?? "Task \(i + 1)", startMs: s.t, endMs: stop,
                                    outcome: end?.payload.outcome.flatMap(LabTaskOutcome.init(rawValue:))))
        }
        return out
    }

    /// Speech bars: the chosen tester's `tester.speech` spans, and the control room's `talk.start` to `talk.end` (to this
    /// device or to all).
    static func speech(events: [LabEvent], device: String?, totalMs: Int) -> [LabLaneBar] {
        var out: [LabLaneBar] = []
        for e in events where e.kind == .testerSpeech && (device == nil || e.device == device) {
            out.append(LabLaneBar(id: e.id, source: .tester, startMs: e.t, endMs: max(e.t, e.payload.endMs ?? e.t)))
        }
        let talk = events.filter { ($0.kind == .talkStart || $0.kind == .talkEnd) && talkApplies($0, device: device) }.sorted { $0.t < $1.t }
        var open: LabEvent?
        for e in talk {
            if e.kind == .talkStart { open = e }
            else if let o = open { out.append(LabLaneBar(id: o.id, source: .controlRoom, startMs: o.t, endMs: max(o.t, e.t))); open = nil }
        }
        if let o = open { out.append(LabLaneBar(id: o.id, source: .controlRoom, startMs: o.t, endMs: max(o.t, totalMs))) }
        return out.sorted { $0.startMs < $1.startMs }
    }

    private static func talkApplies(_ e: LabEvent, device: String?) -> Bool {
        guard let device else { return true }
        return e.device == nil || e.device == device
    }

    /// Moment glyphs from the timeline's items and the events behind them, for one device (and the ones for nobody).
    static func moments(items: [LabTimelineItem], events: [LabEvent], device: String?) -> [LabMoment] {
        var byID: [String: LabEvent] = [:]
        for e in events { byID[e.id] = e }
        var out: [LabMoment] = []
        for item in LabTimelineRules.filtered(items, device: device) {
            if item.isNote {
                out.append(LabMoment(id: item.id, ms: item.ms, kind: .note, text: item.text, symbol: "note.text"))
                continue
            }
            guard let e = byID[item.id], let kind = momentKind(e.kind) else { continue }
            // Many clicks are one take control: only its start and end are moments.
            out.append(LabMoment(id: item.id, ms: item.ms, kind: kind, text: item.text, symbol: item.symbol))
        }
        return out
    }

    private static func momentKind(_ k: LabEventKind) -> LabMoment.Kind? {
        switch k {
        case .controlStart, .controlEnd: return .control
        case .talkStart: return .talk
        case .markEnd, .markErase, .markClear: return .mark
        case .deviceLost: return .lost
        case .gazeCalibration: return .gaze
        default: return nil
        }
    }

    // MARK: Positions

    /// A fraction of the lane's width (0 to 1) for a time.
    static func fraction(ms: Int, totalMs: Int) -> Double {
        guard totalMs > 0 else { return 0 }
        return min(1, max(0, Double(ms) / Double(totalMs)))
    }

    /// The time at a fraction of the lane (a click seeks here).
    static func ms(atFraction f: Double, totalMs: Int) -> Int {
        Int((min(1, max(0, f)) * Double(max(0, totalMs))).rounded())
    }

    /// The moment nearest `ms`, if within `tolerance` of the lane width (a hover target).
    static func nearestMoment(_ moments: [LabMoment], atFraction f: Double, totalMs: Int, tolerance: Double = 0.012) -> LabMoment? {
        guard totalMs > 0 else { return nil }
        return moments.min { abs(fraction(ms: $0.ms, totalMs: totalMs) - f) < abs(fraction(ms: $1.ms, totalMs: totalMs) - f) }
            .flatMap { abs(fraction(ms: $0.ms, totalMs: totalMs) - f) <= tolerance ? $0 : nil }
    }

    static func block(_ blocks: [LabLaneBlock], atMs ms: Int) -> LabLaneBlock? { blocks.first { ms >= $0.startMs && ms < max($0.endMs, $0.startMs + 1) } }

    static func bar(_ bars: [LabLaneBar], atMs ms: Int, slackMs: Int = 400) -> LabLaneBar? {
        bars.first { ms >= $0.startMs - slackMs && ms <= $0.endMs + slackMs }
    }

    /// The hover line: "Task 2: Find the refund page, 3:10, Failed".
    static func blockDetail(_ b: LabLaneBlock) -> String {
        let len = ChatLogRules.clock(ms: max(0, b.endMs - b.startMs))
        return "\(b.title), \(len)" + (b.outcome.map { $0 == .done ? "" : ", \($0.title)" } ?? "")
    }

    static func barDetail(_ b: LabLaneBar) -> String {
        let secs = max(0, (b.endMs - b.startMs) / 1000)
        return (b.source == .tester ? "The tester spoke" : "The control room spoke") + " for \(secs) s"
    }

    // MARK: Transport

    static let speeds: [Double] = [0.5, 1, 1.5, 2]
    static func speedTitle(_ s: Double) -> String { s == s.rounded() ? "\(Int(s))\u{00D7}" : "\(s)\u{00D7}" }

    /// The time after a ±5 s skip (clamped to the take).
    static func skipped(currentMs: Int, bySeconds s: Int, totalMs: Int) -> Int { min(max(0, currentMs + s * 1000), max(0, totalMs)) }
}
