//
//  CarrierRules.swift
//  Greenroom
//
//  Pure rules for WorkDrive as the hidden carrier of a shared session (docs/specs/workdrive-sharing.md W70 to W99): what the
//  Greenroom service (server/questions/appsail/workdrive.js and packages.js) sends and expects, the plain words for its
//  failures, and the lines under a shared session ("Meera saved a new version"). Foundation only
//  (Tests/CarrierRulesTests.swift). The network is `CarrierClient`.
//
import Foundation

/// Whether the server can talk to WorkDrive for this account (`GET /api/workdrive/status`).
struct CarrierStatus: Equatable {
    var configured: Bool
    var connected: Bool
    /// The Zoho data centre ("in", "us"...), once connected.
    var region: ZohoRegion?
    /// The link holds the Zoho Mail scopes: invites go out from the account's own address (crew invites, I12).
    var mail: Bool = false
    /// "on", "blocked" (the person's organisation refused Mail when WorkDrive was connected) or "off" (WorkDrive only so far); "" when not connected or an older service.
    var mailState: String = ""
    /// The service's fixed sender, where invites come from when the person's own Mail is not available.
    var mailFrom: String = ""
}

/// The one small line under the invite and share forms when the sender has no Mail permission (I12; owner decision 2026-12-20: Mail is asked for
/// at the moment it is needed, not when WorkDrive is connected).
enum MailNotice: Equatable {
    /// "Send from your own address?" with the button "Allow Zoho Mail" (it also connects WorkDrive when that is not connected yet).
    case ask
    /// The organisation does not allow it: plain words, no button.
    case blocked(from: String)

    static let askLine = "Send from your own address?"
    static let allowTitle = "Allow Zoho Mail"
    static let resendTitle = "Resend from my address"
    var text: String {
        switch self {
        case .ask: return Self.askLine
        case .blocked(let from): return "Your organization doesn\u{2019}t allow Greenroom to send from your mail, so invites come from \(from.isEmpty ? "Greenroom" : from)."
        }
    }
    /// nil = invites leave from the person's own address (or the status is not known yet), so no line.
    static func of(_ s: CarrierStatus?) -> MailNotice? {
        guard let s, s.configured else { return nil }
        if !s.connected { return .ask }
        switch s.mailState {
        case "on": return nil
        case "blocked": return .blocked(from: s.mailFrom)
        case "": return s.mail ? nil : .ask   // an older service that only said `mail`
        default: return .ask                   // "off"
        }
    }
    /// The sender's own Zoho Mail is allowed now: invites that went by the Greenroom address can be sent again from theirs.
    static func isOn(_ s: CarrierStatus?) -> Bool { s?.connected == true && (s?.mailState == "on" || (s?.mailState.isEmpty == true && s?.mail == true)) }
}

/// A short-lived WorkDrive access token for this Mac (`GET /api/workdrive/token`). It is for the Mac's OWN WorkDrive.
struct CarrierToken: Equatable {
    var accessToken: String
    var expiresAt: Date
    var region: ZohoRegion
}

/// One saved version of a shared session, as the server lists it.
struct CarrierVersion: Equatable, Identifiable {
    var id: String
    var name: String
    var by: String
    var at: Date
    var size: Int64
}

/// What the server says about the package of one library session.
struct CarrierPackageInfo: Equatable {
    var title: String
    var ownerName: String
    var updated: Date?
    var size: Int64
    var lengthSeconds: Double?
    var canEdit: Bool
    /// The files are all uploaded and the owner has published the package.
    var ready: Bool
    var versions: [CarrierVersion]
}

/// A file of a package with a short-lived address to download it from. `location` is the address (the fake in the tests
/// puts a file id there).
struct PackageLink: Equatable {
    var path: String
    var size: Int64
    var location: String
}

enum CarrierRules {
    // MARK: - Words for the server's failures

