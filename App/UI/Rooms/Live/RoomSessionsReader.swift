//
//  RoomSessionsReader.swift
//  Greenroom Rooms
//
//  The live side of the recordings list and the Watch page: the recordings on disk, their pictures and lengths
//  (SessionThumbnails), where each one is as sharing already holds it, which one is being watched, and what a row's
//  presses do. No network. Nothing is read until a page asks (but links still owed an edit are resumed). Folders are
//  read off the main thread (RoomSessionsScan); a picture and a length are made when a row comes on screen; rows
//  are kept until something they show changes.
//

import AppKit
import AVFoundation
import Combine

@MainActor final class RoomSessionsReader {
    /// What this needs from the room store.
    struct Store {
        var rooms: () -> [SavedRoom] = { [] }
        var page: () -> RoomsPage = { .rooms }
        var show: (RoomsPage) -> Void = { _ in }
        var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
        /// What the question's "Stop sharing and delete" does; set with `ask`.
        var andStop: (@escaping () -> Void) -> Void = { _ in }
        /// Something drawn changed.
        var changed: () -> Void = {}
        var deleted: (URL) -> Void = { _ in }
        /// A new recording's folder belongs to this room.
        var keep: (UUID, String) -> Void = { _, _ in }
        /// Something went wrong that the person should read.
        var say: (String) -> Void = { _ in }
        /// Take that back: what it told of is done.
        var unsay: (String) -> Void = { _ in }
        /// A recording was deleted.
        var trashed: () -> Void = {}
        /// Sign in, and run `then` once it is done and the page is back.
        var signIn: (@escaping () -> Void) -> Void = { _ in }
    }

    let list = RoomRecordingList(roots: { AppIdentity.allRecordingsFolders },
                                         isRecording: { RoomSessionsReader.isRecording($0) })
    var recordings: [RoomRecordingFile] { list.recordings }
    var isRead: Bool { list.isRead }
    var awayDrives: [String] { list.disk.awayDrives }
    private(set) var facts = RoomRecordingFacts() { didSet { made.changed(oldValue, facts); answer.forget() } }
    private var made = RoomRowsCache()
    private var answer = RoomRowsAnswer()
    /// Rows on screen: their pictures and lengths are kept up to date.
    var onScreen: Set<String> = []
    var story: Story?
    struct Story: Equatable {
        var id: String
        var people: [String] = []
        var questions = 0
        var dots: [RoomWatchDot] = []
        var editedDots: [RoomWatchDot] = []
        var reactions: [RoomWatchReaction] = []
        var editedReactions: [RoomWatchReaction] = []
        var onlyReactions = false
    }
    /// The open room's own list is up beside its picture.
    var isListOpen = false
    /// The recording on the Watch page, kept as it was so a file that goes can be said to be missing.
    var watching: RoomRecordingFile?
    var cameFrom = RoomsPage.recordings
    var backTitle = "Recordings"
    var linkCopied = false
    /// Recordings that are only in the cloud, and the one on the Watch page.
    var away: [AccountRules.Row] = [] { didSet { made.clear(); answer.forget() } }
    var watchingAway: AccountRules.Row?
    /// The session with no full video on the Watch page.
    var watchingHeld: String?
    private lazy var backend = RoomShareBackend()
    let clips = RoomClipMaker()
    private lazy var youtubeDoor = RoomYouTubeAppDoor(coordinator: coordinator)
    lazy var youtube = RoomYouTubeUploads { [unowned self] in youtubeDoor }
    lazy var sender = RoomSender { [unowned self] in backend }
    private let lengths = RoomEditedLengths { file in
        // Looked at off the main thread.
        guard await Task.detached(priority: .utility, operation: { await RoomEditRender.hasEdit(take: file) }).value,
              let item = try? await RoomEditRender.playerItem(take: file),
              let length = try? await item.asset.load(.duration) else { return nil }
        return length.seconds
    }
    private var sharingWatch: AnyCancellable?
    var askedDownload: String?
    /// The old feedback report being read.
    var report: RoomReport?

    let coordinator: CoordinatorController
    private(set) var store: Store
    private lazy var door = RoomDeleteAppDoor(coordinator: coordinator)
    lazy var deleter = RoomRecordingDeleter(list: list, sender: sender, door: door)
    lazy var freed = RoomFreedSizes(list: list, door: door)
    private var bag: Set<AnyCancellable> = []

