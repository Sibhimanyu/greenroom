//
//  ShareStateRules.swift
//  Greenroom
//
//  What Greenroom remembers about sharing, and the plain decisions drawn from it (docs/specs/workdrive-sharing.md
//  W20 to W27, W40 to W47): the sharer's record per session, the receiver's record per download, the Shared list's
//  states, the download plan and the words under a session. Foundation only (Tests/ShareStateRulesTests.swift).
//
import Foundation

enum ShareRole: String, Codable, CaseIterable, Equatable {
    case viewer, editor

    var title: String { self == .viewer ? "Can view" : "Can edit" }
}

// MARK: - The sharer's side

/// One shared session, kept in Application Support so an upload carries on after a restart. Written atomically.
struct ShareRecord: Codable, Equatable, Identifiable {
    var id: String { folderPath }
    /// The session folder on this Mac.
    var folderPath: String
    var title: String
    var recipients: [String]
    var role: ShareRole
    /// Each person's own choice (lower-case email), when the modal set them one by one; `role` is the fallback.
    var personRoles: [String: ShareRole]?
    /// Each Can view person's section limit (lower-case email); a missing entry is the whole session (sections.md SC12).
    var personScopes: [String: SharePersonScope]?
    var note: String
    var options: ShareOptions
    /// The library session on the Greenroom service (who it is shared with, where the package lives).
    var sessionID: String?
    /// The WorkDrive folder `Greenroom/<name>`, in the sharer's own WorkDrive.
    var remoteFolderID: String?
    /// Sub-folders made so far, by their path from the session folder ("Take layers").
    var remoteFolders: [String: String] = [:]
    /// Files in WorkDrive now (hash-confirmed after each upload). Survives a restart; the plan is rebuilt from it.
    var uploaded: [ShareFile] = []
    var remoteFileIDs: [String: String] = [:]
    /// Who the folder has been shared with already.
    var sharedWith: [String] = []
    var created = ""
    var lastUpdated: Date?
    /// A job was started and not finished: carry it on at the next launch.
    var jobOpen = false
    var lastProblem: String?
    var stopped = false
    /// What the service said about each invitation email, by lower-case address (the lines under the people in the Share sheet).
    var deliveries: [String: InviteDelivery]?
    /// The Greenroom account this upload belongs to (AM2). Nil: from before stamps.
    var ownerID: String?
    var ownerEmail: String?
    /// Greenroom Rooms: "Upload again" after the video was deleted in WorkDrive. The upload goes into a folder of its
    /// own, not the old one; cleared when it is done. Nil everywhere else.
    var newCopy: Bool?
}

extension ShareRecord {
    /// Everything this Mac believed about the cloud copy goes; the session and the people on it stay.
    mutating func forgetCopy() {
        remoteFolderID = nil; remoteFolders = [:]; uploaded = []; remoteFileIDs = [:]
        lastUpdated = nil; created = ""; lastProblem = nil; stopped = false
        jobOpen = true; newCopy = true
    }

    /// The people side of `latest` (the record on disk) over this job's copy: a removal or a role change made while the upload ran stands.
    mutating func takePeople(from latest: ShareRecord) {
        recipients = latest.recipients; role = latest.role; personRoles = latest.personRoles; personScopes = latest.personScopes
        sharedWith = latest.sharedWith; deliveries = latest.deliveries
    }
}

enum ShareStatusRules {
    /// The record of a session folder that was moved or renamed, under its new path. Nil when there is none at `old`,
    /// or `new` has one of its own.
    static func moved(_ records: [ShareRecord], from old: String, to new: String) -> [ShareRecord]? {
        guard let i = records.firstIndex(where: { $0.folderPath == old }),
              !records.contains(where: { $0.folderPath == new }) else { return nil }
        var list = records
        list[i].folderPath = new
        return list
    }

    /// "Shared with 2 people · Updated 3 min ago".
    static func line(_ record: ShareRecord, now: Date) -> String {
        var parts = ["Shared with \(ShareAgoRules.people(record.recipients.count))"]
        if let d = record.lastUpdated { parts.append("Updated \(ShareAgoRules.line(d, now: now))") }
        return parts.joined(separator: " \u{B7} ")
    }

    /// Whether "Update share" is offered: something local differs from what WorkDrive has.
    static func canUpdate(_ plan: SharePlan) -> Bool { !plan.isEmpty }

    static func canShare(emails: [String]) -> Bool { !emails.isEmpty }

    /// What this person can do: their own choice, else the session's.
    static func role(for email: String, in record: ShareRecord) -> ShareRole { record.personRoles?[email.lowercased()] ?? record.role }

    /// The section limit of a person, only for Can view.
    static func scope(for email: String, in record: ShareRecord) -> SharePersonScope? {
        ShareScopeRules.effective(record.personScopes?[email.lowercased()], role: role(for: email, in: record))
    }
}

