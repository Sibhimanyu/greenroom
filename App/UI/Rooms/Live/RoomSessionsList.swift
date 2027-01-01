//
//  RoomSessionsList.swift
//  Greenroom Rooms
//
//  The recordings as last read from disk. Folders are read off the main thread, one read at a time, and a read that
//  something overtook is thrown away and done again. Test-compiled.
//

import Foundation

extension Notification.Name {
    /// Recordings cut short by a crash have just been finished and marked.
    static let roomRecoveryEnded = Notification.Name("roomRecoveryEnded")
}

@MainActor final class RoomRecordingList {
    private(set) var recordings: [RoomRecordingFile] = [] { didSet { indexed = nil; counted = nil; changed() } }
    private(set) var disk = RoomRecordingsScan()
    /// The list has been read at least once.
    private(set) var isRead = false
    private(set) var isReading = false
    private var askedAgain = false
    private var redrawNext = false
    /// Something changed while no list was up: read again when one is.
    var isStale = false
    private var indexed: [String: RoomRecordingFile]?
    private var counted: [String: Int]?
    private var generation = 0

    /// The list is not what it was.
    var changed: () -> Void = {}
    /// A read came in; true when the page is to be drawn again whatever else changed: the first, and after a recovery.
    var arrived: (Bool) -> Void = { _ in }

    /// Folders being recorded into or saved now, asked as each read starts.
    var busy: () -> Set<String> = { [] }
    var held: [RoomHeldSession] { disk.held }
    func held(_ id: String) -> RoomHeldSession? { disk.held.first { $0.id == id } }

    let roots: () -> [URL]
    let isRecording: @Sendable (URL) -> Bool

    init(roots: @escaping () -> [URL], isRecording: @escaping @Sendable (URL) -> Bool) {
        self.roots = roots
        self.isRecording = isRecording
    }

    private var recovery: NSObjectProtocol?

    /// Reads again when recovery ends: a list or Watch page already up gets the marks. One never read finds them anyway.
    func followRecovery(_ center: NotificationCenter = .default) {
        recovery = center.addObserver(forName: .roomRecoveryEnded, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.isRead || self.isReading { self.redrawNext = true; self.refresh() } }
        }
    }

    /// A page wants the list.
    func need() {
        if !isRead || isStale { if !isReading { refresh() } }
    }

    func refresh() {
        // What is asked while a read runs is read once more after it.
        if isReading { askedAgain = true; return }
        isReading = true
        isStale = false
        generation += 1
        let asked = generation
        let roots = self.roots()
        let isRecording = self.isRecording
        let busy = self.busy()
        let redraws = redrawNext
        redrawNext = false
        Task.detached(priority: .userInitiated) {
            var found = RoomSessionsScan.scan(RoomSessionsScan.folders(in: roots), roots: roots, busy: busy,
                                              isRecording: isRecording)
            found.awayDrives = RoomsFolderRules.awayDrives(roots)
            await MainActor.run { [weak self, found] in
                guard let self else { return }
                self.isReading = false
                if asked == self.generation { self.take(found, redraws: redraws) } else if redraws { self.redrawNext = true }
                if self.askedAgain { self.askedAgain = false; self.refresh() }
            }
        }
    }

    private func take(_ found: RoomRecordingsScan, redraws: Bool) {
        let first = !isRead
        isRead = true
        disk = found
        recordings = found.files
        arrived(first || redraws)
    }

    func find(_ id: String) -> RoomRecordingFile? {
        if indexed == nil { indexed = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        return indexed?[id]
    }

    /// How many recordings each folder holds.
    var counts: [String: Int] {
        if let counted { return counted }
        let made = RoomSessions.counts(recordings)
        counted = made
        return made
    }

    // MARK: Changes made here, ahead of the next read

    /// A read on its way may not know of this: it is done again.
    private func overtaken() {
        if isReading { generation += 1; askedAgain = true }
    }

    func add(_ files: [RoomRecordingFile]) {
        overtaken()
        recordings += files
    }

    /// A recording the list has not read yet, read on its own. False when there is none.
    @discardableResult func adopt(_ file: URL) -> Bool {
        guard find(file.path) == nil,
              var found = RoomSessions.read(file.deletingLastPathComponent(), isRecording: isRecording)
                .first(where: { $0.file.lastPathComponent == file.lastPathComponent }) else { return false }
        found.file = file
        found.people = RoomSessionsScan.people(of: file)
        disk.markers[found.folder.path] = TakeMarkerStore.read(in: found.folder)
        add([found])
        return true
    }

    /// The folder was just read again on its own.
    func replace(folder: String, with files: [RoomRecordingFile]) {
        overtaken()
        recordings = recordings.filter { $0.folder.path != folder } + files
    }

    func removeHeld(_ id: String) {
        overtaken()
        disk.held.removeAll { $0.id == id }
        counted = nil
        changed()
    }

    func remove(_ id: String) {
        overtaken()
        recordings.removeAll { $0.id == id }
    }

    func rename(_ id: String, to name: String) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        overtaken()
        recordings[index].name = name
    }
}

