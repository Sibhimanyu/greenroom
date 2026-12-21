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
    /// Events waiting to reach the service, oldest first. Kept in memory even before a folder is known, written when there is one.
    private(set) var outbox: [LedgerRules.OutboxItem] = []
    /// Takes started so far in this session (mirrored starts plus the ones waiting): the next start is the next number.
    private(set) var takes = 0

    /// The session folder the files belong to. A new folder is a new session: its own files (or none) are read; anything waiting in memory moves with us.
    func use(folder new: URL?) {
        guard let new, new != folder else { return }
        folder = new
        let mirror = (try? String(contentsOf: new.appendingPathComponent(LedgerRules.mirrorFileName), encoding: .utf8)) ?? ""
        seen = LedgerRules.seenKeys(in: mirror)
        let stored = (try? String(contentsOf: new.appendingPathComponent(LedgerRules.outboxFileName), encoding: .utf8)).map(LedgerRules.decodeOutbox) ?? []
        let known = Set(outbox.map(\.cid))
        outbox += stored.filter { !known.contains($0.cid) }
        takes = LedgerRules.startCount(in: mirror) + outbox.filter { $0.kind == "rec.start" }.count
        saveOutbox()
    }

    /// Appends the rows of a `records` answer that the mirror does not have yet. Returns how many were written.
    @discardableResult
    func mirror(_ answer: Data) -> Int {
        guard let folder else { return 0 }
        let lines = LedgerRules.mirrorLines(from: answer, seen: seen)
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
        outbox = LedgerRules.appended(outbox, items)
        saveOutbox()
    }

    /// The service numbered a take: later events of this run count from it.
    func adoptTakeNo(_ n: Int) { takes = max(takes, n) }

    /// The room the outbox belongs to, kept beside it while items wait (`LiveTruthRules.roomFileName`) so a launch after a crash can still send them.
    var room: LiveTruthRules.Room?

    func settle(cid: String) {
        outbox.removeAll { $0.cid == cid }
        saveOutbox()
    }

    private func saveOutbox() {
        guard let folder else { return }
        let url = folder.appendingPathComponent(LedgerRules.outboxFileName)
        let roomURL = folder.appendingPathComponent(LiveTruthRules.roomFileName)
        if outbox.isEmpty { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: roomURL); return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let room, let d = try? JSONEncoder().encode(room) { try? d.write(to: roomURL, options: .atomic) }
        try? Data(LedgerRules.encodeOutbox(outbox).utf8).write(to: url, options: .atomic)
    }
}
