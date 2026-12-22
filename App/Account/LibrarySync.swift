//
//  LibrarySync.swift
//  Greenroom
//
//  Phase C of one-truth (docs/specs/library-sync.md): the runtime of rename, delete everywhere, Recently deleted and the migration on this Mac.
//  Writes go through `Application Support/Greenroom/library-outbox.jsonl` (replayed at launch, at sign-in and when the network returns); a
//  refresh brings other Macs' renames into session.json and unlinks folders of sessions deleted from the cloud. Every
//  decision is in `LibrarySyncRules`.
//
import Foundation
import Network

@MainActor
final class LibrarySync: ObservableObject {
    static let shared = LibrarySync()

    /// A line for the page when a delete could not move the folder.
    @Published var problem: String?

    private var outbox: [LibrarySyncRules.OutboxItem] = []
    private var replaying = false
    private var syncing = false
    private var monitor: NWPathMonitor?
    private var wasOnline = true

    private var outboxURL: URL { SessionLibrary.supportFolder.appendingPathComponent("library-outbox.jsonl") }
    private var trashMemoryURL: URL { SessionLibrary.supportFolder.appendingPathComponent("library-trash-urls.json") }
    private var migratedURL: URL { SessionLibrary.supportFolder.appendingPathComponent("library-migrated.json") }

    private init() {
        outbox = LibrarySyncRules.decode((try? String(contentsOf: outboxURL, encoding: .utf8)) ?? "")
    }

