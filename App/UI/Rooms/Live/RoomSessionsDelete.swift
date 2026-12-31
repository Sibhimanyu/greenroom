//
//  RoomSessionsDelete.swift
//  Greenroom Rooms
//
//  Delete of one recording: when it is refused, what is asked, and what goes. Everything goes to the Trash, through
//  `RoomDeleteDoor`. Test-compiled.
//

import Foundation

/// What holds a recording's folder now.
struct RoomFolderUse: Equatable {
    /// The session the app is on.
    var held = false
    var roomIsOpen = false
    var busy = false
    /// Being copied to the cloud, waiting its turn to be, or going to YouTube.
    var copying = false
}

/// What Delete needs from the app.
@MainActor protocol RoomDeleteDoor: AnyObject {
    func use(of folder: URL) -> RoomFolderUse
    /// The clip files cut from a recording; asked off the main thread too.
    var clipFiles: @Sendable (URL) -> [URL] { get }
    /// The cloud has a finished copy of this folder.
    func hasCloudCopy(_ folder: String) -> Bool
    func trash(folder: URL)
    func trash(files: [URL])
    func isSavingCopy(of file: URL) -> Bool
    func stopSavingCopy(of file: URL)
}

extension RoomDeleteDoor {
    func isSavingCopy(of file: URL) -> Bool { false }
    func stopSavingCopy(of file: URL) {}
}

enum RoomDeleteRules {
    /// Why this cannot be deleted now. `beingRecorded`: a running copy of the app has a take open in the folder.
    static func blocked(_ use: RoomFolderUse, beingRecorded: Bool) -> String? {
        if use.copying { return "It is still being uploaded." }
        if beingRecorded || !RoomSessionRules.mayDeleteSession(held: use.held, roomIsOpen: use.roomIsOpen,
                                                               busy: use.busy, uploading: false) {
            return "Stop recording first."
        }
        return nil
    }

    /// What deleting this one of `all` takes. Delete and the size beside it both ask here.
    static func removal(of recording: RoomRecordingFile, among all: [RoomRecordingFile],
                        clips: (URL) -> [URL]) -> RoomRecordingRemoval {
        let others = all.filter { $0.folder.path == recording.folder.path && $0.id != recording.id }.map(\.file)
        return RoomSessions.removal(of: recording.file, others: others, clipExports: clips)
    }

