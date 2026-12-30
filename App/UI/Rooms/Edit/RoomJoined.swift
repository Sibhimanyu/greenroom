//
//  RoomJoined.swift
//  Greenroom Rooms
//
//  "Another recording" comes with its own edit: what that edit removed or hid stays so here. With an edit, its edited
//  video is made into a hidden folder beside this recording and that is what is joined; without one, the recording
//  itself. Either way what its edit said is noted, and once that changes nothing is sent or saved from here until it
//  is added again. A recording joined with no such note (before 26 Dec, or in the old editor) went in as recorded.
//

import AVFoundation
import CryptoKit
import Foundation

enum RoomJoined {
    /// The edited videos made for one recording. Hidden, so no folder copy takes them; they go when it is deleted.
    static func folder(of take: URL) -> URL {
        take.deletingLastPathComponent().appendingPathComponent(".joined/\(take.lastPathComponent)")
    }

    private struct Part {
        /// The recording that was added.
        var file: URL
        /// What is joined: its edited video, or the recording itself.
        var made: URL
        /// What its edit said then. Nil: nothing was noted.
        var mark: String?
        var name: String
        var oldEditor = false
    }

    private static func parts(of take: URL) -> [Part] {
        let doc = rooms(take)
        let added = doc.changes.filter { $0.kind == .join }.compactMap { change -> Part? in
            guard let path = change.path else { return nil }
            return Part(file: URL(fileURLWithPath: change.from ?? path), made: URL(fileURLWithPath: path),
                        mark: change.from == nil ? nil : change.made, name: change.name ?? "A recording")
        }
        return added + (old(take, doc)?.joins ?? []).map {
            let file = URL(fileURLWithPath: $0.path)
            return Part(file: file, made: file, name: name(of: file), oldEditor: true)
        }
    }

    private static func name(of file: URL) -> String {
        SessionMetadata.load(in: file.deletingLastPathComponent()).title ?? "A recording"
    }

    private static func rooms(_ take: URL) -> RoomEditDocument {
        if case .readable(let doc) = RoomEditStore.read(for: take) { return doc }
        return RoomEditDocument()
    }

    private static func old(_ take: URL, _ doc: RoomEditDocument) -> TakeEditDocument? {
        let reading = RoomOldEdit.read(take)
        return reading.problem == nil ? RoomOldEdit.kept(reading.document, rooms: doc) : nil
    }

    private static func unreadable(_ take: URL) -> Bool {
        RoomEditStore.refusal(for: take) != nil || RoomOldEdit.read(take).problem != nil
    }

    private static func isEdited(_ take: URL) -> Bool {
        let doc = rooms(take)
        return !doc.changes.isEmpty || old(take, doc) != nil
    }

    /// What the edit of a recording says now, without its history; and how long its file is.
    static func mark(_ take: URL) -> String {
        var doc = RoomEditStore.stored(rooms(take), for: take)
        doc.history = []
        doc.future = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let size = (try? FileManager.default.attributesOfItem(atPath: take.path))?[.size] ?? 0
        var data = (try? encoder.encode(doc)) ?? Data()
        data.append(Data("\n\(RoomOldEdit.signature(take))\n\(size)".utf8))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func key(_ file: URL) -> String { file.resolvingSymlinksInPath().path }

    /// Why nothing may be made from this recording because of one joined to it; nil when it may.
    static func why(_ take: URL, within: Set<String> = []) -> String? {
        let within = within.union([key(take)])
        for part in parts(of: take) where !within.contains(key(part.file)) {
            if let why = why(part, within: within) { return why }
        }
        return nil
    }

    private static func why(_ part: Part, within: Set<String>) -> String? {
        let there = FileManager.default.fileExists(atPath: part.file.path)
        let start = "\u{201C}\(part.name)\u{201D}"
        let stop = "so this can\u{2019}t be saved or sent."
        // Nothing was noted and the file is gone: making the video says it is missing, as it always has.
        if part.mark == nil && !there { return nil }
        if !there || !FileManager.default.fileExists(atPath: part.made.path) {
            return "\(start) is no longer where it was, \(stop) Take it back under Changes."
        }
        if unreadable(part.file) {
            return "\(start) has edits that can\u{2019}t be read, \(stop) "
                + (part.oldEditor ? "Take back the changes made in the old editor." : "Take it back under Changes.")
        }
        guard let noted = part.mark else {
            guard isEdited(part.file) else { return nil }
            return "\(start) has edits of its own that are not in this video, \(stop) "
                + (part.oldEditor ? "Take back the changes made in the old editor, then add it again."
                                  : "Take it back under Changes, then add it again.")
        }
        guard mark(part.file) == noted, why(part.file, within: within) == nil else {
            return "\(start) was edited after it was added, \(stop) Take it back under Changes, then add it again."
        }
        return nil
    }

    /// Whether `file` is `take`, or has it somewhere inside.
    private static func holds(_ file: URL, _ take: URL, seen: inout Set<String>) -> Bool {
        if key(file) == key(take) { return true }
        guard seen.insert(key(file)).inserted else { return false }
        return parts(of: file).contains { holds($0.file, take, seen: &seen) }
    }

    /// `take`\u{2019}s edit has `file` in it. Reads that edit: asked when Delete is pressed, never to draw.
    static func uses(_ take: URL, _ file: URL) -> Bool {
        key(take) != key(file) && parts(of: take).contains { key($0.file) == key(file) }
    }

    enum Added {
        case change(RoomEditChange)
        case refused(String)
    }

    /// What a picked file stands for: an edited video or a clip made from a recording is that recording's, so it goes
    /// by that recording's edit. Returns the file to join and the recording to note, or why it is not added.
    private static func picked(_ file: URL) -> (join: URL, of: URL, why: String?) {
        let folder = file.deletingLastPathComponent(), stem = file.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        if folder.lastPathComponent == "shared edit", stem.hasSuffix(" edited") {
            let home = folder.deletingLastPathComponent(), name = String(stem.dropLast(" edited".count))
            let source = ["mp4", "mov", "m4v"].map { home.appendingPathComponent("\(name).\($0)") }
                .first { fm.fileExists(atPath: $0.path) }
            if let source, isCurrent(file, of: source) { return (source, source, nil) }
            return (file, source ?? file, "this edited video is not made from the recording\u{2019}s edit as it is now. "
                    + "Add the recording itself.")
        }
        guard stem.hasPrefix("Clip ") || stem.hasPrefix("Replay ") || file.lastPathComponent == "presentation-with-notes.mp4"
        else { return (file, file, nil) }
        // By name, so the paths are spelled as the clip's is.
        let takes = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }
            .map { folder.appendingPathComponent($0) }.filter(RoomShareEditedOnly.isRecording)
        guard let first = takes.first else { return (file, file, nil) }
        // Which of several it was cut from is not kept, so it could not be held to that one's edit.
        if takes.count > 1 || isEdited(first) || unreadable(first) {
            return (file, first, "a clip is cut from the recording as it was made, so it can show what was since removed "
                    + "or hidden. Add the recording itself.")
        }
        return (file, first, nil)
    }

