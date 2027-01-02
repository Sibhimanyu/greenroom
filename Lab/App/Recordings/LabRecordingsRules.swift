//
//  LabRecordingsRules.swift
//
//  The pure half of the Recordings place (docs/specs/lab-web.md LW10): what the server lists, how it and the sessions on
//  this Mac make one list (a recording that is in both is one row), where each one is, and the words. Foundation only;
//  tested in LabRecordingsRulesTests.
//
import Foundation

/// One recording as `GET /api/lab/sessions` says it (server/lab/API-live.md, "The list of recordings"). Everything the
/// server may leave out is optional.
struct LabCloudRecording: Decodable, Equatable, Identifiable {
    struct Upload: Decodable, Equatable {
        /// "waiting", "uploading", "stalled" or "failed".
        var state: String
        var percent: Int?
        var why: String?
        /// What the owner has to do: "workdrive" or "permission".
        var need: String?
        var offline: Bool?
        /// The laptop's last check-in, milliseconds; 0 if never.
        var seen: Double?
        var removed: Bool?
    }
    struct Owner: Decodable, Equatable { var name: String? }
    struct Cloud: Decodable, Equatable {
        /// The package's key; only the owner is told.
        var key: String?
        /// A signed address of the picture, on Lab's server.
        var thumb: String?
    }
    struct Part: Decodable, Equatable { var n: Int; var name: String; var from: Double; var to: Double }

    var id: String
    var title: String
    /// Milliseconds since 1970.
    var started: Double
    var ended: Double?
    var length: Int?
    var device: String?
    var sections: Int?
    var parts: [Part]?
    var upload: Upload?
    /// The notes' words, for search; only the owner is told.
    var notes: String?
    var hasPackage: Bool?
    var canEdit: Bool?
    var mine: Bool?
    var role: String?
    var rev: Int?
    var owner: Owner?
    var cloud: Cloud?
    /// Only in Recently deleted.
    var purgeAt: String?

    /// It has a copy in WorkDrive that plays.
    var ready: Bool { hasPackage == true }
    var isMine: Bool { mine != false }
}

struct LabCloudList: Decodable, Equatable {
    var sessions: [LabCloudRecording] = []
    /// Finished recordings still on a laptop, with nothing in the cloud yet. An older server says nothing.
    var waiting: [LabCloudRecording]?

    private struct Lossy: Decodable {
        let value: LabCloudRecording?
        init(from decoder: Decoder) throws { value = try? LabCloudRecording(from: decoder) }
    }
    private enum Keys: String, CodingKey { case sessions, waiting }

    init(sessions: [LabCloudRecording] = [], waiting: [LabCloudRecording]? = nil) { self.sessions = sessions; self.waiting = waiting }

    /// One entry this build cannot read does not cost the list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        sessions = try c.decode([Lossy].self, forKey: .sessions).compactMap(\.value)
        waiting = try c.decodeIfPresent([Lossy].self, forKey: .waiting)?.compactMap(\.value)
    }
}

/// A session on this Mac, with where its upload stands.
struct LabLocalRecording: Equatable {
    var session: LabSessionSummary
    var upload: LabUploadState = .none
    /// The server's session this Mac uploads it to.
    var sessionID: String?
}

/// Where a recording is.
enum LabRecordingPlace: Equatable {
    /// In WorkDrive: the ordinary case, with no badge.
    case workDrive
    /// On this Mac and in WorkDrive, changed here since.
    case changedHere
    /// Only on this Mac.
    case thisMac
    /// Finished on a laptop, not yet going up.
    case onLaptop
    /// Going up, from a laptop or from this Mac. `percent` only when it is known.
    case uploading(percent: Int?)
    /// Waiting its turn on this Mac (or on the account, or on a recording).
    case queued(String)
    case stopped(String)
}

struct LabRecording: Identifiable, Equatable {
    var id: String
    var title: String
    var started: Date
    var length: Int?
    var device: String?
    var sections: Int?
    /// Who shared it; nil for the person's own.
    var from: String?
    var place: LabRecordingPlace
    var local: LabSessionSummary?
    var cloud: LabCloudRecording?
    /// Finished on a laptop with nothing in the cloud yet: it can be deleted, not opened.
    var onlyOnLaptop = false

    var mine: Bool { from == nil }
    /// It can be watched now.
    var playable: Bool { local != nil || cloud?.ready == true }
    var canRename: Bool { local != nil || (cloud != nil && cloud?.canEdit == true) }
}

