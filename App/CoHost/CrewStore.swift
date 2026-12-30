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

    /// Greenroom Rooms only, all that follows: with it false the store is as it was.
    var rooms = RoomsSurface.isOn
    /// The session (its host key) whose records these are.
    private var room: String?

    /// Another room starts with nothing of the last; the same room keeps its place. True when it started over.
    @discardableResult
    func enter(room key: String) -> Bool {
        guard rooms, room != key else { return false }
        room = key; file = CrewRules.File(); folder = nil
        return true
    }

    /// What is held belongs to another room than `key` (nil: no room has codes now).
    func isAnother(room key: String?) -> Bool { rooms && room != key }

    /// A room\u{2019}s folder is the store\u{2019}s only once it records: a countdown given up takes its folder with it.
    func folderNow(_ session: URL?, inRoom: Bool, rolling: Bool) -> URL? { rooms && inRoom && !rolling ? nil : session }

    /// The session folder the records belong to. A new folder is a new session: its own `crew.json` (or none) is read.
    func use(folder new: URL?) {
        guard let new, new != folder else { return }
        // A room's next recording: only what arrives from now on is its own.
        let after = RoomQuiet.roomIsOpen ? file.lastSeq : 0
        // What came before a room\u{2019}s first recording waits in memory and goes into that folder.
        let waiting = rooms && folder == nil && file != CrewRules.File() ? file : nil
        folder = new
        let stored = try? Data(contentsOf: new.appendingPathComponent(CrewRules.fileName))
        file = CrewRules.decode(stored)
        if stored == nil, let waiting { file = waiting; save() }
        file.lastSeq = max(file.lastSeq, after)
    }

    /// Takes in what a pull brought, saves `crew.json` and the notes. Returns whether anything is new.
    @discardableResult
    func apply(_ records: [CrewRules.Record], last: Int?) -> Bool {
        // A room's private messages are never written beside a recording; their place in the list still counts.
        let mine = rooms ? records.filter { if case .message = $0 { return false } else { return true } } : records
        let next = CrewRules.merge(file, records: mine, last: max(last ?? 0, records.map(\.seq).max() ?? 0))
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