    /// A failed answer of the service: `{ "error": "...", "code": "not_connected" }` with a status.
    static func problem(status: Int, body: Data) -> ShareProblem {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let code = o?["code"] as? String
        let text = (o?["error"] as? String) ?? ""
        switch code {
        case "not_configured"?: return .notSetUp
        case "not_connected"?: return .notConnected
        case "reconnect"?: return .reconnect
        case "owner_not_connected"?: return .ownerNotConnected(text)
        case "verify_failed"?, "size_mismatch"?: return .notVerified
        case "stale"?: return .sendStale
        case "section_only"?: return .sectionOnly
        case "not_active"?: return .editAccessChanged
        case "wrong_folder"?: return .other("That file is not in this session\u{2019}s WorkDrive folder, so Greenroom did not use it.")
        case "R214"?: return .unknownZohoEmail("")
        case let c? where ShareProblemRules.sharingRefusalIDs.contains(c): return .sharingRefused(owner: "")
        default: break
        }
        switch status {
        // 401 never gets here: ServiceClient answers it as `.signedOut`.
        case 403, 404: return .accessRemoved
        case 409: return .other(text.isEmpty ? "That could not be done right now. Try again." : text)
        case 413: return .tooBig
        case 429: return .rateLimited
        case 500...599: return .serverTrouble(status)
        default: return .other(text.isEmpty ? "Greenroom answered with an error (\(status))." : text)
        }
    }

    // MARK: - Reading answers

