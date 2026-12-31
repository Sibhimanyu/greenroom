//
//  RoomShareEditedOnly.swift
//  Greenroom Rooms
//
//  Privacy of an edited recording: the cloud copy of its folder holds the edited video and nothing else. Every
//  file of a cloud copy can be downloaded by the people it is shared with, so the recording, the separate voices,
//  the layers, the words and the chat stay on this Mac. `ShareScanner` asks here for what may go.
//

import Foundation

enum RoomShareEditedOnly {
    /// Nil: an ordinary folder, which goes as it always has (never one marked edited-only). Otherwise the videos that may go: the edited one, or
    /// none while it is behind the edit.
    static func videos(in folder: URL) -> [URL]? {
        // With the rooms interface off, sharing is as it was before it, except for a copy that was made this way
        // already: an update from the other interface must not put back what was removed.
        let marked = cloudIsEditedOnly(folder)
        guard roomsOn || marked else { return nil }
        // A hold is no reason to empty a cloud copy that never was edited-only: nothing of it is sent (`hold`).
        if hold(in: folder) != nil { return nil }
        let takes = takes(in: folder)
        // A folder with several recordings has no edited video that could stand for it; the Send card says so. A copy
        // already shared as edited-only never goes back to being ordinary: it stays with the one that has an edited video.
        let meant = takes.count > 1 && marked
            ? takes.filter { FileManager.default.fileExists(atPath: RoomSender.editedFile(of: $0).path) } : takes
        guard meant.count == 1, let take = meant.first else { return marked ? [] : nil }
        let edited = RoomSender.editedFile(of: take)
        let made = date(edited)
        var changed: Date?
        switch RoomEditStore.read(for: take) {
        case .missing: break
        case .readable(let doc): if !doc.changes.isEmpty { changed = date(RoomEditStore.url(for: take)) }
        // An edit that cannot be read may have removed something.
        case .unreadable: changed = .distantFuture
        }
        // Nor may an old editor's edit that cannot be read be left out. A hide or a cut made there since the edited
        // video was made is as new as one made here.
        // A recording joined on may hold what its own edit has since hidden (`RoomJoined`).
        if RoomOldEdit.read(take).problem != nil || isOutdated(take) || RoomJoined.why(take) != nil { changed = .distantFuture }
        // What the old editor removed or covered is an edit too, with no edited video made yet. Whether one that
        // was made is behind it is `isOutdated`, above, so no date of its own.
        if changed == nil && oldRemoves(take) { changed = .distantPast }
        guard made != nil || changed != nil else { return marked ? [] : nil }
        guard let made, !FileManager.default.fileExists(atPath: RoomSender.owedMark(of: take).path),
              made >= (changed ?? .distantPast) else { return [] }
        return [edited]
    }

    /// Why nothing of this folder may be sent for now, when its cloud copy is not an edited one: its edit, made here
    /// or in the old editor, can't be read, or a recording joined to it may show what that one hides and it has no other edit
    /// of its own. The copy is left as it is, and nothing is noted. A copy already edited-only loses its video instead
    /// (`videos`).
    static func hold(in folder: URL) -> String? {
        guard roomsOn, !cloudIsEditedOnly(folder) else { return nil }
        let takes = takes(in: folder)
        // No edited video can stand for several recordings, and the folder as it is holds what was removed.
        if takes.count > 1 { return takes.contains(where: hasEdits) ? severalLine : nil }
        guard let take = takes.first else { return nil }
        if blocked(take) { return unreadableLine }
        guard !rooms(take).changes.contains(where: { $0.kind != .join }) else { return nil }
        return RoomJoined.why(take)
    }

    static let unreadableLine = "This recording\u{2019}s edits can\u{2019}t be read, so its cloud copy was left as it is. They were "
        + "made by a newer Greenroom, or the file is damaged."

    static let goneLine = "The cloud copy holds only an edited video, and that recording is not in this folder under its "
        + "name, so nobody new is invited. Move this recording into a folder of its own to send it."

    static let severalLine = "This folder holds more than one recording, and one has edits, so nothing is sent: the "
        + "whole folder would go, hidden parts too. Save the edited recording as a file to send it, or take its edits back."

    /// `why` as the person is told it: what people still see is said only when something was sent.
    static func said(_ why: String, sent: Bool) -> String {
        why == severalLine && sent ? why + " Anyone with a link still sees what was sent before." : why
    }

    /// Anything of it was changed here, or removed or covered in the old editor, or cannot be read.
    private static func hasEdits(_ take: URL) -> Bool {
        blocked(take) || !rooms(take).changes.isEmpty || oldRemoves(take)
    }

    /// The old editor's edit, as far as rooms still takes it, cuts, covers, silences or hides something.
    private static func oldRemoves(_ take: URL) -> Bool {
        guard let old = RoomOldEdit.kept(RoomOldEdit.read(take).document, rooms: rooms(take)) else { return false }
        return !RoomOldEdit.marks(of: old).isEmpty || !old.removals.isEmpty
            || (old.voices?.lanes.values.contains { $0.mute || $0.solo || $0.volume <= 0 } ?? false)
    }

