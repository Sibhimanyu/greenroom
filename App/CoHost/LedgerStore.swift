//
//  LedgerStore.swift
//  Greenroom
//
//  The Mac's ledger files in the session folder (docs/specs/session-ledger.md L2, L3): `ledger.jsonl`, the MIRROR of what the service holds
//  (pulled by `seq`, appended, never edited here), and `ledger.outbox.jsonl`, the events the Mac makes (rec.start / pause / resume / stop)
//  until the service has stored them. The decisions are `LedgerRules` (tested); this is the disk.
//
import Foundation

@MainActor
final class LedgerStore {
    private(set) var folder: URL?
    private var seen = Set<String>()
    /// Greenroom Rooms: a room has a folder per recording, and what is not sent at the next one still goes now.
    var rooms = RoomsSurface.isOn
    /// Rooms only: the earlier recording whose own file holds a waiting event, by `cid`.
    private var earlier: [String: URL] = [:]

    /// The recording an event belongs to.
    func folder(of item: LedgerRules.OutboxItem) -> URL? { earlier[item.cid] ?? folder }
    /// Events waiting to reach the service, oldest first. Kept in memory even before a folder is known, written when there is one.
    private(set) var outbox: [LedgerRules.OutboxItem] = []
    /// Takes started so far in this session (mirrored starts plus the ones waiting): the next start is the next number.
    private(set) var takes = 0

    /// The session folder the files belong to. A new folder is a new session: what waits for the old one stays in that folder's own file (the
    /// launch recovery sends it) and memory starts clean. Items made before any folder was known go to the first one, if they are this room's.
    func use(folder new: URL?) {
        guard let new, new != folder else { return }
        if let old = folder {
            if rooms { for item in outbox where earlier[item.cid] == nil { earlier[item.cid] = old } } else { outbox = [] }
        }
        folder = new
        let mirror = (try? String(contentsOf: new.appendingPathComponent(LedgerRules.mirrorFileName), encoding: .utf8)) ?? ""
        seen = LedgerRules.seenKeys(in: mirror)
        var stored = (try? String(contentsOf: new.appendingPathComponent(LedgerRules.outboxFileName), encoding: .utf8)).map(LedgerRules.decodeOutbox) ?? []
        // A line that says no room (an older build's) is the room named beside the file.
        let beside = (try? Data(contentsOf: new.appendingPathComponent(LiveTruthRules.roomFileName))).flatMap { try? JSONDecoder().decode(LiveTruthRules.Room.self, from: $0) }
        for k in stored.indices where stored[k].room == nil { stored[k].room = beside?.tag }
        let known = Set(outbox.map(\.cid))
        outbox = LedgerRules.belonging(outbox + stored.filter { !known.contains($0.cid) }, to: room?.tag)
        let counted = LedgerRules.startCount(in: mirror) + outbox.filter { $0.kind == "rec.start" }.count
        takes = rooms ? max(takes, counted) : counted
        // Nothing of this room to write: another room's file in this folder is left as it is.
        if !outbox.isEmpty { saveOutbox() }
    }

    /// The room is this one from now on. Another session's queue and folder are put down (its file stays); a new code of the same session is not another.
    func enter(_ new: LiveTruthRules.Room) {
        if let old = room, old.tag != new.tag { leave() }
        room = new
        outbox = LedgerRules.belonging(outbox, to: new.tag)
    }

    /// The room is over: memory starts clean. What had no folder yet stays, marked with its room.
    func leave() {
        if folder != nil { outbox = [] }
        folder = nil; seen = []; takes = 0; room = nil; earlier = [:]
    }

    /// Appends the rows of a `records` answer that the mirror does not have yet. Returns how many were written.
    @discardableResult
    func mirror(_ answer: Data) -> Int {
        guard let folder else { return 0 }
        let lines = LedgerRules.mirrorLines(from: answer, seen: seen, messages: !rooms)
        guard !lines.isEmpty else { return 0 }
        let url = folder.appendingPathComponent(LedgerRules.mirrorFileName)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = lines.map(\.json).joined(separator: "\n") + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: url, options: .atomic)
        }
        for l in lines { seen.insert(l.key) }
        return lines.count
    }

    /// The mirror's text (the sections' decisions read it).
    func mirrorText() -> String {
        guard let folder else { return "" }
        return (try? String(contentsOf: folder.appendingPathComponent(LedgerRules.mirrorFileName), encoding: .utf8)) ?? ""
    }

    func enqueue(_ items: [LedgerRules.OutboxItem]) {
        takes += items.filter { $0.kind == "rec.start" }.count
        let tag = room?.tag
        outbox = LedgerRules.appended(outbox, items.map { item in var item = item; item.room = item.room ?? tag; return item })
        saveOutbox()
    }

    /// The service numbered a take: later events of this run count from it.
    func adoptTakeNo(_ n: Int) { takes = max(takes, n) }

    /// The room the outbox belongs to (`enter`), kept beside it while items wait (`LiveTruthRules.roomFileName`) so a launch after a crash can still send them.
    private(set) var room: LiveTruthRules.Room?

    /// The service stored a section under another eid: what waits for it names that one now.
    func renaming(eid old: String, to new: String) {
        guard outbox.contains(where: { $0.eid == old }) else { return }
        outbox = LedgerRules.renaming(outbox, eid: old, to: new)
        saveOutbox()
    }

    func settle(cid: String) {
        outbox.removeAll { $0.cid == cid }
        saveOutbox()
    }

    private func saveOutbox() {
        guard let folder else { return }
        // An earlier recording's file is kept up to date too; a recording deleted since is not made again.
        for past in Set(earlier.values) where past != folder && FileManager.default.fileExists(atPath: past.path) {
            write(outbox.filter { earlier[$0.cid] == past }, to: past)
        }
        write(outbox.filter { (earlier[$0.cid] ?? folder) == folder }, to: folder)
        earlier = earlier.filter { cid, _ in outbox.contains { $0.cid == cid } }
    }

    private func write(_ items: [LedgerRules.OutboxItem], to folder: URL) {
        let url = folder.appendingPathComponent(LedgerRules.outboxFileName)
        let roomURL = folder.appendingPathComponent(LiveTruthRules.roomFileName)
        if items.isEmpty { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: roomURL); return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let room, let d = try? JSONEncoder().encode(room) { try? d.write(to: roomURL, options: .atomic) }
        try? Data(LedgerRules.encodeOutbox(items).utf8).write(to: url, options: .atomic)
    }
}