    /// The edited video was made from the recording\u{2019}s edit as it is now.
    private static func isCurrent(_ video: URL, of source: URL) -> Bool {
        func date(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        guard isEdited(source), !unreadable(source), let made = date(video),
              !FileManager.default.fileExists(atPath: RoomSender.owedMark(of: source).path),
              !RoomShareEditedOnly.isOutdated(source) else { return false }
        return date(RoomEditStore.url(for: source)).map { $0 <= made } ?? true
    }

    /// The change that joins `file` to `take`, with its edited video made first when it has an edit.
    @MainActor static func add(_ file: URL, to take: URL, say: @escaping @MainActor (String) -> Void) async -> Added {
        let found = picked(file)
        let start = "\u{201C}\(name(of: found.of))\u{201D}"
        if let why = found.why { return .refused("\(start) was not added: \(why)") }
        let file = found.join, source = found.of
        if key(source) == key(take) { return .refused("\(start) was not added: this recording is already in it.") }
        var seen: Set<String> = []
        if holds(file, take, seen: &seen) { return .refused("\(start) was not added: this recording is already in it.") }
        if unreadable(file) { return .refused("\(start) was not added: its edits can\u{2019}t be read.") }
        if why(file) != nil {
            return .refused("\(start) was not added: a recording in it has changed. Open \(start) and add that one again.")
        }
        var change = RoomEditChange(kind: .join, path: file.path, name: name(of: source))
        change.from = source.path
        change.made = mark(source)
        var made = file
        if file == source, RoomEditRender.hasEdit(take: file) {
            made = folder(of: take).appendingPathComponent("\(change.id.uuidString).mp4")
            let making = "Adding \(start) with its edits"
            say("\(making)\u{2026}")
            do {
                try FileManager.default.createDirectory(at: made.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await RoomEditRender.export(take: file, to: made) { fraction in
                    Task { @MainActor in if fraction < 1 { say("\(making), \(Int(fraction * 100))%") } }
                }
            } catch {
                try? FileManager.default.removeItem(at: made)
                return .refused("\(start) was not added: its edited video could not be made. Try again.")
            }
            change.path = made.path
        }
        change.duration = (try? await AVURLAsset(url: made).load(.duration))?.seconds ?? 0
        let refused: String? = (change.duration ?? 0) <= 0.5 ? "That file could not be added. Try another one."
            : mark(source) != change.made ? "\(start) was edited while it was being added. Add it again." : nil
        guard let refused else { return .change(change) }
        discard(change)
        return .refused(refused)
    }

    /// The edited video made for a change that was not kept.
    static func discard(_ change: RoomEditChange) {
        guard let path = change.path, path.contains("/.joined/") else { return }
        try? FileManager.default.removeItem(atPath: path)
    }
}
