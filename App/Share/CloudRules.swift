//
//  CloudRules.swift
//  Greenroom
//
//  Pure rules for the Sessions library as a mix of this Mac and the cloud (docs/specs/workdrive-sharing.md W100 to W119): where a
//  session is kept (and the symbol that says so), which filter shows it, which buttons it offers and which are switched off and why,
//  how this Mac's saved versions and the cloud's become one list, and which library rows have no folder on this Mac. Foundation
//  only (Tests/CloudRulesTests.swift). The cloud here is the owner's WorkDrive, carried by the Greenroom service; people see
//  "In the cloud", never "WorkDrive" unless they are connecting it.
//
import Foundation

// MARK: - Where a session is kept

/// Everything the Sessions page knows about where one session lives. A plain value so the grid, the sidebar counts and the
/// session's page agree.
struct CloudStatus: Equatable, Hashable {
    /// The session folder is on this Mac.
    var onThisMac = true
    /// A finished copy is in the owner's cloud (published).
    var inCloud = false
    /// 0...1 while this Mac uploads it; nil when no upload runs.
    var uploading: Double?
    /// The last upload stopped with this plain sentence.
    var problem: String?
    /// People this account shared it with (the owner's view).
    var sharedWith = 0
    /// It belongs to someone else and was shared with this account.
    var sharedWithMe = false
    /// This account owns the session (false for a session shared with it).
    var isOwner = true
    /// A session shared with this account that it may edit (Can edit; an operator has it automatically). Can view is false.
    var canEdit = false
    /// Saved versions, this Mac's and the cloud's, counted once each.
    var versions = 0
    /// Files on this Mac differ from the cloud copy.
    var changedSinceUpload = false
    /// What the service says about the last upload attempt (the source of truth), and how far a running one got.
    var remote: RemoteCloudState = .ready
    var remotePercent: Int?
    /// One of my library sessions with no video anywhere Greenroom knows of (a Stage session started and ended without recording):
    /// the web lists it, so the Mac does too. It opens to its feedback and questions.
    var noRecording = false
    /// That session is still running (started on a signed-in Mac and not ended).
    var isLive = false
    /// The account has a row for this session (mine): Delete everywhere trashes it, with or without a cloud copy.
    var inLibrary = false
}

enum CloudPresence: Equatable {
    case onMacOnly, uploading, cloudAndMac, cloudOnly
    /// The upload was canceled or did not finish, and no finished copy exists.
    case stopped
}

extension CloudStatus {
    var presence: CloudPresence {
        if uploading != nil { return .uploading }
        if inCloud { return onThisMac ? .cloudAndMac : .cloudOnly }
        if remote.isStopped { return .stopped }
        return onThisMac ? .onMacOnly : .cloudOnly
    }

    var isShared: Bool { sharedWith > 0 || sharedWithMe }

    /// The SF Symbol for where it is kept. Cloud and Mac is the plain cloud; a laptop alone says nothing left this Mac.
    var symbol: String {
        switch presence {
        case .onMacOnly: return "laptopcomputer"
        case .uploading: return "icloud.and.arrow.up"
        case .cloudAndMac: return "icloud"
        case .cloudOnly: return "icloud.and.arrow.down"
        case .stopped: return "exclamationmark.icloud"
        }
    }

    /// The attempt's own words when it is not simply "in the cloud": "Upload canceled", "Update didn't finish", "Updating the cloud copy · 40%".
    var attemptLine: String? {
        if remote == .ready || (remote == .pending && !inCloud) { return nil }
        return RemoteCloudWords.line(remote, percent: remotePercent, hasLiveCopy: inCloud)
    }

    /// One short sentence, also the symbol's help and accessibility label.
    var label: String {
        switch presence {
        case .onMacOnly: return "On this Mac only"
        case .uploading: return "Uploading to the cloud \(Int(min(max(uploading ?? 0, 0), 1) * 100))%"
        case .cloudAndMac: return "In the cloud and on this Mac"
        case .cloudOnly: return "In the cloud, not on this Mac"
        case .stopped: return RemoteCloudWords.line(remote, percent: nil, hasLiveCopy: false) ?? "Upload stopped"
        }
    }

    var sharedSymbol: String { "person.2" }

