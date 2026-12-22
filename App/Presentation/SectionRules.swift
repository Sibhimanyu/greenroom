//
//  SectionRules.swift
//  Greenroom
//
//  Sections (docs/specs/sections.md SC1 to SC24; plan `.context/plans/sections.md` §4). A section is a named stretch of one take. Foundation
//  only, so the tests compile it as it is. This file is the Mac's copy of the server's pure rules (`section-rules.js`):
//
//   - the EVENTS a section is made of: `section.start`, `section.edit`, `section.assign` in the session ledger. Each version of one `eid` carries
//     the whole section, the highest `ver` wins, `deleted` removes it (SC2);
//   - `resolve`: events to time spans per take. A section ends where the next one of its take starts, else at the take's end; a hand-set end that
//     is earlier wins; sections never overlap (SC3);
//   - when the Mac starts one by itself: `autoAction` (the on-air presenter changed, SC5, SC6), names, held until recording (SC8);
//   - the editor's edits as plain values (`Edit`) folded over what the ledger said, so the lane shows a change at once (SC10).
//
import Foundation

enum SectionRules {

    // MARK: The section

    enum Source: String, Equatable, Codable { case auto, manual }

    struct Assignee: Equatable, Codable {
        var email: String
        var name: String
    }

    struct Section: Equatable, Identifiable {
        /// The ledger `eid`, `s<hex8>`.
        var id: String
        var name: String
        var takeNo: Int
        var startMs: Int
        /// Resolved: where the next section starts, the take's end, or a hand-set end that is earlier.
        var endMs: Int
        var assignee: Assignee?
        var source: Source
        /// The presenter slot (1 to 4) an automatic one was started for.
        var slot: Int?
        /// A hand-set end (null in the ledger means implicit).
        var manualEndMs: Int?

        var lengthMs: Int { max(0, endMs - startMs) }
    }

    static let maxName = 60
    static let kinds: Set<String> = ["section.start", "section.edit", "section.assign"]

    // MARK: Events (from the ledger mirror, `ledger.jsonl`)

    struct Event: Equatable {
        var eid: String
        var ver: Int
        var kind: String
        var takeNo: Int
        var takeMs: Int
        var endMs: Int?
        var name: String
        var source: Source
        var slot: Int?
        var assignee: Assignee?
        var deleted: Bool
        /// Order in the file, the tie-break when two versions share a `ver`.
        var order: Int
        /// Made while nothing recorded (`take_ms` null and `data.held`): it starts at 0 of the first take that began after `at`.
        var held: Bool = false
        var unstamped: Bool = false
        var at: Int = 0
    }

    /// One take's end as the ledger knows it (a `rec.stop`).
    struct TakeStart: Equatable { var takeNo: Int; var at: Int }
    struct TakeEnd: Equatable { var takeNo: Int; var endMs: Int }

    struct Decoded: Equatable {
        var events: [Event] = []
        var takeEnds: [TakeEnd] = []
        var takeStarts: [Int] = []
        /// `(takeNo, at)` of each `rec.start`, the wall clock a held section is placed by.
        var takeStartTimes: [TakeStart] = []
    }

