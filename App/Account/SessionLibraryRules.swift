//
//  SessionLibraryRules.swift
//  Greenroom
//
//  Phase A of one-truth (docs/specs/session-ledger.md L12, accounts.md A10): every session, in every mode, is a row in the account from the
//  moment it starts. The pure parts of that: the link a folder keeps to its row, the bodies of the calls, the events the Mac sends (public Zoom
//  chat, Zoom reactions counted per second, clips), the queue of sessions that could not be added yet and the sheet that adds them, and the
//  join of library rows to folders by that link. Foundation only; the tests compile this file as it is. The network and the disk are in
//  `SessionLibrary` and `LibraryClient`.
//
import Foundation

/// `library` in a folder's session.json: the row this folder is, its key (the Mac's folder key, `l:<key>` on the service), and the revision last seen.
struct LibraryLink: Codable, Equatable {
    var id: String
    var key: String
    var rev: Int?
}

enum SessionLibraryRules {

    // MARK: Modes

    /// The three ways a session starts (`LibSession.mode`). The Home tabs: Meeting, Stage, Record.
    enum Mode: String, CaseIterable, Equatable {
        case meeting, stage, record

        /// The word on a card and on the web.
        var label: String {
            switch self {
            case .meeting: return "Meeting"
            case .stage: return "Stage"
            case .record: return "Recording"
            }
        }

        /// From what a folder says about itself: `mode` ("meeting" | "record" | "stage"), else `kind`, else a meeting.
        static func of(mode: String?, kind: String?) -> Mode {
            if let mode, let m = Mode(rawValue: mode) { return m }
            switch kind {
            case "stage", "screen": return .stage
            case "recording": return .record
            default: return .meeting
            }
        }

        /// The service's `mode` of a library row; nil when it says none we know.
        static func ofRow(_ raw: String?) -> Mode? { raw.flatMap { Mode(rawValue: $0) } }
    }

    // MARK: Making and ending the row (roomless: Meeting and Record)

    /// `POST /api/library/sessions` with no code: the row of a session that has no room, made at its start. Idempotent by `key` on the service.
    /// `session` names the scheduled session that started (S14); `zoomMeetingId` is the Zoom meeting it runs in (S17). An
    /// unscheduled start sends neither.
    static func startBody(key: String, title: String, started: Date, mode: Mode, session: String? = nil, zoomMeetingId: String? = nil) -> Data? {
        body(["key": key, "title": String(title.prefix(80)), "started": ms(started), "mode": mode.rawValue], session: session, zoomMeetingId: zoomMeetingId)
    }

    /// The same call with the end, when the session ends.
    /// `roomRecording`: the folder holds a room\u{2019}s recording. Left out of every other save.
    static func endBody(key: String, title: String, started: Date, ended: Date, mode: Mode, session: String? = nil, zoomMeetingId: String? = nil, roomRecording: Bool = false) -> Data? {
        var o: [String: Any] = ["key": key, "title": String(title.prefix(80)), "started": ms(started), "ended": ms(max(ended, started.addingTimeInterval(0.001))), "mode": mode.rawValue]
        if roomRecording { o["roomRecording"] = true }
        return body(o, session: session, zoomMeetingId: zoomMeetingId)
    }

    private static func body(_ base: [String: Any], session: String?, zoomMeetingId: String?) -> Data? {
        var o = base
        if let session, !session.isEmpty { o["session"] = session }
        if let zoomMeetingId, !zoomMeetingId.isEmpty { o["zoomMeetingId"] = zoomMeetingId }
        return try? JSONSerialization.data(withJSONObject: o)
    }

    static func ms(_ d: Date) -> Int { Int(d.timeIntervalSince1970 * 1000) }

