//
//  RoomOldEdit.swift
//  Greenroom Rooms
//
//  The old editor's files as rooms reads them: `TakeFolder`'s reading, where a file of no bytes is no file, what of
//  it is still part of a rooms edit, and the way out when a file of either editor cannot be read.
//  Nothing here writes into an old editor's file; one is only set aside, when the person asks.
//

import CryptoKit
import Foundation

enum RoomOldEdit {
    /// The files that hold an old editor's edit of this recording.
    static func files(of take: URL) -> [URL] { [TakeFiles.url(.edit, for: take)] + TakeFolder.olderEditFiles(of: take) }

    /// Read once for a change of the files.
    static func read(_ take: URL) -> TakeFolder.EditReading {
        RoomFileMemo.value("old \(take.path)", of: files(of: take), keeps: { $0.problem == nil }) {
            TakeFolder.readState(of: take, fileManager: SkipsEmptyFiles())
        }
    }

    private final class SkipsEmptyFiles: FileManager {
        override func fileExists(atPath path: String) -> Bool {
            super.fileExists(atPath: path) && RoomFileMemo.stamp(path) != nil
        }
    }

    /// When the old editor's files were last written. Nil: none of them holds anything.
    static func changed(_ take: URL) -> Date? {
        files(of: take).filter { RoomFileMemo.stamp($0.path) != nil }
            .compactMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
            .max()
    }

    /// What the files say, whatever their dates: kept beside a video to tell whether it was made from this. Empty with
    /// none of them.
    static func signature(_ take: URL) -> String {
        files(of: take).enumerated().compactMap { index, file in
            guard RoomFileMemo.stamp(file.path) != nil, let data = try? Data(contentsOf: file) else { return nil }
            return "\(index) " + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }.joined(separator: "\n")
    }

    // MARK: Taken back with no note of what

    /// A rooms edit from before what was taken back was noted. When taking it back was the last thing done to it, and
    /// the old editor has not saved since, all that is there now was taken back. Else it can't be told, so nothing
    /// counts as taken back: hidden rather than shown, under its own row.
    static func noting(_ doc: RoomEditDocument, of take: URL) -> RoomEditDocument {
        let saved = (try? FileManager.default.attributesOfItem(atPath: RoomEditStore.url(for: take).path))?[.modificationDate] as? Date
        let last = doc.history.last?.ignoresOld == false && !doc.canRedo
        let untouched = last && saved.map { (changed(take) ?? .distantPast) <= $0 } == true
        let taken = untouched ? marks(of: read(take).document) : []
        var out = doc
        out.takenOld = taken
        for k in out.history.indices where out.history[k].ignoresOld && out.history[k].takenOld == nil {
            out.history[k].takenOld = taken
        }
        return out
    }

    // MARK: What a rooms edit still takes from it

    /// The old editor's edit without what was taken back in rooms; nil when nothing of it is left. What it hid in
    /// the chat stays hidden until that is taken back itself, and what it hides after its changes were taken back
    /// is hidden too.
    static func kept(_ old: TakeEditDocument, rooms doc: RoomEditDocument) -> TakeEditDocument? {
        var out = old
        if doc.ignoresOld {
            out = TakeEditDocument()
            if let taken = doc.takenOld.map(Set.init) {
                out.cuts = old.cuts.filter { !taken.contains(mark($0)) }
                out.annotations = old.annotations.filter { $0.kind == "blur" && !taken.contains(mark($0)) }
                if old.trimStart > 0 && !taken.contains("from \(old.trimStart)") { out.trimStart = old.trimStart }
                if let end = old.trimEnd, !taken.contains("to \(end)") { out.trimEnd = end }
                if let crop = old.crop, !taken.contains(mark(crop)) { out.crop = crop }
                if old.arrangement != TakeArrangement() && !taken.contains(mark(old.arrangement)) { out.arrangement = old.arrangement }
            }
        }
        let shown = Set(doc.shownOld ?? [])
        out.removals = old.removals
        out.removals.hiddenChatIDs = out.removals.hiddenChatIDs.filter { !shown.contains("chat \($0)") }
        out.removals.hiddenReactionIDs = out.removals.hiddenReactionIDs.filter { !shown.contains("reaction \($0)") }
        return out.isEmpty ? nil : out
    }