enum LabRecordingScope: String, CaseIterable, Hashable {
    case all = "All", mine = "Mine", shared = "Shared with me"
}

/// Where a laptop's recording is on its way to WorkDrive, in the website's words (server/lab/web/upload-words.js).
struct LabUploadStatus: Equatable {
    var title: String
    var line = ""
    var percent: Int?
    var warn = false
    /// "workdrive", "permission" or "".
    var need = ""
}

enum LabRecordingsRules {
    /// One row a recording: every session on this Mac (with its cloud copy when it has one), then what is only in the cloud.
    static func rows(local: [LabLocalRecording], cloud: LabCloudList) -> [LabRecording] {
        var rest = cloud.sessions + (cloud.waiting ?? [])
        let waiting = Set((cloud.waiting ?? []).map(\.id))
        var rows: [LabRecording] = local.map { l in
            let key = CarrierRules.packageKey(folderName: l.session.folderName)
            let match = rest.firstIndex { $0.id == l.sessionID } ?? rest.firstIndex { $0.isMine && $0.cloud?.key == key }
            let c = match.map { rest.remove(at: $0) }
            let started = l.session.createdAt
            return LabRecording(id: "mac:" + l.session.folderName, title: l.session.title, started: started, length: l.session.lengthSeconds ?? c?.length,
                                device: l.session.deviceNames.count == 1 ? l.session.deviceNames[0] : c?.device,
                                sections: c?.sections, from: nil, place: place(local: l.upload, cloud: c), local: l.session, cloud: c)
        }
        rows += rest.map { c in
            LabRecording(id: c.id, title: c.title, started: Date(timeIntervalSince1970: c.started / 1000), length: c.length,
                         device: c.device, sections: c.sections, from: c.isMine ? nil : (c.owner?.name ?? "somebody"),
                         place: place(cloud: c), local: nil, cloud: c, onlyOnLaptop: waiting.contains(c.id))
        }
        return rows.sorted { $0.started > $1.started }
    }

    private static func place(cloud c: LabCloudRecording) -> LabRecordingPlace {
        guard !c.ready else { return .workDrive }
        switch c.upload?.state {
        case "uploading": return .uploading(percent: c.upload?.percent)
        case "stalled": return .stopped("The upload stopped")
        case "failed": return .stopped("The upload didn\u{2019}t finish")
        default: return .onLaptop
        }
    }

    private static func place(local: LabUploadState, cloud: LabCloudRecording?) -> LabRecordingPlace {
        switch local {
        case .preparing: return .queued(LabCloudRules.line(local, onCard: true))
        case .uploading(let done, let total):
            return .uploading(percent: total > 0 ? Int((Double(done) / Double(total) * 100).rounded(.down)) : nil)
        case .queued, .waitingRecording, .waitingAccount, .paused: return .queued(LabCloudRules.line(local, onCard: true))
        case .failed: return .stopped("Upload stopped")
        case .uploaded(let changed): return changed ? .changedHere : .workDrive
        case .none:
            // Uploaded from another Mac, or before this one forgot.
            guard let cloud else { return .thisMac }
            return cloud.ready ? .workDrive : .thisMac
        }
    }

    // MARK: Filtering and grouping

    static func filter(_ rows: [LabRecording], scope: LabRecordingScope, query: String) -> [LabRecording] {
        rows.filter { r in
            switch scope {
            case .all: break
            case .mine: if !r.mine { return false }
            case .shared: if r.mine { return false }
            }
            let names = [r.device, r.from].compactMap { $0 } + (r.local?.testerLabels ?? [])
            let notes = [r.local?.notesText, r.cloud?.notes].compactMap { $0 }.joined(separator: "\n")
            return LabSessionBrowseRules.matches(query: query, title: r.title, testers: names, notes: notes)
        }
    }

    /// The list's order, as on the website: on the way first, oldest first, then the rest, newest first. Ids already
    /// placed keep their places, so that a row does not jump when it becomes ready.
    static func arrange(_ rows: [LabRecording], kept: [String]) -> [String] {
        let known = Set(kept)
        let fresh = rows.filter { !known.contains($0.id) }
        func onWay(_ r: LabRecording) -> Bool {
            switch r.place {
            case .onLaptop, .uploading, .queued, .stopped: return true
            case .workDrive, .changedHere, .thisMac: return false
            }
        }
        let way = fresh.filter(onWay).sorted { $0.started < $1.started }
        let done = fresh.filter { !onWay($0) }.sorted { $0.started > $1.started }
        let present = Set(rows.map(\.id))
        return way.map(\.id) + kept.filter { present.contains($0) } + done.map(\.id)
    }

