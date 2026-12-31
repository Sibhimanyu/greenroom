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
        // With no tester chosen the lane is the whole talk, which goes on after one machine drops out of it.
        guard let device else { return e.payload.reason != LabEventRules.droppedReason }
        return LabEventRules.concerns(e, device: device)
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
    /// Suggestions found when a take is read (`LabTroubleRules`), never from an event. `problem` is technical.
    case trouble
    /// A section beginning, from the take's sections file, never from an event.
    case section

    var title: String {
        switch self {
        case .note: return "Notes"
        case .tag: return "Tags"
        case .control: return "Control"
        case .talk: return "Talk"
        case .problem: return "Problems"
        case .other: return "Other"
        case .trouble: return "Trouble spots"
        case .section: return "Sections"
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

/// The moment last jumped to. The playhead alone cannot tell it apart from its close neighbours.
struct LabMomentAnchor: Equatable {
    var ms: Int
    /// The row that was clicked, when one was.
    var itemID: String? = nil

    /// Still watching it: between where the jump landed and just after the moment.
    func holds(currentMs: Int) -> Bool { currentMs >= LabSeekRules.target(forMomentAt: ms) - 50 && currentMs <= ms + 500 }
}

enum LabSeekRules {
    /// A moment is watched from a little before it.
    static let leadMs = 1000

    static func target(forMomentAt ms: Int) -> Int { max(0, ms - leadMs) }

    /// The moment before or after the one being watched, as its own time (`target(forMomentAt:)` is where to seek).
    /// Stepping is by the moments' times, not by seek targets: moments close together, or in the first second, share a
    /// target. While playing, "previous" steps back past the moment that has only just started.
    static func neighbour(momentsMs: [Int], currentMs: Int, anchor: LabMomentAnchor? = nil, forward: Bool, playing: Bool) -> Int? {
        let at = momentsMs.sorted()
        if let anchor, anchor.holds(currentMs: currentMs) {
            return forward ? at.first { $0 > anchor.ms } : at.last { $0 < anchor.ms }
        }
        // Not jumped here: the playhead looks `leadMs` ahead, as the list's highlight does. At the very start nothing is past.
        let here = currentMs > 0 ? currentMs + leadMs : -leadMs
        if forward { return at.first { $0 > here + 50 } }
        return at.last { $0 < here - (playing ? 1500 : 50) }
    }

    enum Key: Equatable { case playPause, skip(seconds: Int), moment(forward: Bool), back, tester(Int) }

    /// The watch page's keys. `code` is the hardware key code, so the arrows work on every layout.
    static func key(code: UInt16, characters: String, shift: Bool, commandOrControlOrOption: Bool, commandOnly: Bool = false) -> Key? {
        // ⌘1 to ⌘9: that tester (0-based).
        if commandOnly, let n = Int(characters), (1...9).contains(n) { return .tester(n - 1) }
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

/// One edit of a name ends once: Return saves it, Esc drops it, and the focus the field loses as it goes adds nothing.
struct LabRenameEdit {
    private var finished = false

    /// True the first time only.
    mutating func finish() -> Bool {
        defer { finished = true }
        return !finished
    }
}

enum LabRenameRules {
    /// The name to save, or nil when there is nothing to save.
    static func cleaned(_ typed: String) -> String? {
        let t = typed.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(LabSessionRules.maxNameLength))
    }
}
