//
//  RoomEditStore.swift
//  Greenroom Rooms
//
//  Reading and saving `<take>.rooms-edit.json`. Apart from the document itself because a read asks the old editor's
//  files (`RoomOldEdit.noting`), and the document has to stay free of them: the off-screen renders compile it alone.
//  Foundation only; compiled by the tests.
//

import Foundation

enum RoomEditStore {
    static func url(for take: URL) -> URL {
        take.deletingPathExtension().appendingPathExtension("rooms-edit.json")
    }

    /// Read once for a change of the file.
    static func read(for take: URL) -> RoomEditRead {
        let url = url(for: take)
        // Before what was kept: a file of no bytes and no file have the same stamp there.
        if emptied(url) { return .unreadable }
        let read = RoomFileMemo.value(url.path, of: [url], keeps: { $0 != .unreadable }) { () -> RoomEditRead in
            guard case .readable(let doc) = decode(url) else { return decode(url) }
            return .readable(found(doc, for: take))
        }
        guard case .readable(let doc) = read, doc.ignoresOld, doc.takenOld == nil else { return read }
        return .readable(RoomOldEdit.noting(doc, of: take))
    }

    /// An edited video made for a joined recording is kept by where it is from the recording\u{2019}s own folder, so the
    /// folder can be moved or renamed. In memory it is a whole path, as every other one is.
    private static let joined = ".joined/"

    static func found(_ doc: RoomEditDocument, for take: URL) -> RoomEditDocument {
        let home = take.deletingLastPathComponent().path + "/"
        return doc.paths { path in
            if path.hasPrefix(joined) { return home + path }
            // Saved as a whole path, and the folder has moved since.
            guard !FileManager.default.fileExists(atPath: path), let at = path.range(of: "/" + joined, options: .backwards)
            else { return path }
            let here = home + joined + path[at.upperBound...]
            return FileManager.default.fileExists(atPath: here) ? here : path
        }
    }

    static func stored(_ doc: RoomEditDocument, for take: URL) -> RoomEditDocument {
        let home = take.deletingLastPathComponent().path + "/"
        return doc.paths { $0.hasPrefix(home + joined) ? String($0.dropFirst(home.count)) : $0 }
    }

    /// The file itself, now.
    static func decode(_ url: URL) -> RoomEditRead {
        if emptied(url) { return .unreadable }
        guard RoomFileMemo.stamp(url.path) != nil else { return .missing }
        guard let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(RoomEditDocument.self, from: data),
              doc.version <= RoomEditDocument.currentVersion else { return .unreadable }
        return .readable(doc)
    }

    /// There with no bytes in it: the app never writes that, so it is what is left of an edit (a truncated disk, a
    /// synced folder's placeholder).
    private static func emptied(_ url: URL) -> Bool {
        var s = stat()
        return stat(url.path, &s) == 0 && s.st_size == 0
    }

    /// Why nothing of this recording may be copied or sent; nil when it may.
    static func refusal(for take: URL) -> String? { read(for: take) == .unreadable ? Unreadable().errorDescription : nil }

    /// The recording without its edit would show what was hidden or removed, so nothing is made from it.
    struct Unreadable: LocalizedError {
        var errorDescription: String? {
            "This recording\u{2019}s edits can\u{2019}t be read. They were made by a newer Greenroom, or the file is damaged."
        }
    }

    /// Saves what was changed; when that fails, `doc` goes back to `before`, so screen and file agree.
    static func commit(_ doc: inout RoomEditDocument, from before: RoomEditDocument, for take: URL) -> Bool {
        if save(doc, for: take) { return true }
        doc = before
        return false
    }

    /// Writes the document (atomic). One with nothing in it, to undo or to redo is no file.
    @discardableResult
    static func save(_ doc: RoomEditDocument, for take: URL) -> Bool {
        if read(for: take) == .unreadable { return false }
        let target = url(for: take)
        if doc.isEmpty && doc.history.isEmpty && !doc.canRedo {
            try? FileManager.default.removeItem(at: target)
            return !FileManager.default.fileExists(atPath: target.path)
        }
        guard let data = try? JSONEncoder().encode(stored(doc, for: take)) else { return false }
        return (try? data.write(to: target, options: .atomic)) != nil
    }
}