    /// The words under the heading when the scope or the search leaves nothing.
    static func none(scope: LabRecordingScope, query: String) -> (heading: String, words: String) {
        let typed = query.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty {
            return ("No recording matches \u{201C}\(typed)\u{201D}.",
                    "Search looks in names, laptops, people and the notes written during your sessions.")
        }
        return ("Nothing here yet", scope == .shared ? "What people share with you shows up here." : "Your recordings show up here.")
    }

    // MARK: On the way

    static func uploadStatus(_ upload: LabCloudRecording.Upload?, device: String?, mine: Bool, owner: String, now: Date,
                             calendar: Calendar = .current) -> LabUploadStatus {
        let u = upload ?? LabCloudRecording.Upload(state: "waiting")
        let named = device ?? ""
        let laptop = !named.isEmpty ? named : mine ? "your Mac" : "\(owner.isEmpty ? "the owner" : owner)\u{2019}s Mac"
        let capital = laptop.prefix(1).uppercased() + laptop.dropFirst()
        let percent = (u.percent ?? 0) > 0 ? min(100, u.percent ?? 0) : nil
        let need = u.need ?? (u.state == "problem" && (u.why == "workdrive" || u.why == "permission") ? u.why ?? "" : "")
        func out(_ title: String, _ line: String = "", warn: Bool = true) -> LabUploadStatus {
            LabUploadStatus(title: title, line: line, warn: warn, need: need)
        }
        if u.state == "done" { return out("In WorkDrive", warn: false) }
        let kept = "It stays on \(laptop) until then.", who = owner.isEmpty ? "The owner" : owner
        if need == "workdrive" { return out(mine ? "Connect WorkDrive again" : "\(who) must connect WorkDrive again", kept) }
        if need == "permission" { return out(mine ? "Allow uploads" : "\(who) must allow uploads", kept) }
        if u.removed == true { return out("\(capital) was removed from the lab", "Its recording is still on that laptop.") }
        if u.offline == true {
            var last = ""
            if let seen = u.seen, seen > 0 {
                let date = Date(timeIntervalSince1970: seen / 1000), time = LabTime.words(date, calendar: calendar)
                last = "Last heard " + (calendar.isDate(date, inSameDayAs: now) ? "at \(time)" : "on \(shortDate(date, now: now, calendar: calendar)) at \(time)") + ". "
            }
            let next = percent.map { "Wake it and it carries on from \($0)%." }
                ?? (u.state == "waiting" ? "Wake it and the upload starts." : "Wake it and the upload carries on.")
            return out("\(capital) is offline", last + next)
        }
        switch u.state == "problem" ? u.why ?? "" : u.state {
        case "uploading":
            var status = out(percent.map { "Uploading \($0)%" } ?? "Uploading", warn: false)
            status.percent = percent
            return status
        case "stalled": return out("Upload paused", "\(capital) has sent nothing for a while. It tries again by itself.")
        case "failed":
            return out("The upload did not finish", named.isEmpty ? "Open Greenroom Lab on \(laptop) to try again." : "\(capital) tries again by itself.")
        default: return out("Getting ready on \(laptop)", "The upload starts by itself.", warn: false)
        }
    }

    private static func shortDate(_ date: Date, now: Date, calendar: Calendar) -> String {
        format(date, calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "d MMM" : "d MMM yyyy", calendar)
    }

