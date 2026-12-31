//
//  AccountRules.swift
//  Greenroom
//
//  Pure rules for the Greenroom account on this Mac (docs/specs/accounts.md A3 to A7): the device link's wire shapes, the
//  library list and a saved session's detail as the service sends them, and the words the Sessions page shows. Foundation only,
//  so the test target compiles it. The network and the Keychain are in AccountStore and LibraryClient.
//
import Foundation

enum AccountRules {
    /// The Keychain key (SecretStore) holding this Mac's device token.
    static let tokenKey = key(realTokenKey, origin: QuestionsRules.serviceOrigin)
    private static let realTokenKey = "greenroomDeviceToken"

    /// Test builds talk to another service, which refuses the real one's token, and a refused token is deleted: with one
    /// key for both, opening a test build signed the real app out. The real service keeps the plain key.
    static func key(_ base: String, origin: String) -> String {
        origin == QuestionsRules.developmentOrigin ? base + ".development" : base
    }

    /// Said when a session ends signed out on a Mac that was signed in before: nothing goes to the cloud by itself then.
    static let notUploadedTitle = "This session was not uploaded"
    static let notUploadedDetail = "You\u{2019}re signed out of Greenroom. The recording is safe on this Mac. Sign in, then choose Save to cloud."

    static func url(_ origin: String, _ path: String) -> URL? { URL(string: origin + path) }

    // MARK: The device link

    struct LinkStart: Equatable {
        var deviceCode: String
        var userCode: String
        /// "/app/link?d=<deviceCode>", relative to the service.
        var path: String
        var expiresIn: Int
        var interval: Int
    }

