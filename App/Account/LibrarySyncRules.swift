//
//  LibrarySyncRules.swift
//  Greenroom
//
//  Phase C of one-truth (docs/specs/library-sync.md, session-ledger.md L25): the account's library is the list and this Mac is a working copy.
//  The pure decisions: whose title is newer (rev), the outbox of library writes (rename, trash, restore) and what each answer does to it, which
//  folders another Mac must unlink (only rows it has SEEN in the trashed list, never merely missing ones), whether a card is hidden,
//  where a trashed folder is put back, whether an automatic upload may start now, and how a folder finds its library id once. Foundation only;
//  the tests compile this file as it is. The network and the disk are in `LibrarySync` and `LibraryClient`.
//
import Foundation

enum LibrarySyncRules {

    // MARK: Words

    static let deleteTitle = "Delete this session?"
    static let deleteMessage = "Delete this session from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there."
    static let deleteButton = "Delete from cloud"
    static func canDeleteFromCloud(id: String) -> Bool { !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// An old share record must not attach a retained folder to its deleted row again.
    static func ignoresDeletedShare(deletedLinkID: String?, recordID: String?) -> Bool {
        guard let deletedLinkID, !deletedLinkID.isEmpty, let recordID else { return false }
        return deletedLinkID == recordID
    }
    static let deleteNowMessage = "Delete this session from the cloud for good? Copies on your Macs stay there. This cannot be undone."
    static let recentlyDeleted = "Recently deleted"
    static let workDriveFull = "WorkDrive is full"
    static let autoUploadSwitch = "Save new sessions to the cloud automatically"
    static let autoUploadHelp = "When a session ends and WorkDrive is connected, its video goes up on its own: never while recording, and on Wi-Fi, and on battery only above 20%. Only you can see it until you share it."

    static func renamedElsewhere(_ title: String) -> String { "Renamed elsewhere to \u{201C}\(title)\u{201D}" }

    /// "Deletes on 3 Jan" under a row of Recently deleted.
    static func deletesLine(_ purgeAt: Date?, calendar: Calendar = .current) -> String {
        guard let purgeAt else { return "Deletes in 30 days" }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "d MMM"
        return "Deletes on " + f.string(from: purgeAt)
    }

    /// The sidebar's Recently deleted item: only when signed in and something is in it.
    static func showsRecentlyDeleted(signedIn: Bool, count: Int) -> Bool { signedIn && count > 0 }

    // MARK: Dates from the service

    static func isoDate(_ v: Any?) -> Date? {
        guard let s = v as? String, !s.isEmpty else { return nil }
        let a = ISO8601DateFormatter(); a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = a.date(from: s) { return d }
        return ISO8601DateFormatter().date(from: s)
    }

    // MARK: Revisions

    /// The row has moved on since this folder last saw it.
    static func isNewer(rowRev: Int, linkRev: Int?) -> Bool { rowRev > (linkRev ?? 0) }

    /// What a refresh writes into a folder's session.json: the row's title and rev, when the row's rev is newer and no rename of this Mac
    /// still waits in the outbox (that one is about to win).
    struct FolderState: Equatable {
        var path: String
        var link: LibraryLink?
        var title: String?
    }
    struct FolderUpdate: Equatable {
        var path: String
        var title: String
        var rev: Int
    }

    static func folderUpdates(rows: [AccountRules.Row], folders: [FolderState], outbox: [OutboxItem]) -> [FolderUpdate] {
        let waiting = Set(outbox.filter { $0.op == .rename }.compactMap(\.id))
        return folders.compactMap { f in
            guard let link = f.link, let row = rows.first(where: { $0.id == link.id }), row.mine,
                  isNewer(rowRev: row.rev, linkRev: link.rev), !waiting.contains(link.id) else { return nil }
            return FolderUpdate(path: f.path, title: row.title, rev: row.rev)
        }
    }

    // MARK: The outbox (library-outbox.jsonl)

    enum Op: String, Codable, Equatable { case rename, trash, restore }

    /// One write that has not reached the service. `cid` lets the service answer a replay with the first answer.
    struct OutboxItem: Codable, Equatable {
        var cid: String
        var op: Op
        var id: String
        var title: String?
        var baseRev: Int?
        /// The account that queued it (AM3). Nil: from before stamps, or queued before any account was known.
        var owner: String? = nil
    }

    /// Items with no owner become this account's: done the first time the signed-in account is known.
    static func stamped(_ box: [OutboxItem], owner: String) -> [OutboxItem] {
        box.map { var i = $0; if i.owner == nil { i.owner = owner }; return i }
    }

    /// The write to send next: the oldest of this account's. Other accounts' stay where they are.
    static func next(_ box: [OutboxItem], account: String?) -> OutboxItem? {
        box.first { AccountRules.mayRun(owner: $0.owner, current: account) }
    }

    static func rename(cid: String, id: String, title: String, baseRev: Int?) -> OutboxItem { OutboxItem(cid: cid, op: .rename, id: id, title: title, baseRev: baseRev) }

    /// A new write joins the line. A newer rename of the same session replaces the waiting one (keeping the older base). A trash makes waiting
    /// renames pointless. A trash and a restore of the same session that both still wait cancel each other.
    static func enqueue(_ box: [OutboxItem], _ new: OutboxItem) -> [OutboxItem] {
        var out = box
        // Only the same account's writes merge with or cancel each other.
        func same(_ i: OutboxItem, _ op: Op) -> Bool { i.op == op && i.id == new.id && i.owner == new.owner }
        switch new.op {
        case .rename:
            if let i = out.firstIndex(where: { same($0, .rename) }) {
                var merged = new; merged.baseRev = out[i].baseRev
                out[i] = merged
            } else { out.append(new) }
        case .trash:
            if out.contains(where: { same($0, .restore) }) { return out.filter { !same($0, .restore) } }
            out.removeAll { same($0, .rename) }
            if !out.contains(where: { same($0, .trash) }) { out.append(new) }
        case .restore:
            if out.contains(where: { same($0, .trash) }) { return out.filter { !same($0, .trash) } }
            if !out.contains(where: { same($0, .restore) }) { out.append(new) }
        }
        return out
    }

    /// What the service said to one write.
    enum Answer: Equatable {
        /// Taken: the row's new rev (nil when the answer carried none).
        case done(rev: Int?)
        /// A rename met a newer title: take it.
        case conflict(title: String, rev: Int)
        /// Not now (offline, 5xx, 429, signed out): the item stays and the line stops.
        case keep
        /// Refused for good (a 4xx other than 409/429): the item is dropped.
        case drop
    }

    /// `status` is nil when nothing came back (offline, signed out).
    static func answer(status: Int?, body: Data?, op: Op) -> Answer {
        guard let status else { return .keep }
        let o = body.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        switch status {
        case 200...299: return .done(rev: o?["rev"] as? Int)
        case 409:
            if op == .rename, let t = o?["title"] as? String { return .conflict(title: t, rev: o?["rev"] as? Int ?? 0) }
            return .drop
        case 429: return .keep
        case 400..<500: return .drop
        default: return .keep
        }
    }

    /// After a write of a session went through, the writes of it that still wait are based on its new rev, or they would all conflict.
    static func rebased(_ box: [OutboxItem], id: String, rev: Int) -> [OutboxItem] {
        box.map { var i = $0; if i.id == id, i.op == .rename { i.baseRev = rev }; return i }
    }

    static func body(for item: OutboxItem) -> Data? {
        var o: [String: Any] = ["cid": String(item.cid.prefix(40))]
        if item.op == .rename { o["title"] = String((item.title ?? "").prefix(80)); o["baseRev"] = item.baseRev ?? 0 }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
    }

    /// The path and method of a write.
    static func request(for item: OutboxItem) -> (path: String, method: String) {
        let base = "/api/library/sessions/" + item.id
        switch item.op {
        case .rename: return (base, "PATCH")
        case .trash: return (base + "/trash", "POST")
        case .restore: return (base + "/restore", "POST")
        }
    }

    static func encode(_ box: [OutboxItem]) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return box.compactMap { (try? e.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n") + (box.isEmpty ? "" : "\n")
    }

    /// A half-written line is skipped.
    static func decode(_ text: String) -> [OutboxItem] {
        text.split(separator: "\n").compactMap { $0.data(using: .utf8).flatMap { try? JSONDecoder().decode(OutboxItem.self, from: $0) } }
    }

    // MARK: Folders and rows

    struct FolderRef: Equatable {
        var path: String
        var linkID: String?
    }

    /// Folders this Mac unlinks because the owner deleted the session elsewhere. A folder is unlinked only when its row was SEEN in the
    /// trashed list (`seenTrashed`), is not also live (a restore), and is not busy (the running session). A missing row is never a reason.
    static func foldersToUnlink(seenTrashed: Set<String>, live: Set<String>, folders: [FolderRef], busy: Set<String>, signedIn: Bool) -> [FolderRef] {
        guard signedIn else { return [] }
        return folders.filter { f in
            guard let id = f.linkID, !id.isEmpty else { return false }
            return seenTrashed.contains(id) && !live.contains(id) && !busy.contains(f.path)
        }
    }

    /// Relink only a positively observed live row, after pending local deletes are settled.
    static func restoredLink(_ link: LibraryLink?, live: Set<String>, outbox: [OutboxItem]) -> LibraryLink? {
        guard let link, live.contains(link.id), !outbox.contains(where: { $0.id == link.id && $0.op == .trash }) else { return nil }
        return link
    }

    /// A card whose row is trashed is not drawn, even before its folder has moved.
    static func hidesCard(linkID: String?, seenTrashed: Set<String>, live: Set<String>) -> Bool {
        guard let linkID, !linkID.isEmpty else { return false }
        return seenTrashed.contains(linkID) && !live.contains(linkID)
    }

    /// Restore of a session this Mac moved to the Trash: from where the Finder put it to where it was, when the Trash copy is still there and
    /// the place is free. Nil: nothing to put back (the web copy comes back; "Download" brings the folder).
    static func putBack(trashedAt: String?, originalPath: String, exists: (String) -> Bool) -> (from: String, to: String)? {
        guard let trashedAt, !trashedAt.isEmpty, exists(trashedAt), !exists(originalPath) else { return nil }
        return (trashedAt, originalPath)
    }

    // MARK: Auto upload

    struct AutoUploadInput: Equatable {
        var setting: Bool
        var signedIn: Bool
        var connected: Bool
        var isOwnSession: Bool
        var alreadyInCloud: Bool
        /// The folder holds a video or a take. A session that ended with nothing recorded is never uploaded as a cloud copy.
        var hasRecording = true
        var recording: Bool
        var onPower: Bool
        /// The battery's charge; nil when it could not be read.
        var batteryPercent: Int? = nil
        var onWiFi: Bool
        /// Free bytes in the person's WorkDrive; nil when it could not be read (then the upload goes and the first refusal says so).
        var freeBytes: Int64?
        var neededBytes: Int64
    }

    enum AutoUploadDecision: Equatable {
        case start
        /// Not this session, or not at all (setting off, signed out, not connected, already up).
        case never
        /// Wait and ask again: the reason in plain words.
        case wait(String)
        /// Stop with this line ("WorkDrive is full").
        case stop(String)
    }

    /// The setting's value: on unless the person turned it off.
    static func autoUploadOn(stored: Bool?) -> Bool { stored ?? true }

    /// On battery, uploads go above this charge (owner, 2026-12-22).
    static let minimumBattery = 20
    static let waitingForPower = "Waiting for power (the battery is at \(minimumBattery)% or less)"

    /// `.never` for now only: signed out, or WorkDrive not connected. The session stays on the waiting list for the next launch.
    static func neverForNow(_ i: AutoUploadInput) -> Bool { i.setting && (!i.signedIn || !i.connected) && !i.alreadyInCloud && i.hasRecording }

    /// The sessions whose automatic upload has not started, kept in a file so a quit does not forget them.
    struct AutoUploadQueue: Codable, Equatable {
        struct Item: Codable, Equatable {
            var folder: String
            /// Whose session it is; nil until known.
            var ownerID: String?
            var ownerEmail: String?
        }
        private(set) var items: [Item] = []

        mutating func put(_ item: Item) {
            if let i = items.firstIndex(where: { $0.folder == item.folder }) { items[i] = item } else { items.append(item) }
        }
        mutating func remove(_ folder: String) { items.removeAll { $0.folder == folder } }
    }

    static func autoUpload(_ i: AutoUploadInput) -> AutoUploadDecision {
        guard i.setting, i.signedIn, i.connected, i.isOwnSession, !i.alreadyInCloud, i.hasRecording else { return .never }
        if i.recording { return .wait("Waiting for the recording to stop") }
        if !i.onPower, (i.batteryPercent ?? 0) <= minimumBattery { return .wait(waitingForPower) }
        if !i.onWiFi { return .wait("Waiting for Wi-Fi") }
        if let free = i.freeBytes, free < i.neededBytes { return .stop(workDriveFull) }
        return .start
    }

    /// Bytes an upload of these files needs, with a margin for the manifest and versions.
    static func neededBytes(fileSizes: [Int64]) -> Int64 {
        let total = fileSizes.reduce(0, +)
        return total + max(total / 50, 10_000_000)
    }

    // MARK: Migration (once per install, signed in)

    /// The library id for a folder that has none: the id its share record names, else the owner's row with its cloud key, else the row that
    /// covers its time span. Only rows that are the account's own count; nil when nothing matches (the adoption sheet then offers it).
    static func migrationID(shareSessionID: String?, folderKey: String, coveringID: String?, rows: [AccountRules.Row]) -> String? {
        let mine = rows.filter(\.mine)
        if let id = shareSessionID, mine.contains(where: { $0.id == id }) { return id }
        if !folderKey.isEmpty, let r = mine.first(where: { $0.cloud?.key == folderKey || $0.localKey == folderKey }) { return r.id }
        if let id = coveringID, mine.contains(where: { $0.id == id }) { return id }
        return nil
    }

    /// The migration runs once, when someone is signed in and the list has come.
    static func shouldMigrate(done: Bool, signedIn: Bool, listLoaded: Bool) -> Bool { !done && signedIn && listLoaded }
}