    /// "today, 3:20 PM", "Thu 31 Dec 2026, 2:00 PM".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = calendar.isDate(date, inSameDayAs: now) ? "today" : format(date, sameYear ? "EEE d MMM" : "EEE d MMM yyyy", calendar)
        return day + ", " + LabTime.words(date, calendar: calendar)
    }

    /// A row's second line: "Lab-01 · Wed 30 Dec, 11:00 AM · 12:22 · 3 sections".
    static func rowLine(_ r: LabRecording, now: Date, calendar: Calendar = .current) -> String {
        [r.device, when(r.started, now: now, calendar: calendar), r.length.flatMap { $0 > 0 ? clock(seconds: $0) : nil },
         r.mine ? r.sections.flatMap { $0 > 0 ? sectionWords($0) : nil } : nil, r.from.map { "Shared by \($0)" }]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// The question before a recording that is only on its laptop is deleted.
    static func deleteWaitingWords(_ r: LabRecording) -> String {
        let device = r.device ?? "its laptop"
        let there = r.cloud?.upload?.removed == true ? "\(device) is no longer in the lab, so its copy stays on that computer."
            : "\(device) removes it the next time it is online."
        return "\(r.title) has not been uploaded, so there is no other copy. \(there) This cannot be undone."
    }

    // MARK: Words

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern
        return f.string(from: date)
    }

    /// "Tue 29 Dec"; another year says it.
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let recent = abs(now.timeIntervalSince(date)) < 300 * 24 * 3600
        return format(date, sameYear || recent ? "EEE d MMM" : "d MMM yyyy", calendar)
    }

    /// The card's second line: "Lab-02 · 12:10 · 2 sections", "From Ravi · Lab-04 · Mon 28 Dec".
    static func subtitle(_ r: LabRecording, now: Date, calendar: Calendar = .current) -> String {
        let when = calendar.isDate(r.started, inSameDayAs: now) ? LabTime.words(r.started, calendar: calendar) : day(r.started, now: now, calendar: calendar)
        let parts = r.sections.flatMap { $0 > 0 && r.mine ? sectionWords($0) : nil }
        return [r.from.map { "From \($0)" }, r.device, when, parts].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    static func sectionWords(_ n: Int) -> String { n == 1 ? "1 section" : "\(n) sections" }

    /// The player's second line: "Lab-01 · Thu 31 Dec, 10:12 · 12:40".
    static func playerLine(_ r: LabRecording, now: Date, calendar: Calendar = .current) -> String {
        [r.from.map { "From \($0)" }, r.device, day(r.started, now: now, calendar: calendar) + ", " + LabTime.words(r.started, calendar: calendar),
         r.length.flatMap { $0 > 0 ? clock(seconds: $0) : nil }].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// "9:05", "1:02:09".
    static func clock(seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The line under the name; nil for one that is simply in WorkDrive.
    static func stateLine(_ place: LabRecordingPlace) -> String? {
        switch place {
        case .workDrive: return nil
        case .changedHere: return "Changed since upload"
        case .thisMac: return "Only on this Mac"
        case .onLaptop: return "On the laptop, waiting to upload"
        case .uploading(let percent): return percent.map { "Uploading \($0)%" } ?? "Uploading"
        case .queued(let words), .stopped(let words): return words
        }
    }

    /// What the card says where the picture will be.
    static func pictureWords(_ r: LabRecording) -> String {
        switch r.place {
        case .uploading: return r.device.map { "Coming from \($0)" } ?? "Coming soon"
        case .onLaptop, .queued, .stopped: return "The picture comes with the upload"
        default: return "No picture"
        }
    }

    /// The words on the stage of a recording that cannot be watched yet.
    static func waiting(_ r: LabRecording) -> (heading: String, words: String) {
        let from = r.device ?? "the laptop"
        switch r.place {
        case .uploading(let percent):
            return (percent.map { "Uploading \($0)%" } ?? "Uploading",
                    "Keep \(from) on and online. You can watch it here when the upload ends.")
        case .stopped(let words):
            return (words, "Keep \(from) on and online. It is tried again by itself.")
        default:
            return ("Waiting to upload", "Keep \(from) on and online. You can watch it here when the upload ends.")
        }
    }

    // MARK: Deleting

    static func deleteFromWorkDriveTitle(_ title: String) -> String { "Delete \u{201C}\(title)\u{201D} from WorkDrive?" }

    /// Said plainly: from where it goes, and what stays.
    static func deleteFromWorkDriveWords(alsoOnThisMac: Bool) -> String {
        "It moves to Recently deleted, and people you shared it with can no longer open it. After 30 days it is deleted from your WorkDrive for good."
            + (alsoOnThisMac ? " The copy on this Mac stays." : "")
    }

    static func deleteForGoodWords(_ title: String) -> String {
        "\u{201C}\(title)\u{201D} is deleted from your WorkDrive now. This cannot be undone."
    }

    /// "Deleted for good on 30 Jan".
    static func purgeWords(_ purgeAt: String?, calendar: Calendar = .current) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let text = purgeAt, let date = f.date(from: text) else { return "Deleted for good after 30 days" }
        return "Deleted for good on " + format(date, "d MMM", calendar)
    }
}
