//
//  LedgerRules.swift
//  Greenroom
//
//  The Mac's side of the session ledger (docs/specs/session-ledger.md L2, L3, L4, S2). Foundation only, so the tests compile it as it is:
//
//   - the MIRROR: every record the Mac pulled (any kind, the whole line) appended to `ledger.jsonl` in the session folder, once per
//     (id, seq) even though every answer repeats the newest rows (the overlap);
//   - what counts as NEW in an answer (only rows past the cursor: the overlap must never keep a pull looping);
//   - the Mac as a PRODUCER: recording state changes become `rec.start` / `rec.pause` / `rec.resume` / `rec.stop`, each with a client id,
//     kept in an outbox file until the service has stored them (a retry never duplicates: same `cid`).
//
import Foundation

enum LedgerRules {

    // MARK: Files

    static let mirrorFileName = "ledger.jsonl"
    static let outboxFileName = "ledger.outbox.jsonl"

    // MARK: The mirror

    struct Line: Equatable {
        /// `<id>#<seq>`: one row of the ledger, whatever kind.
        var key: String
        /// The record as compact JSON with sorted keys.
        var json: String
        var seq: Int
    }

    /// A whole number from JSON. The service sends a `seq` (a ROWID, about 5.3e16: past 2^53) as a DECIMAL STRING, which parses straight to Int64
    /// with no Double in between; a JSON number is taken too (an old answer), only when it is an integer.
    private static func whole(_ any: Any?) -> Int? {
        if let s = any as? String { return s.isEmpty || s.count > 19 || !s.allSatisfy({ $0 >= "0" && $0 <= "9" }) ? nil : Int(s) }
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue == Double(n.int64Value) ? Int(exactly: n.int64Value) : nil
    }