/// The finished rows, as last handed to a page: the page is made again many times a second, and finishing a row asks
/// the jobs, the uploads and the disk. Made again when anything said something changed, and after `longest` anyway.
struct RoomRowsAnswer {
    static let longest: TimeInterval = 2
    private var kept: [UUID?: (rooms: [SavedRoom], folder: String?, at: TimeInterval, rows: [RoomRecording])] = [:]

    mutating func forget() { kept = [:] }

    /// Nil: they are to be made again.
    func rows(of room: UUID?, rooms: [SavedRoom], folder: String?, now: TimeInterval) -> [RoomRecording]? {
        guard let found = kept[room], found.rooms == rooms, found.folder == folder, now - found.at < Self.longest else { return nil }
        return found.rows
    }

    mutating func keep(_ rows: [RoomRecording], of room: UUID?, rooms: [SavedRoom], folder: String?, now: TimeInterval) {
        kept[room] = (rooms, folder, now, rows)
    }
}

/// The list's rows as last made, for all rooms (nil) and for each one. What changes about one recording makes its
/// row again, alone.
struct RoomRowsCache {
    struct Row: Equatable {
        var row: RoomRecording
        var folder: String?
    }
    private struct Kept {
        var rooms: [SavedRoom]
        var day: Date
        var rows: [Row]
        var stale: Set<String> = []
    }
    private var kept: [UUID?: Kept] = [:]

    mutating func clear() { kept = [:] }

    /// Places and lengths came in: the rows of those that are not what they were.
    mutating func changed(_ old: RoomRecordingFacts, _ new: RoomRecordingFacts) {
        let files = Set(old.places.keys).union(new.places.keys).union(old.seconds.keys).union(new.seconds.keys)
        let ids = Set(files.filter { old.places[$0] != new.places[$0] || old.seconds[$0] != new.seconds[$0] }.map(\.path))
        guard !ids.isEmpty else { return }
        for room in kept.keys { kept[room]?.stale.formUnion(ids) }
    }

    /// `all` makes the whole list, newest first; `one` a single row of it.
    mutating func rows(of room: UUID?, rooms: [SavedRoom], day: Date, all: () -> [Row], one: (String) -> Row?) -> [Row] {
        guard var found = kept[room], found.rooms == rooms, found.day == day else {
            let made = all()
            kept[room] = Kept(rooms: rooms, day: day, rows: made)
            return made
        }
        if !found.stale.isEmpty {
            for index in found.rows.indices where found.stale.contains(found.rows[index].row.id) {
                if let again = one(found.rows[index].row.id) { found.rows[index] = again }
            }
            found.stale = []
            kept[room] = found
        }
        return found.rows
    }
}