    /// By recording: the bytes its Delete would free. Reads the disk: not for the main thread.
    static func freed(_ all: [RoomRecordingFile], clips: (URL) -> [URL]) -> [String: Int64] {
        let folders = Dictionary(grouping: all, by: \.folder.path)
        return Dictionary(all.map { ($0.id, RoomSessions.bytes(of: removal(of: $0, among: folders[$0.folder.path] ?? [],
                                                                          clips: clips))) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// A marker whose app is gone is left over from a crash.
    static func beingRecorded(_ folder: URL) -> Bool {
        guard let marker = TakeMarkerStore.read(in: folder) else { return false }
        return kill(marker.pid, 0) == 0
    }
}

@MainActor final class RoomRecordingDeleter {
    struct Page {
        var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
        /// What the question's "Stop sharing and delete" does; set with `ask`.
        var andStop: (@escaping () -> Void) -> Void = { _ in }
        var say: (String) -> Void = { _ in }
        var unsay: (String) -> Void = { _ in }
        /// The row as the list shows it: its name, when, and whether it was sent to this person.
        var row: (RoomRecordingFile) -> (name: String, when: String, received: Bool) = { _ in ("", "", false) }
        /// It is gone from disk.
        var deleted: (URL) -> Void = { _ in }
        /// Its row is gone, by this Delete or another's.
        var gone: (String) -> Void = { _ in }
        /// The name its row goes by.
        var heldName: (RoomHeldSession) -> String = { RoomHeld.name(of: $0, room: nil) }
        var changed: () -> Void = {}
        /// One recording went to the Trash.
        var trashed: () -> Void = {}
    }

    private let list: RoomRecordingList
    private let sender: RoomSender
    private let door: RoomDeleteDoor
    var page = Page()

    init(list: RoomRecordingList, sender: RoomSender, door: RoomDeleteDoor) {
        (self.list, self.sender, self.door) = (list, sender, door)
    }

    func blocked(_ recording: RoomRecordingFile) -> String? {
        RoomDeleteRules.blocked(door.use(of: recording.folder),
                                beingRecorded: RoomDeleteRules.beingRecorded(recording.folder))
    }

    func blocked(_ folder: URL) -> String? {
        RoomDeleteRules.blocked(door.use(of: folder), beingRecorded: RoomDeleteRules.beingRecorded(folder))
    }

    /// A session with no full video: its whole folder goes. Never the loose videos of a recordings folder.
    private func askHeld(_ held: RoomHeldSession) {
        guard !held.loose else { return }
        if let why = blocked(held.folder) { return page.say(why) }
        let row = RoomHeld.row(held, rooms: [])
        let question = RoomHeld.deleteQuestion(name: page.heldName(held), when: row.when,
                                               inCloud: held.libraryID != nil || door.hasCloudCopy(held.folder.path))
        ask(question, delete: { [weak self] in self?.delete(held: held) }, stopAndDelete: {})
    }

    private func delete(held: RoomHeldSession) {
        if let why = blocked(held.folder) { return page.say(why) }
        // Read again: a recording may have arrived in it while the question was up.
        guard RoomSessions.read(held.folder, isRecording: list.isRecording).isEmpty else { return list.refresh() }
        door.trash(folder: held.folder)
        if FileManager.default.fileExists(atPath: held.folder.path) {
            page.say("That could not be moved to the Trash. Delete it in Finder instead.")
        } else {
            list.removeHeld(held.id)
            page.deleted(held.folder)
            page.gone(held.id)
            page.trashed()
        }
        page.changed()
        list.refresh()
    }

    private func removal(_ recording: RoomRecordingFile) -> RoomRecordingRemoval {
        RoomDeleteRules.removal(of: recording, among: list.recordings, clips: door.clipFiles)
    }

    func ask(_ id: String) {
        if let held = list.held(id) { return askHeld(held) }
        guard let found = list.find(id) else { return }
        if let why = blocked(found) { return page.say(why) }
        let row = page.row(found)
        // Any copy that was ever finished, whatever the row's place says today.
        let inCloud = found.libraryID != nil || door.hasCloudCopy(found.folder.path)
        let watched = row.received ? RoomStillWatched() : sender.watched([found.file])
        ask(RoomSessions.deleteQuestion(name: row.name, when: row.when, removal: removal(found), inCloud: inCloud,
                                        editedOnly: RoomShareEditedOnly.cloudIsEditedOnly(found.folder), watched: watched,
                                        savingCopy: door.isSavingCopy(of: found.file),
                                        editorWork: RoomEditModel.isAtWork(with: found.file),
                                        usedBy: list.recordings.filter { RoomJoined.uses($0.file, found.file) }
                                            .map { page.row($0).name }),
            delete: { [weak self] in
                guard RoomSender.anyone(of: found.file) != nil else { self?.delete(id); return }
                // The cloud copy stays, so a link open to anyone is turned off first.
                self?.turningLinkOff()
                Task { [weak self] in
                    guard let self else { return }
                    let off = await self.sender.endAnyone(found.file)
                    self.turnedOff()
                    if off { return self.delete(id) }
                    self.page.ask(RoomAskFirst.anyoneNotStopped) { [weak self] in self?.ask(id) }
                }
            },
            stopAndDelete: { [weak self] in self?.stopSharing([found.file]) { self?.delete(id) } })
    }

    private func ask(_ question: RoomDeleteQuestion, delete: @escaping () -> Void, stopAndDelete: @escaping () -> Void) {
        page.andStop(stopAndDelete)
        page.ask(question, delete)
    }

    /// Stops the shares, then deletes; when that fails, says why and deletes nothing.
    func stopSharing(_ files: [URL], thenDelete delete: @escaping () -> Void) {
        turningLinkOff()
        Task { [weak self] in
            guard let self, let why = await self.sender.stopSharing(files, thenDelete: {
                self.turnedOff()
                delete()
            }) else { return }
            self.turnedOff()
            self.ask(RoomStillWatched.notStopped(why), delete: { [weak self] in self?.stopSharing(files, thenDelete: delete) },
                     stopAndDelete: {})
        }
    }

    /// Said for as long as it takes: nothing else moves meanwhile.
    private func turningLinkOff() {
        page.say(RoomListToast.turningOff)
        page.changed()
    }

    private func turnedOff() {
        page.unsay(RoomListToast.turningOff)
        page.changed()
    }

    private func delete(_ id: String) {
        // Read and checked again: a recording may have started while the question was up.
        guard let kept = list.find(id) else { return }
        // Already gone, by Finder or another window: the list catches up.
        if !FileManager.default.fileExists(atPath: kept.file.path) {
            sender.forget(kept.file)
            list.remove(id)
            page.gone(id)
            page.changed()
            return list.refresh()
        }
        let others = RoomSessions.read(kept.folder, isRecording: list.isRecording)
        guard others.contains(where: { $0.file.lastPathComponent == kept.file.lastPathComponent }) else { return }
        if let why = blocked(kept) { return page.say(why) }
        list.replace(folder: kept.folder.path, with: others.map { one in
            var one = one
            // Paths as the list has them.
            one.file = kept.folder.appendingPathComponent(one.file.lastPathComponent)
            return one
        })
        let going = removal(kept)
        // Before it goes, so that nothing still to be sent goes to the Trash with it and comes back with it.
        sender.forget(kept.file)
        // Said in the question: a copy being saved from it is stopped first.
        door.stopSavingCopy(of: kept.file)
        RoomEditModel.stopWork(with: kept.file)
        switch going {
        case .folder(let folder): door.trash(folder: folder)
        case .files(let files): door.trash(files: files)
        }
        if FileManager.default.fileExists(atPath: kept.file.path) {
            page.say("That could not be moved to the Trash. Delete it in Finder instead.")
        } else {
            list.remove(id)
            page.deleted(kept.file)
            page.gone(id)
            page.trashed()
        }
        page.changed()
        list.refresh()
    }
}

/// What each recording's Delete would free, for the list sorted by size. Worked out off the main thread, and only
/// while the list is sorted so.
@MainActor final class RoomFreedSizes {
    /// By recording; nil until it is worked out.
    private(set) var bytes: [String: Int64]?
    private var stale = true
    private var working: Task<Void, Never>?
    private var visit = 0
    private let list: RoomRecordingList
    private let door: RoomDeleteDoor
    var changed: () -> Void = {}

    init(list: RoomRecordingList, door: RoomDeleteDoor) { (self.list, self.door) = (list, door) }

    /// Largest first, each saying what it frees; as they come until that is known.
    func sorted(_ rows: [RoomRecording]) -> [RoomRecording] {
        need()
        guard let bytes else { return rows }
        return RoomShownRules.largestFirst(rows) { bytes[$0] ?? 0 }
    }

    /// The recordings on disk are not what they were.
    func outdated() { stale = true }

    /// The list has been read again: worked out again, if it is sorted by size.
    func readAgain() { if bytes != nil || working != nil { need() } }

    /// No longer sorted by size.
    func drop() {
        visit += 1
        (bytes, stale, working) = (nil, true, nil)
    }

    private func need() {
        guard stale, working == nil, !list.recordings.isEmpty || !list.held.isEmpty else { return }
        stale = false
        let (all, clips, asked) = (list.recordings, door.clipFiles, visit)
        let bare = list.held.filter { !$0.loose }
        working = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                var found = RoomDeleteRules.freed(all, clips: clips)
                for held in bare { found[held.id] = RoomSessions.bytes(of: .folder(held.folder)) }
                return found
            }.value
            guard let self, self.visit == asked else { return }
            self.working = nil
            if self.bytes != found {
                self.bytes = found
                self.changed()
            }
            if self.stale { self.need() }
        }
    }

    /// For tests.
    func settled() async { while let task = working { await task.value } }
}