    /// The records of a `GET /<code>/records` answer (every kind), in `seq` order, minus the ones already mirrored (`seen` holds their keys).
    /// `messages` false: private messages are left out (rooms).
    static func mirrorLines(from data: Data, seen: Set<String>, messages: Bool = true) -> [Line] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["records"] as? [Any] else { return [] }
        var out: [Line] = []
        var taken = seen
        for item in list {
            guard let r = item as? [String: Any], let id = r["id"] as? String, !id.isEmpty, let seq = whole(r["seq"]) else { continue }
            if !messages, r["kind"] as? String == "message" { continue }
            let key = "\(id)#\(seq)"
            if taken.contains(key) { continue }
            guard let d = try? JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]), let text = String(data: d, encoding: .utf8) else { continue }
            taken.insert(key)
            out.append(Line(key: key, json: text, seq: seq))
        }
        return out.sorted { $0.seq < $1.seq }
    }

    /// Every `seq` in an answer's records, whatever their kind.
    static func seqs(in data: Data) -> [Int] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["records"] as? [Any] else { return [] }
        return list.compactMap { ($0 as? [String: Any]).flatMap { whole($0["seq"]) } }
    }

    /// The keys already in an existing `ledger.jsonl` (a damaged line is skipped, not fatal).
    static func seenKeys(in fileText: String) -> Set<String> {
        var keys = Set<String>()
        for line in fileText.split(separator: "\n") {
            guard let d = line.data(using: .utf8), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let id = r["id"] as? String, let seq = whole(r["seq"]) else { continue }
            keys.insert("\(id)#\(seq)")
        }
        return keys
    }

    /// How many rows of an answer are past the cursor. A pull goes round again only while this is more than zero: the service repeats the
    /// newest rows on purpose (a row that committed late can sit below the cursor), so a plain count would never reach zero.
    static func newCount(seqs: [Int], cursor: Int) -> Int { seqs.filter { $0 > cursor }.count }

    /// `rec.start` rows in a mirror's text (how many takes this session has had so far).
    static func startCount(in fileText: String) -> Int {
        fileText.split(separator: "\n").filter { line in
            guard let d = line.data(using: .utf8), let r = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
            return (r["kind"] as? String) == "rec.start"
        }.count
    }

    // MARK: The Mac as a producer (L2, L4)

    enum RecState: Equatable { case off, running, paused }

    static func recState(recording: Bool, paused: Bool) -> RecState { !recording ? .off : (paused ? .paused : .running) }

    /// The events a change of recording state makes. `from` nil = the first look (the service has never heard from this run): a take already
    /// rolling is announced as a start (and a pause); nothing rolling says nothing.
    static func transitions(from: RecState?, to: RecState) -> [String] {
        switch (from, to) {
        case (nil, .off), (.off, .off), (.running, .running), (.paused, .paused): return []
        case (nil, .running), (.off, .running): return ["rec.start"]
        case (nil, .paused), (.off, .paused): return ["rec.start", "rec.pause"]
        case (.running, .paused): return ["rec.pause"]
        case (.paused, .running): return ["rec.resume"]
        case (.running, .off), (.paused, .off): return ["rec.stop"]
        }
    }

    struct OutboxItem: Codable, Equatable {
        var cid: String
        var kind: String
        /// Recording time in ms when it happened (pauses removed), nil when unknown (the service works it out).
        var takeMs: Int?
        var takeNo: Int
        /// The Mac's own clock, ms since 1970.
        var macAt: Int64
        /// A section event (sections.md SC2): the item it is a version of, a hand-set end, its whole state as JSON text, a removal.
        /// All nil for the `rec.*` events, so an old outbox file still decodes.
        var eid: String? = nil
        var endMs: Int? = nil
        var dataJSON: String? = nil
        var deleted: Bool? = nil
        /// A `rec.start`: the take's file name, so the service's `take_no` answer can be kept against it (live-truth D).
        var file: String? = nil
        /// A section asked for while nothing recorded (sections.md SC26): it has no take time and the service holds it as the queue. Never sent as a field.
        var queued: Bool? = nil
        /// The session the item was made in (`LiveTruthRules.Room.tag`). Nil in an old file: its folder's room.
        var room: String? = nil
    }

    /// `POST /<code>/event`.
    static func eventBody(_ item: OutboxItem) -> Data? {
        var data: [String: Any] = ["macAt": item.macAt]
        if let text = item.dataJSON, let d = text.data(using: .utf8), let extra = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            for (k, v) in extra { data[k] = v }
        }
        var o: [String: Any] = ["cid": item.cid, "kind": item.kind, "take_no": max(1, item.takeNo), "data": data]
        if let t = item.takeMs { o["take_ms"] = max(0, t) }
        if let eid = item.eid { o["eid"] = eid }
        if let e = item.endMs { o["end_ms"] = max(0, e) }
        if item.deleted == true { o["deleted"] = true }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    /// The items for a change, with fresh client ids (`makeCid` is injected so the tests are exact). Recording time is 0 at a start.
    static func items(for kinds: [String], takeMs: Int?, takeNo: Int, macAt: Int64, file: String? = nil, makeCid: () -> String) -> [OutboxItem] {
        kinds.map { OutboxItem(cid: makeCid(), kind: $0, takeMs: $0 == "rec.start" ? 0 : takeMs, takeNo: takeNo, macAt: macAt, file: $0 == "rec.start" ? file : nil) }
    }

    static func encodeOutbox(_ items: [OutboxItem]) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return items.compactMap { (try? e.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n") + (items.isEmpty ? "" : "\n")
    }

    /// A missing or half-written file is what could be read of it.
    static func decodeOutbox(_ text: String) -> [OutboxItem] {
        text.split(separator: "\n").compactMap { $0.data(using: .utf8).flatMap { try? JSONDecoder().decode(OutboxItem.self, from: $0) } }
    }

    /// An answer that settles an item, so the line moves on: stored (2xx), or refused for good. A recording event leaves only when stored or
    /// malformed (400). Anything else (a section) also leaves when the service says it never will take it (404, 409, 410, 413), so one refused
    /// edit never holds back what follows. 401 and 403 stop the line; so does a 404 for the ROOM (`not found`: the service restarted and the
    /// room is being made again).
    static func settles(status: Int, kind: String, data: Data = Data()) -> Bool {
        if (200..<300).contains(status) || status == 400 { return true }
        if kind.hasPrefix("rec.") { return false }
        if status == 404 { return !isNoRoom(data) }
        return status == 409 || status == 410 || status == 413
    }

    /// The service's words for a room it does not have.
    static func isNoRoom(_ data: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String == "not found"
    }

    /// The eid the service stored a section under: its answer to a `section.start` (`{event: {id}}`) names another one when it had already made
    /// the take's opening itself.
    static func storedEid(inAnswer data: Data) -> String? {
        let event = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["event"] as? [String: Any]
        return (event?["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The waiting items with a section's eid replaced.
    static func renaming(_ outbox: [OutboxItem], eid old: String, to new: String) -> [OutboxItem] {
        outbox.map { item in
            var item = item
            if item.eid == old { item.eid = new }
            return item
        }
    }

    /// The items of one session: its own, and those that say none (they belong to the file they were read from).
    static func belonging(_ outbox: [OutboxItem], to tag: String?) -> [OutboxItem] {
        guard let tag else { return outbox }
        return outbox.filter { $0.room == nil || $0.room == tag }
    }

    /// Items are sent oldest first and a failure stops the line (order matters for the take's clock).
    static let maxOutbox = 200
    static func appended(_ outbox: [OutboxItem], _ new: [OutboxItem]) -> [OutboxItem] { Array((outbox + new).suffix(maxOutbox)) }
}

extension LedgerRules {
    /// A section event for the outbox (sections.md SC2, SC5 to SC8). `takeMs` nil: held (the service stamps it at the next `rec.start`).
    static func sectionItem(kind: String = "section.start", eid: String, name: String, source: SectionRules.Source, slot: Int?,
                            assignee: SectionRules.Assignee? = nil, takeMs: Int?, endMs: Int? = nil, takeNo: Int, macAt: Int64,
                            deleted: Bool = false, cid: String) -> OutboxItem {
        var data: [String: Any] = ["name": SectionRules.clean(name), "source": source.rawValue]
        if let slot, (1...4).contains(slot) { data["slot"] = slot }
        if let assignee { data["assignee"] = ["email": assignee.email, "name": assignee.name] }
        let text = (try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
        return OutboxItem(cid: cid, kind: kind, takeMs: takeMs, takeNo: takeNo, macAt: macAt, eid: eid, endMs: endMs, dataJSON: text,
                          deleted: deleted ? true : nil)
    }

    /// The section a person asked for with nothing recording (SC26): no take time, so the service queues it (a newer one replaces it).
    static func queuedSectionItem(eid: String, name: String, slot: Int?, takeNo: Int, macAt: Int64, cid: String) -> OutboxItem {
        var item = sectionItem(eid: eid, name: name, source: .manual, slot: slot, takeMs: nil, takeNo: takeNo, macAt: macAt, cid: cid)
        item.queued = true
        return item
    }

    /// The newest queued section still waiting in the outbox, as the console shows it.
    static func queuedSection(in outbox: [OutboxItem]) -> SectionRules.Queued? {
        guard let item = outbox.last(where: { $0.queued == true && $0.deleted != true }), let eid = item.eid,
              let d = item.dataJSON?.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return SectionRules.Queued(eid: eid, name: SectionRules.clean(o["name"] as? String ?? ""), slot: whole(o["slot"]))
    }
}
