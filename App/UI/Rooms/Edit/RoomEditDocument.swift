//
//  RoomEditDocument.swift
//  Greenroom Rooms
//
//  An edit made in rooms (plans/rooms/briefs/step15-editing.md): a list of changes kept beside the recording,
//  `<take>.rooms-edit.json`. The recording is never written to. Every change keeps its times in the seconds of
//  the file it is about (the recording itself, or a recording joined after it), so taking one back never shifts
//  another. The old editor's file (`<take>.edit.json`) is only ever read.
//  Foundation only; compiled by the tests.
//

import Foundation

/// A stretch of one file, in that file's own seconds. `source` nil: the recording; else the join change's id.
struct RoomEditSpan: Codable, Equatable {
    var source: UUID? = nil
    var start: Double
    var end: Double
    var length: Double { max(0, end - start) }
}

/// Someone or something in a picture chosen afterwards, as fractions of the picture (top-left origin).
struct RoomEditBox: Codable, Equatable {
    /// "you", "person.<id>", "screen" (yours) or "share" (someone else's).
    var who: String
    var x, y, width, height: Double
}

/// A part of the picture that was blurred, or where words sit, as fractions of the picture.
struct RoomEditRect: Codable, Equatable {
    var x, y, width, height: Double
}

struct RoomEditChange: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case remove, faster, picture, hide, text, music, join }
    /// What Tidy up found: each kind is one change.
    enum Tidy: String, Codable, CaseIterable { case before, after, quiet, ums }

    var id = UUID()
    var kind: Kind
    var spans: [RoomEditSpan] = []
    var tidy: Tidy? = nil
    var factor: Double? = nil
    /// `.picture`: a `RoomPictureChoice` word, and where everyone sits.
    var picture: String? = nil
    var boxes: [RoomEditBox]? = nil
    /// Whoever talks: who is large from when (seconds of the recording).
    var talk: [RoomTalk]? = nil
    var rect: RoomEditRect? = nil
    /// `.hide`: the picture `rect` was placed over (`RoomEditHiding.picture`). Nil: the recording's own.
    var seen: String? = nil
    var text: String? = nil
    var path: String? = nil
    var name: String? = nil
    /// `.join`: the joined file's whole length.
    var duration: Double? = nil
    /// `.join`: the recording that was added (`path` may be its edited video) and what its edit said then
    /// (`RoomJoined`). Nil for one added before 26 Dec: it went in as recorded.
    var from: String? = nil
    var made: String? = nil
}

struct RoomTalk: Codable, Equatable {
    var start: Double
    var who: String
}

struct RoomEditDocument: Codable, Equatable {
    static let currentVersion = 1
    static let historyLimit = 60

    struct Snapshot: Codable, Equatable {
        var changes: [RoomEditChange]
        var ignoresOld: Bool
        var placed: [RoomEditPlaced]? = nil
        var takenOld: [String]? = nil
        var shownOld: [String]? = nil
        var reactions: Bool? = nil
        var reactionsShown: RoomShownReactions? = nil
    }

    var version = RoomEditDocument.currentVersion
    var changes: [RoomEditChange] = []
    /// The changes made in the old editor were taken back (its file stays as it is).
    var ignoresOld = false
    /// What those changes removed or covered then: anything they hide later is not taken back (`RoomOldEdit.kept`).
    var takenOld: [String]? = nil
    /// Chat messages and reactions the old editor hid that were taken back, one by one.
    var shownOld: [String]? = nil
    /// Hidden areas placed again over a changed picture.
    var placed: [RoomEditPlaced]? = nil
    /// The "Reactions" switch: all of the take\u{2019}s rising reactions or none. Nil: as the room had it while recording.
    var reactions: Bool? = nil
    /// Which of them, for the whole video. Nil: as the room had it while recording.
    var reactionsShown: RoomShownReactions? = nil
    var history: [Snapshot] = []
    /// What Undo took away, for Redo. A new change empties it.
    var future: [Snapshot]? = nil