enum ShareEmailRules {
    /// Splits "a@x.com, b@y.com\nc@z.com" and drops what is not an address. Keeps order, drops repeats.
    static func parse(_ text: String) -> (valid: [String], invalid: [String]) {
        let parts = text.split(whereSeparator: { ",; \n\t".contains($0) }).map { String($0).trimmingCharacters(in: .whitespaces) }
        var valid: [String] = [], invalid: [String] = []
        for p in parts where !p.isEmpty {
            if isAddress(p) {
                if !valid.contains(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { valid.append(p) }
            } else { invalid.append(p) }
        }
        return (valid, invalid)
    }

    static func isAddress(_ s: String) -> Bool {
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              !s.contains(" ") else { return false }
        return true
    }
}

// MARK: - The receiver's side

/// A download, kept so the Shared list knows what is on this Mac. `sessionID` is the library session on the service.
struct SharedRecord: Codable, Equatable, Identifiable {
    var id: String { sessionID }
    var sessionID: String
    var title: String
    var fromName: String
    var localFolder: String
    /// The package's `updated` (milliseconds, as text) when the last download finished (nil while a first download is unfinished).
    var downloadedUpdated: String?
    /// Whether the sharer let this person edit (their saves go back as versions).
    var canEdit = false
    var hidden = false
    var downloadedAt: Date?
}

/// One shared session as the service lists it for this account.
struct SharedEntry: Equatable, Identifiable {
    var id: String { sessionID }
    var sessionID: String
    var title: String
    var fromName: String
    var sharedAt: Date?
    /// The package's `updated`, in milliseconds as text (equal length, so text order is time order).
    var updated: String
    var lengthSeconds: Double?
    var sizeBytes: Int64
    /// The manifest is of a newer format than this Greenroom reads.
    var needsNewerGreenroom = false
    var canEdit = false
}

enum SharedState: Equatable {
    case notDownloaded
    case downloading(fraction: Double)
    case ready
    /// The sender changed it since this Mac downloaded it.
    case updated
    case failed(String)

    var label: String {
        switch self {
        case .notDownloaded: return "Not on this Mac"
        case .downloading(let f): return "Downloading \(Int((min(max(f, 0), 1)) * 100))%"
        case .ready: return "Ready"
        case .updated: return "Updated"
        case .failed(let t): return t
        }
    }
}

struct SharedRow: Equatable, Identifiable {
    var id: String { entry.id }
    var entry: SharedEntry
    var state: SharedState
    var localFolder: String?
    /// No longer in WorkDrive for this person, but still on this Mac.
    var gone = false
}

enum SharedListRules {
    /// `progress`: the download's fraction while one runs for this folder. `failure`: its last problem.
    static func state(entry: SharedEntry, record: SharedRecord?, progress: Double?, failure: String?) -> SharedState {
        if let progress { return .downloading(fraction: progress) }
        if let failure { return .failed(failure) }
        guard let record, let done = record.downloadedUpdated else { return .notDownloaded }
        return entry.updated != done && entry.updated > done ? .updated : .ready
    }

    /// The list: every entry from the API (not hidden), then downloads whose share has gone, newest first.
    static func rows(entries: [SharedEntry], records: [SharedRecord], progress: [String: Double],
                     failures: [String: String]) -> [SharedRow] {
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.sessionID, $0) })
        var out: [SharedRow] = []
        for e in entries {
            let r = byID[e.sessionID]
            if r?.hidden == true { continue }
            out.append(SharedRow(entry: e, state: state(entry: e, record: r, progress: progress[e.id], failure: failures[e.id]),
                                 localFolder: r?.downloadedUpdated != nil ? r?.localFolder : nil))
        }
        let live = Set(entries.map(\.sessionID))
        for r in records where !live.contains(r.sessionID) && !r.hidden && r.downloadedUpdated != nil {
            let e = SharedEntry(sessionID: r.sessionID, title: r.title, fromName: r.fromName, sharedAt: r.downloadedAt,
                                updated: r.downloadedUpdated ?? "", lengthSeconds: nil, sizeBytes: 0)
            out.append(SharedRow(entry: e, state: .ready, localFolder: r.localFolder, gone: true))
        }
        return out.sorted { ($0.entry.sharedAt ?? .distantPast) > ($1.entry.sharedAt ?? .distantPast) }
    }

    /// Refresh on open, then every few minutes while the list is on screen.
    static let refreshInterval: TimeInterval = 300

    static func needsRefresh(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= refreshInterval
    }
}

enum ShareDownloadRules {
    /// "<title> (from <name>)" under Shared/, safe as a folder name; "(2)" when taken.
    static func folderName(title: String, from: String, taken: Set<String>) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        func clean(_ s: String) -> String { s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces) }
        let t = clean(title).isEmpty ? "Session" : clean(title)
        let f = clean(from)
        let base = f.isEmpty ? t : "\(t) (from \(f))"
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) (\(n))") { n += 1 }
        return "\(base) (\(n))"
    }

    struct Plan: Equatable {
        var download: [ShareFile]
        var keep: [ShareFile]
        var bytes: Int64 { download.reduce(0) { $0 + $1.size } }
    }

    /// `have`: the hash a file already on this Mac was downloaded with (nil when absent). A file whose hash matches
    /// the manifest's is kept; anything else is downloaded again.
    static func plan(manifest: ShareManifest, have: (String) -> String?) -> Plan {
        var need: [ShareFile] = [], keep: [ShareFile] = []
        for f in manifest.files {
            if have(f.path) == f.hash { keep.append(f) } else { need.append(f) }
        }
        return Plan(download: ShareDiffRules.order(need), keep: keep)
    }

    /// A path from a manifest must stay inside the folder: no absolute, no "..".
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        return !path.split(separator: "/").contains { $0 == ".." || $0 == "." }
    }

    /// The current edit document names a take: its path is localized after download.
    static func needsLocalizing(_ path: String) -> Bool { path.hasSuffix(".edit.json") }
}

// MARK: - Job progress

enum ShareProgressRules {
    static func fraction(done: Int64, total: Int64) -> Double { total <= 0 ? 0 : min(max(Double(done) / Double(total), 0), 1) }

    /// Recording takes priority: uploads wait while a take is running.
    static func shouldPause(recordingActive: Bool) -> Bool { recordingActive }
}