    /// Starts watching the network (once): when it comes back, the outbox goes out and the lists refresh.
    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                if online, !self.wasOnline { await self.sync() }
                self.wasOnline = online
            }
        }
        m.start(queue: DispatchQueue(label: "greenroom.librarysync"))
        monitor = m
    }

    var pendingIDs: Set<String> { Set(outbox.map(\.id)) }

    // MARK: The outbox

    private func saveOutbox() {
        if outbox.isEmpty { try? FileManager.default.removeItem(at: outboxURL) }
        else { try? Data(LibrarySyncRules.encode(outbox).utf8).write(to: outboxURL, options: .atomic) }
    }

    private func enqueue(_ new: LibrarySyncRules.OutboxItem) {
        var item = new
        item.owner = AccountStore.shared.queueOwner?.id
        outbox = LibrarySyncRules.enqueue(outbox, item)
        saveOutbox()
        Task { await replay() }
    }

    /// Sends what waits of this account's, oldest first; the first that does not get through stops the line.
    func replay() async {
        guard !replaying, AccountStore.shared.isSignedIn, let account = AccountStore.shared.owner?.id else { return }
        replaying = true
        defer { replaying = false }
        var changed = false
        let stamped = LibrarySyncRules.stamped(outbox, owner: account)
        if stamped != outbox { outbox = stamped; saveOutbox() }
        while let item = LibrarySyncRules.next(outbox, account: account) {
            let answer = await LibraryClient.shared.send(item)
            // An answer that came after the account changed says nothing about this item.
            if answer == .keep || AccountStore.shared.owner?.id != account { break }
            outbox.removeAll { $0.cid == item.cid }
            switch answer {
            case .done(let rev):
                if let rev { outbox = LibrarySyncRules.rebased(outbox, id: item.id, rev: rev); setRev(rev, forID: item.id) }
            case .conflict(let title, let rev):
                setTitle(title, rev: rev, forID: item.id)
                outbox = LibrarySyncRules.rebased(outbox, id: item.id, rev: rev)
                ToastController.show(LibrarySyncRules.renamedElsewhere(title), detail: nil)
            default: break
            }
            changed = true
            saveOutbox()
        }
        if changed {
            await LibraryClient.shared.refresh()
            await LibraryClient.shared.refreshTrashed()
            apply()
            NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
        }
    }

    // MARK: Folders by library id

    private var folders: [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(at: SessionFolders.recordingsDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return names.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    private func folder(forID id: String) -> URL? { folders.first { SessionMetadata.load(in: $0).library?.id == id } }

    private func setRev(_ rev: Int, forID id: String) {
        guard let f = folder(forID: id) else { return }
        var m = SessionMetadata.load(in: f)
        m.library?.rev = rev
        m.save(in: f)
    }

    private func setTitle(_ title: String, rev: Int, forID id: String) {
        guard let f = folder(forID: id) else { return }
        var m = SessionMetadata.load(in: f)
        m.title = title
        m.library?.rev = rev
        m.save(in: f)
    }

    // MARK: Rename

    /// The card's rename: session.json now, the account through the outbox. Not signed in or no row yet: only session.json.
    func rename(folder: URL, to typed: String) {
        SessionMetadata.rename(folder: folder, to: typed)
        let meta = SessionMetadata.load(in: folder)
        guard let link = meta.library, let title = meta.title, !title.isEmpty else { return }
        let rev = LibraryClient.shared.rows.first { $0.id == link.id }?.rev ?? link.rev
        enqueue(LibrarySyncRules.rename(cid: UUID().uuidString, id: link.id, title: title, baseRev: link.rev ?? rev))
    }

    // MARK: Delete everywhere, Restore, Delete now

    /// Delete the cloud row through the outbox and keep the local folder. Without a row, do not delete anything.
    @discardableResult
    func deleteEverywhere(id: String, folder: URL?) -> String? {
        guard LibrarySyncRules.canDeleteFromCloud(id: id) else {
            problem = "The cloud session isn’t available yet. Try again."
            return problem
        }
        if let folder, !unlink(folder, id: id) {
            problem = "Couldn’t keep the local copy. Try again."
            return problem
        }
        LibraryClient.shared.hideLocally(id: id)
        enqueue(LibrarySyncRules.OutboxItem(cid: UUID().uuidString, op: .trash, id: id, title: nil, baseRev: nil))
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
        return nil
    }

    func restore(id: String) {
        enqueue(LibrarySyncRules.OutboxItem(cid: UUID().uuidString, op: .restore, id: id, title: nil, baseRev: nil))
        Task {
            await replay()
            await sync()
            var memory = loadTrashMemory()
            if let m = memory[id],
               let move = LibrarySyncRules.putBack(trashedAt: m.trashed, originalPath: m.original, exists: { FileManager.default.fileExists(atPath: $0) }) {
                try? FileManager.default.moveItem(atPath: move.from, toPath: move.to)
            }
            memory[id] = nil; saveTrashMemory(memory)
            NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
        }
    }

    func deleteNow(id: String) {
        Task { _ = await LibraryClient.shared.purge(id: id); var m = loadTrashMemory(); m[id] = nil; saveTrashMemory(m) }
    }

    private struct TrashMemory: Codable { var original: String; var trashed: String? }
    private func loadTrashMemory() -> [String: TrashMemory] {
        (try? Data(contentsOf: trashMemoryURL)).flatMap { try? JSONDecoder().decode([String: TrashMemory].self, from: $0) } ?? [:]
    }
    private func saveTrashMemory(_ m: [String: TrashMemory]) {
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: trashMemoryURL, options: .atomic) }
    }

    // MARK: Refresh

    /// The outbox first, then both lists, then what the lists mean for this Mac's folders.
    func sync() async {
        // Offline at the first launch after linking: who is signed in is still to be asked.
        if AccountStore.shared.isSignedIn, AccountStore.shared.owner == nil { await AccountStore.shared.refresh() }
        guard AccountStore.shared.isSignedIn, !syncing else { return }
        syncing = true
        defer { syncing = false }
        await replay()
        await LibraryClient.shared.refresh()
        await LibraryClient.shared.refreshTrashed()
        await migrateOnce()
        apply()
    }

    /// Other Macs' renames come into session.json; cloud deletions leave local folders in place.
    private func apply() {
        let client = LibraryClient.shared
        guard client.loaded, client.listProblem == nil else { return }
        let all = folders
        let outbox = self.outbox.filter { !AccountRules.waits(owner: $0.owner, current: AccountStore.shared.owner?.id) }
        let live = Set(client.rows.filter(\.mine).map(\.id))
        var relinked = false
        for folder in all {
            var meta = SessionMetadata.load(in: folder)
            if let link = LibrarySyncRules.restoredLink(meta.deletedCloudLink, live: live, outbox: outbox) {
                meta.library = link; meta.deletedCloudLink = nil; meta.deletedFromCloud = nil; meta.localOnly = nil
                if meta.save(in: folder) { relinked = true }
            }
        }
        if relinked { NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil) }
        let states = all.map { f -> LibrarySyncRules.FolderState in
            let m = SessionMetadata.load(in: f)
            return .init(path: f.path, link: m.library, title: m.title)
        }
        for u in LibrarySyncRules.folderUpdates(rows: client.rows, folders: states, outbox: outbox) {
            let f = URL(fileURLWithPath: u.path)
            var m = SessionMetadata.load(in: f)
            m.title = u.title; m.library?.rev = u.rev
            m.save(in: f)
        }
        guard client.trashedSeen else { return }
        var busy = Set<String>()
        if let running = SessionLibrary.shared.folder { busy.insert(running.path) }
        let refs = states.map { LibrarySyncRules.FolderRef(path: $0.path, linkID: $0.link?.id) }
        let go = LibrarySyncRules.foldersToUnlink(seenTrashed: Set(client.trashed.map(\.id)), live: Set(client.rows.map(\.id)), folders: refs, busy: busy,
                                                 signedIn: AccountStore.shared.isSignedIn)
        guard !go.isEmpty else { return }
        for ref in go { _ = unlink(URL(fileURLWithPath: ref.path), id: ref.linkID ?? "") }
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
    }

    @discardableResult
    private func unlink(_ folder: URL, id: String) -> Bool {
        let url = SessionMetadata.url(in: folder)
        let metadataOnDisk = try? Data(contentsOf: url)
        guard !FileManager.default.fileExists(atPath: url.path) || metadataOnDisk.flatMap({ try? JSONDecoder().decode(SessionMetadata.self, from: $0) }) != nil else { return false }
        var metadata = SessionMetadata.load(in: folder)
        metadata.deletedCloudLink = metadata.library ?? LibraryLink(id: id, key: CarrierRules.packageKey(folderName: folder.lastPathComponent), rev: nil)
        metadata.library = nil
        metadata.localOnly = true
        metadata.deletedFromCloud = true
        return metadata.save(in: folder)
    }

    /// A session deleted from the cloud is in the account again under a new row (`LibraryClient.addLocal`): the folder is that row.
    func relink(_ folder: URL, id: String) {
        var meta = SessionMetadata.load(in: folder)
        meta.library = LibraryLink(id: id, key: CarrierRules.packageKey(folderName: folder.lastPathComponent), rev: nil)
        meta.deletedCloudLink = nil; meta.deletedFromCloud = nil; meta.localOnly = nil
        meta.save(in: folder)
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
    }

    // MARK: Migration (once per install, signed in)

    func migrateOnce() async {
        let client = LibraryClient.shared
        guard LibrarySyncRules.shouldMigrate(done: FileManager.default.fileExists(atPath: migratedURL.path), signedIn: AccountStore.shared.isSignedIn,
                                             listLoaded: client.loaded && client.listProblem == nil) else { return }
        for f in folders {
            var m = SessionMetadata.load(in: f)
            guard m.library == nil, m.localOnly != true else { continue }
            let key = CarrierRules.packageKey(folderName: f.lastPathComponent)
            let attrs = try? f.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let started = attrs?.creationDate ?? attrs?.contentModificationDate ?? Date()
            let local = AccountRules.LocalSession(id: key, title: m.title ?? f.lastPathComponent, started: started, ended: attrs?.contentModificationDate)
            let covering = AccountRules.rowCovering(local, rows: client.rows)?.id
            guard let id = LibrarySyncRules.migrationID(shareSessionID: ShareController.shared.record(for: f.path)?.sessionID, folderKey: key,
                                                        coveringID: covering, rows: client.rows) else { continue }
            m.library = LibraryLink(id: id, key: key, rev: client.rows.first { $0.id == id }?.rev)
            m.save(in: f)
        }
        _ = await client.mergeDuplicates()
        await client.refresh()
        try? Data("{}".utf8).write(to: migratedURL, options: .atomic)
    }
}