    /// `{id, open}` of a save's answer; nil when it carries no row id.
    static func decodeSaved(_ data: Data) -> (id: String, open: Bool)? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = o["id"] as? String, !id.isEmpty else { return nil }
        return (id, o["open"] as? Bool ?? false)
    }

    // MARK: Events (session-ledger.md L12)

    /// One event waiting to reach the service, as the outbox file keeps it (one JSON line each, oldest first). `at` is this Mac's clock when it
    /// happened; `takeNo` and `takeMs` only while a recording ran (a chat line before the first take has neither).
    struct Item: Codable, Equatable {
        var cid: String
        /// `chat`, `zreaction` or `clip`.
        var kind: String
        var at: Int64
        var takeNo: Int?
        var takeMs: Int?
        var endMs: Int?
        /// The kind's own fields as JSON text (`{from, text}`, `{emoji, sec, n}`, `{id, at}`).
        var dataJSON: String
        /// The account that queued it (AM3). Nil: from before stamps.
        var owner: String? = nil
    }

    static func stamped(_ items: [Item], owner: String) -> [Item] {
        items.map { var i = $0; if i.owner == nil { i.owner = owner }; return i }
    }

    static func next(_ items: [Item], account: String?) -> Item? {
        items.first { AccountRules.mayRun(owner: $0.owner, current: account) }
    }

    /// The most the outbox keeps (a long meeting's chat); the oldest go first.
    static let maxOutbox = 2000

    static func appended(_ outbox: [Item], _ new: [Item]) -> [Item] { Array((outbox + new).suffix(maxOutbox)) }

    private static func json(_ o: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Public Zoom chat only: a private message is never made into an item (it stays on this Mac).
    static func chatItem(cid: String, from: String, text: String, at: Date, take: (no: Int, ms: Int)?, isPrivate: Bool) -> Item? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !words.isEmpty else { return nil }
        return Item(cid: cid, kind: "chat", at: Int64(ms(at)), takeNo: take?.no, takeMs: take?.ms, endMs: nil,
                    dataJSON: json(["from": String(from.prefix(80)), "text": String(words.prefix(2000))]))
    }

    static func clipItem(cid: String, clipID: String, markedAt: Date, takeNo: Int, startMs: Int, endMs: Int) -> Item? {
        guard endMs > startMs, takeNo >= 1 else { return nil }
        return Item(cid: cid, kind: "clip", at: Int64(ms(markedAt)), takeNo: takeNo, takeMs: max(0, startMs), endMs: endMs,
                    dataJSON: json(["id": clipID, "at": ms(markedAt)]))
    }

    /// `POST /api/library/sessions/<id>/event`.
    static func eventBody(_ item: Item) -> Data? {
        var o: [String: Any] = ["cid": item.cid, "kind": item.kind, "at": item.at]
        if let n = item.takeNo { o["take_no"] = max(1, n) }
        if let t = item.takeMs { o["take_ms"] = max(0, t) }
        if let e = item.endMs { o["end_ms"] = max(0, e) }
        if let d = item.dataJSON.data(using: .utf8), let data = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { o["data"] = data }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    /// An answer that finishes an item: stored, already stored, or refused for good (it would never go through).
    static func settles(status: Int) -> Bool { [200, 201, 400, 403, 404, 429].contains(status) }

    /// Zoom reactions are counted, not stored per tap: one item per second per emoji carrying the count so far, each send a newer version of it
    /// on the service. `add` returns the item for this tap (a new cid each time, so a retry of the SAME send never doubles it).
    struct ReactionCounter {
        private var counts: [String: Int] = [:]
        private var order: [String] = []
        private let keep = 120

        mutating func add(emoji: String, at: Date, take: (no: Int, ms: Int)?, cid: String) -> Item? {
            let glyph = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !glyph.isEmpty, glyph.count <= 8 else { return nil }
            let sec = Int(at.timeIntervalSince1970)
            let key = "\(sec)|\(glyph)"
            if counts[key] == nil { order.append(key); if order.count > keep { counts[order.removeFirst()] = nil } }
            let n = (counts[key] ?? 0) + 1
            counts[key] = n
            return Item(cid: cid, kind: "zreaction", at: Int64(sec * 1000), takeNo: take?.no, takeMs: take?.ms, endMs: nil,
                        dataJSON: json(["emoji": glyph, "sec": sec, "n": n]))
        }
    }

    static func encodeOutbox(_ items: [Item]) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return items.compactMap { (try? e.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n") + (items.isEmpty ? "" : "\n")
    }

    /// A missing or half-written file is what could be read of it.
    static func decodeOutbox(_ text: String) -> [Item] {
        text.split(separator: "\n").compactMap { $0.data(using: .utf8).flatMap { try? JSONDecoder().decode(Item.self, from: $0) } }
    }

    // MARK: The session-level files (what happened outside any recording)

    /// A line of the session folder's own `chat.jsonl` / `reactions.jsonl`.
    struct OutsideLine: Codable, Equatable {
        var at: Int64
        var from: String
        var text: String
    }

    static func outsideChatLine(from: String, text: String, at: Date, isPrivate: Bool) -> Data? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !words.isEmpty else { return nil }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try? e.encode(OutsideLine(at: Int64(ms(at)), from: from, text: words))
    }

    static func outsideReactionLine(emoji: String, from: String, at: Date) -> Data? {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try? e.encode(OutsideLine(at: Int64(ms(at)), from: from, text: emoji))
    }

    // MARK: Sessions waiting to be added (signed out, or the call failed)

    /// A session this Mac made that the account does not have yet. The queue file keeps these across launches.
    struct Pending: Codable, Equatable, Identifiable {
        var path: String
        var key: String
        var title: String
        var started: Date
        var ended: Date?
        var mode: String
        var id: String { path }
        /// Kept so a session added later still lands on its scheduled row (nil for an unscheduled one).
        var session: String? = nil
        var zoomMeetingId: String? = nil
        /// Who was signed in when it was made; nil when nobody was (offered to whoever signs in).
        var owner: String? = nil
    }

    /// The waiting sessions this account may be asked about.
    static func offered(_ queue: [Pending], account: String?) -> [Pending] {
        guard let account else { return [] }
        return queue.filter { $0.owner == nil || $0.owner == account }
    }

    static func queueAdding(_ queue: [Pending], _ p: Pending) -> [Pending] {
        var q = queue.filter { $0.path != p.path }
        q.append(p)
        return q
    }

    static func queueRemoving(_ queue: [Pending], paths: Set<String>) -> [Pending] { queue.filter { !paths.contains($0.path) } }

    /// The sheet's words, as the owner chose them.
    static func sheetTitle(count: Int) -> String { "Add \(count) session\(count == 1 ? "" : "s") from this Mac to your account" }
    static let sheetBody = "They are on this Mac only for now. Add them to see them on the web and on your other Macs. Any you leave unticked stay only on this Mac, and you will not be asked again."

    /// What the sheet's answer does: the ticked ones are added, the unticked are marked local-only (never asked again).
    static func partition(_ queue: [Pending], ticked: Set<String>) -> (add: [Pending], localOnly: [Pending]) {
        (queue.filter { ticked.contains($0.id) }, queue.filter { !ticked.contains($0.id) })
    }

    /// The sheet is offered when someone is signed in and at least one session waits.
    static func offersSheet(signedIn: Bool, queue: [Pending]) -> Bool { signedIn && !queue.isEmpty }

    // MARK: Folders and rows

    /// The library row a folder is, by the id its session.json stores; nil when the folder has none (the older matching then applies).
    static func row(for link: LibraryLink?, in rows: [AccountRules.Row]) -> AccountRules.Row? {
        guard let link, !link.id.isEmpty else { return nil }
        return rows.first { $0.id == link.id }
    }

    /// The grid's cache of the account's rows (so the grid still works offline), as JSON text.
    struct CachedRow: Codable, Equatable {
        var id: String, title: String, started: Double, ended: Double?, ownerName: String, mine: Bool, youtubeID: String
        var hasPackage: Bool, canEdit: Bool, sharedCount: Int, isOpen: Bool, endedUnexpectedly: Bool, localKey: String, mode: String?
        var cloudKey: String?, cloudReady: Bool?, cloudLength: Double?, cloudVersions: Int?
        var rev: Int?, trashed: Double?, purgeAt: Double?
        var cloudGone: Bool? = nil, youtubeGone: Bool? = nil
    }

    static func cache(_ rows: [AccountRules.Row]) -> Data? {
        let list = rows.map { r in
            CachedRow(id: r.id, title: r.title, started: r.started.timeIntervalSince1970, ended: r.ended?.timeIntervalSince1970, ownerName: r.ownerName,
                      mine: r.mine, youtubeID: r.youtubeID, hasPackage: r.hasPackage, canEdit: r.canEdit, sharedCount: r.sharedCount, isOpen: r.isOpen,
                      endedUnexpectedly: r.endedUnexpectedly, localKey: r.localKey, mode: r.mode?.rawValue, cloudKey: r.cloud?.key, cloudReady: r.cloud?.ready,
                      cloudLength: r.cloud?.lengthSeconds, cloudVersions: r.cloud?.versions,
                      rev: r.rev, trashed: r.trashed?.timeIntervalSince1970, purgeAt: r.purgeAt?.timeIntervalSince1970,
                      cloudGone: r.cloud?.gone == true ? true : nil, youtubeGone: r.youtubeGone ? true : nil)
        }
        return try? JSONEncoder().encode(list)
    }

    static func restore(_ data: Data) -> [AccountRules.Row] {
        guard let list = try? JSONDecoder().decode([CachedRow].self, from: data) else { return [] }
        return list.map { c in
            var r = AccountRules.Row(id: c.id, title: c.title, started: Date(timeIntervalSince1970: c.started), ownerName: c.ownerName, mine: c.mine,
                                     youtubeID: c.youtubeID, hasPackage: c.hasPackage, canEdit: c.canEdit, cloud: nil, sharedCount: c.sharedCount, edit: nil,
                                     ended: c.ended.map { Date(timeIntervalSince1970: $0) }, isOpen: c.isOpen, endedUnexpectedly: c.endedUnexpectedly, localKey: c.localKey)
            r.mode = c.mode.flatMap { Mode(rawValue: $0) }
            r.rev = c.rev ?? 0
            r.youtubeGone = c.youtubeGone ?? false
            r.trashed = c.trashed.map { Date(timeIntervalSince1970: $0) }
            r.purgeAt = c.purgeAt.map { Date(timeIntervalSince1970: $0) }
            if let key = c.cloudKey {
                r.cloud = CloudInfo(key: key, folderID: "", ready: c.cloudReady ?? false, size: 0, lengthSeconds: c.cloudLength, updated: nil, versions: c.cloudVersions ?? 0)
                r.cloud?.gone = c.cloudGone ?? false
            }
            return r
        }
    }

    // MARK: Rows this Mac left open (live-truth.md LT25)

    /// A folder on this Mac: its row link, and the end of its last take when a media file says so.
    struct FolderFacts: Equatable { var path: String; var linkID: String?; var lastTakeEnd: Date? }
    struct Orphan: Equatable { var id: String; var ended: Date? }
    /// A take's file is only believed as a lost session's end within this long of its start: a video made in the folder later is not the session.
    static let lostRepairSpan: TimeInterval = 12 * 3600

    /// The rows to close at launch and at sign-in: mine, still open in the account (live or "not ended"), tied to a folder on this Mac, and not the session
    /// running now (`runningPaths`; nothing else is "running" at launch). The end is the folder's last take end when known; never before the row's start.
    static func orphans(rows: [AccountRules.Row], folders: [FolderFacts], runningPaths: Set<String>, sessionRunning: Bool) -> [Orphan] {
        guard !sessionRunning else { return [] }
        var out: [Orphan] = []
        for row in rows where row.mine {
            guard let f = folders.first(where: { $0.linkID == row.id }), !runningPaths.contains(f.path) else { continue }
            if row.ended == nil && !row.endedUnexpectedly && (row.isOpen || row.notEnded) {
                out.append(Orphan(id: row.id, ended: f.lastTakeEnd.map { max($0, row.started) }))
            } else if row.endedUnexpectedly, let closed = row.ended, let real = f.lastTakeEnd,
                      real.timeIntervalSince(closed) > 1, real.timeIntervalSince(row.started) <= lostRepairSpan {
                // AM6: the server closed it as lost, at the last thing it heard. This Mac kept recording longer: the real end is sent.
                out.append(Orphan(id: row.id, ended: real))
            }
        }
        return out
    }

    /// `POST /api/library/sessions/<id>/close` body: `ended` in ms when known.
    static func closeBody(ended: Date?) -> Data {
        let o: [String: Any] = ended.map { ["ended": ms($0)] } ?? [:]
        return (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8)
    }
}