    /// "Shared with 2 people", "Shared with you", "" when not shared.
    var sharedLabel: String {
        if sharedWithMe { return "Shared with you" }
        if sharedWith > 0 { return "Shared with \(CloudWords.people(sharedWith))" }
        return ""
    }

    /// "3 versions" (nil for none, so nothing is drawn).
    var versionsLabel: String? { versions > 0 ? CloudWords.versions(versions) : nil }
}

enum CloudWords {
    static func people(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }
    static func versions(_ n: Int) -> String { n == 1 ? "1 version" : "\(n) versions" }
}

// MARK: - The filter

/// The sidebar's Library group: where to look.
enum CloudPlace: String, CaseIterable, Identifiable {
    case all = "All sessions"
    case onThisMac = "On this Mac"
    case inTheCloud = "In the cloud"
    case sharedWithMe = "Shared with me"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .onThisMac: return "laptopcomputer"
        case .inTheCloud: return "icloud"
        case .sharedWithMe: return "person.2"
        }
    }

    func matches(_ s: CloudStatus) -> Bool {
        switch self {
        case .all: return true
        case .onThisMac: return s.onThisMac
        case .inTheCloud: return s.isOwner && s.inCloud && !s.noRecording   // only a finished copy counts; the service's state decides
        case .sharedWithMe: return s.sharedWithMe
        }
    }

    /// Needs a Greenroom sign-in to have anything in it.
    var needsAccount: Bool { self == .inTheCloud || self == .sharedWithMe }

    var emptyTitle: String {
        switch self {
        case .all: return "Nothing recorded yet"
        case .onThisMac: return "Nothing on this Mac yet"
        case .inTheCloud: return "Nothing in the cloud yet"
        case .sharedWithMe: return "Nothing shared with you yet"
        }
    }

    func emptyHint(signedIn: Bool, connected: Bool) -> String {
        switch self {
        case .all, .onThisMac:
            return "Start a meeting or a recording from the main window. It lands here when it stops."
        case .inTheCloud:
            if !signedIn { return "Sign in to Greenroom to keep sessions in the cloud, and to open them on any of your Macs." }
            if !connected { return "Connect WorkDrive once, then choose Save to cloud on any session. The files go to your own WorkDrive." }
            return "Choose Save to cloud on a session. It is stored in your own WorkDrive and only you can see it until you share it."
        case .sharedWithMe:
            if !signedIn { return "Sign in to Greenroom to see sessions other people shared with your email." }
            return "When someone shares a session with your email, it shows up here. Nothing is downloaded until you ask."
        }
    }
}

// MARK: - What each button does, and when it is off

enum CloudAction: String, CaseIterable, Identifiable {
    case saveToCloud = "Save to cloud"
    case updateCloud = "Update the cloud copy"
    case share = "Share\u{2026}"
    case download = "Download"
    case removeFromMac = "Remove from this Mac"
    case deleteEverywhere = "Delete from cloud"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .saveToCloud: return "icloud.and.arrow.up"
        case .updateCloud: return "arrow.triangle.2.circlepath.icloud"
        case .share: return "person.2"
        case .download: return "icloud.and.arrow.down"
        case .removeFromMac: return "laptopcomputer.slash"
        case .deleteEverywhere: return "trash"
        }
    }

    var isDestructive: Bool { self == .deleteEverywhere }
}

/// What the person's account allows right now.
struct CloudContext: Equatable {
    var signedIn: Bool
    /// WorkDrive is connected to this account.
    var connected: Bool
    /// The service has no Zoho client yet.
    var notSetUp = false
    /// Another upload or download is running (one at a time).
    var busy = false
}

struct CloudActionState: Equatable, Identifiable {
    var action: CloudAction
    var enabled: Bool
    /// Why it is off, in a sentence (the button's help).
    var reason: String?
    var id: String { action.rawValue }
}

enum CloudRules {
    static let signInReason = "Sign in to Greenroom to use the cloud."
    static let connectReason = "Connect WorkDrive first. It is in Settings, under Account."
    static let notSetUpReason = "The cloud is not set up on the Greenroom service yet."
    static let busyReason = "Another upload is running. Wait for it to finish."
    static let incompleteReason = "The cloud copy is not finished yet."
    static let changedReason = "Update the cloud copy first, so nothing you changed is lost."

