//
//  SessionLibrary.swift
//  Greenroom
//
//  One-truth Phase A (docs/specs/session-ledger.md L12): every session, in every mode, is in the account from the moment it starts. This is the
//  runtime of it on this Mac: the folder made at session start, the `library` link written into session.json when the row exists, the queue of
//  sessions that could not be added (signed out, offline) and the sheet that adds them on sign-in, and the events the Mac sends for sessions with
//  no room (public Zoom chat, Zoom reactions, clips) through an outbox file in the session folder. The decisions are `SessionLibraryRules`.
//
import Foundation

@MainActor
final class SessionLibrary: ObservableObject {
    static let shared = SessionLibrary()

    /// `Application Support/Greenroom Rooms`.
    nonisolated static var supportFolder: URL {
        let base = AppIdentity.supportFolder
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    static let outboxName = "library.outbox.jsonl"
    static let outsideChatName = "chat.jsonl"
    static let outsideReactionsName = "reactions.jsonl"

    /// Sessions waiting to be added to the account, and whether the sheet that adds them is up.
    @Published private(set) var pending: [SessionLibraryRules.Pending] = []
    @Published var sheetUp = false

    /// The running session.
    private(set) var folder: URL?
    private var mode: SessionLibraryRules.Mode = .meeting
    private var title = ""
    private var startedAt = Date()
    /// The scheduled session this one is (S14), and the Zoom meeting it runs in (S17); both nil for an unscheduled start.
    private var scheduledID: String?
    private var zoomID: String?
    private var takes = 0
    /// Recording time of the running take, nil when none rolls (set by the coordinator).
    var takeClock: (() -> Int?)?
    private var reactions = SessionLibraryRules.ReactionCounter()
    private var flushing = Set<String>()
    private var discards: [String] = []
    private var discardOwners: [String: String] = [:]
    /// Who was signed in when the running session began.
    private var sessionOwner: String?

    /// The waiting sessions the signed-in account is asked about.
    var offered: [SessionLibraryRules.Pending] { SessionLibraryRules.offered(pending, account: AccountStore.shared.owner?.id) }

    /// Signed out: nothing queued is lost, the sheet just closes.
    func accountLeft() { sheetUp = false }

    private var queueURL: URL { Self.supportFolder.appendingPathComponent("library-queue.json") }

    private init() { loadQueue() }

    // MARK: Session start and end

    /// A session has started: its folder is made now (not at the first recording), its mode written, and its row made when someone is signed in.
    /// Signed out, or the call failing, puts it in the queue. A Stage session passes `makesRow: false`: its room row is made with the room.
    func sessionBegan(folder: URL, mode: SessionLibraryRules.Mode, typedTitle: String?, startedAt: Date, makesRow: Bool = true) {
        self.folder = folder; self.mode = mode; self.startedAt = startedAt; takes = 0
        reactions = SessionLibraryRules.ReactionCounter()
        sessionOwner = AccountStore.shared.isSignedIn ? AccountStore.shared.owner?.id : nil
        scheduledID = nil; zoomID = nil
        if mode == .meeting {   // a Stage's chosen session goes with its room save (QuestionsService)
            scheduledID = CrewInviteClient.shared.takeChosen()
            if let c = CoordinatorController.shared, !c.guestJoinPresent, c.startMeetingMode == .join, !c.meetingNumberDigits.isEmpty { zoomID = c.meetingNumberDigits }
        }
        title = Self.defaultTitle(typed: typedTitle, mode: mode, at: startedAt)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var meta = SessionMetadata.load(in: folder)
        meta.mode = mode.rawValue
        if mode != .meeting, meta.kind == nil { meta.kind = (mode == .stage ? SessionMetadata.Kind.stage : SessionMetadata.Kind.recording).rawValue }
        if let typed = typedTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty, meta.title == nil { meta.title = typed }
        meta.save(in: folder)
        guard makesRow else { return }
        Task { await self.makeRow(folder: folder) }
    }

    static func defaultTitle(typed: String?, mode: SessionLibraryRules.Mode, at: Date) -> String {
        if let t = typed?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        let f = DateFormatter(); f.dateFormat = "d MMM, HH:mm"
        return "\(mode.label) \u{00B7} \(f.string(from: at))"
    }

    private func makeRow(folder: URL) async {
        let meta = SessionMetadata.load(in: folder)
        if meta.library != nil || meta.localOnly == true { return }
        let key = CarrierRules.packageKey(folderName: folder.lastPathComponent)
        let result = await LibraryClient.shared.makeRow(key: key, title: meta.title ?? title, started: startedAt, mode: mode, session: scheduledID, zoomMeetingId: zoomID)
        switch result {
        case .made(let id): link(folder: folder, id: id, key: key); flush(folder)
        case .notNow: enqueue(folder: folder, key: key, title: meta.title ?? title)
        }
    }

    /// A Stage session's room row has been made (`QuestionsService`): this folder is that row.
    func roomRowMade(id: String) {
        guard let folder, mode == .stage else { return }
        link(folder: folder, id: id, key: CarrierRules.packageKey(folderName: folder.lastPathComponent))
        flush(folder)
    }

    private func link(folder: URL, id: String, key: String) {
        var meta = SessionMetadata.load(in: folder)
        meta.library = LibraryLink(id: id, key: key, rev: meta.library?.rev)
        meta.save(in: folder)
        pending = SessionLibraryRules.queueRemoving(pending, paths: [folder.path]); saveQueue()
    }

    private func enqueue(folder: URL, key: String, title: String) {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        pending = SessionLibraryRules.queueAdding(pending, .init(path: folder.path, key: key, title: title, started: startedAt, ended: nil, mode: mode.rawValue, session: scheduledID, zoomMeetingId: zoomID, owner: sessionOwner))
        saveQueue()
    }

    /// The session is over and its folder kept something: the row gets its end (the same call, the same row). Not for an empty session.
    /// `closesRow`: a Stage session with no questions session (a room) has nothing else to end its row.
    func sessionEnded(folder: URL, closesRow: Bool = false) {
        let ended = Date()
        var meta = SessionMetadata.load(in: folder)
        // Only a room closes its own row; a recording in its folder marks it as a room's.
        if closesRow, meta.roomRecording != true, RoomRecordingFolder.holdsRecording(folder) {
            meta.roomRecording = true
            meta.save(in: folder)
        }
        let room = meta.roomRecording == true
        let m = SessionLibraryRules.Mode.of(mode: meta.mode, kind: meta.kind)
        let started = self.folder == folder ? startedAt : ((try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? ended)
        let heading = meta.title ?? title
        let session = self.folder == folder ? scheduledID : nil, zoom = self.folder == folder ? zoomID : nil
        let owner = self.folder == folder ? sessionOwner : pending.first { $0.path == folder.path }?.owner
        if self.folder == folder { self.folder = nil }
        flush(folder)
        // A room's End session is saved with the room (`QuestionsService.closeSession`); one that never got its row is queued like the rest.
        if m == .stage, meta.library != nil, !closesRow { return }
        Task {
            if meta.library != nil {
                // Another account signed in during the session: its row is closed when the owner is back (closeOrphans).
                if AccountRules.waits(owner: owner, current: AccountStore.shared.owner?.id) { return }
                _ = await LibraryClient.shared.makeRow(key: CarrierRules.packageKey(folderName: folder.lastPathComponent), title: heading, started: started, ended: ended, mode: m, session: session, zoomMeetingId: zoom, roomRecording: room)
            } else if meta.localOnly != true {
                pending = SessionLibraryRules.queueAdding(pending, .init(path: folder.path, key: CarrierRules.packageKey(folderName: folder.lastPathComponent), title: heading, started: started, ended: ended, mode: m.rawValue, session: session, zoomMeetingId: zoom, owner: owner))
                saveQueue()
            }
        }
    }

    /// An empty session's folder was removed: it leaves the queue, and its row (if one was made) goes too.
    func folderRemoved(path: String, link: LibraryLink?) {
        if self.folder?.path == path { self.folder = nil }
        pending = SessionLibraryRules.queueRemoving(pending, paths: [path]); saveQueue()
        guard let link else { return }
        Task {
            if await !LibraryClient.shared.discardRow(id: link.id) {
                self.discards.append(link.id)
                self.discardOwners[link.id] = AccountStore.shared.queueOwner?.id
                self.saveQueue()
            }
        }
    }

    func takeBegan() { takes += 1 }

    // MARK: Events

    private var take: (no: Int, ms: Int)? {
        guard takes >= 1, let ms = takeClock?() else { return nil }
        return (takes, ms)
    }

    /// Public Zoom chat. Outside a recording it is also kept in the session's own `chat.jsonl`. Never a private message.
    func publicChat(id: String, from: String, text: String, at: Date, isPrivate: Bool) {
        guard let folder, !isPrivate else { return }
        let t = take
        if t == nil, let line = SessionLibraryRules.outsideChatLine(from: from, text: text, at: at, isPrivate: false) { append(line: line, named: Self.outsideChatName, in: folder) }
        // Outside a take the line stays in the local chat log only (live-truth C): the service takes items only while a take is open.
        guard LiveTruthRules.cloudAccepts(takeOpen: t != nil) else { return }
        if let item = SessionLibraryRules.chatItem(cid: "chat-" + id, from: from, text: text, at: at, take: t, isPrivate: false) { send(item, folder: folder) }
    }

    func zoomReaction(emoji: String, from: String, at: Date = Date()) {
        guard let folder else { return }
        let t = take
        if t == nil, let line = SessionLibraryRules.outsideReactionLine(emoji: emoji, from: from, at: at) { append(line: line, named: Self.outsideReactionsName, in: folder) }
        guard LiveTruthRules.cloudAccepts(takeOpen: t != nil) else { return }
        if let item = reactions.add(emoji: emoji, at: at, take: t, cid: "zr-" + UUID().uuidString) { send(item, folder: folder) }
    }

    func clipMarked(id: UUID, markedAt: Date, startMs: Int, endMs: Int) {
        guard let folder, takes >= 1,
              let item = SessionLibraryRules.clipItem(cid: "clip-" + id.uuidString, clipID: id.uuidString, markedAt: markedAt, takeNo: takes, startMs: startMs, endMs: endMs) else { return }
        send(item, folder: folder)
    }

    private func append(line: Data, named name: String, in folder: URL) {
        let url = folder.appendingPathComponent(name)
        var d = line; d.append(UInt8(ascii: "\n"))
        if let h = try? FileHandle(forWritingTo: url) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: d) }
        else { try? d.write(to: url, options: .atomic) }
    }