    /// Set by the tests; the app's own switch otherwise.
    nonisolated(unsafe) static var roomsOn = RoomsSurface.isOn

    /// An upload of this folder went as the edited video alone, so the original is on this Mac only.
    static func cloudIsEditedOnly(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: mark(folder).path) }

    static func noteCloudIsEditedOnly(_ folder: URL) {
        let goes = videos(in: folder) ?? []
        // An edited video is going, or an edit is ahead of it: from here the folder is an edited one.
        guard goes.contains(where: { $0.lastPathComponent.hasSuffix(" edited.mp4") }) || !cloudIsEditedOnly(folder) else { return }
        try? FileManager.default.createDirectory(at: mark(folder).deletingLastPathComponent(), withIntermediateDirectories: true)
        // Which recording the copy is of: its name, and what it is, so a renamed one is not taken for another.
        let takes = takes(in: folder)
        let owner = takes.first { goes.map(\.lastPathComponent).contains(RoomSender.editedFile(of: $0).lastPathComponent) }
            ?? (takes.count == 1 ? takes.first : nil)
        let said = owner.map { $0.lastPathComponent + "\n" + print(of: $0) } ?? (try? String(contentsOf: mark(folder), encoding: .utf8))
        try? Data((said ?? "").utf8).write(to: mark(folder))
    }

    private static func print(of take: URL) -> String {
        let size = Int64((try? take.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        return ShareScanner.hash(take, size: size)
    }

    private static func owner(of folder: URL) -> (take: URL, print: String)? {
        let lines = ((try? String(contentsOf: mark(folder), encoding: .utf8)) ?? "").components(separatedBy: "\n")
        guard lines.count == 2, !lines[0].isEmpty else { return nil }
        return (folder.appendingPathComponent(lines[0]), lines[1])
    }

    /// The recording this copy's video was made from is not in the folder.
    static func ownerIsGone(_ folder: URL) -> Bool {
        guard cloudIsEditedOnly(folder), let owner = owner(of: folder) else { return false }
        return !FileManager.default.fileExists(atPath: owner.take.path)
    }

    /// It was deleted, its edit and edited video with it, and what is left is other recordings with no edit. Once the
    /// copy holds no video of it (`ShareEngine.run` takes it off first), the folder is an ordinary one again. A
    /// renamed recording file is the same recording: not this.
    static func mayRelease(_ folder: URL) -> Bool {
        guard roomsOn, ownerIsGone(folder), let owner = owner(of: folder) else { return false }
        let left = [RoomEditStore.url(for: owner.take), owner.take.deletingPathExtension().appendingPathExtension("edit.json"),
                    RoomSender.editedFile(of: owner.take)]
        let takes = takes(in: folder)
        return !left.contains { FileManager.default.fileExists(atPath: $0.path) } && !takes.isEmpty
            && takes.allSatisfy { !hasEdits($0) && print(of: $0) != owner.print }
    }

    static func release(_ folder: URL) { try? FileManager.default.removeItem(at: mark(folder)) }

    private static func blocked(_ take: URL) -> Bool {
        RoomEditStore.read(for: take) == .unreadable || RoomOldEdit.read(take).problem != nil
    }

    private static func rooms(_ take: URL) -> RoomEditDocument {
        if case .readable(let doc) = RoomEditStore.read(for: take) { return doc }
        return RoomEditDocument()
    }

    private static func takes(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles])) ?? []).filter(isRecording)
    }

    /// The old editor's files no longer say what the edited video was made from (by what they said, not by their
    /// dates, which another Mac's clock may have set), or a recording joined to it was edited since.
    static func isOutdated(_ take: URL) -> Bool {
        guard let made = date(RoomSender.editedFile(of: take)) else { return false }
        if RoomJoined.why(take) != nil { return true }
        if let used = try? String(contentsOf: RoomSender.oldMark(of: take), encoding: .utf8) {
            return used != RoomOldEdit.signature(take)
        }
        // A video made before that was noted. One made while rooms set the old edit aside may show what it hides now.
        let doc = rooms(take), old = RoomOldEdit.read(take).document
        if doc.ignoresOld, let taken = doc.takenOld, !RoomOldEdit.marks(of: old).allSatisfy(taken.contains) { return true }
        return RoomOldEdit.changed(take).map { $0 > made } ?? false
    }

    static func hasOutdated(in folder: URL) -> Bool { takes(in: folder).contains(where: isOutdated) }

    private static func mark(_ folder: URL) -> URL { folder.appendingPathComponent("shared edit/.edited-only") }

    static func applies(to folder: String) -> Bool { videos(in: URL(fileURLWithPath: folder)) != nil }

    static func isRecording(_ file: URL) -> Bool {
        ["mp4", "mov", "m4v"].contains(file.pathExtension.lowercased()) && !file.lastPathComponent.hasPrefix("Clip ")
            && !file.lastPathComponent.hasPrefix("Replay ") && file.lastPathComponent != "presentation-with-notes.mp4"
    }

    private static func date(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