    /// Why the cloud cannot be used at all right now (nil when it can).
    static func accountReason(_ c: CloudContext) -> String? {
        if !c.signedIn { return signInReason }
        if c.notSetUp { return notSetUpReason }
        if !c.connected { return connectReason }
        return nil
    }

    /// The buttons a session offers, in the order they are drawn, each with whether it is on. Buttons that make no sense for
    /// the session (Download for one already on this Mac) are left out, not greyed.
    static func actions(for s: CloudStatus, context c: CloudContext) -> [CloudActionState] {
        var out: [CloudActionState] = []
        let account = accountReason(c)
        let uploading = s.uploading != nil

        func add(_ a: CloudAction, _ reason: String?) { out.append(.init(action: a, enabled: reason == nil, reason: reason)) }

        if s.onThisMac, s.isOwner {
            if !s.inCloud && !uploading { add(.saveToCloud, account ?? (c.busy ? busyReason : nil)) }
            if s.inCloud && s.changedSinceUpload && !uploading { add(.updateCloud, account ?? (c.busy ? busyReason : nil)) }
            add(.share, c.signedIn ? nil : signInReason)
        } else if shareRoute(s) == .onward {
            add(.share, c.signedIn ? nil : signInReason)
        }
        if !s.onThisMac, s.inCloud || s.sharedWithMe {
            add(.download, c.signedIn ? (c.busy ? "Another download or upload is running. Wait for it to finish." : nil) : signInReason)
        }
        if s.onThisMac, s.inCloud || s.sharedWithMe, !uploading {
            // Freeing the space is only safe when the cloud has everything this Mac has.
            add(.removeFromMac, s.changedSinceUpload && s.isOwner ? changedReason : nil)
        }
        if s.isOwner, s.inCloud || uploading || s.remote.isStopped || s.inLibrary {
            add(.deleteEverywhere, c.signedIn ? nil : signInReason)
        }
        return out
    }

    /// The buttons in a session's menu on this Mac. With no recording there is no video to upload or share, so the owner's upload and Share
    /// are left out; such a session is offered "Show on the web" instead (`offersShowOnWeb`).
    static func menuActions(for s: CloudStatus, context c: CloudContext, hasRecording: Bool) -> [CloudActionState] {
        actions(for: s, context: c).filter { a in
            if a.action == .download { return false }
            return hasRecording || !s.isOwner || ![.saveToCloud, .updateCloud, .share].contains(a.action)
        }
    }

    static let showOnWebTitle = "Show on the web"

    /// "Show on the web" lists a session in the account without uploading anything. Save to cloud lists it too, so only a session with no
    /// recording needs it.
    static func offersShowOnWeb(signedIn: Bool, listLoaded: Bool, hasRecording: Bool, inAccount: Bool) -> Bool {
        signedIn && listLoaded && !hasRecording && !inAccount
    }

    static func state(_ action: CloudAction, in list: [CloudActionState]) -> CloudActionState? { list.first { $0.action == action } }

    /// Where Share goes (workdrive-sharing.md W150): the owner uploads this Mac's folder to their own cloud and invites; a person with
    /// Can edit invites onward on the session the owner already stored (no upload, no WorkDrive of their own); Can view has no Share.
    enum ShareRoute: Equatable { case ownFolder, onward, none }

    static func shareRoute(_ s: CloudStatus) -> ShareRoute {
        if s.sharedWithMe && !s.isOwner { return s.canEdit ? .onward : .none }
        return .ownFolder
    }

    // MARK: Ending the copy

    static func removeFromMacTitle(_ title: String) -> String { "Remove \u{201C}\(title)\u{201D} from this Mac?" }

    static let removeFromMacMessage = "It stays in the cloud, so you can download it again whenever you need it. The files on this Mac go to the Trash and free the space."

    static func deleteEverywhereTitle(_ title: String) -> String { "Delete \u{201C}\(title)\u{201D} from the cloud?" }