    var isEmpty: Bool { changes.isEmpty && !ignoresOld && (shownOld ?? []).isEmpty && (placed ?? []).isEmpty && reactions == nil && reactionsShown == nil }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !(future ?? []).isEmpty }

    /// One step: what was there is kept for Undo. Nothing happens when nothing would change.
    mutating func apply(_ change: (inout RoomEditDocument) -> Void) {
        var next = self
        change(&next)
        guard next.changes != changes || next.ignoresOld != ignoresOld || next.placed != placed
                || next.takenOld != takenOld || next.shownOld != shownOld || next.reactions != reactions
                || next.reactionsShown != reactionsShown else { return }
        next.history = history + [now]
        next.future = nil
        if next.history.count > Self.historyLimit { next.history.removeFirst(next.history.count - Self.historyLimit) }
        self = next
    }

    /// Every joined file's path rewritten, the undo steps' too.
    func paths(_ rewrite: (String) -> String) -> RoomEditDocument {
        func changes(_ all: [RoomEditChange]) -> [RoomEditChange] {
            all.map { change in
                guard change.kind == .join, let path = change.path else { return change }
                var out = change
                out.path = rewrite(path)
                return out
            }
        }
        func steps(_ all: [Snapshot]) -> [Snapshot] {
            all.map { step in
                var out = step
                out.changes = changes(step.changes)
                return out
            }
        }
        var out = self
        out.changes = changes(out.changes)
        out.history = steps(history)
        out.future = future.map(steps)
        return out
    }

    private var now: Snapshot {
        Snapshot(changes: changes, ignoresOld: ignoresOld, placed: placed, takenOld: takenOld, shownOld: shownOld,
                 reactions: reactions, reactionsShown: reactionsShown)
    }

    private mutating func restore(_ snapshot: Snapshot) {
        changes = snapshot.changes
        ignoresOld = snapshot.ignoresOld
        placed = snapshot.placed
        takenOld = snapshot.takenOld
        shownOld = snapshot.shownOld
        reactions = snapshot.reactions
        reactionsShown = snapshot.reactionsShown
    }

    mutating func undo() {
        guard let last = history.popLast() else { return }
        future = (future ?? []) + [now]
        restore(last)
    }

    mutating func redo() {
        guard let next = future?.popLast() else { return }
        history.append(now)
        restore(next)
    }

    /// Takes one change back, in any order. A joined recording takes what was done inside it along.
    mutating func takeBack(_ id: UUID) {
        apply { doc in
            doc.changes.removeAll { $0.id == id }
            doc.drop([id])
        }
    }

    /// Takes back the old editor's changes, with what was done inside the recordings it had joined.
    mutating func takeBackOld(joins: [UUID], taken: [String] = []) {
        apply { doc in
            doc.ignoresOld = true
            doc.takenOld = taken
            doc.drop(Set(joins))
        }
    }

    /// Files that are no longer part of the edit: what was only about them goes.
    private mutating func drop(_ files: Set<UUID>) {
        changes = changes.compactMap { change in
            var left = change
            left.spans.removeAll { $0.source.map(files.contains) ?? false }
            return !change.spans.isEmpty && left.spans.isEmpty ? nil : left
        }
    }
}

enum RoomEditRead: Equatable {
    case missing
    case readable(RoomEditDocument)
    /// There, and cannot be used (damaged, or a newer app's). It is never written over.
    case unreadable
}

/// What was read of some files, kept until one of them changes. A change from outside is seen: writing moves the
/// file's change time, whatever its date and length say.
enum RoomFileMemo {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [String: (stamp: String, value: Any)] = [:]

    /// Nil for no file, and for a file of no bytes: neither holds anything.
    static func stamp(_ path: String) -> String? {
        var s = stat()
        guard stat(path, &s) == 0, s.st_size > 0 else { return nil }
        return "\(s.st_ino) \(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) "
            + "\(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec)"
    }

    /// `keeps`: false for a read that failed, which says nothing about the file: it is tried again at the next look.
    static func value<Value>(_ key: String, of files: [URL], keeps: (Value) -> Bool, read: () -> Value) -> Value {
        // Taken before reading: a write in between is read again next time.
        let now = files.map { stamp($0.path) ?? "-" }.joined(separator: "|")
        let found = lock.withLock { kept[key] }
        if let found, found.stamp == now, let value = found.value as? Value { return value }
        let value = read()
        guard keeps(value) else { return value }
        lock.withLock {
            if kept.count >= 40 { kept.removeAll() }
            kept[key] = (now, value)
        }
        return value
    }
}
