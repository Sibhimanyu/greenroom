import Foundation

/// Two people at once (docs/specs/stage-cohost.md, "Two people at once"): what the Mac decides when several crew members and
/// the host act together. Pure: Foundation only, the clock and the time zone are passed in.
///
/// The server already makes the on-screen question compare-and-set and orders every action; this file is the Mac's half:
/// recording controls are state targets checked against what is recording now, actions that arrive after a newer one on the
/// same control are dropped as overtaken, and the words for "who showed what" and "someone got there first".
enum CoHostConcurrency {

    // MARK: Order: one number per control

    /// The control an action works on, or nil when it never conflicts with another. Two actions with the same target are
    /// "conflicting": the one with the higher server number wins, whatever order they reach the Mac in.
    static func target(of command: CoHostRules.Command) -> String? {
        switch command {
        case .record, .togglePause, .setPaused, .stopRecording, .keepRecording: return "record"
        case .setProjector, .toggleProjector: return "projector"
        case .setJoinCard: return "joinCard"
        case .setCamera(let id, _), .toggleCamera(let id): return "camera:\(id)"
        case .setMacSound: return "macSound"
        case .pickLayout: return "layout"
        case .pickMic: return "mic"
        case .pickSlide, .usePresentation: return "screen"
        default: return nil
        }
    }

    static let overtakenText = "Someone changed that a moment ago, so this was skipped."

    /// True when an action with `seq` arrives after the Mac already ran a newer one on the same target.
    static func overtaken(target: String?, seq: Int, applied: [String: Int]) -> Bool {
        guard let target, let newest = applied[target] else { return false }
        return seq < newest
    }

    /// The map after running (or deciding about) an action: the highest number seen for its target.
    static func marking(_ target: String?, seq: Int, in applied: [String: Int]) -> [String: Int] {
        guard let target, seq > (applied[target] ?? 0) else { return applied }
        var next = applied
        next[target] = seq
        return next
    }

    // MARK: State targets: Record, Pause, Resume and Stop

    /// What the recording is doing now.
    struct Facts: Equatable {
        var recording = false, paused = false, countingDown = false, saving = false
        /// The host's "Stop recording?" question is open: a second press of Stop confirms it.
        var endAskOpen = false

        init(recording: Bool = false, paused: Bool = false, countingDown: Bool = false, saving: Bool = false, endAskOpen: Bool = false) {
            self.recording = recording; self.paused = paused; self.countingDown = countingDown; self.saving = saving; self.endAskOpen = endAskOpen
        }

        init(_ s: CoHostRules.Snapshot) {
            self.init(recording: s.recording, paused: s.paused, countingDown: s.countingDown, saving: s.saving, endAskOpen: s.endAsk?.kind == "stopRecording")
        }
    }

    /// What a recording command did, kept with who did it so the next person is told ("Already stopped by Ravi").
    enum RecordChange: String, Equatable {
        case started, paused, resumed, stopped

        var already: String {
            switch self {
            case .started: return "Already recording"
            case .paused: return "Already paused"
            case .resumed: return "Already recording"
            case .stopped: return "Already stopped"
            }
        }
    }

    struct LastChange: Equatable {
        var change: RecordChange
        var by: String
    }

    enum Verdict: Equatable {
        /// Run it.
        case perform
        /// Already so: nothing to do, and the answer is a success. The words (or nil) are shown to the person.
        case alreadyDone(String?)
        /// Cannot be done now, with the words for the page.
        case refuse(String)
    }

    /// "Already stopped by Ravi" when Ravi (a crew member) made the last change and it was this one; else "Already stopped."
    static func alreadyWords(_ change: RecordChange, last: LastChange?) -> String {
        if let last, last.change == change, !last.by.isEmpty { return "\(change.already) by \(last.by)" }
        return change.already + "."
    }

    static let notRecording = "Not recording."

    static let takeStopped = "That recording has already stopped."

    /// The rolling recording, numbered as the service numbers it. The Mac\u{2019}s own count can run ahead of the
    /// service\u{2019}s when events are lost, so nothing is refused until the service has numbered this very recording.
    struct RoomTakes: Equatable {
        private var take = 0
        private var start: String?

        mutating func began(cid: String?) { take = 0; start = cid }
        mutating func ended() { take = 0; start = nil }
        /// The service\u{2019}s number for a `rec.start`: only the running recording\u{2019}s counts.
        mutating func numbered(_ n: Int, cid: String) { if cid == start { take = n } }
        /// 0 while there is no number for what is running (a countdown has none yet): then a Stop stops.
        func current(countingDown: Bool) -> Int { countingDown ? 0 : take }
    }

    /// Whether a command on the recording should run against `facts`. Everything that is not a recording command runs.
    /// `stopFor`: the take a page means by Stop (an older page says none), against `take`, the one rolling.
    static func verdict(_ command: CoHostRules.Command, facts f: Facts, last: LastChange?, stopFor: Int? = nil, take: Int = 0) -> Verdict {
        switch command {
        case .record:
            return f.recording || f.countingDown ? .alreadyDone(alreadyWords(.started, last: last)) : .perform
        case .setPaused(let on):
            if !f.recording { return .refuse(notRecording) }
            if on { return f.paused ? .alreadyDone(alreadyWords(.paused, last: last)) : .perform }
            return f.paused ? .perform : .alreadyDone(alreadyWords(.resumed, last: last))
        case .stopRecording:
            // The first press asks "Stop recording?", the second confirms: both are a recording that is still there.
            if f.recording || f.countingDown {
                if let stopFor, stopFor < take { return .refuse(takeStopped) }
                return .perform
            }
            return .alreadyDone(alreadyWords(.stopped, last: last))
        default:
            return .perform
        }
    }