    /// The same words as the web (library-sync.md): the session is trashed for 30 days, then purged, on every Mac too. `onThisMac` no
    /// longer changes them: the copy here stays on this Mac either way (`LibrarySync.deleteEverywhere` unlinks the folder from the library;
    /// only a folder with no library id goes to the Finder Trash).
    static func deleteEverywhereMessage(onThisMac: Bool, sharedWith: Int) -> String {
        var text = LibrarySyncRules.deleteMessage
        if sharedWith > 0 { text += " \(CloudWords.people(sharedWith).prefix(1).uppercased() + CloudWords.people(sharedWith).dropFirst()) lose\(sharedWith == 1 ? "s" : "") access at once." }
        return text
    }

    // MARK: Settings

    static let autoSaveKey = "saveNewSessionsToCloud"

    /// "Save new sessions to the cloud automatically" (on by default since library-sync.md): whether a session that has just ended goes up on its own.
    static func shouldAutoSave(setting: Bool, context c: CloudContext, alreadyInCloud: Bool, isOwnSession: Bool) -> Bool {
        setting && isOwnSession && !alreadyInCloud && accountReason(c) == nil
    }

    /// Whether the editor's saved version should go up with the session: it is in the cloud (or going there).
    static func shouldSendVersion(inCloud: Bool, uploading: Bool) -> Bool { inCloud || uploading }

    // MARK: Words for an upload that is running or stopped

    static func uploadLine(_ s: CloudStatus) -> String? {
        if let f = s.uploading { return "Uploading to the cloud \u{B7} \(Int(min(max(f, 0), 1) * 100))%" }
        return s.problem ?? s.attemptLine
    }
}

// MARK: - Versions

/// A version saved on this Mac, as the editor keeps it (`<take>.versions/<id>.version.json`).
struct LocalVersionInfo: Equatable {
    var id: String
    var author: String
    var created: Date?
    var name: String?
}

struct CloudVersionInfo: Equatable {
    var id: String
    /// The file name the service gave it: `<time>-<first name>-<local id>.version.json`.
    var name: String
    var by: String
    var at: Date
}

enum VersionPlace: String, Equatable {
    case thisMac = "On this Mac"
    case cloud = "In the cloud"
    case both = "On this Mac and in the cloud"

    var symbol: String {
        switch self {
        case .thisMac: return "laptopcomputer"
        case .cloud: return "icloud.and.arrow.down"
        case .both: return "icloud"
        }
    }
}

/// One line of a session's Versions list.
struct VersionRow: Equatable, Identifiable {
    /// The version's own id (the editor's id when this Mac has it).
    var id: String
    var by: String
    var at: Date?
    var name: String?
    var place: VersionPlace
    var isLatest: Bool
    /// The one open in the editor right now.
    var isOpen: Bool
    /// The cloud's id, when the cloud has it and this Mac may need to fetch it.
    var cloudID: String?
    /// Opening needs a download first (only in the cloud).
    var needsFetch: Bool { place == .cloud }
}

enum VersionRows {
    /// The version id inside a name the service made (`20261218T101500Z-a1b2c3d4` is 25 characters), nil when it has none.
    static func localID(inCloudName name: String) -> String? {
        let chars = Array(name)
        guard chars.count >= VersionID.length else { return nil }
        for i in 0...(chars.count - VersionID.length) {
            let candidate = String(chars[i..<(i + VersionID.length)])
            if VersionID.isValid(candidate) { return candidate }
        }
        return nil
    }

    /// The version files of a session folder the service does not list, oldest first, so they can be sent: saved before the session was in
    /// the cloud (the upload carries the file but nobody is told), or while signed out. `files` are the names in one `<take>.versions`
    /// folder; one with a tombstone was deleted here and is not sent.
    static func unsent(files: [String], cloudNames: [String]) -> [String] {
        let known = Set(cloudNames.compactMap(localID(inCloudName:)))
        let gone = Set(files.filter { $0.hasSuffix(".deleted") }.map { String($0.dropLast(".deleted".count)) })
        return files.filter { $0.hasSuffix(".version.json") }
            .map { String($0.dropLast(".version.json".count)) }
            .filter { VersionID.isValid($0) && !known.contains($0) && !gone.contains($0) }
            .sorted().map { $0 + ".version.json" }
    }

