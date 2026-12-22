//
//  LabLaneRules.swift
//
//  The watch page's timeline and its controls (docs/specs/lab-ux.md, "The session page"): speech bars, the groups moments
//  are coloured and filtered by, jumping between moments, the keys, the ruler and the saved clip's range.
//  Pure: Foundation only; tested in Lab/Tests/LabLaneRulesTests.swift.
//
import Foundation

struct LabLaneBar: Equatable, Identifiable {
    enum Source: Equatable { case tester, controlRoom }
    var id: String
    var source: Source
    var startMs: Int
    var endMs: Int
}

enum LabLaneRules {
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

    static func bar(_ bars: [LabLaneBar], atMs ms: Int, slackMs: Int = 400) -> LabLaneBar? {
        bars.first { ms >= $0.startMs - slackMs && ms <= $0.endMs + slackMs }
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

/// What a moment is about: the colour of its tick on the timeline and the chips above the Moments list.
enum LabMomentGroup: String, CaseIterable, Hashable {
    case note, tag, control, talk, problem, other

    var title: String {
        switch self {
        case .note: return "Notes"
        case .tag: return "Tags"
        case .control: return "Control"
        case .talk: return "Talk"
        case .problem: return "Problems"
        case .other: return "Other"
        }
    }

    /// Lost contact, a capture that stopped and anything refused or failed are problems, whatever they were about.
    static func of(_ e: LabEvent) -> LabMomentGroup {
        switch e.kind {
        case .deviceLost, .linkLost, .captureStopped, .permissionDenied, .controlDenied, .gazeFailed, .helperRestarted:
            // A request the observer cancelled is not a problem.
            return e.kind == .controlDenied && e.payload.reason == "cancelled" ? .control : .problem
        default: break
        }
        if e.payload.ok == false { return .problem }
        switch LabEventRules.category(e) {
        case .note: return .note
        case .control, .keyboard, .pointer, .draw: return .control
        case .talk, .listen, .speech: return .talk
        default: return .other
        }
    }
}

enum LabSeekRules {
    /// A moment is watched from a little before it.
    static let leadMs = 1000

    static func target(forMomentAt ms: Int) -> Int { max(0, ms - leadMs) }

    /// The moment before or after the playhead, as the time to seek to. While playing, "previous" steps back past the
    /// moment that has only just started.
    static func neighbour(momentsMs: [Int], currentMs: Int, forward: Bool, playing: Bool) -> Int? {
        let targets = momentsMs.map(target(forMomentAt:)).sorted()
        if forward { return targets.first { $0 > currentMs + 50 } }
        return targets.last { $0 < currentMs - (playing ? 1500 : 50) }
    }

    enum Key: Equatable { case playPause, skip(seconds: Int), moment(forward: Bool), back }

    /// The watch page's keys. `code` is the hardware key code, so the arrows work on every layout.
    static func key(code: UInt16, characters: String, shift: Bool, commandOrControlOrOption: Bool) -> Key? {
        guard !commandOrControlOrOption else { return nil }
        switch code {
        case 123: return shift ? .skip(seconds: -1) : .moment(forward: false)
        case 124: return shift ? .skip(seconds: 1) : .moment(forward: true)
        case 49: return .playPause
        case 53: return .back
        default: break
        }
        switch characters.lowercased() {
        case "j": return .skip(seconds: -5)
        case "k": return .playPause
        case "l": return .skip(seconds: 5)
        default: return nil
        }
    }

    /// Seconds between the ruler's labels: at most `maxLabels` of them.
    static func rulerStepSeconds(totalMs: Int, maxLabels: Int = 7) -> Int {
        let steps = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]
        return steps.first { totalMs / 1000 / $0 < maxLabels } ?? 7200
    }

    /// What "Save clip" cuts out: 10 s before the moment to 20 s after, inside the take.
    static func clipRange(aroundMs ms: Int, totalMs: Int) -> ClosedRange<Int>? {
        let from = max(0, min(ms, totalMs) - 10_000), to = min(totalMs, max(0, ms) + 20_000)
        return to > from ? from...to : nil
    }
}

enum LabRenameRules {
    /// The name to save, or nil when there is nothing to save.
    static func cleaned(_ typed: String) -> String? {
        let t = typed.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(LabSessionRules.maxNameLength))
    }
}
