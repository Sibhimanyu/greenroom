//
//  CarrierRules.swift
//
//  Lab's copy of App/Share/CarrierRules.swift, cut to the upload and sharing calls Lab makes: what the service sends and
//  expects, and the plain words for its failures. Cut: package download, versions, direct editing, renders, section
//  scopes. Foundation only.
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

/// A short-lived WorkDrive access token for this Mac (`GET /api/workdrive/token`). It is for the Mac's OWN WorkDrive.
struct CarrierToken: Equatable {
    var accessToken: String
    var expiresAt: Date
    var region: ZohoRegion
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
        case "update_required"?: return .other(updateLine)
        case "R214"?: return .unknownZohoEmail("")
        case let c? where ShareProblemRules.sharingRefusalIDs.contains(c): return .sharingRefused(owner: "")
        default: break
        }
        switch status {
        // 401 never gets here: ServiceClient answers it as `.signedOut`.
        case 426: return .other(updateLine)
        case 403, 404: return .accessRemoved
        case 409: return .other(text.isEmpty ? "That could not be done right now. Try again." : text)
        case 413: return .tooBig
        case 429: return .rateLimited
        case 500...599: return .serverTrouble(status)
        default: return .other(text.isEmpty ? "Greenroom answered with an error (\(status))." : text)
        }
    }

    static let updateLine = "Update Greenroom Lab to keep using this."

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

    // MARK: - Writing requests

    private static func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }

    /// The Mac's stable id for a local session: its folder name, kept to the safe alphabet the service takes.
    static func packageKey(folderName: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let mapped = String(folderName.map { allowed.contains($0) ? $0 : "-" })
        return String(mapped.prefix(80))
    }

    static func createBody(key: String, title: String, lengthSeconds: Double?, started: Date?) -> Data {
        var o: [String: Any] = ["key": key, "title": String(title.prefix(80))]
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

    static func shareBody(email: String, role: ShareRole) -> Data {
        json(["email": email, "role": role == .editor ? "edit" : "view"])
    }

    static func emailBody(_ email: String) -> Data { json(["email": email]) }

    /// `GET .../sessions/<id>`: the people it is shared with, the owner left out. nil: the answer names no list.
    static func decodePeople(_ data: Data) -> [SharePerson]? {
        guard let list = object(data)?["people"] as? [[String: Any]] else { return nil }
        return list.compactMap { p in
            guard let email = p["email"] as? String, !email.isEmpty, p["role"] as? String != "owner" else { return nil }
            let needsConnect = (p["edit"] as? [String: Any])?["state"] as? String == "needs_connect"
            return SharePerson(email: email, role: p["role"] as? String == "editor" ? .editor : .viewer, needsConnect: needsConnect)
        }
    }

    /// `GET .../packages` -> the ids of the sessions this account has a package for. nil: not such an answer.
    static func decodeMine(_ data: Data) -> Set<String>? {
        guard let list = object(data)?["packages"] as? [[String: Any]] else { return nil }
        return Set(list.compactMap { $0["id"] as? String })
    }
}

/// Someone a recording is shared with.
struct SharePerson: Equatable, Identifiable {
    var id: String { email }
    var email: String
    var role: ShareRole
    /// Can edit, and they have not connected their WorkDrive yet.
    var needsConnect = false
}
