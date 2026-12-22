//
//  LiveTruthRules.swift
//  Greenroom
//
//  The Mac's side of "live truth" (docs/specs/session-ledger.md L26 to L33; plan `.context/plans/live-truth.md` A to E). Foundation only, so the
//  tests compile it as it is. Decisions only; the disk and the network are `CoHostService`, `LedgerStore`, `LedgerRecovery`:
//
//   - the heartbeat (a `ping` every 5 s while the room runs: the service judges the host by the last call, never by an open socket);
//   - what one change of recording state sends (one event per transition, never collapsed) and the pause clock the snapshot carries;
//   - take numbers: the service answers `rec.start` with `take_no`; the Mac keeps it per take file in `session.json` and the editor uses it;
//   - items only while a take runs: the words for a closed notes box, what the service says when it refuses (409 `not_recording`);
//   - the end sequence (End session and quit): finish the take, final snapshot, `rec.stop`, flush, then close; quit waits 3 s at most;
//   - the crashed folder at launch: its outbox flushed to a room that may already be gone, an open take stopped, an open section closed.
//
import Foundation

enum LiveTruthRules {

    // MARK: Heartbeat

    /// Seconds between `POST /api/cohost/<code>/ping` while the room runs. The service calls the host lost after 20 s of silence.
    static let pingInterval: TimeInterval = 5
    static let pingPath = ["ping"]
    /// What this Mac is doing now, so a take the service closed during a gap is opened again (LS3). Nothing known yet: nothing said.
    static func pingBody(state: LedgerRules.RecState?, takeNo: Int) -> Data {
        guard let state else { return Data("{}".utf8) }
        let recording = state == .off ? "off" : (state == .paused ? "paused" : "on")
        let o: [String: Any] = state == .off ? ["recording": recording] : ["recording": recording, "takeNo": max(1, takeNo)]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    // MARK: Recording state changes become events

    /// What one change of recording state sends, each its own event with its own client id, in order. Never collapsed: a stop and a start
    /// that come close together are a `rec.stop` and a `rec.start`, not nothing.
    static func events(from: LedgerRules.RecState?, to: LedgerRules.RecState) -> [String] { LedgerRules.transitions(from: from, to: to) }

    /// The state to take as seen when the end sequence stops a take that the console still says is rolling.
    static func forcedStop(from: LedgerRules.RecState?) -> [String] { LedgerRules.transitions(from: from, to: .off) }

    /// Time the take has been paused so far, for the snapshot's `pausedTotalMs`. The page's clock is `(pausedAt ?? now) - takeStartedAt - pausedTotalMs`,
    /// so `total` counts only pauses that ended; the one that is open is `pausedAt`.
    struct PauseClock: Equatable {
        private(set) var total: Int64 = 0
        private(set) var pausedAt: Int64?

        mutating func advance(to state: LedgerRules.RecState, nowMs: Int64) {
            switch state {
            case .off: total = 0; pausedAt = nil
            case .running:
                if let p = pausedAt { total += max(0, nowMs - p); pausedAt = nil }
            case .paused:
                if pausedAt == nil { pausedAt = nowMs }
            }
        }

        /// A new take starts from nothing.
        mutating func reset() { total = 0; pausedAt = nil }
    }

    // MARK: Take numbers

    /// A take's file and the number the service gave it (`session.json` `takes`).
    struct TakeRef: Codable, Equatable {
        var file: String
        var takeNo: Int
    }

    /// `takeNo` in the service's answer to a `rec.start` (`take_no` is read too; a number, or a decimal string).
    static func takeNo(inAnswer data: Data) -> Int? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let n: Int?
        let any = o["takeNo"] ?? o["take_no"]
        if let s = any as? String { n = Int(s) }
        else if let v = any as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID() { n = Int(exactly: v.int64Value) }
        else { n = nil }
        guard let n, n >= 1 else { return nil }
        return n
    }

    /// The list with this take's number set (a file has one number; a number belongs to one file).
    static func setting(_ refs: [TakeRef], file: String, takeNo: Int) -> [TakeRef] {
        guard !file.isEmpty, takeNo >= 1 else { return refs }
        return refs.filter { $0.file != file && $0.takeNo != takeNo } + [TakeRef(file: file, takeNo: takeNo)]
    }

    /// The open take's number in its session. The service's number when the Mac kept one for the file; else (a take from before this, or one the
    /// service never answered for) its place when the takes are ordered by date.
    static func openTakeNo(mapping: [TakeRef], open: String, takesByDate: [String]) -> Int {
        if let m = mapping.first(where: { $0.file == open }) { return m.takeNo }
        guard let i = takesByDate.firstIndex(of: open) else { return 1 }
        return i + 1
    }

    // MARK: Items only while a take runs

    static let notesOpenFirst = "Notes open when the recording starts."
    static let notesOpenAgain = "Notes open when recording restarts."
    static let questionsOpenFirst = "Questions open when the recording starts."
    static let questionsOpenAgain = "Questions open again when recording restarts."

    /// Why the notes box is shut; nil while a take is open (rolling or paused). Between takes it says "restarts".
    static func notesBlock(open: Bool, tookBefore: Bool) -> String? {
        open ? nil : (tookBefore ? notesOpenAgain : notesOpenFirst)
    }

    /// Whether Zoom chat, Zoom reactions and notes may go to the cloud: only inside a take (a paused take counts). Outside one they stay in the
    /// local chat log only.
    static func cloudAccepts(takeOpen: Bool) -> Bool { takeOpen }

    /// The service refused because no take is open: 409 with `{error: "not_recording"}`.
    static func isNotRecording(status: Int, data: Data) -> Bool {
        guard status == 409, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return (o["error"] as? String) == "not_recording"
    }