    /// This Mac's versions and the cloud's, once each, newest first. The newest is "latest". `openID` is the one the editor
    /// has open (nil: none).
    static func merge(local: [LocalVersionInfo], cloud: [CloudVersionInfo], openID: String?) -> [VersionRow] {
        var rows: [VersionRow] = []
        var cloudByLocal: [String: CloudVersionInfo] = [:]
        var cloudOnly: [CloudVersionInfo] = []
        let localIDs = Set(local.map(\.id))
        for c in cloud {
            if let id = localID(inCloudName: c.name), localIDs.contains(id) { cloudByLocal[id] = c } else { cloudOnly.append(c) }
        }
        for l in local {
            let c = cloudByLocal[l.id]
            rows.append(.init(id: l.id, by: l.author.isEmpty ? (c?.by ?? "") : l.author, at: l.created ?? c?.at, name: l.name,
                              place: c == nil ? .thisMac : .both, isLatest: false, isOpen: l.id == openID, cloudID: c?.id))
        }
        for c in cloudOnly {
            let id = localID(inCloudName: c.name) ?? c.id
            rows.append(.init(id: id, by: c.by, at: c.at, name: nil, place: .cloud, isLatest: false, isOpen: id == openID, cloudID: c.id))
        }
        rows.sort { ($0.at ?? .distantPast) > ($1.at ?? .distantPast) }
        if !rows.isEmpty { rows[0].isLatest = true }
        return rows
    }

    /// "Meera, 4:12 pm" / "You, 17 Dec" for the row's second line.
    static func line(_ row: VersionRow, now: Date, you: String, calendar: Calendar = .current) -> String {
        let who = row.by.isEmpty ? "Someone" : (!you.isEmpty && row.by == you ? "You" : row.by)
        guard let at = row.at else { return who }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "h:mm a" : "d MMM, h:mm a"
        let when = f.string(from: at).replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
        return "\(who) \u{B7} \(when)"
    }
}

// MARK: - The library's rows against this Mac's folders

/// What the library says about the cloud copy of one session (the `cloud` object of the service's list).
struct CloudInfo: Equatable {
    /// The Mac's stable id for the session (its folder name, `CarrierRules.packageKey`), only for the owner's own rows.
    var key: String
    var folderID: String
    var ready: Bool
    var size: Int64
    var lengthSeconds: Double?
    var updated: Date?
    var versions: Int
    /// What the service says about the upload (package-state.js). `ready` above is "a committed copy exists"; an update that is
    /// uploading, canceled or failed leaves it true.
    var state: RemoteCloudState = .ready
    var percent: Int?
    /// A signed, short-lived address of the poster (the web draws it; the Mac has its own frame).
    var thumb: String?
    /// The video is known to be deleted from WorkDrive (`cloud.gone`); false is "not known to be".
    var gone = false
}

/// A library session with no folder on this Mac: in the cloud only, or shared with this account.
struct RemoteSession: Equatable, Identifiable {
    /// `cloud:<id>` for the owner's own, `shared:<id>` for another person's.
    var id: String
    var rowID: String
    var title: String
    var date: Date
    var lengthSeconds: Double?
    var ownerName: String
    var status: CloudStatus
    var canEdit: Bool
    var mode: SessionLibraryRules.Mode?

    static let cloudPrefix = "cloud:"
    static let sharedPrefix = "shared:"
    static func isRemote(_ id: String) -> Bool { id.hasPrefix(cloudPrefix) || id.hasPrefix(sharedPrefix) }
}

/// One library row as the merge needs it (the Mac's `AccountRules.Row`, reduced to plain values so the rules stay testable).
struct LibraryRowInfo: Equatable {
    var id: String
    var title: String
    var started: Date
    var ownerName: String
    var mine: Bool
    var hasPackage: Bool
    var canEdit: Bool
    var cloud: CloudInfo?
    var sharedCount: Int
    var isOpen = false
    var mode: SessionLibraryRules.Mode?
}

enum CloudMerge {
    /// The library row that is the cloud copy of a folder on this Mac: the one this Mac's share record names, else the owner's
    /// row with the same key (the folder name, so a second Mac of the same account finds it too).
    static func row(forFolder folderName: String, recordSessionID: String?, receivedSessionID: String?, in rows: [LibraryRowInfo]) -> LibraryRowInfo? {
        if let id = receivedSessionID, let r = rows.first(where: { $0.id == id }) { return r }
        if let id = recordSessionID, let r = rows.first(where: { $0.id == id }) { return r }
        let key = CarrierRules.packageKey(folderName: folderName)
        return rows.first { $0.mine && $0.cloud?.key == key && !key.isEmpty }
    }