    /// Everything the old editor removes or covers in the picture, one word for each.
    static func marks(of old: TakeEditDocument) -> [String] {
        var out = old.cuts.map(mark) + old.annotations.filter { $0.kind == "blur" }.map(mark)
        if old.trimStart > 0 { out.append("from \(old.trimStart)") }
        if let end = old.trimEnd { out.append("to \(end)") }
        if let crop = old.crop { out.append(mark(crop)) }
        if old.arrangement != TakeArrangement() { out.append(mark(old.arrangement)) }
        return out
    }

    static func chatMarks(of old: TakeEditDocument) -> [String] {
        old.removals.hiddenChatIDs.sorted().map { "chat \($0)" } + old.removals.hiddenReactionIDs.sorted().map { "reaction \($0)" }
    }

    private static func mark(_ cut: TakeEditDocument.Span) -> String { "cut \(cut.start) \(cut.end)" }
    private static func mark(_ r: NormRect) -> String { "crop \(r.x) \(r.y) \(r.width) \(r.height)" }
    private static func mark(_ blur: TakeEditDocument.Annotation) -> String {
        "blur \(blur.rect.x) \(blur.rect.y) \(blur.rect.width) \(blur.rect.height) \(blur.start) \(blur.end)"
    }
    private static func mark(_ arrangement: TakeArrangement) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return "arranged " + String(decoding: (try? encoder.encode(arrangement)) ?? Data(), as: UTF8.self)
    }

    // MARK: Starting again

    /// The files of either editor that can't be read, each tried now, from the disk.
    static func unreadable(of take: URL) -> [URL] {
        let rooms = RoomEditStore.url(for: take)
        return (RoomEditStore.decode(rooms) == .unreadable ? [rooms] : []) + files(of: take).filter { !readable($0, of: take) }
    }

    /// Leaves the recording with no edit. A file that cannot be read is set aside under a dated name, never removed;
    /// what can be read is no longer part of the rooms edit. With every file readable after all, nothing is done.
    /// False when it could not be done.
    static func startAgain(_ take: URL) -> Bool {
        let bad = unreadable(of: take)
        if bad.isEmpty { return true }
        for file in bad where DraftAside.move(file) == nil { return false }
        var doc = RoomEditDocument()
        if case .readable(let kept) = RoomEditStore.read(for: take) { doc = kept }
        let old = read(take).document
        doc.apply {
            $0.changes = []
            $0.placed = nil
            $0.ignoresOld = true
            $0.takenOld = marks(of: old)
            $0.shownOld = chatMarks(of: old)
        }
        return RoomEditStore.save(doc, for: take)
    }

    private static func readable(_ file: URL, of take: URL) -> Bool {
        guard RoomFileMemo.stamp(file.path) != nil else { return true }
        guard let data = try? Data(contentsOf: file) else { return false }
        switch file {
        case TakeFiles.url(.edit, for: take): return TakeEditStore.decode(data) != nil
        case TakeFiles.url(.arrangement, for: take): return TakeArrangementStore.decode(data) != nil
        case TakeFiles.url(.removals, for: take): return TimelineEditsStore.decode(data) != nil
        default: return VoiceMixStore.decode(data) != nil
        }
    }

    /// The rooms edits set aside for one recording (they go when it is deleted).
    static func setAside(of take: URL, fileManager fm: FileManager = .default) -> [URL] {
        let folder = take.deletingLastPathComponent()
        let prefix = RoomEditStore.url(for: take).deletingPathExtension().lastPathComponent + DraftAside.mark
        return ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(prefix) }
            .map { folder.appendingPathComponent($0) }
    }
}

extension RoomEditDocument {
    /// A row of the Changes card taken back. `old` is the old editor's edit as its files have it.
    mutating func takeBack(row id: UUID, of old: TakeEditDocument, joins: [UUID]) {
        switch id {
        case RoomEditState.oldRow: takeBackOld(joins: joins, taken: RoomOldEdit.marks(of: old))
        case RoomEditState.hiddenRow: apply { $0.shownOld = RoomOldEdit.chatMarks(of: old) }
        default: takeBack(id)
        }
    }

    /// What the old editor hid in the chat is not part of "everything": it has a row, and a press, of its own.
    mutating func takeBackEverything(of old: TakeEditDocument) {
        apply { $0.changes = []; $0.ignoresOld = true; $0.takenOld = RoomOldEdit.marks(of: old); $0.placed = nil }
    }
}