    private static func whole(_ any: Any?) -> Int? {
        if let s = any as? String { return Int(s) }
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: n.int64Value)
    }

    /// The section events (and the takes' ends) in a ledger mirror's text. A damaged line is skipped.
    static func decode(ledgerText: String) -> Decoded {
        var out = Decoded()
        var order = 0
        var clock: (no: Int, start: Int, paused: Int, pausedAt: Int?)?
        var stopped: (no: Int, start: Int, paused: Int, pausedAt: Int?)?
        for line in ledgerText.split(separator: "\n") {
            guard let d = line.data(using: .utf8), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let kind = r["kind"] as? String else { continue }
            order += 1
            // The take clock by the wall clock, for a `rec.stop` that carries no `take_ms` (the server's own records): pauses do not count.
            let at = whole(r["at"])
            if kind == "rec.start" || kind == "rec.pause" || kind == "rec.resume" {
                if kind == "rec.start" { clock = (whole(r["take_no"]) ?? (out.takeStarts.count + 1), at ?? 0, 0, nil) }
                else if kind == "rec.pause", clock != nil, clock!.pausedAt == nil { clock!.pausedAt = at }
                else if kind == "rec.resume", clock != nil, let p = clock!.pausedAt, let a = at { clock!.paused += max(0, a - p); clock!.pausedAt = nil }
            }
            var wallMs: Int?
            if let c = clock, let now = at {
                let open = c.pausedAt.map { now - $0 } ?? 0
                wallMs = max(0, now - c.start - c.paused - open)
            }
            if kind == "rec.stop", let t = whole(r["take_no"]) ?? clock?.no, let ms = whole(r["take_ms"]) ?? wallMs {
                out.takeEnds.append(TakeEnd(takeNo: t, endMs: ms))
                stopped = clock
                clock = nil
            } else if kind == "rec.void", let t = whole(r["take_no"]) {
                // The service's synthetic stop, cancelled: the take is open again.
                out.takeEnds.removeAll { $0.takeNo == t }
                if stopped?.no == t { clock = stopped }
            } else if kind == "rec.start", let t = whole(r["take_no"]) ?? clock?.no {
                out.takeStarts.append(t)
                out.takeStartTimes.append(TakeStart(takeNo: t, at: at ?? 0))
            } else if kinds.contains(kind), let eid = (r["eid"] as? String) ?? (r["id"] as? String), !eid.isEmpty {
                let data = r["data"] as? [String: Any] ?? [:]
                var assignee: Assignee?
                if let a = data["assignee"] as? [String: Any], let email = a["email"] as? String, !email.isEmpty {
                    assignee = Assignee(email: email, name: (a["name"] as? String) ?? "")
                }
                out.events.append(Event(
                    eid: eid, ver: whole(r["ver"]) ?? 1, kind: kind, takeNo: max(1, whole(r["take_no"]) ?? 1),
                    takeMs: max(0, whole(r["take_ms"]) ?? 0), endMs: whole(r["end_ms"]),
                    name: clean(data["name"] as? String ?? ""), source: Source(rawValue: (data["source"] as? String) ?? "") ?? .manual,
                    slot: whole(data["slot"]).flatMap { (1...4).contains($0) ? $0 : nil }, assignee: assignee,
                    deleted: (r["deleted"] as? Bool) == true, order: order,
                    held: (data["held"] as? Bool) == true, unstamped: r["take_ms"] == nil || r["take_ms"] is NSNull, at: whole(r["at"]) ?? 0))
            }
        }
        return out
    }

    // MARK: resolveSections (SC3)

    /// The sections of a session, in take then start order. `recordingLengthMs` ends the last take when it has no `rec.stop`.
    static func resolve(_ decoded: Decoded, recordingLengthMs: Int? = nil) -> [Section] {
        // The highest ver of each eid wins; a tie goes to the later line.
        var latest: [String: Event] = [:]
        for e in decoded.events {
            if let old = latest[e.eid], (old.ver, old.order) > (e.ver, e.order) { continue }
            latest[e.eid] = e
        }
        var ends: [Int: Int] = [:]
        for t in decoded.takeEnds { ends[t.takeNo] = max(ends[t.takeNo] ?? 0, t.endMs) }
        // A held section starts at 0 of the first take that began at or after it was made; one with no such take is not shown (the server's rule).
        var live: [Event] = []
        for var e in latest.values where !e.deleted {
            if e.unstamped {
                guard e.held, let t = decoded.takeStartTimes.first(where: { $0.at >= e.at }) else { continue }
                e.takeNo = t.takeNo; e.takeMs = 0
            }
            live.append(e)
        }
        var out: [Section] = []
        let takes = Set(live.map(\.takeNo)).sorted()
        for take in takes {
            let takeEnd = ends[take] ?? recordingLengthMs
            // Same start: a hand-made one beats an automatic one, else the later version wins; the other is dropped.
            var best: [Int: Event] = [:]
            for e in live where e.takeNo == take && (takeEnd == nil || e.takeMs < takeEnd!) {
                if let have = best[e.takeMs] {
                    let wins = (e.source == .manual && have.source != .manual) || (e.source == have.source && e.order > have.order)
                    if !wins { continue }
                }
                best[e.takeMs] = e
            }
            let mine = best.values.sorted { $0.takeMs < $1.takeMs }
            for (i, e) in mine.enumerated() {
                var end = takeEnd ?? e.takeMs
                if i + 1 < mine.count { end = mine[i + 1].takeMs }
                if let manual = e.endMs, manual > e.takeMs, manual < end { end = manual }
                out.append(Section(id: e.eid, name: e.name, takeNo: take, startMs: e.takeMs, endMs: max(e.takeMs, end),
                                   assignee: e.assignee, source: e.source, slot: e.slot, manualEndMs: e.endMs))
            }
        }
        return out
    }

    /// Straight from the ledger mirror's text.
    static func sections(ledgerText: String, recordingLengthMs: Int? = nil) -> [Section] {
        resolve(decode(ledgerText: ledgerText), recordingLengthMs: recordingLengthMs)
    }

    // MARK: Names

    /// Trimmed, one line, at most 60 characters.
    static func clean(_ name: String) -> String {
        let one = name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(one.prefix(maxName))
    }

    /// "Section 3" when the person typed nothing.
    static func defaultName(existing: Int) -> String { "Section \(max(0, existing) + 1)" }

    /// What a section is called: the typed words, else the default.
    static func name(typed: String, existing: Int) -> String {
        let t = clean(typed)
        return t.isEmpty ? defaultName(existing: existing) : t
    }

    /// The first section of a take when nobody is on air: "Part 2" for the second take.
    static func partName(_ n: Int) -> String { "Part \(max(1, n))" }

    /// A fresh `eid`: `s` and eight hex digits. `random` is injected so the tests are exact.
    static func newEid(random: () -> UInt32 = { UInt32.random(in: 0...UInt32.max) }) -> String {
        "s" + String(format: "%08x", random())
    }

    static func isEid(_ s: String) -> Bool {
        s.count == 9 && s.first == "s" && s.dropFirst().allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    // MARK: Before recording: the queued section (sections.md SC26)

    /// "Start new section" works at any time. Recording: it starts now. Not recording: it is QUEUED and becomes the first section of the take
    /// the moment recording starts (start 0). The Mac and the web ask the same way and the service holds the one queue.
    static func startsNow(recording: Bool) -> Bool { recording }

    /// The section waiting for the recording (the service's `held` record: no time, `data.held`).
    struct Queued: Equatable {
        var eid: String
        var name: String
        var slot: Int?
    }

    /// The queue as the ledger mirror says. The mirror keeps the service's records (`kind: "section"`: `id`, `ver`, `startMs`, `held`, `deleted`, `name`).
    /// The queue is the newest section whose latest version is still held (no time yet) and not removed. The service rewrites it as an
    /// ordinary section at 0 when a take starts, so a started one never counts. One queue: asking again is a newer version of the same one.
    static func queued(ledgerText: String) -> Queued? {
        var latest: [String: (ver: Int, order: Int, row: [String: Any])] = [:]
        var order = 0
        for line in ledgerText.split(separator: "\n") {
            guard let d = line.data(using: .utf8), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  (r["kind"] as? String) == "section", let id = r["id"] as? String, !id.isEmpty else { continue }
            order += 1
            let ver = whole(r["ver"]) ?? 1
            if let old = latest[id], (old.ver, old.order) > (ver, order) { continue }
            latest[id] = (ver, order, r)
        }
        let waiting = latest.values.filter { v in
            (v.row["held"] as? Bool) == true && (v.row["deleted"] as? Bool) != true && (v.row["startMs"] == nil || v.row["startMs"] is NSNull)
        }.max { $0.order < $1.order }
        guard let row = waiting?.row, let id = row["id"] as? String else { return nil }
        return Queued(eid: id, name: clean(row["name"] as? String ?? ""), slot: whole(row["slot"]).flatMap { (1...4).contains($0) ? $0 : nil })
    }

    /// What the console shows: what this Mac asked for and has not sent yet wins over the mirror (it is newer).
    static func currentQueue(mirror: Queued?, outbox: Queued?) -> Queued? { outbox ?? mirror }

    /// Said exactly as the crew page says it (`Rules.SECTION_HELD`, `sectionPanel`).
    static let heldWords = "Starts when recording starts."
    static let queueHint = "No section yet."

    /// "\u{201C}Welcome\u{201D} \u{00B7} Starts when recording starts."
    static func queuedLine(_ name: String) -> String { "\u{201C}\(name)\u{201D} \u{00B7} \(heldWords)" }

    /// "12:04", or "1:02:09" past the hour: the recording clock a section began at.
    static func clock(ms: Int) -> String {
        let total = max(0, ms / 1000), h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// With `since` (the recording clock when it began): "Now: Section 2 \u{00B7} from 12:04".
    static func nowLine(_ name: String?, since: String? = nil) -> String? {
        guard let name, !name.isEmpty else { return nil }
        guard let since, !since.isEmpty else { return "Now: \(name)" }
        return "Now: \(name) \u{00B7} from \(since)"
    }

    // MARK: When the Mac starts one by itself (SC5, SC6)

    struct Presenter: Equatable {
        var slot: Int
        var name: String
    }

    enum AutoAction: Equatable {
        case none
        case start(name: String, slot: Int)
        /// Switching again within a few seconds of an automatic start renames that section (a slip of the mouse).
        case renameLast(name: String, slot: Int)
    }

    /// Seconds after an automatic start in which another switch renames it instead of starting a third.
    static let slipWindow: TimeInterval = 8

    /// The name a presenter's section gets: their own name, else "Presenter 2".
    static func presenterName(_ p: Presenter) -> String {
        let n = clean(p.name)
        return n.isEmpty ? "Presenter \(p.slot)" : n
    }

    /// The on-air presenter changed from `prev` to `next`.
    /// - Nothing starts when nobody is on air, when it is the same presenter, when the setting is off, or while not recording (the
    ///   opening section of the next take covers that: `openingAction`).
    /// - `lastAutoAt` is when the last automatic section began (seconds, any clock with `now`).
    static func autoAction(prev: Presenter?, next: Presenter?, lastAutoAt: TimeInterval?, now: TimeInterval,
                           recording: Bool, enabled: Bool = true) -> AutoAction {
        guard enabled, recording, let next else { return .none }
        if let prev, prev.slot == next.slot { return .none }
        let name = presenterName(next)
        if let last = lastAutoAt, now - last >= 0, now - last < slipWindow { return .renameLast(name: name, slot: next.slot) }
        return .start(name: name, slot: next.slot)
    }

    /// At every `rec.start`: a section named after whoever is on air, else "Part N" (N the take's number). Always: no stretch of a take sits
    /// outside a section.
    static func openingAction(onAir: Presenter?, part: Int) -> AutoAction {
        if let onAir { return .start(name: presenterName(onAir), slot: onAir.slot) }
        return .start(name: partName(part), slot: 0)
    }

    // MARK: The editor's edits (SC10)

    enum Action: String, Equatable, Codable { case add, rename, move, assign, remove }

    /// One change made in the editor, in the shape the service's `POST .../sections` takes.
    struct Edit: Equatable, Codable {
        var cid: String
        var action: Action
        var id: String?
        var name: String?
        var startMs: Int?
        var endMs: Int?
        var takeNo: Int?
        /// `assign`: the address, or empty to clear.
        var email: String?
    }

    /// The edits folded over the sections the ledger gave, in order. An edit naming a section that is not there is ignored.
    static func applying(_ edits: [Edit], to base: [Section], takeEndMs: (Int) -> Int?) -> [Section] {
        var list = base
        for e in edits {
            switch e.action {
            case .add:
                guard let id = e.id, let take = e.takeNo, let start = e.startMs, !list.contains(where: { $0.id == id }) else { continue }
                list.append(Section(id: id, name: name(typed: e.name ?? "", existing: list.count), takeNo: take, startMs: max(0, start),
                                    endMs: max(0, start), assignee: nil, source: .manual, slot: nil, manualEndMs: nil))
            case .rename:
                if let i = list.firstIndex(where: { $0.id == e.id }) { list[i].name = name(typed: e.name ?? "", existing: i) }
            case .move:
                guard let i = list.firstIndex(where: { $0.id == e.id }) else { continue }
                if let s = e.startMs { list[i].startMs = max(0, s) }
                if let end = e.endMs { list[i].manualEndMs = end }
            case .assign:
                guard let i = list.firstIndex(where: { $0.id == e.id }) else { continue }
                let mail = (e.email ?? "").trimmingCharacters(in: .whitespaces)
                list[i].assignee = mail.isEmpty ? nil : Assignee(email: mail, name: list[i].assignee?.name ?? "")
            case .remove:
                list.removeAll { $0.id == e.id }
            }
        }
        // Re-resolve the ends the way the service will.
        var out: [Section] = []
        for take in Set(list.map(\.takeNo)).sorted() {
            let mine = list.filter { $0.takeNo == take }.sorted { ($0.startMs, $0.id) < ($1.startMs, $1.id) }
            let takeEnd = takeEndMs(take)
            for (i, s) in mine.enumerated() {
                var end = takeEnd ?? s.startMs
                if i + 1 < mine.count { end = mine[i + 1].startMs }
                if let m = s.manualEndMs, m > s.startMs, m < end { end = m }
                var copy = s
                copy.endMs = max(s.startMs, end)
                out.append(copy)
            }
        }
        return out
    }

    /// Where a dragged edge may go: at least 1 s from its neighbours and inside the take.
    static let minLengthMs = 1000

    // MARK: Words

    static let laneTitle = "Sections"
    static func defaultFileName(_ s: Section) -> String { clean(s.name).isEmpty ? "Section" : clean(s.name) }

    /// "Asha's talk, 2:10 to 9:40" for VoiceOver.
    static func spoken(_ s: Section, clock: (Double) -> String) -> String {
        "\(s.name), \(clock(Double(s.startMs) / 1000)) to \(clock(Double(s.endMs) / 1000))"
    }
}

/// The Stage setting "New section when the presenter changes" (sections.md SC5). On unless switched off.
enum SectionSettings {
    static let key = "sectionsAutoStart"
    static var autoStart: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static let title = "New section when the presenter changes"
    static let help = "Each presenter gets their own part."   // shown as a tooltip, not a line
}