    private static func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }

    private static func int64(_ v: Any?) -> Int64 { (v as? Int64) ?? (v as? Int).map(Int64.init) ?? (v as? Double).map(Int64.init) ?? 0 }

    private static func date(_ v: Any?) -> Date? {
        let ms = int64(v)
        return ms > 0 ? Date(timeIntervalSince1970: Double(ms) / 1000) : nil
    }

    static func decodeStatus(_ data: Data) -> CarrierStatus? {
        guard let o = object(data), let configured = o["configured"] as? Bool else { return nil }
        return CarrierStatus(configured: configured, connected: o["connected"] as? Bool ?? false,
                             region: (o["dc"] as? String).flatMap { ZohoRegion(location: $0) }, mail: o["mail"] as? Bool ?? false,
                             mailState: o["mailState"] as? String ?? "", mailFrom: o["mailFrom"] as? String ?? "")
    }

    static func decodeToken(_ data: Data, now: Date) -> CarrierToken? {
        guard let o = object(data), let t = o["accessToken"] as? String, !t.isEmpty,
              let dc = o["dc"] as? String, let region = ZohoRegion(location: dc) else { return nil }
        let seconds = (o["expiresIn"] as? Double) ?? Double(o["expiresIn"] as? Int ?? 3600)
        return CarrierToken(accessToken: t, expiresAt: now.addingTimeInterval(seconds), region: region)
    }

    static func decodeConnectURL(_ data: Data) -> URL? {
        guard let s = object(data)?["url"] as? String, let u = URL(string: s), u.scheme == "https" || u.host == "localhost" else { return nil }
        return u
    }

    /// `POST /api/library/packages` -> the library session id.
    static func decodeCreated(_ data: Data) -> String? {
        guard let id = object(data)?["id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    static func decodePackage(_ data: Data) -> CarrierPackageInfo? {
        guard let o = object(data), let p = o["package"] as? [String: Any] else { return nil }
        let versions: [CarrierVersion] = (o["versions"] as? [[String: Any]] ?? []).compactMap { v in
            guard let id = v["id"] as? String, !id.isEmpty else { return nil }
            return CarrierVersion(id: id, name: v["name"] as? String ?? "", by: v["by"] as? String ?? "",
                                  at: date(v["at"]) ?? .distantPast, size: int64(v["size"]))
        }.sorted { $0.at > $1.at }
        return CarrierPackageInfo(title: p["title"] as? String ?? "", ownerName: p["ownerName"] as? String ?? "",
                                  updated: date(p["updated"]), size: int64(p["size"]),
                                  lengthSeconds: (p["lengthSeconds"] as? Double) ?? (p["lengthSeconds"] as? Int).map(Double.init),
                                  canEdit: p["canEdit"] as? Bool ?? false, ready: p["ready"] as? Bool ?? false, versions: versions)
    }

    /// `POST .../package/access` -> files with download addresses. A path that is unsafe is dropped.
    static func decodeLinks(_ data: Data) -> [PackageLink] {
        (object(data)?["files"] as? [[String: Any]] ?? []).compactMap { f in
            guard let path = f["path"] as? String, ShareDownloadRules.isSafe(path), let url = f["url"] as? String, !url.isEmpty else { return nil }
            return PackageLink(path: path, size: int64(f["size"]), location: url)
        }
    }

    /// `GET .../package/versions/<id>` -> the text that was uploaded.
    static func decodeVersionText(_ data: Data) -> String? { object(data)?["text"] as? String }

    // MARK: - Writing requests

    private static func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }

    /// The Mac's stable id for a local session: its folder name, kept to the safe alphabet the service takes.
    static func packageKey(folderName: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let mapped = String(folderName.map { allowed.contains($0) ? $0 : "-" })
        return String(mapped.prefix(80))
    }

    /// `sessionID` (the folder's library id) makes the package attach to that row instead of a new one; `started` dates the row.
    /// The library mode of a session folder, from its `mode`, else its older `kind`; nil when it says neither (the service then decides).
    static func folderMode(mode: String?, kind: String?) -> String? {
        if let mode, ["meeting", "stage", "record"].contains(mode) { return mode }
        switch kind {
        case "stage", "screen": return "stage"
        case "recording": return "record"
        case "green": return "meeting"
        default: return nil
        }
    }

    static func createBody(key: String, title: String, lengthSeconds: Double?, sessionID: String? = nil, started: Date? = nil, mode: String? = nil) -> Data {
        var o: [String: Any] = ["key": key, "title": String(title.prefix(80))]
        if let mode, !mode.isEmpty { o["mode"] = mode }   // left out, the service can only guess "record"
        if let sessionID, !sessionID.isEmpty { o["sessionId"] = sessionID }
        if let started { o["started"] = Int(started.timeIntervalSince1970 * 1000) }
        if let lengthSeconds, lengthSeconds > 0 { o["lengthSeconds"] = Int(lengthSeconds) }
        return json(o)
    }

    static func beginBody(folderID: String, totalBytes: Int64) -> Data { json(["folderId": folderID, "totalBytes": totalBytes]) }

    static func progressBody(doneBytes: Int64, totalBytes: Int64) -> Data { json(["doneBytes": doneBytes, "totalBytes": totalBytes]) }

    /// The commit: where, how big, and the files the service must find in WorkDrive (manifest, main video, poster).
    static func commitBody(_ c: CloudCommit) -> Data {
        var o: [String: Any] = ["folderId": c.folderID, "size": c.size, "title": String(c.title.prefix(80)), "fileCount": c.fileCount,
                                "files": c.files.map { f -> [String: Any] in
                                    var d: [String: Any] = ["path": f.path, "id": f.id, "size": f.size]
                                    if f.poster { d["poster"] = true }
                                    return d
                                }]
        if let l = c.lengthSeconds, l > 0 { o["lengthSeconds"] = Int(l) }
        return json(o)
    }

    /// `POST .../package/cancel` -> was the session forgotten (a canceled first upload)?
    static func decodeRemoved(_ data: Data) -> Bool { object(data)?["removed"] as? Bool ?? false }

    /// `wholeIfNone`: an explicit change back to the whole session sends `scope:{mode:"whole"}` (left out, an existing person is unchanged).
    static func shareBody(email: String, role: ShareRole, scope: SharePersonScope? = nil, wholeIfNone: Bool = false, resend: Bool = false, room: Bool = false) -> Data {
        var o: [String: Any] = ["email": email, "role": role == .editor ? "edit" : "view"]
        if resend { o["resend"] = true }
        if room { o["room"] = true }   // Greenroom Rooms: the email says "sent you a recording"
        if let scope = ShareScopeRules.effective(scope, role: role) { o["scope"] = ShareScopeRules.json(scope) }
        else if wholeIfNone && role != .editor { o["scope"] = ["mode": "whole"] }
        return json(o)
    }

    static func accessBody(paths: [String]?) -> Data {
        guard let paths else { return json([:]) }
        return json(["paths": Array(paths.prefix(200))])
    }

    static func removeBody(deleteCopy: Bool) -> Data { json(["deleteCopy": deleteCopy]) }

    // MARK: - Versions saved by someone with the session

    /// What a saved version is sent as: the version file's text and where it lives in the session folder
    /// (`<take>.versions/<id>.version.json`), so the owner's Mac and everyone else's put it back in the same place.
    static func versionEnvelope(path: String, content: String) -> String {
        let data = json(["greenroomVersionUpload": 1, "path": path, "content": content])
        return String(decoding: data, as: UTF8.self)
    }

    static func versionBody(path: String, content: String) -> Data {
        let name = (path as NSString).lastPathComponent
        return json(["name": name, "text": versionEnvelope(path: path, content: content)])
    }

    /// The envelope read back: only a path of the shape the editor writes is accepted.
    static func openEnvelope(_ text: String) -> (path: String, content: String)? {
        guard let o = object(Data(text.utf8)), o["greenroomVersionUpload"] as? Int == 1,
              let path = o["path"] as? String, let content = o["content"] as? String, isVersionPath(path) else { return nil }
        return (path, content)
    }

    /// `<take>.versions/<id>.version.json`, one folder deep, safe inside the session folder.
    static func isVersionPath(_ path: String) -> Bool {
        guard ShareDownloadRules.isSafe(path) else { return false }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0].hasSuffix(".versions"), parts[1].hasSuffix(".version.json") else { return false }
        return VersionID.isValid(String(parts[1].dropLast(".version.json".count)))
    }

    /// The path of a version file inside a session folder, from the take's file name and the version's id.
    static func versionPath(takeFileName: String, versionID: String) -> String {
        let stem = (takeFileName as NSString).deletingPathExtension
        return stem + ".versions/" + VersionID.versionFile(versionID)
    }

    // MARK: - Words

    /// "Meera saved a new version · 4:12 pm" (today), "... · 17 Dec, 4:12 pm" (another day).
    static func versionLine(by: String, at: Date, now: Date, calendar: Calendar = .current) -> String {
        let who = by.trimmingCharacters(in: .whitespaces).isEmpty ? "Someone" : by
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "h:mm a" : "d MMM, h:mm a"
        let when = f.string(from: at).replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
        return "\(who) saved a new version \u{B7} \(when)"
    }

    /// Whether the editor's Save should also go to the people sharing this session: the folder is a received copy the
    /// person may edit, or the owner's own shared session.
    static func shouldUploadSavedVersion(role: ShareRole?, ownsShare: Bool) -> Bool {
        ownsShare || role == .editor
    }

    // MARK: - Direct editing (docs/specs/workdrive-sharing.md W160 to W172)

    /// `GET .../package/direct`: where this person may write in the owner's WorkDrive folder.
    static func decodeDirect(_ data: Data) -> DirectInfo? {
        guard let o = object(data), let folder = o["folderId"] as? String, !folder.isEmpty else { return nil }
        let f = o["folders"] as? [String: Any] ?? [:]
        let files: [DirectFileRef] = (o["files"] as? [[String: Any]] ?? []).compactMap { d in
            guard let path = d["path"] as? String, let id = d["id"] as? String, !id.isEmpty else { return nil }
            return DirectFileRef(path: path, id: id, size: int64(d["size"]))
        }
        return DirectInfo(folderID: folder, region: (o["dc"] as? String).flatMap { ZohoRegion(location: $0) },
                          grant: decodeEdit(o["grant"]),
                          versionsFolder: f["versions"] as? String, mediaFolder: f["media"] as? String, rendersFolder: f["renders"] as? String,
                          files: files)
    }

    /// `{state, message, code?}`: what a person's edit access is (also `edit` on a library row and on each person).
    static func decodeEdit(_ v: Any?) -> EditGrant? {
        guard let o = v as? [String: Any], let s = o["state"] as? String else { return nil }
        return EditGrant(state: EditGrantState(rawValue: s) ?? .unknown, message: o["message"] as? String ?? "", code: o["code"] as? String)
    }

    static func registerBody(fileID: String, name: String, size: Int64, media: [DirectFileRef]) -> Data {
        json(["fileId": fileID, "name": name, "size": size,
              "media": media.map { ["path": $0.path, "id": $0.id, "size": $0.size] as [String: Any] }])
    }

    static func renderCreateBody(name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras = RenderExtras()) -> Data {
        var o: [String: Any] = ["name": name, "size": size]
        if let l = lengthSeconds, l > 0 { o["lengthSeconds"] = Int(l) }
        o.merge(extras.fields) { _, new in new }
        return json(o)
    }

    static func renderProgressBody(doneBytes: Int64, fileID: String?) -> Data {
        var o: [String: Any] = ["doneBytes": doneBytes]
        if let fileID { o["fileId"] = fileID }
        return json(o)
    }

    static func renderCommitBody(fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras = RenderExtras()) -> Data {
        var o: [String: Any] = ["fileId": fileID, "size": size]
        if let l = lengthSeconds, l > 0 { o["lengthSeconds"] = Int(l) }
        o.merge(extras.fields) { _, new in new }
        return json(o)
    }

    static func renderCancelBody(fileID: String?) -> Data { json(fileID.map { ["fileId": $0] } ?? [:]) }

    /// `source` is "render:<render id>", "export", "recording", or "" for automatic.
    static func playBody(source: String) -> Data { json(["source": source]) }

    /// `POST .../renders` -> `{id, existing, state, folderId, fileId?, upDone}`: the same sender, name and size while uploading
    /// answers the same row, with the file already there when it is.
    static func decodeRenderCreated(_ data: Data) -> RenderStart? {
        guard let o = object(data), let id = o["id"] as? String, !id.isEmpty else { return nil }
        return RenderStart(id: id, fileID: (o["fileId"] as? String).flatMap { $0.isEmpty ? nil : $0 }, existing: o["existing"] as? Bool ?? false)
    }

    /// `GET .../renders` (and `renders` + `play` on the session answer): the renders people sent, newest first, and which one plays.
    static func decodeRenders(_ data: Data) -> RenderList {
        let o = object(data) ?? [:]
        let list: [CarrierRender] = (o["renders"] as? [[String: Any]] ?? []).compactMap { r in
            guard let id = r["id"] as? String, !id.isEmpty else { return nil }
            return CarrierRender(id: id, name: r["name"] as? String ?? "", by: r["by"] as? String ?? r["byName"] as? String ?? "",
                                 at: date(r["made"] ?? r["at"]), size: int64(r["size"]),
                                 lengthSeconds: (r["lengthSeconds"] as? Double) ?? (r["lengthSeconds"] as? Int).map(Double.init),
                                 state: CarrierRender.State(rawValue: r["state"] as? String ?? "ready") ?? .ready)
        }.sorted { ($0.at ?? .distantPast) > ($1.at ?? .distantPast) }
        let rawPlay = (o["play"] as? String) ?? ((o["play"] as? [String: Any])?["source"] as? String)
        let play = rawPlay?.isEmpty == true ? nil : rawPlay
        return RenderList(renders: list, play: play)
    }

    /// Version envelope file name in `versions/`, the same as the service's `versionFileName`: `<UTC stamp>-<first name>-<safe name>`.
    static func versionFileName(at date: Date, byName: String, name: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let first = String(safeName(byName.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? "someone").prefix(20))
        return "\(f.string(from: date))-\(first)-\(safeName(name))"
    }

    static func safeName(_ n: String) -> String {
        let folded = n.decomposedStringWithCompatibilityMapping
        var out = ""
        var lastDash = false
        for ch in folded.unicodeScalars {
            let ok = (ch.value < 128) && (CharacterSet.alphanumerics.contains(ch) || ch == "." || ch == "_" || ch == "-")
            if ok { out.unicodeScalars.append(ch); lastDash = false }
            else if !lastDash { out += "-"; lastDash = true }
        }
        while out.hasPrefix("-") || out.hasPrefix(".") { out.removeFirst() }
        while out.hasSuffix("-") { out.removeLast() }
        let cut = String(out.prefix(60))
        return cut.isEmpty ? "version" : cut
    }
}

