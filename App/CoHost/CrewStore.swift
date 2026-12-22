//
//  CrewStore.swift
//  Greenroom
//
//  What the Mac has pulled of the crew's records (docs/specs/crew-catalyst-sync.md K4.4, K7): `crew.json` in the session folder
//  (`{lastSeq, notes, messages}`, written after each pull, so a restart resumes) and the crew's notes folded into `notes.jsonl`
//  with their author as a field. The decisions are `CrewRules` (tested); this is the disk and `SessionNotes`.
//
import Foundation

@MainActor
final class CrewStore {
    /// Posted after `crew.json` is written (the Stage console's messages panel reloads on it).
    static let didChange = Notification.Name("greenroom.crew.didChange")

    private(set) var file = CrewRules.File()
    private(set) var folder: URL?

    var lastSeq: Int { file.lastSeq }

    /// The session folder the records belong to. A new folder is a new session: its own `crew.json` (or none) is read.
    func use(folder new: URL?) {
        guard let new, new != folder else { return }
        folder = new
        file = CrewRules.decode(try? Data(contentsOf: new.appendingPathComponent(CrewRules.fileName)))
    }

    /// Takes in what a pull brought, saves `crew.json` and the notes. Returns whether anything is new.
    @discardableResult
    func apply(_ records: [CrewRules.Record], last: Int?) -> Bool {
        let next = CrewRules.merge(file, records: records, last: last)
        guard next != file else { return false }
        file = next
        save()
        return true
    }

    private func save() {
        guard let folder, let data = CrewRules.encode(file) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(CrewRules.fileName), options: .atomic)
        SessionNotes.shared.applyCrewNotes(file.notes, in: folder)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
