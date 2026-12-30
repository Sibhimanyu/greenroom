//
//  CrewRules.swift
//  Greenroom
//
//  The Mac's side of "crew data lives in Catalyst during a session" (docs/specs/crew-catalyst-sync.md K2 to K4, K7). The service
//  numbers every crew record (a note or a private message) with a `seq` and keeps it; the Mac pulls `records?after=<seq>` and keeps
//  what it pulled in the session folder (`crew.json`). Everything that DECIDES something lives here, Foundation only, so the
//  tests compile this file as it is:
//
//   - decoding a `records` answer (a record is the full latest form of a note or message, so the reader only upserts by `id`);
//   - `merge`: upsert by id, `lastSeq` only grows;
//   - `crew.json`: `{lastSeq, notes, messages}`, tolerant of a file that is missing, empty or half-written;
//   - when to pull again at End session (until empty, at most 10 s);
//   - turning crew notes into lines of `notes.jsonl` (author kept as a field, no take needed);
//   - reading an OLD note ("Ravi (co-host): text") as author and words.
//
import Foundation

enum CrewRules {

    // MARK: Timing

    /// The safety net: pull this often even when no `record` event came (a missed event costs at most this).
    static let safetyPullInterval: TimeInterval = 5
    /// End session pulls until a pull comes back empty, but never longer than this.
    static let endPullLimit: TimeInterval = 10
    /// A pull that keeps returning full answers is cut after this many rounds (the service pages its answers).
    static let maxRoundsPerPull = 20

    /// After a pull at End session: ask again? Yes while it brought something and there is time left.
    static func endPullContinues(lastCount: Int, elapsed: TimeInterval) -> Bool {
        lastCount > 0 && elapsed < endPullLimit
    }

    /// A pull inside one run goes round again only while the answer had records in it.
    static func pullContinues(lastCount: Int, rounds: Int) -> Bool { lastCount > 0 && rounds < maxRoundsPerPull }

    // MARK: The records

    struct Who: Codable, Equatable, Hashable {
        var id: String
        var name: String
        /// `host`, `operator` or `moderator`.
        var role: String
    }

    struct Note: Codable, Equatable {
        var seq: Int
        var id: String
        var by: Who
        var text: String
        /// Ms since 1970, the service's clock.
        var at: Int64
        /// Seconds into the take, or nil when no take was rolling.
        var take: Double?
        var editedAt: Int64?
        /// A tombstone: the note was deleted (a restore is a later record with `deleted: false`).
        var deleted: Bool
        /// `{ "<reaction>": [{id, name}] }`; nil when nobody reacted or the service sent none (an older one).
        var reactions: [String: [NoteReactor]]? = nil
        /// The service's take number for the note and the ms into that take (live-truth D); nil from an older service.
        var takeNo: Int? = nil
        var takeMs: Int? = nil
    }

    struct Message: Codable, Equatable {
        var seq: Int
        var id: String
        var from: Who
        /// A crew id or `"host"`.
        var to: String
        var text: String
        var at: Int64
        /// A picture or video that goes with it (Greenroom Rooms).
        var file: FileRef? = nil
        /// Greenroom Rooms: the host\u{2019}s line also went by the call\u{2019}s private chat.
        var inZoom: Bool? = nil
    }

    /// A file on the service, named by its id only.
    struct FileRef: Codable, Equatable {
        var id: String
        var kind: String
        /// "present:<seat>": it is for that presenter\u{2019}s team chat.
        var presenter: String? = nil
    }

    enum Record: Equatable {
        case note(Note)
        case message(Message)

        var seq: Int {
            switch self {
            case .note(let n): return n.seq
            case .message(let m): return m.seq
            }
        }
    }

    /// What `crew.json` holds (K4.4).
    struct File: Codable, Equatable {
        var lastSeq = 0
        var notes: [Note] = []
        var messages: [Message] = []
    }

    // MARK: Decoding