/// A file in the owner's package folder, by path from the folder's root (`shared-media/ab12cd34-music.mp3`).
struct DirectFileRef: Codable, Equatable {
    var path: String
    var id: String
    var size: Int64
}

enum EditGrantState: String, Equatable {
    case needsConnect = "needs_connect", needsCopy = "needs_copy", applying, active, refused
    case ownerOffline = "owner_offline", removing
    case unknown
}

/// What the service says about one person's edit access in WorkDrive (`edit` on a row and on each person, `grant` on `direct`).
struct EditGrant: Equatable {
    var state: EditGrantState
    /// The service's own words, when it has them.
    var message: String = ""
    /// The Zoho error that refused it (R910...), when there is one.
    var code: String?
}

/// `GET .../package/direct`.
struct DirectInfo: Equatable {
    var folderID: String
    var region: ZohoRegion?
    /// Nil for the owner and for a service that does not say: the same as active.
    var grant: EditGrant?
    var versionsFolder: String?
    var mediaFolder: String?
    var rendersFolder: String?
    /// What is in the package now (path, WorkDrive id, size), for "is this file already there".
    var files: [DirectFileRef]

    var canWrite: Bool { grant == nil || grant?.state == .active }
}

/// One render someone sent to the session (the `renders/` folder).
struct CarrierRender: Equatable, Identifiable {
    enum State: String { case uploading, ready, failed, canceled }
    var id: String
    var name: String
    var by: String
    var at: Date?
    var size: Int64
    var lengthSeconds: Double?
    var state: State
}