    static func decodeLinkStart(_ data: Data) -> LinkStart? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let dc = o["deviceCode"] as? String, isDeviceCode(dc),
              let path = o["path"] as? String ?? o["url"] as? String, path.hasPrefix("/app/link?d=") else { return nil }
        return LinkStart(deviceCode: dc, userCode: o["userCode"] as? String ?? "", path: path,
                         expiresIn: o["expiresIn"] as? Int ?? 600, interval: max(1, o["interval"] as? Int ?? 3))
    }

    static func isDeviceCode(_ s: String) -> Bool {
        s.count == 40 && s.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) }
    }

    static func isToken(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) }
    }

    enum Poll: Equatable { case pending, approved(token: String), expired, slowDown, failed }

    /// One answer of `GET /api/account/link/<code>`. A network or server hiccup is `.failed` (try again), never "expired".
    static func decodePoll(_ data: Data, status: Int) -> Poll {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        switch status {
        case 200:
            if o?["state"] as? String == "approved", let t = o?["token"] as? String, isToken(t) { return .approved(token: t) }
            return o?["state"] as? String == "pending" ? .pending : .failed
        case 404: return .expired
        case 429: return .slowDown
        default: return .failed
        }
    }

    /// Seconds to wait before the next poll: the service's interval, longer after "slow down".
    static func pollDelay(interval: Int, slowDowns: Int) -> TimeInterval {
        TimeInterval(max(1, interval) + 2 * min(slowDowns, 5))
    }

    /// The link page address to open in the browser.
    static func linkPage(origin: String, path: String) -> URL? { URL(string: origin + path) }

    // MARK: Who is signed in

    struct Profile: Equatable {
        var name: String
        var email: String
        /// The server's `userId` (/api/account/me); nil until it has said.
        var userId: String? = nil
        var initials: String {
            let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
            return String(letters).uppercased()
        }
    }
    /// What `AccountStore` calls the person until the service has said who they are.
    static let unknownName = "Signed in"
    /// The name the crew sees for the host; nil while it is not known.
    static func hostName(_ p: Profile?) -> String? {
        guard let n = p?.name.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, n != unknownName else { return nil }
        return String(n.prefix(80))
    }

    enum Me: Equatable { case signedIn(Profile), signedOut, unknown }

    /// `GET /api/account/me` with the token: signed out means the token was revoked, anything unreadable is unknown (keep the token).
    static func decodeMe(_ data: Data, status: Int) -> Me {
        guard status == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unknown }
        guard o["signedIn"] as? Bool == true else { return .signedOut }
        let email = o["email"] as? String ?? ""
        let name = (o["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? email
        return .signedIn(Profile(name: name, email: email, userId: (o["userId"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
    }

    // MARK: Whose queued work it is (account-safety.md AM2 to AM4)

    /// The account queued work belongs to. `email` is only for the waiting line.
    struct Owner: Codable, Equatable { var id: String; var email: String }

    /// Whether queued work may go out now. Nothing goes while the signed-in account is not known (`current` nil). Work stamped with
    /// an owner goes only for that account. Work from before stamps goes when the server can check it (`serverChecks`: it names a
    /// session the server knows) or when a person has just pressed for it (`asked`).
    static func mayRun(owner: String?, current: String?, serverChecks: Bool = false, asked: Bool = false) -> Bool {
        guard let current else { return false }
        if let owner { return owner == current }
        return serverChecks || asked
    }

    /// Stamped work of an account that is not the signed-in one: it is kept and shown as waiting.
    static func waits(owner: String?, current: String?) -> Bool { owner != nil && owner != current }

    /// Whether this account's pages show the record: its own, or one from before stamps. Unknown account: as before.
    static func visible(owner: String?, current: String?) -> Bool { owner == nil || current == nil || owner == current }

    /// A refusal ends a job only when it is this account's own. A job from before stamps, or one the account changed under, is kept.
    static func dropsOnRefusal(owner: String?, current: String?) -> Bool { owner != nil && owner == current }

    static func waitingLine(_ email: String?) -> String {
        "Waiting for \(email.flatMap { $0.isEmpty ? nil : $0 } ?? "its owner") to sign in"
    }

    // MARK: Keeping the sign-in (AM5)

    static let notSavedLine = "Your Mac couldn\u{2019}t save the sign-in. Try again."

    /// Keeps an approved token. When the Keychain refuses, the fresh token is revoked so nothing is left linked. False: not signed in.
    static func keepToken(_ token: String, save: (String) -> Bool, revoke: (String) async -> Void) async -> Bool {
        if save(token) { return true }
        await revoke(token)
        return false
    }

    /// What this Mac calls itself on the link page.
    static func deviceName(_ localized: String?) -> String {
        let n = (localized ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "A Mac" : String(n.prefix(60))
    }

    // MARK: Saving an ended session (A4)

    struct CrewName: Equatable { var name: String; var role: String }

    /// The body of `POST /api/library/sessions`: times in milliseconds, the crew as the Mac saw it (the service adds emails).
    static func saveBody(code: String, title: String, started: Date, ended: Date, youtubeID: String?, crew: [CrewName], recording: [String: Any]? = nil, session: String? = nil) -> Data? {
        var o: [String: Any] = [
            "code": code, "title": String(title.prefix(80)),
            "started": Int(started.timeIntervalSince1970 * 1000), "ended": Int(max(ended, started).timeIntervalSince1970 * 1000),
            "crew": crew.prefix(30).map { ["name": $0.name, "role": $0.role] },
        ]
        if let youtubeID, !youtubeID.isEmpty { o["youtubeId"] = youtubeID }
        if let session { o["session"] = session }   // the scheduled session this visit is (one-session S14)
        if let recording { o["recording"] = recording }   // clips and question spans on the recording's clock (RecordingFactsRules)
        return try? JSONSerialization.data(withJSONObject: o)
    }

    /// The record of a session that has just BEGUN (session-ledger.md L10): the same call as the ended one with no `ended`, so the account lists it from the
    /// start. The service finds the same row again when End session sends the same `code` and `started`.
    static func startBody(code: String, title: String, started: Date, session: String? = nil) -> Data? {
        var o: [String: Any] = ["mode": "stage", "code": code, "title": String(title.prefix(80)), "started": Int(started.timeIntervalSince1970 * 1000)]
        if let session { o["session"] = session }
        return try? JSONSerialization.data(withJSONObject: o)
    }

    /// A session on this Mac that has no room (a plain recording, or one made signed out), added to the account afterwards: no code, the Mac's own key.
    static func addLocalBody(key: String, title: String, started: Date, ended: Date?, mode: SessionLibraryRules.Mode? = nil) -> Data? {
        var o: [String: Any] = ["key": key, "title": String(title.prefix(80)), "started": Int(started.timeIntervalSince1970 * 1000)]
        if let ended, ended > started { o["ended"] = Int(ended.timeIntervalSince1970 * 1000) }
        if let mode { o["mode"] = mode.rawValue }   // else the service calls a session with no room a Record session
        return try? JSONSerialization.data(withJSONObject: o)
    }

    /// A session folder on this Mac, as far as "Show on the web" needs it. `id` is the Mac's own key for it (`CarrierRules.packageKey`).
    struct LocalSession: Equatable, Identifiable {
        var id: String
        var title: String
        var started: Date
        var ended: Date?
        var mode: SessionLibraryRules.Mode?
    }

    /// Slack around a library row's span when deciding a local recording belongs to it (the room opens a little before the first take).
    static let spanSlack: TimeInterval = 10 * 60

    /// Which local sessions the account does not have yet, so the Sessions page can offer "Show on the web" (opt-in, one by one). A session is in the
    /// account when one of MY rows carries its key (an added one, or a cloud copy of it) or when it was recorded inside the time span of one of my rows
    /// (a Stage session saved from its start: its takes sit inside the room's visit). Rows still open run to `now`.
    static func sessionsToAdd(_ local: [LocalSession], rows: [Row], now: Date = Date()) -> [LocalSession] {
        local.filter { rowCovering($0, rows: rows, now: now) == nil }
    }

    /// My library row a local session belongs to (its key, else recorded inside the row's span), so the Sessions grid shows one card, not two.
    static func rowCovering(_ s: LocalSession, rows: [Row], now: Date = Date()) -> Row? {
        rows.filter(\.mine).first { r in
            if r.localKey == s.id || r.cloud?.key == s.id { return true }
            let end = r.ended ?? (r.isOpen ? now : r.started)   // only an open row runs to now; one that ended unexpectedly has just its start
            return r.started.timeIntervalSince1970 > 0 && s.started >= r.started.addingTimeInterval(-spanSlack) && s.started <= end.addingTimeInterval(spanSlack)
        }
    }

    // MARK: The library

    struct Row: Equatable, Identifiable {
        var id: String
        var title: String
        var started: Date
        var ownerName: String
        var mine: Bool
        var youtubeID: String
        /// The owner shared the editable session itself (a package the person can open in the editor).
        var hasPackage = false
        /// The person may edit it (Can edit); false is Can view.
        var canEdit = false
        /// The cloud copy (the service's `cloud` object), when the session has a package.
        var cloud: CloudInfo?
        /// People the owner shared it with (the owner's own rows only).
        var sharedCount = 0
        /// Whether a Can edit person's WorkDrive access is active (docs/specs/workdrive-sharing.md W162, `edit` in the row). Nil: not said.
        var edit: EditGrant?
        /// When it ended; nil while the session is still open (or it ended unexpectedly: `endedUnexpectedly`).
        var ended: Date?
        /// The session was started on a signed-in Mac and has not been ended yet.
        var isOpen = false
        /// It never ended: the Mac went away without saying (the service marks an open session this old).
        var endedUnexpectedly = false
        /// The service has no live room for it (restart, host lost) yet it is not marked ended: still open in the account (live-truth.md LT24).
        var notEnded = false
        /// The Mac's own key for a session added from this Mac without a room (the service's `l:` prefix removed); "" for the rest.
        var localKey = ""
        /// Meeting, Stage or Recording (the service's `mode`); nil from a service that does not say.
        var mode: SessionLibraryRules.Mode?
        /// The row's revision (0 from a service that says none), and, in the trashed list, when it was deleted and when it is purged.
        var rev = 0
        /// The YouTube video is known to be deleted.
        var youtubeGone = false
        /// The service's state word and planned time, when the row was scheduled (one-session S6). A scheduled, missed or cancelled
        /// session that never started is not a recording: `neverStarted`.
        var state: String? = nil
        var plannedAt: Date? = nil
        var neverStarted: Bool { plannedAt != nil && started.timeIntervalSince1970 <= 0 }
        var trashed: Date?
        var purgeAt: Date?
    }

    static func cloudInfo(_ v: Any?) -> CloudInfo? {
        guard let o = v as? [String: Any] else { return nil }
        func n(_ x: Any?) -> Int64 { (x as? Int64) ?? (x as? Int).map(Int64.init) ?? (x as? Double).map(Int64.init) ?? 0 }
        let upd = n(o["updated"])
        let len = (o["lengthSeconds"] as? Double) ?? (o["lengthSeconds"] as? Int).map(Double.init)
        let ready = o["ready"] as? Bool ?? false
        return CloudInfo(key: o["key"] as? String ?? "", folderID: o["folderId"] as? String ?? "", ready: ready,
                         size: n(o["size"]), lengthSeconds: (len ?? 0) > 0 ? len : nil,
                         updated: upd > 0 ? Date(timeIntervalSince1970: Double(upd) / 1000) : nil, versions: Int(n(o["versions"])),
                         state: RemoteCloudState.parse(o["state"] as? String, ready: ready), percent: o["percent"] as? Int,
                         thumb: o["thumb"] as? String, gone: o["gone"] as? Bool ?? false)
    }

    static func info(_ r: Row) -> LibraryRowInfo {
        LibraryRowInfo(id: r.id, title: r.title, started: r.started, ownerName: r.ownerName, mine: r.mine, hasPackage: r.hasPackage,
                       canEdit: r.canEdit, cloud: r.cloud, sharedCount: r.sharedCount, isOpen: r.isOpen, mode: r.mode)
    }

    static func decodeList(_ data: Data) -> [Row]? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["sessions"] as? [[String: Any]] else { return nil }
        return list.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            var row = Row(id: id, title: (r["title"] as? String) ?? "Untitled session", started: date(r["started"]),
                       ownerName: ((r["owner"] as? [String: Any])?["name"] as? String) ?? "", mine: r["mine"] as? Bool ?? false,
                       youtubeID: r["youtubeId"] as? String ?? "", hasPackage: r["hasPackage"] as? Bool ?? false,
                       canEdit: r["canEdit"] as? Bool ?? false, cloud: cloudInfo(r["cloud"]),
                       sharedCount: r["sharedCount"] as? Int ?? 0, edit: CarrierRules.decodeEdit(r["edit"]),
                       ended: (r["ended"] as? Double ?? Double(r["ended"] as? Int ?? 0)) > 0 ? date(r["ended"]) : nil,
                       isOpen: r["open"] as? Bool ?? false, endedUnexpectedly: r["endedUnexpectedly"] as? Bool ?? false,
                       localKey: ((r["sessionKey"] as? String) ?? "").hasPrefix("l:") ? String(((r["sessionKey"] as? String) ?? "").dropFirst(2)) : "",
                       mode: SessionLibraryRules.Mode.ofRow(r["mode"] as? String))
            row.notEnded = r["notEnded"] as? Bool ?? false
            row.youtubeGone = r["youtubeGone"] as? Bool ?? false
            row.state = r["state"] as? String
            row.plannedAt = ((r["plannedAt"] as? Double) ?? Double(r["plannedAt"] as? Int ?? 0)) > 0 ? date(r["plannedAt"]) : nil
            row.rev = (r["rev"] as? Int) ?? Int((r["rev"] as? Double) ?? 0)
            row.trashed = LibrarySyncRules.isoDate(r["trashed"])
            row.purgeAt = LibrarySyncRules.isoDate(r["purgeAt"])
            return row
        }
    }

    /// "Shared with me": the sessions that are not mine, newest first.
    static func sharedWithMe(_ rows: [Row]) -> [Row] { rows.filter { !$0.mine }.sorted { $0.started > $1.started } }

    static func date(_ v: Any?) -> Date { Date(timeIntervalSince1970: ((v as? Double) ?? Double(v as? Int ?? 0)) / 1000) }

    static func rowLine(_ r: Row, now: Date = Date(), calendar: Calendar = .current) -> String {
        var parts = [r.ownerName.isEmpty ? "someone" : r.ownerName]
        if r.started.timeIntervalSince1970 > 0 { parts.append(r.started.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " \u{B7} ")
    }

    struct Entry: Equatable, Identifiable {
        enum Kind: String { case note = "Feedback", question = "Question" }
        var id: String
        var kind: Kind
        var who: String
        var text: String
        var at: Date
        /// Seconds into the take (a note's), when known.
        var take: Double?
        var detail: String
    }

    struct Detail: Equatable {
        var title: String
        var ownerName: String
        var started: Date
        var youtubeID: String
        var crew: [CrewName]
        var entries: [Entry]
        var reactionTotal: Int
        var reactions: [String: Int]
    }

    static func decodeDetail(_ data: Data) -> Detail? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let s = o["session"] as? [String: Any] else { return nil }
        var entries: [Entry] = []
        for n in o["notes"] as? [[String: Any]] ?? [] {
            guard let id = n["id"] as? String, let text = n["text"] as? String else { continue }
            let by = n["by"] as? String ?? ""
            let role = n["role"] as? String ?? ""
            let reacts = (n["reactions"] as? [String: Int] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "  ")
            entries.append(Entry(id: "n" + id, kind: .note, who: role.isEmpty ? by : "\(by) (\(role))", text: text, at: date(n["at"]),
                                 take: n["take"] as? Double ?? (n["take"] as? Int).map(Double.init), detail: reacts))
        }
        for q in o["questions"] as? [[String: Any]] ?? [] {
            guard let id = q["id"] as? String, let text = q["text"] as? String else { continue }
            let votes = q["votes"] as? Int ?? 0
            var bits: [String] = []
            if votes > 0 { bits.append(votes == 1 ? "1 vote" : "\(votes) votes") }
            if q["status"] as? String == "answered" { bits.append("answered") }
            let name = q["name"] as? String ?? ""
            entries.append(Entry(id: "q" + id, kind: .question, who: name.isEmpty ? "Audience" : name, text: text, at: date(q["at"]), take: nil, detail: bits.joined(separator: ", ")))
        }
        entries.sort { $0.at < $1.at }
        let r = o["reactions"] as? [String: Any]
        return Detail(title: s["title"] as? String ?? "Untitled session", ownerName: ((s["owner"] as? [String: Any])?["name"] as? String) ?? "",
                      started: date(s["started"]), youtubeID: s["youtubeId"] as? String ?? "",
                      crew: (s["crew"] as? [[String: Any]] ?? []).map { CrewName(name: $0["name"] as? String ?? "", role: $0["role"] as? String ?? "") },
                      entries: entries, reactionTotal: r?["total"] as? Int ?? 0, reactions: r?["byEmoji"] as? [String: Int] ?? [:])
    }

    /// Someone a session is shared with (`people` in a session's detail, shown to the host and operators).
    struct Person: Equatable, Identifiable {
        var id: String { email }
        var email: String
        /// owner, crew, invited (can view) or editor (can edit).
        var role: String
        /// This person's WorkDrive edit access (Can edit people only; nil when the service does not say).
        var edit: EditGrant?
        var canEdit: Bool { role == "editor" || role == "owner" }
        var isOwner: Bool { role == "owner" }
        var roleLine: String {
            switch role {
            case "owner": return "Host"
            case "crew": return "Crew"
            case "editor": return "Can edit"
            default: return "Can view"
            }
        }
    }

    static func decodePeople(_ data: Data) -> [Person]? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["people"] as? [[String: Any]] else { return nil }
        return list.compactMap { p in
            guard let e = p["email"] as? String, !e.isEmpty else { return nil }
            return Person(email: e, role: p["role"] as? String ?? "invited", edit: CarrierRules.decodeEdit(p["edit"]))
        }
    }

    /// "👏 6  ❤️ 1", the most used first.
    static func reactionLine(_ byEmoji: [String: Int]) -> String {
        byEmoji.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "  ")
    }

    /// Where "Watch on YouTube" goes; nil unless the id is the shape YouTube uses.
    static func youtubeURL(_ id: String) -> URL? {
        guard (6...20).contains(id.count), id.allSatisfy({ $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "_" || $0 == "-" }) else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=" + id)
    }

    /// A take second as "12:48".
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds)); return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