    /// What a command that ran changed on the recording, or nil (Stop that only asked changes nothing yet).
    static func change(of command: CoHostRules.Command, facts f: Facts) -> RecordChange? {
        switch command {
        case .record: return .started
        case .setPaused(let on): return on ? .paused : .resumed
        case .togglePause: return f.paused ? .resumed : .paused
        case .stopRecording: return .stopped   // a crew Stop is already confirmed on the crew page (hold), so it always stops
        default: return nil
        }
    }

    /// The switches that are set, never toggled: nil when the control is already where the command wants it (nothing to press).
    /// `s` is the snapshot the console and the crew share.
    static func alreadyThere(_ command: CoHostRules.Command, snapshot s: CoHostRules.Snapshot) -> Bool {
        switch command {
        case .setProjector(let on): return s.projector.lit == on
        case .setJoinCard(let on): return s.showJoinCard == on
        case .setCamera(let id, let on): return s.cameras.first { $0.id == id }?.on == on
        case .setMacSound(let on): return s.macSound == on
        default: return false
        }
    }

    // MARK: Who showed what

    struct Who: Equatable {
        var id: String, name: String, role: String
        var isHost: Bool { role == "host" }
    }

    struct Entry: Equatable {
        var kind: String
        var by: Who
        var at: Int64
    }

    /// The service's `slot` nudge: who put the question and the join card on the room screen, and the last things anyone did.
    struct SlotInfo: Equatable {
        var questionID: String?
        var questionBy: Who?
        var questionAt: Int64 = 0
        var joinCardOn = false
        var joinCardBy: Who?
        var joinCardAt: Int64 = 0
        var activity: [Entry] = []
    }

    private static func who(_ d: Any?) -> Who? {
        guard let o = d as? [String: Any], let name = o["name"] as? String, !name.isEmpty else { return nil }
        return Who(id: (o["id"] as? String) ?? "", name: name, role: (o["role"] as? String) ?? "")
    }

    private static func ms(_ v: Any?) -> Int64 {
        if let n = v as? Int64 { return n }
        if let n = v as? Int { return Int64(n) }
        if let n = v as? Double { return Int64(n) }
        return 0
    }

    static func decodeSlot(_ d: [String: Any]) -> SlotInfo {
        var info = SlotInfo()
        if let q = d["question"] as? [String: Any] {
            info.questionID = q["value"] as? String
            info.questionBy = who(q["by"]); info.questionAt = ms(q["at"])
        }
        if let j = d["joinCard"] as? [String: Any] {
            info.joinCardOn = (j["value"] as? Bool) ?? false
            info.joinCardBy = who(j["by"]); info.joinCardAt = ms(j["at"])
        }
        info.activity = ((d["activity"] as? [Any]) ?? []).compactMap { raw in
            guard let o = raw as? [String: Any], let kind = o["kind"] as? String, let by = who(o["by"]) else { return nil }
            return Entry(kind: kind, by: by, at: ms(o["at"]))
        }
        return info
    }

    /// "4:12": the clock time the crew member pressed it (24 hour, no leading zero), in `timeZone`.
    static func clock(_ at: Int64, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(at) / 1000))
        return String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "Shown by Meera S · 4:12" under the question that is on screen, only when a crew member put it there (the host knows
    /// their own presses) and it is the question the service meant.
    static func shownByLine(_ info: SlotInfo?, shownID: String?, timeZone: TimeZone = .current) -> String? {
        guard let info, let shownID, info.questionID == shownID, let by = info.questionBy, !by.isHost, info.questionAt > 0 else { return nil }
        return "Shown by \(by.name) \u{00B7} \(clock(info.questionAt, timeZone: timeZone))"
    }

    /// The same words for the join card while it is on.
    static func joinCardLine(_ info: SlotInfo?, isOn: Bool, timeZone: TimeZone = .current) -> String? {
        guard let info, isOn, info.joinCardOn, let by = info.joinCardBy, !by.isHost, info.joinCardAt > 0 else { return nil }
        return "Shown by \(by.name) \u{00B7} \(clock(info.joinCardAt, timeZone: timeZone))"
    }

    // MARK: The host's own Show: the same door as the crew's

    /// The body of `POST /question` for the host's Show: what was on screen when the host pressed (`expect`), or "none".
    static func showBody(id: String, onScreen: String?, force: Bool) -> [String: Any] {
        var b: [String: Any] = ["action": "show", "questionId": id]
        if force { b["force"] = true } else { b["expect"] = onScreen ?? "none" }
        return b
    }

    static func hideBody(id: String) -> [String: Any] { ["action": "hide", "questionId": id] }

    /// What a 409 from that door says, in the Mac's own words, with the person's first name. nil when it is not a clash.
    struct Clash: Equatable {
        var text: String
        /// The question that is on screen now (nil: the screen was cleared).
        var currentID: String?
    }

    static func clash(status: Int, body: Data) -> Clash? {
        guard status == 409, let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], o["conflict"] as? Bool == true,
              (o["kind"] as? String) == "slot" else { return nil }
        let cur = (o["current"] as? [String: Any]) ?? [:]
        let id = cur["id"] as? String
        let by = who(cur["by"])
        let name: String
        if let by { name = by.isHost ? "The host" : (by.name.split(separator: " ").first.map(String.init) ?? by.name) } else { name = "Someone" }
        let text = id == nil ? "\(name) just cleared the screen." : "\(name) just showed another question."
        return Clash(text: text + " Press Show again to put yours up.", currentID: id)
    }

    /// How long that note stays before it goes quietly.
    static let clashNoteSeconds: TimeInterval = 15
}