    /// A whole number from JSON. The service sends a `seq` (a ROWID, about 5.3e16: past 2^53) as a DECIMAL STRING, which parses straight to Int64
    /// with no Double in between; a JSON number is taken too (an old answer), only when it is an integer.
    private static func whole(_ any: Any?) -> Int? {
        if let s = any as? String { return s.isEmpty || s.count > 19 || !s.allSatisfy({ $0 >= "0" && $0 <= "9" }) ? nil : Int(s) }
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue == Double(n.int64Value) ? Int(exactly: n.int64Value) : nil
    }
    private static func big(_ any: Any?) -> Int64? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.int64Value
    }
    private static func who(_ any: Any?) -> Who? {
        guard let o = any as? [String: Any], let id = o["id"] as? String, !id.isEmpty else { return nil }
        let name = (o["name"] as? String) ?? ""
        return Who(id: id, name: name.isEmpty ? "Someone" : name, role: (o["role"] as? String) ?? "moderator")
    }

    /// `{ "+1": [{id, name}] }`: tolerant (missing, wrong shapes and empty lists are dropped); nil when nothing is left.
    static func decodeReactions(_ any: Any?) -> [String: [NoteReactor]]? {
        guard let o = any as? [String: Any] else { return nil }
        var out: [String: [NoteReactor]] = [:]
        for (key, value) in o {
            let people = ((value as? [Any]) ?? []).compactMap { item -> NoteReactor? in
                guard let p = item as? [String: Any], let id = p["id"] as? String, !id.isEmpty else { return nil }
                let name = (p["name"] as? String) ?? ""
                return NoteReactor(id: id, name: name.isEmpty ? "Someone" : name)
            }
            if !people.isEmpty { out[key] = people }
        }
        return out.isEmpty ? nil : out
    }

    /// One record object, or nil when it is not a note or message this Mac can read.
    static func decodeRecord(_ o: [String: Any]) -> Record? {
        guard let kind = o["kind"] as? String, let seq = whole(o["seq"]), let id = o["id"] as? String, !id.isEmpty,
              let text = o["text"] as? String else { return nil }
        let at = big(o["at"]) ?? 0
        switch kind {
        case "note":
            guard let by = who(o["by"]) else { return nil }
            return .note(Note(seq: seq, id: id, by: by, text: text, at: at, take: (o["take"] as? NSNumber)?.doubleValue,
                              editedAt: big(o["editedAt"]), deleted: (o["deleted"] as? Bool) ?? false,
                              reactions: decodeReactions(o["reactions"]),
                              takeNo: whole(o["take_no"] ?? o["takeNo"]), takeMs: whole(o["take_ms"] ?? o["takeMs"])))
        case "message":
            guard let from = who(o["from"]), let to = o["to"] as? String, !to.isEmpty else { return nil }
            let file = (o["file"] as? [String: Any]).flatMap { f -> FileRef? in
                guard let id = f["id"] as? String, id.count == 32, id.allSatisfy(\.isHexDigit), let kind = f["kind"] as? String else { return nil }
                return FileRef(id: id, kind: kind, presenter: f["presenter"] as? String)
            }
            return .message(Message(seq: seq, id: id, from: from, to: to, text: text, at: at, file: file,
                                    inZoom: (o["inZoom"] as? Bool) == true ? true : nil))
        default: return nil
        }
    }

    /// `GET /<code>/records?after=`: `{records, last}`. Unreadable records are skipped, not fatal. Nil: not JSON.
    static func decodeRecords(_ data: Data) -> (records: [Record], last: Int)? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let records = ((o["records"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(decodeRecord) }
        return (records, max(whole(o["last"]) ?? 0, records.map(\.seq).max() ?? 0))
    }

    /// The answer to `POST /note` (and `/message`): `{record}`.
    static func decodeRecordAnswer(_ data: Data) -> Record? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { $0["record"] as? [String: Any] }.flatMap(decodeRecord)
    }

    // MARK: Merging

    /// Upserts by id: a newer form of a record (a larger or equal `seq`) replaces the old one in place; a new one is added at the
    /// end. `lastSeq` is the largest of what the file had, what the records carry and `last` from the answer. It only grows.
    static func merge(_ file: File, records: [Record], last: Int? = nil) -> File {
        var out = file
        for record in records {
            switch record {
            case .note(let n):
                if let i = out.notes.firstIndex(where: { $0.id == n.id }) {
                    if n.seq >= out.notes[i].seq { out.notes[i] = n }
                } else { out.notes.append(n) }
            case .message(let m):
                if let i = out.messages.firstIndex(where: { $0.id == m.id }) {
                    if m.seq >= out.messages[i].seq { out.messages[i] = m }
                } else { out.messages.append(m) }
            }
        }
        out.lastSeq = max(file.lastSeq, last ?? 0, records.map(\.seq).max() ?? 0)
        return out
    }

    // MARK: crew.json

    static let fileName = "crew.json"

    static func encode(_ file: File) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try? e.encode(file)
    }

    /// A missing, empty or damaged file is an empty one (the Mac then pulls everything again, which is safe: upserts).
    static func decode(_ data: Data?) -> File {
        guard let data, !data.isEmpty, let file = try? JSONDecoder().decode(File.self, from: data) else { return File() }
        return file
    }

    // MARK: Calls

    static func recordsQuery(after: Int) -> [(String, String)] { [("after", String(max(0, after)))] }

    /// The cursor travels as a decimal string (a ROWID is past 2^53).
    static func doneBody(seq: Int) -> Data? { try? JSONSerialization.data(withJSONObject: ["seq": String(max(0, seq))]) }

    /// A note written by the host at this Mac. `cid` makes a retry the same note (K2.3). `take` (seconds) is the moment the host
    /// started typing; the service may stamp its own.
    static func noteBody(cid: String, text: String, take: Double?) -> Data? {
        var o: [String: Any] = ["cid": cid, "text": String(text.prefix(2000))]
        if let take { o["take"] = take }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    /// New words for a note (`POST /note/<id>`), or its removal with nil. No `base`: the host's words win.
    static func noteChangeBody(cid: String, text: String?) -> Data? {
        let o: [String: Any] = text.map { ["cid": cid, "text": String($0.prefix(2000))] } ?? ["cid": cid, "deleted": true]
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    /// The host reacting to a note, or taking the reaction back (`POST /note/<id>/react`).
    static func reactBody(cid: String, reaction: String, on: Bool) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["cid": cid, "reaction": reaction, "on": on], options: [.sortedKeys])
    }

    /// The id the host's own messages are written under (`from.id`) and the `to` of a message for the host.
    static let hostId = "host"

    /// A private message from the host at this Mac to a crew member (K3). `cid` makes a retry the same message (K2.3).
    /// Up to 1000 characters (K2.4).
    static func messageBody(cid: String, to: String, text: String, inZoom: Bool = false) -> Data? {
        var o: [String: Any] = ["cid": cid, "to": to, "text": String(text.prefix(1000))]
        if inZoom { o["inZoom"] = true }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    // MARK: Notes in the session folder (K7.1)

    /// Where a crew note sits in `notes.jsonl`: its take time when it has one, else measured from the session's start
    /// (`timedFrom: "session"`), so a note made with no recording still carries an honest time.
    static func noteTiming(take: Double?, at: Int64, sessionStartMs: Int64?, takeMs: Int? = nil) -> (atMs: Int, timedFrom: String?) {
        if let takeMs { return (max(0, takeMs), nil) }
        if let take { return (max(0, Int((take * 1000).rounded())), nil) }
        guard let start = sessionStartMs else { return (0, ScreenroomNote.timedFromSession) }
        return (max(0, Int(at - start)), ScreenroomNote.timedFromSession)
    }

    static func author(_ w: Who) -> NoteAuthor { NoteAuthor(id: w.id, name: w.name, role: w.role) }

    /// The crew notes folded into the lines already in `notes.jsonl`: a note the file has (by `crewId`) is replaced, a new one is
    /// added, a deleted one is removed. Nil when nothing changed (so the file is not rewritten for nothing).
    static func syncNotes(_ crew: [Note], into existing: [ScreenroomNote], sessionStartMs: Int64?) -> [ScreenroomNote]? {
        var notes = existing
        var changed = false
        for c in crew {
            let index = notes.firstIndex { $0.crewId == c.id }
            if c.deleted {
                if let index { notes.remove(at: index); changed = true }
                continue
            }
            let timing = noteTiming(take: c.take, at: c.at, sessionStartMs: sessionStartMs, takeMs: c.takeMs)
            var line = index.map { notes[$0] } ?? ScreenroomNote(atMs: timing.atMs, text: c.text, markedAt: Date(timeIntervalSince1970: Double(c.at) / 1000))
            line.atMs = timing.atMs
            line.timedFrom = timing.timedFrom
            line.text = c.text
            line.by = author(c.by)
            line.crewId = c.id
            line.takeNo = c.takeNo
            line.reactions = c.reactions
            if let index {
                if notes[index] != line { notes[index] = line; changed = true }
            } else { notes.append(line); changed = true }
        }
        return changed ? notes : nil
    }

    // MARK: Old notes

    /// A note written before notes had an author field carries it in the words: "Ravi (co-host): hello".
    static func legacyAuthor(in text: String) -> (name: String, text: String)? {
        let marker = " (co-host): "
        guard let r = text.range(of: marker), r.lowerBound > text.startIndex else { return nil }
        let name = String(text[..<r.lowerBound])
        guard !name.contains("\n"), name.count <= 80 else { return nil }
        return (name, String(text[r.upperBound...]))
    }
}

extension ScreenroomNote {
    /// Who wrote it and the words alone: the `by` field, or an old note's "Name (co-host): " prefix; nil for the host's own.
    var authorAndWords: (name: String, text: String)? {
        if let by { return (by.name, text) }
        return CrewRules.legacyAuthor(in: text)
    }
}