    /// The status of a session folder on this Mac.
    static func status(row: LibraryRowInfo?, uploading: Double?, problem: String?, changedSinceUpload: Bool, localVersions: Int,
                       published: Bool, shared: Bool, sharedCanEdit: Bool = false, libraryAnswered: Bool = false) -> CloudStatus {
        var s = CloudStatus()
        s.onThisMac = true
        s.uploading = uploading
        s.problem = problem
        s.changedSinceUpload = changedSinceUpload
        if let row {
            s.inLibrary = row.mine
            s.isOwner = row.mine
            s.sharedWithMe = !row.mine
            s.canEdit = !row.mine && row.canEdit
            s.inCloud = row.mine ? (row.cloud?.ready ?? row.hasPackage) : row.hasPackage
            s.sharedWith = row.mine ? row.sharedCount : 0
            s.versions = max(localVersions, row.cloud?.versions ?? 0)
            // The service's state is the truth about the attempt; this Mac only adds its own live progress.
            if row.mine, let c = row.cloud {
                s.remote = c.state; s.remotePercent = c.percent
                if uploading == nil, !c.ready, c.state == .uploading { s.uploading = Double(c.percent ?? 0) / 100 }
            }
        } else {
            // Only while the library has NOT answered (signed out, offline) does this Mac's own record of a finished upload say it is
            // there. An answer without the row (deleted everywhere on the web) means it is not (one-truth M9).
            s.inCloud = published && !shared && !libraryAnswered
            s.sharedWithMe = shared
            s.canEdit = shared && sharedCanEdit
            s.isOwner = !shared
            s.versions = localVersions
        }
        return s
    }

    /// Library rows that no folder on this Mac stands for, as cards of their own.
    /// - `matched`: the ids of rows a local folder already stands for.
    static func remote(rows: [LibraryRowInfo], matched: Set<String>, hidden: Set<String>, uploading: [String: Double]) -> [RemoteSession] {
        var out: [RemoteSession] = []
        for r in rows where !matched.contains(r.id) && !hidden.contains(r.id) {
            if r.mine {
                // A session with no package (no video anywhere: started and ended without recording, or still live) is listed too,
                // as the web lists it: it opens to its feedback and questions (2026-12-20).
                guard let c = r.cloud else {
                    var s = CloudStatus()
                    s.onThisMac = false; s.inCloud = false; s.isOwner = true; s.sharedWith = r.sharedCount; s.noRecording = true; s.isLive = r.isOpen
                    out.append(.init(id: RemoteSession.cloudPrefix + r.id, rowID: r.id, title: r.title, date: r.started,
                                     lengthSeconds: nil, ownerName: r.ownerName, status: s, canEdit: true, mode: r.mode))
                    continue
                }
                // A package that has not started uploading yet has nothing to open here.
                guard c.ready || uploading[r.id] != nil || c.state == .uploading || c.state.isStopped else { continue }
                var s = CloudStatus()
                s.onThisMac = false; s.inCloud = c.ready; s.isOwner = true; s.sharedWith = r.sharedCount; s.versions = c.versions
                s.remote = c.state; s.remotePercent = c.percent
                s.uploading = uploading[r.id] ?? (!c.ready && c.state == .uploading ? Double(c.percent ?? 0) / 100 : nil)
                out.append(.init(id: RemoteSession.cloudPrefix + r.id, rowID: r.id, title: r.title, date: r.started,
                                 lengthSeconds: c.lengthSeconds, ownerName: r.ownerName, status: s, canEdit: true, mode: r.mode))
            } else {
                var s = CloudStatus()
                s.onThisMac = false; s.inCloud = r.hasPackage; s.isOwner = false; s.sharedWithMe = true; s.canEdit = r.canEdit; s.versions = r.cloud?.versions ?? 0
                out.append(.init(id: RemoteSession.sharedPrefix + r.id, rowID: r.id, title: r.title, date: r.started,
                                 lengthSeconds: r.cloud?.lengthSeconds, ownerName: r.ownerName, status: s, canEdit: r.canEdit, mode: r.mode))
            }
        }
        return out
    }
}
