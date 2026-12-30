//
//  ReactionStore.swift
//  Greenroom
//
//  The audience's reactions kept with the session (docs/specs/crew-catalyst-sync.md K9.3): `reactions.json` in the session folder,
//  written after each pull and when the crew changes the five. The decisions are `ReactionsRules` (tested); this is the disk.
//
import Foundation

@MainActor
final class ReactionStore {
    static let didChange = Notification.Name("greenroom.reactions.didChange")

    private(set) var file = ReactionsRules.File()
    private(set) var folder: URL?

    /// The session folder the reactions belong to. A new folder is a new session: its own `reactions.json` (or none) is read.
    func use(folder new: URL?) {
        guard let new, new != folder else { return }
        // A room's next recording: only what arrives from now on is its own.
        let after = RoomQuiet.roomIsOpen ? file.lastT : nil
        let chosen = RoomQuiet.roomIsOpen ? file.set : nil
        folder = new
        file = ReactionsRules.decode(try? Data(contentsOf: new.appendingPathComponent(ReactionsRules.fileName)))
        if let after { file.lastT = max(file.lastT, after) }
        if let chosen { file.set = chosen }
    }

    func apply(_ buckets: [ReactionsRules.Bucket], last: Int64?, open: ReactionsRules.Bucket?) {
        let next = ReactionsRules.merge(file, buckets: buckets, last: last, open: open)
        guard next != file else { return }
        file = next
        save()
    }

    func set(_ chosen: ReactionsRules.ChosenSet) {
        guard file.set != chosen else { return }
        file.set = chosen
        save()
    }

    private func save() {
        guard let folder, let data = ReactionsRules.encode(file) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(ReactionsRules.fileName), options: .atomic)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