    init(coordinator: CoordinatorController, pages: AnyPublisher<RoomsPage, Never>, store: Store) {
        self.coordinator = coordinator
        self.store = store
        // Every "something drawn changed" makes the Send card again, before anything draws it.
        let told = store.changed
        self.store.changed = { [weak self] in
            self?.answer.forget()
            self?.sender.remake()
            told()
        }
        let opened = pages.removeDuplicates().filter { $0 == .recordings || $0 == .watch }.map { _ in () }.share()
        let saved = coordinator.$roomTakeFile.compactMap { $0 }.map { _ in () }
        let saving = coordinator.$isSavingRecording.removeDuplicates().dropFirst().map { _ in () }
        let front = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }
        let shared = NotificationCenter.default.publisher(for: .sharedSessionsChanged)
            .merge(with: NotificationCenter.default.publisher(for: .roomClipSaved)).map { _ in () }
        opened.receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &bag)
        Publishers.MergeMany([saved.eraseToAnyPublisher(), saving.eraseToAnyPublisher(),
                              front.eraseToAnyPublisher(), shared.eraseToAnyPublisher()])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshIfShowing()
                // The card can be up over a page that does not read the list.
                self?.remakeSend()
            }
            .store(in: &bag)
        // A link owed from before needs someone signed in; asked again when that changes.
        AccountStore.shared.$state.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.resumeOwed()
                self?.remakeSend()
            }
            .store(in: &bag)
        RoomStills.shared.want = { [weak self] in self?.want($0) }
        RoomStills.shared.drop = { [weak self] in self?.onScreen.remove($0) }
        let thumbnails = SessionThumbnails.shared
        thumbnails.$images.map { _ in () }.merge(with: thumbnails.$durations.map { _ in () })
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.gather() }
            .store(in: &bag)
        LibraryClient.shared.$rows.map { _ in () }.merge(with: LibraryClient.shared.$cached.map { _ in () })
            .dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.gather() }
            .store(in: &bag)
        // The account's list, asked for when a list of recordings opens.
        opened.sink { _ in
            Task { @MainActor in if AccountStore.shared.isSignedIn { await LibraryClient.shared.refresh() } }
        }.store(in: &bag)
        list.busy = { [weak coordinator] in
            var busy = RoomRecordingFolder.beingMade
            if let coordinator, coordinator.isRecording || coordinator.isSavingRecording,
               let folder = coordinator.sessionFolder { busy.insert(folder) }
            return Set(busy.map { $0.standardizedFileURL.path })
        }
        list.changed = { [weak self] in
            self?.made.clear()
            self?.answer.forget()
            self?.youtube.forget()
            self?.freed.outdated()
        }
        freed.changed = { [weak self] in self?.store.changed() }
        list.arrived = { [weak self] in self?.arrived(first: $0) }
        list.followRecovery()
        // A drive with recordings on it plugged in or taken out: the list says what is there now.
        let mounted: Notification.Name = NSWorkspace.didMountNotification
        for name in [mounted, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    self?.refreshIfShowing()
                    if name == mounted,
                       let drive = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL { self?.finishLeftOn(drive) }
                }.store(in: &bag)
        }
        deleter.page = .init(
            ask: store.ask, andStop: store.andStop, say: store.say, unsay: store.unsay,
            row: { [unowned self] found in
                let row = RoomSessions.row(found, rooms: self.store.rooms(), facts: self.facts)
                return (row.name, row.when, self.facts.places[found.file] == .sharedWithYou)
            },
            deleted: store.deleted,
            gone: { [weak self] id in
                guard let self, self.watching?.id == id || self.watchingHeld == id else { return }
                self.watchingHeld = nil
                self.watching = nil
                self.store.show(self.cameFrom)
            },
            heldName: { [unowned self] held in RoomHeld.row(held, rooms: self.store.rooms()).name },
            changed: self.store.changed,
            trashed: store.trashed)
        // A percent is on the Send card alone: no row says it.
        sender.progressed = { [weak self] file in if self?.sender.subject?.file == file { self?.store.changed() } }
        sender.warn = { [weak self] in self?.store.say($0) }
        sender.changed = { [weak self] in
            // A link may have come or gone.
            self?.forgetRows()
            self?.followSharing()
            self?.gather()
            self?.store.changed()
        }
        lengths.changed = { [weak self] in self?.gather() }
        sender.copying = { RoomSaveCopy.app.words($0) }
        RoomSaveCopy.app.changed = { [weak self] in self?.store.changed() }
        NotificationCenter.default.publisher(for: .roomEditChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let take = note.object as? URL else { return }
                self.lengths.changedEdit(take)
                if let found = self.find(take.path) { self.sender.edited(self.subject(found)) }
                if self.watching?.id == take.path { self.readStory() }
                // Recordings this one was added to are held from now: their links owe (`RoomJoined`).
                self.refresh()
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .roomEditSaved)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let take = note.object as? URL,
                      let found = self.recordings.first(where: { $0.file.path == take.path }) else { return }
                self.sender.owe(self.subject(found))
            }
            .store(in: &bag)
        RoomsEditorDoor.shared.linkNote = { [weak self] take in
            guard let self, let found = self.recordings.first(where: { $0.file.path == take.path }) else { return nil }
            return self.sender.linkNote(self.subject(found))
        }
        RoomsEditorDoor.shared.linkShared = { [weak self] take in
            guard let self, let found = self.recordings.first(where: { $0.file.path == take.path }) else { return false }
            return self.sender.holdsLink(self.subject(found))
        }
        NotificationCenter.default.publisher(for: .shareControllerLoaded)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followSharing() }
            .store(in: &bag)
        followClips(pages: pages, in: &bag)
        followAccount(in: &bag)
        followYouTube(youtubeDoor, in: &bag)
        followSharing()
        resumeOwed()
    }

    /// Copies and downloads move on while pages change. Sharing is only followed once something has touched it.
    func followSharing() {
        guard sharingWatch == nil, let share = ShareController.loaded else { return }
        sharingWatch = share.objectWillChange
            .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.gather() } }
    }

    // MARK: Reading

    private func refreshIfShowing() {
        let page = store.page()
        if isListOpen || page == .recordings || page == .watch { refresh() } else if list.isRead { list.isStale = true }
    }

    func refresh() { list.refresh() }

    /// Every row is made again when next asked for.
    func forgetRows() { made.clear(); answer.forget() }

    private func remakeSend() { if sender.subject != nil { store.changed() } }

    private func arrived(first: Bool) {
        if let id = watching?.id, let now = find(id) { watching = now }
        // A download that has arrived takes the cloud page's place.
        if let row = watchingAway, !row.mine || RoomSessions.cloudOnly([row], local: recordings).isEmpty,
           let here = recordings.last(where: { row.mine
               ? $0.libraryID == row.id || CarrierRules.packageKey(folderName: $0.folderName) == row.cloud?.key
               : ShareController.loaded?.downloadedShares[row.id] == $0.folder.path }) {
            watchingAway = nil
            watching = here
        }
        if let id = watchingHeld, list.held(id) == nil {
            watchingHeld = nil
            store.show(cameFrom)
        }
        for id in onScreen { make(id) }
        // A folder moved or renamed since the last read takes its link with it.
        if let share = ShareController.loaded {
            sender.followShared(recordings, records: records(share), notes: list.disk.cloudMarks) { subject($0) }
        }
        freed.readAgain()
        clips.want(recordings.map(\.file))
        if watching != nil { readStory() }
        gather()
        if first { store.changed() }
        for file in list.disk.owed { if let recording = find(file.path) { sender.resume(subject(recording)) } }
    }

    /// Links that Greenroom was quit on, without reading the list: only their folders.
    private func resumeOwed() {
        if isRead {
            for file in list.disk.owed { if let recording = find(file.path) { sender.resume(subject(recording)) } }
            return
        }
        let roots = AppIdentity.allRecordingsFolders
        Task.detached(priority: .utility) {
            let owing = RoomSessionsScan.owing(RoomSessionsScan.folders(in: roots))
            guard !owing.isEmpty else { return }
            let found = RoomSessionsScan.scan(owing, isRecording: Self.isRecording)
            await MainActor.run { [weak self] in
                guard let self else { return }
                for recording in found.files where found.owed.contains(recording.file) {
                    self.sender.resume(self.subject(recording, among: found.files))
                }
            }
        }
    }

    /// A row came on screen.
    private func want(_ id: String) {
        guard !id.hasPrefix(RoomSessions.cloudPrefix) else { return }
        onScreen.insert(id)
        make(id)
    }

    /// Asks for the picture and the lengths; `gather` runs when they arrive.
    func make(_ id: String) {
        if let video = list.held(id)?.videos.first { _ = SessionThumbnails.shared.image(for: video) }
        guard let file = find(id)?.file else { return }
        _ = SessionThumbnails.shared.image(for: file)
        _ = lengths.seconds(file)
    }

    nonisolated static func isRecording(_ file: URL) -> Bool {
        ScreenroomLibrary.playableExtensions.contains(file.pathExtension.lowercased())
            && !SessionClipExporter.isClip(file)
            && file.lastPathComponent != ScreenroomVideoExport.annotatedFileName
    }

    /// What is known of lengths, pictures and places, from memory and the last read: no file is looked at here.
    func gather() {
        let thumbnails = SessionThumbnails.shared
        let account = LibraryClient.shared.gridRows
        // Sharing keeps what was downloaded, so it is asked for once something is shared with you.
        let share = account.contains { !$0.mine && $0.hasPackage } ? ShareController.shared : ShareController.loaded
        if share != nil { followSharing() }
        var next = RoomRecordingFacts()
        var stills: [String: NSImage] = [:]
        let records = records(share)
        let siblings = list.counts
        let gone = RoomRecordingPlaces.GoneRows(LibraryClient.shared.gridRows)
        for recording in recordings {
            stills[recording.id] = thumbnails.images[recording.file]
            let whole = thumbnails.durations[recording.file].flatMap { $0 > 0 ? $0 : nil }
            next.seconds[recording.file] = lengths.known(recording.file) ?? whole
            let path = recording.folder.path
            next.places[recording.file] = sender.preparing.contains(recording.file)
                ? .gettingReady
                : RoomRecordingPlaces.place(recording, marker: list.disk.markers[path], recording: coordinator.isRecording,
                                            received: share?.receivedRecord(forFolder: path) != nil,
                                            copying: share?.uploadFraction(for: path), record: records[path],
                                            gone: gone.of(folder: recording.folder, libraryID: recording.libraryID,
                                                          recordID: records[path]?.sessionID))
            // Whether a link to a whole folder shows an edit: only then is it asked, without its row being up.
            if case .shared(let people) = next.places[recording.file], siblings[path, default: 0] > 1 {
                _ = lengths.seconds(recording.file)
                if lengths.isEdited(recording.file), !RoomShareEditedOnly.cloudIsEditedOnly(recording.folder) {
                    next.places[recording.file] = .sharedUnedited(people)
                }
            }
        }
        for held in list.disk.held where onScreen.contains(held.id) {
            stills[held.id] = held.videos.first.flatMap { thumbnails.images[$0] }
        }
        let cloud = isRead ? RoomSessions.cloudOnly(account, local: recordings) + RoomSessions.sharedOnly(
            account, localFolders: Set(recordings.map(\.folder.path) + list.held.map(\.folder.path)),
            downloaded: share?.downloadedShares ?? [:], hidden: share?.hiddenSessionIDs ?? []) : []
        var changed = false
        if next != facts { facts = next; changed = true }
        if cloud != away { away = cloud; changed = true }
        // A finished download is found by looking at the folders again.
        if let row = watchingAway, share?.downloadProgress[row.id] == nil, askedDownload == row.id {
            askedDownload = nil
            refresh()
        }
        RoomStills.shared.show(stills)
        // A page that shows more than the rows is told whatever changed.
        if changed || watching != nil || watchingAway != nil || sender.subject != nil { store.changed() }
        for file in list.disk.owed where records[file.deletingLastPathComponent().path] != nil {
            if let recording = find(file.path) { sender.catchUp(subject(recording)) }
        }
    }

    func records(_ share: ShareController?) -> [String: ShareRecord] {
        RoomRecordingPlaces.records(share?.records ?? [], owner: AccountStore.shared.owner?.id,
                                    deletedLinks: list.disk.deletedLinks)
    }

    func find(_ id: String) -> RoomRecordingFile? { list.find(id) }

    /// A recording was opened: the service is asked whether its videos are still there. Its answer arrives with the
    /// library's rows.
    func checkGone(_ recording: RoomRecordingFile) {
        let id = recording.libraryID
            ?? ShareController.loaded?.record(for: recording.folder.path)?.sessionID
            ?? LibraryClient.shared.gridRows.first { $0.mine && $0.cloud?.key == CarrierRules.packageKey(folderName: recording.folderName) }?.id
        if let id { checkGone(row: id) }
    }

    func checkGone(row id: String) {
        guard LibraryClient.shared.gridRows.contains(where: { $0.id == id && $0.mine }) else { return }
        Task { await LibraryClient.shared.checkGone(id) }
    }

    // MARK: What is drawn

    func rows(of room: UUID? = nil) -> [RoomRecording] {
        list.need()
        guard isRead else { return [] }
        let rooms = store.rooms()
        let folder = coordinator.sessionFolder?.path, now = ProcessInfo.processInfo.systemUptime
        if let kept = answer.rows(of: room, rooms: rooms, folder: folder, now: now) { return kept }
        let rows = finished(of: room, rooms: rooms)
        answer.keep(rows, of: room, rooms: rooms, folder: folder, now: now)
        return rows
    }

    private func finished(of room: UUID?, rooms: [SavedRoom]) -> [RoomRecording] {
        let items = made.rows(of: room, rooms: rooms, day: Calendar.current.startOfDay(for: Date()), all: {
            let here = room == nil ? recordings : recordings.filter { RoomSessions.room(of: $0, in: rooms)?.id == room }
            let there = room == nil ? away : away.filter { RoomSessions.cloudRow($0, rooms: rooms).roomID == room }
            // Beside every cloud row, so a session is not listed twice in a room either.
            let bare = RoomHeld.shown(list.held, besides: away).filter {
                room == nil || RoomHeld.row($0, rooms: rooms).roomID == room
            }
            return RoomSessions.rows(here, cloud: there, held: bare, rooms: rooms, facts: facts).map(looked)
        }, one: { id in find(id).map { looked(RoomSessions.row($0, rooms: rooms, facts: facts)) } })
        // Only a folder being recorded into or copied can refuse a delete: the rest are not asked.
        let held = coordinator.sessionFolder?.path
        let share = ShareController.loaded
        return items.map { item in
            var row = item.row
            // A length that would not read arrives after the list is made.
            if row.problem == nil, let file = find(row.id), SessionThumbnails.shared.durations[file.file] == 0 {
                row.problem = .damaged
            }
            if let folder = item.folder,
               folder == held || list.disk.markers[folder] != nil
                   || share?.uploadFraction(for: folder) != nil || JobCenter.shared.isActive(ShareController.jobID(folder))
                   || RoomDeleteAppDoor.goingToYouTube(folder) {
                if let file = find(row.id) { row.deleteBlocked = deleter.blocked(file) }
                else if let bare = list.held(row.id), !bare.loose { row.deleteBlocked = deleter.blocked(bare.folder) }
            }
            return youtube.dress(saving(row))
        }
    }

    /// A copy being saved: said where the place is, and the row's menu stops it.
    func saving(_ row: RoomRecording) -> RoomRecording {
        guard !row.cloudOnly, let words = RoomSaveCopy.app.words(URL(fileURLWithPath: row.id)) else { return row }
        var row = row
        (row.savingCopy, row.place) = (true, words)
        return row
    }

    /// What is looked at on disk once for each row made: whether the file is there, and whether it has a link.
    private func looked(_ row: RoomRecording) -> RoomRowsCache.Row {
        var row = row
        let file = find(row.id)
        if let folder = file?.folder ?? list.held(row.id).flatMap({ $0.loose ? nil : $0.folder }) {
            row.hasReport = RoomReports.has(folder)
        }
        if let file {
            row.problem = problem(of: file)
            row.hasLink = row.problem != .away && link(file) != nil
            if row.problem != nil { row.offersUploadAgain = false }
            row.clips = row.problem == .away ? 0 : RoomClipFiles.marks(of: file.file).count
        }
        return .init(row: row, folder: file?.folder.path ?? list.held(row.id)?.folder.path)
    }

    func problem(of recording: RoomRecordingFile) -> RoomWatchProblem? {
        let place = facts.places[recording.file]
        return RoomRecordingPlaces.problem(of: recording.file, saving: place == .recordingNow || place == .saving,
                                           bytes: recording.bytes, seconds: SessionThumbnails.shared.durations[recording.file])
    }

    var send: RoomSend? { sender.shown }

    /// A take the Mac died with, on a drive that was away at launch: finished now, and the list read again.
    private func finishLeftOn(_ drive: URL) {
        let roots = CrashRecoveryRules.roots(SessionFolders.roots(rooms: true), cameBackWith: drive,
                                             recording: coordinator.isRecording)
        guard !roots.isEmpty else { return }
        Task.detached(priority: .utility) {
            var found = false
            for root in roots {
                if !(await CrashRecovery.run(root: root, log: { CoordinatorController.sessionLog($0) })).isEmpty { found = true }
            }
            if found { await MainActor.run { NotificationCenter.default.post(name: .roomRecoveryEnded, object: nil) } }
        }
    }
}