    // MARK: The end sequence (End session and quit)

    enum EndStep: Equatable { case finishTake, finalSnapshot, recStop, flushOutbox, close }

    /// The order, always: the take is finished first (as today), then the final snapshot, the `rec.stop` (only when a take was open), the outbox
    /// flushed, and only then the room closed. Closing before the flush would leave the last events with nowhere to go.
    static func endSteps(takeOpen: Bool) -> [EndStep] {
        (takeOpen ? [.finishTake] : []) + [.finalSnapshot] + (takeOpen ? [.recStop] : []) + [.flushOutbox, .close]
    }

    /// Quit waits at most this long (seconds) for the cloud part (final snapshot, `rec.stop`, flush, close), then quits anyway.
    static let quitWait: TimeInterval = 3

    /// What is left of the quit wait after `spent` seconds.
    static func quitBudget(spent: TimeInterval) -> TimeInterval { max(0, quitWait - max(0, spent)) }

    /// The close call's own timeout: what is left of the wait, never under a fraction of a second.
    static func closeTimeout(spent: TimeInterval) -> TimeInterval { max(0.3, quitBudget(spent: spent)) }

    // MARK: Launch after a crash

    /// What the service answered when a crashed folder's event was sent (nil: it could not be reached).
    enum RecoveryAnswer: Equatable {
        /// Stored, already stored or refused for good: the item leaves the outbox.
        case settle
        /// 404 or 410: the session is already over at the service. Everything left is dropped.
        case dropAll
        /// No answer or a failure that may pass: keep the rest for the next launch.
        case keep
    }

    static func recoveryAnswer(status: Int?, kind: String = "rec.stop", data: Data = Data()) -> RecoveryAnswer {
        guard let status else { return .keep }
        // A section the service does not know is one item's refusal; a 404 for anything else is the session gone.
        if status == 404, !kind.hasPrefix("rec."), !data.isEmpty, !LedgerRules.isNoRoom(data) { return .settle }
        if status == 404 || status == 410 { return .dropAll }
        // 409 (not recording / ended) would never go through either.
        if LedgerRules.settles(status: status, kind: kind, data: data) || status == 409 { return .settle }
        return .keep
    }

    /// The folder's room (`ledger.room.json`): where its outbox goes. Written while the outbox has items, removed when it empties.
    struct Room: Codable, Equatable {
        var code: String
        var hostKey: String

        /// Which session an outbox item belongs to, without writing the key on every line (FNV-1a of the host key; a code can change).
        var tag: String {
            var h: UInt64 = 0xcbf29ce484222325
            for b in hostKey.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            return String(h, radix: 16)
        }
    }

    static let roomFileName = "ledger.room.json"

    /// The take the ledger left open: the last `rec.start` or `rec.stop` of the mirror then the outbox is a start. Its number, else nil.
    static func openTake(mirrorText: String, outbox: [LedgerRules.OutboxItem]) -> Int? {
        var open: Int?
        var starts = 0
        for line in mirrorText.split(separator: "\n") {
            guard let d = line.data(using: .utf8), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let kind = r["kind"] as? String else { continue }
            if kind == "rec.start" { starts += 1; open = (r["take_no"] as? Int) ?? starts }
            else if kind == "rec.stop" { open = nil }
            else if kind == "rec.void" { open = (r["take_no"] as? Int) ?? starts }   // the service's synthetic stop, cancelled
        }
        for item in outbox {
            if item.kind == "rec.start" { starts += 1; open = item.takeNo }
            else if item.kind == "rec.stop" { open = nil }
        }
        return open
    }

    /// The `rec.stop` a crashed take never sent: its recovered length (ms) is where it ended. Nil when no take was left open.
    static func synthStop(mirrorText: String, outbox: [LedgerRules.OutboxItem], endMs: Int?, macAt: Int64, cid: String) -> LedgerRules.OutboxItem? {
        guard let no = openTake(mirrorText: mirrorText, outbox: outbox) else { return nil }
        return LedgerRules.OutboxItem(cid: cid, kind: "rec.stop", takeMs: endMs, takeNo: no, macAt: macAt)
    }

    /// The section that was running when the take ended: the latest `section.start` of the take in the outbox, else in the mirror (highest start
    /// time), not removed. Its id, else nil.
    static func openSection(mirrorText: String, outbox: [LedgerRules.OutboxItem], takeNo: Int) -> String? {
        var best: (ms: Int, order: Int, eid: String)?
        var order = 0
        func consider(_ ms: Int, _ eid: String, deleted: Bool) {
            order += 1
            if deleted { if best?.eid == eid { best = nil }; return }
            if best == nil || ms >= best!.ms { best = (ms, order, eid) }
        }
        let decoded = SectionRules.decode(ledgerText: mirrorText)
        for e in decoded.events where e.takeNo == takeNo && e.kind == "section.start" { consider(e.takeMs, e.eid, deleted: e.deleted) }
        for item in outbox where item.kind == "section.start" && item.takeNo == takeNo && item.queued != true {
            guard let eid = item.eid else { continue }
            consider(item.takeMs ?? 0, eid, deleted: item.deleted == true)
        }
        return best?.eid
    }

    /// The edit that closes that section at the take's end, kept in `sections.edits.json` (not yet sent: the editor sends it when it can).
    static func closingEdit(eid: String, takeNo: Int, endMs: Int, cid: String) -> SectionRules.Edit {
        SectionRules.Edit(cid: cid, action: .move, id: eid, name: nil, startMs: nil, endMs: max(0, endMs), takeNo: takeNo, email: nil)
    }
}