    private func send(_ new: SessionLibraryRules.Item, folder: URL) {
        var item = new
        item.owner = AccountStore.shared.queueOwner?.id
        append(line: Data(SessionLibraryRules.encodeOutbox([item]).trimmingCharacters(in: .newlines).utf8), named: Self.outboxName, in: folder)
        flush(folder)
    }

    /// Sends what waits in a folder's outbox for this account, oldest first; the first that does not get through stops the line (the next call tries it again).
    func flush(_ folder: URL) {
        guard AccountStore.shared.isSignedIn, let account = AccountStore.shared.owner?.id, !flushing.contains(folder.path),
              let link = SessionMetadata.load(in: folder).library else { return }
        let url = folder.appendingPathComponent(Self.outboxName)
        guard let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return }
        flushing.insert(folder.path)
        Task {
            defer { self.flushing.remove(folder.path) }
            func read() -> [SessionLibraryRules.Item] { SessionLibraryRules.decodeOutbox((try? String(contentsOf: url, encoding: .utf8)) ?? "") }
            func write(_ items: [SessionLibraryRules.Item]) {
                if items.isEmpty { try? FileManager.default.removeItem(at: url) }
                else { try? Data(SessionLibraryRules.encodeOutbox(items).utf8).write(to: url, options: .atomic) }
            }
            while true {
                let items = SessionLibraryRules.stamped(read(), owner: account)
                write(items)
                guard let item = SessionLibraryRules.next(items, account: account) else { return }
                guard let status = await LibraryClient.shared.postEvent(rowID: link.id, item: item), SessionLibraryRules.settles(status: status),
                      AccountStore.shared.owner?.id == account else { return }
                var rest = read()
                if let i = rest.firstIndex(where: { $0.cid == item.cid }) { rest.remove(at: i) }
                write(rest)
            }
        }
    }

    // MARK: Signing in, launching

    /// After sign-in and at launch: leftovers go out, and the sheet is offered when sessions wait.
    func accountReady() {
        Task {
            LibrarySync.shared.start()
            await LibrarySync.shared.sync()   // outbox, both lists, the one-time migration (folders get their ids before the sheet counts them)
            let account = AccountStore.shared.owner?.id
            for id in discards where AccountRules.mayRun(owner: discardOwners[id], current: account, serverChecks: true) {
                if await LibraryClient.shared.discardRow(id: id) { discards.removeAll { $0 == id }; discardOwners[id] = nil }
            }
            // Queued sessions whose folder is gone leave the queue; one that already has a row (made meanwhile) too.
            pending = pending.filter { FileManager.default.fileExists(atPath: $0.path) && SessionMetadata.load(in: URL(fileURLWithPath: $0.path)).library == nil
                && SessionMetadata.load(in: URL(fileURLWithPath: $0.path)).localOnly != true }
            saveQueue()
            resumeOutboxes()
            await closeOrphans()
            sheetUp = SessionLibraryRules.offersSheet(signedIn: AccountStore.shared.isSignedIn, queue: offered)
        }
    }

    /// Rows of this Mac that are still open while it runs no session (the app was quit, crashed or the service restarted): closed with the end of the
    /// folder's last take (live-truth.md LT25). Runs at launch and at sign-in, after the lists are fresh.
    func closeOrphans() async {
        guard AccountStore.shared.isSignedIn, LibraryClient.shared.loaded else { return }
        let dirs = SessionFolders.folders(in: SessionFolders.roots(rooms: RoomsSurface.isOn))
        let facts = dirs.map { SessionLibraryRules.FolderFacts(path: $0.path, linkID: SessionMetadata.load(in: $0).library?.id, lastTakeEnd: Self.lastTakeEnd(in: $0)) }
        let running = CoordinatorController.shared?.isRunning ?? false
        let list = SessionLibraryRules.orphans(rows: LibraryClient.shared.rows, folders: facts, runningPaths: folder.map { [$0.path] } ?? [], sessionRunning: running || folder != nil)
        guard !list.isEmpty else { return }
        for o in list { _ = await LibraryClient.shared.closeRow(id: o.id, ended: o.ended) }
        await LibraryClient.shared.refresh()
    }

    /// The newest modification time among a folder's recordings: when the last take stopped writing.
    private static func lastTakeEnd(in folder: URL) -> Date? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { ["mp4", "mov", "m4a", "wav"].contains($0.pathExtension.lowercased()) }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    private func resumeOutboxes() {
        for f in SessionFolders.folders(in: SessionFolders.roots(rooms: RoomsSurface.isOn)) where FileManager.default.fileExists(atPath: f.appendingPathComponent(Self.outboxName).path) { flush(f) }
    }

    /// The sheet's answer: ticked sessions get their rows, unticked are marked local-only for good.
    func resolveSheet(ticked: Set<String>) {
        let parts = SessionLibraryRules.partition(offered, ticked: ticked)
        sheetUp = false
        for p in parts.localOnly {
            let f = URL(fileURLWithPath: p.path)
            var m = SessionMetadata.load(in: f); m.localOnly = true; m.save(in: f)
        }
        pending = SessionLibraryRules.queueRemoving(pending, paths: Set(parts.localOnly.map(\.path))); saveQueue()
        Task {
            for p in parts.add {
                let f = URL(fileURLWithPath: p.path)
                let m = SessionLibraryRules.Mode(rawValue: p.mode) ?? .meeting
                if case .made(let id) = await LibraryClient.shared.makeRow(key: p.key, title: p.title, started: p.started, ended: p.ended, mode: m, session: p.session, zoomMeetingId: p.zoomMeetingId, roomRecording: m == .record && SessionMetadata.load(in: f).roomRecording == true) {
                    link(folder: f, id: id, key: p.key); flush(f)
                }
            }
            await LibraryClient.shared.refresh()
        }
    }

    // MARK: The queue file

    private struct QueueFile: Codable { var pending: [SessionLibraryRules.Pending]; var discards: [String]?; var discardOwners: [String: String]? }

    private func loadQueue() {
        guard let data = try? Data(contentsOf: queueURL) else { return }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        if let q = try? d.decode(QueueFile.self, from: data) { pending = q.pending; discards = q.discards ?? []; discardOwners = q.discardOwners ?? [:] }
    }

    private func saveQueue() {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        if let data = try? e.encode(QueueFile(pending: pending, discards: discards, discardOwners: discardOwners)) { try? data.write(to: queueURL, options: .atomic) }
    }
}