/// What the service answers to "a render starts".
struct RenderStart: Equatable {
    var id: String
    /// The file already in `renders/` (a resumed send), when there is one.
    var fileID: String?
    var existing: Bool
}

struct RenderList: Equatable {
    var renders: [CarrierRender]
    /// What plays on the web and goes to YouTube: "render:<id>", "export", "recording", or nil (automatic).
    var play: String?
}

/// Which take an automatic video is of: the take's file name and its number in the session.
struct RenderAuto: Codable, Equatable, Sendable {
    var takeFile: String
    var takeNo: Int
}

/// What a render says about itself besides its file (docs/specs/time-maps.md TM9): the time map of the video and the saved version it
/// was made from. Either may be missing (an old render, or a version that was not saved).
struct RenderExtras: Equatable, Sendable {
    var timeMap: TimeMap?
    var versionId: String?
    /// Set on a video the Mac made by itself from a saved edit (workdrive-sharing.md SV8).
    var auto: RenderAuto?

    /// The fields of a request body. A map the server cannot keep (more than 2,000 stretches) is left out, not cut.
    var fields: [String: Any] {
        var o: [String: Any] = [:]
        if let m = timeMap, m.segs.count <= TimeMapRules.maxSegments, let obj = TimeMapRules.jsonObject(m) { o["timeMap"] = obj }
        if let v = versionId, !v.isEmpty { o["versionId"] = String(v.prefix(64)) }
        if let a = auto { o["auto"] = true; o["takeFile"] = a.takeFile; o["takeNo"] = a.takeNo }
        return o
    }
}
