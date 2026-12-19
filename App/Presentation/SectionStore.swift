//
//  SectionStore.swift
//  Greenroom
//
//  The sections of a session on this Mac's disk (docs/specs/sections.md SC2, SC10). Foundation only (the test target compiles it).
//  Two files in the session folder: `ledger.jsonl`, the mirror of what the service holds (`LedgerStore`, written during a Stage session) and
//  `sections.edits.json`, the changes made in the editor on this Mac. The edits are kept, each marked sent or not, and folded over the mirror:
//  the mirror only grows while a Stage session is live, so an edit already sent still has to show after the editor is reopened.
//
import Foundation

enum SectionStore {
    static let editsFileName = "sections.edits.json"

    struct Entry: Codable, Equatable {
        var edit: SectionRules.Edit
        /// The service has it. An unsent one is tried again on the next refresh.
        var sent: Bool
    }

    static func loadEntries(folder: URL) -> [Entry] {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent(editsFileName)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: d)) ?? []
    }

    static func save(_ entries: [Entry], folder: URL) {
        let url = folder.appendingPathComponent(editsFileName)
        if entries.isEmpty { try? FileManager.default.removeItem(at: url); return }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        if let d = try? e.encode(Array(entries.suffix(500))) { try? d.write(to: url, options: .atomic) }
    }

    static func ledgerText(folder: URL) -> String {
        (try? String(contentsOf: folder.appendingPathComponent(LedgerRules.mirrorFileName), encoding: .utf8)) ?? ""
    }

    /// The sections now: the mirror's, with this Mac's edits folded over them. `recordingLengthMs` ends a take that has no `rec.stop`.
    static func sections(folder: URL, recordingLengthMs: Int? = nil, entries: [Entry]? = nil) -> [SectionRules.Section] {
        let decoded = SectionRules.decode(ledgerText: ledgerText(folder: folder))
        let base = SectionRules.resolve(decoded, recordingLengthMs: recordingLengthMs)
        let edits = (entries ?? loadEntries(folder: folder)).map(\.edit)
        guard !edits.isEmpty else { return base }
        var ends: [Int: Int] = [:]
        for t in decoded.takeEnds { ends[t.takeNo] = max(ends[t.takeNo] ?? 0, t.endMs) }
        return SectionRules.applying(edits, to: base) { ends[$0] ?? recordingLengthMs }
    }
}
