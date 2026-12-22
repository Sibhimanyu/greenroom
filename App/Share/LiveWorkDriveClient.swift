//
//  LiveWorkDriveClient.swift
//  Greenroom
//
//  `WorkDriveClient` over URLSession, talking to the host Zoho names for the account's data centre. Each call says in a
//  comment whether it was read from Zoho's documents or is a guess (// UNVERIFIED:); the list is in
//  docs/specs/workdrive-sharing.md "Unverified calls". Foundation only.
//
import Foundation

final class LiveWorkDriveClient: WorkDriveClient {
    private let tokens: ZohoTokenProviding
    private let session: URLSession
    private var cachedUser: WDUser?
    private var cachedMyFolders: String?
    private var cachedTeamMember: String?
    /// Files above this go to the stream upload server (250 MB; a test lowers it).
    var streamThreshold = ShareSizeRules.multipartLimit

    init(tokens: ZohoTokenProviding, session: URLSession = .shared) {
        self.tokens = tokens
        self.session = session
    }

    /// The Greenroom account changed: the person and folder ids read for the last one are not the next one's.
    func forgetAccount() {
        cachedUser = nil; cachedMyFolders = nil; cachedTeamMember = nil; preferredTeam = nil; meMyFolders = nil
    }

    // MARK: plumbing

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                         host: ((ZohoRegion) -> URL)? = nil, headers: [String: String] = [:]) async throws -> URLRequest {
        let (token, region) = try await tokens.accessToken()
        let base = host?(region) ?? region.api.appendingPathComponent("workdrive/api/v1")
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!)
        r.httpMethod = method
        r.setValue("Zoho-oauthtoken \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.api+json", forHTTPHeaderField: "Accept")
        if let body { r.httpBody = body; r.setValue("application/vnd.api+json", forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    private func send(_ r: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: r)
            return try check(data, response)
        } catch { throw ShareProblemRules.map(error: error) }
    }

    private func check(_ data: Data, _ response: URLResponse) throws -> Data {
        guard let http = response as? HTTPURLResponse else { throw ShareProblem.other("No answer from Zoho.") }
        if (200...299).contains(http.statusCode) { return data }
        let e = ShareProblemRules.zohoError(in: data)
        throw ShareProblemRules.map(status: http.statusCode, zohoID: e.id, text: e.text ?? String(data: data.prefix(300), encoding: .utf8))
    }

    private func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

    private func item(_ d: [String: Any]) -> WDItem {
        let a = d["attributes"] as? [String: Any] ?? [:]
        let info = a["storage_info"] as? [String: Any] ?? [:]
        func int64(_ v: Any?) -> Int64 { (v as? Int64) ?? (v as? Int).map(Int64.init) ?? (v as? Double).map(Int64.init) ?? 0 }
        return WDItem(id: d["id"] as? String ?? "", name: a["name"] as? String ?? a["display_attr_name"] as? String ?? "",
                      isFolder: a["is_folder"] as? Bool ?? false,
                      size: int64(info["size_in_bytes"]),
                      modifiedMillis: int64(a["modified_time_in_millisecond"]),
                      // UNVERIFIED: the field that says when it was shared; the list is sorted by shared_time so one exists.
                      sharedMillis: int64(a["shared_time_in_millisecond"] ?? a["shared_time_in_millis"] ?? a["status_change_time_in_millisecond"]),
                      createdBy: a["created_by"] as? String ?? "",
                      parentID: a["parent_id"] as? String ?? "")
    }

    private func items(_ data: Data) -> [WDItem] { (json(data)["data"] as? [[String: Any]] ?? []).map(item) }

    // MARK: who I am (verified: get-user-info, get-all-teams-of-user, get-current-team-member, get-my-folders-id)

    private var preferredTeam: String?
    private var meMyFolders: String?

    func currentUser() async throws -> WDUser {
        if let u = cachedUser { return u }
        let data = try await send(try await request("GET", "users/me"))
        let d = json(data)["data"] as? [String: Any] ?? [:]
        let a = d["attributes"] as? [String: Any] ?? [:]
        let u = WDUser(zuid: d["id"] as? String ?? "", name: a["display_name"] as? String ?? "", email: a["email_id"] as? String ?? "")
        preferredTeam = (a["preferred_team_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }   // enterprise orgs: the team the person works in
        // Enterprise orgs (tested live on Zoho Corporation, 2026-12-18): users/me names My Folders directly; the team routes answer empty.
        meMyFolders = ((a["preferred_org_info"] as? [String: Any])?["privatespace_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        cachedUser = u
        return u
    }

    private func teamMemberID() async throws -> String {
        if let t = cachedTeamMember { return t }
        let user = try await currentUser()
        let raw = try await send(try await request("GET", "users/\(user.zuid)/teams"))
        let teams = json(raw)["data"] as? [[String: Any]] ?? []
        // An org account (e.g. Zoho Corporation, Enterprise) can answer an empty team list; users/me still names its preferred team.
        guard let team = (teams.first?["id"] as? String) ?? preferredTeam else {
            // Show what WorkDrive actually answered (team names and ids only; no tokens), so a live failure can be read.
            let said = String(data: raw.prefix(400), encoding: .utf8) ?? ""
            throw ShareProblem.other("Your Zoho account has no WorkDrive team. WorkDrive said: \(said)")
        }
        let meRaw = try await send(try await request("GET", "teams/\(team)/currentuser"))
        let meData = json(meRaw)["data"]
        // The member can come back as an object or a one-item list, its id at the top or under attributes.
        let me = (meData as? [String: Any]) ?? (meData as? [[String: Any]])?.first
        let attrs = me?["attributes"] as? [String: Any]
        guard let id = (me?["id"] as? String) ?? (attrs?["team_member_id"] as? String) ?? (attrs?["member_id"] as? String) else {
            let said = String(data: meRaw.prefix(500), encoding: .utf8) ?? ""
            throw ShareProblem.other("WorkDrive did not say who you are in your team. WorkDrive said: \(said)")
        }
        cachedTeamMember = id
        return id
    }

    func myFoldersID() async throws -> String {
        if let m = cachedMyFolders { return m }
        let user = try await currentUser()
        if let m = meMyFolders { cachedMyFolders = m; return m }
        // users/{zuid}/privatespace answers for org accounts too (live, 2026-12-18); the team-member route is the documented fallback.
        if let raw = try? await send(try await request("GET", "users/\(user.zuid)/privatespace")),
           let id = (json(raw)["data"] as? [[String: Any]])?.first?["id"] as? String {
            cachedMyFolders = id; return id
        }
        let tm = try await teamMemberID()
        let psRaw = try await send(try await request("GET", "users/\(tm)/privatespace"))
        let ps = json(psRaw)["data"]
        let list = (ps as? [[String: Any]]) ?? ((ps as? [String: Any]).map { [$0] })
        guard let id = list?.first?["id"] as? String else {
            let said = String(data: psRaw.prefix(500), encoding: .utf8) ?? ""
            throw ShareProblem.other("WorkDrive did not give your My Folders. WorkDrive said: \(said)")
        }
        cachedMyFolders = id
        return id
    }

    // MARK: folders and lists (verified: create-folder, folders.json GET /files/{id}/files, files-folders.json GET /files/{id})

    func createFolder(name: String, parentID: String) async throws -> WDItem {
        let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": ["parent_id": parentID, "name": name], "type": "files"]])
        let data = try await send(try await request("POST", "files", body: body))
        let d = json(data)["data"] as? [String: Any] ?? [:]
        var out = item(d)
        if out.name.isEmpty { out.name = name }
        out.isFolder = true
        return out
    }

    func listChildren(folderID: String) async throws -> [WDItem] {
        var all: [WDItem] = []
        var offset = 0
        while true {
            let q = [URLQueryItem(name: "page[limit]", value: "50"), URLQueryItem(name: "page[offset]", value: "\(offset)")]
            let page = items(try await send(try await request("GET", "files/\(folderID)/files", query: q)))
            all += page
            if page.count < 50 { return all }
            offset += 50
        }
    }

    func itemInfo(id: String) async throws -> WDItem {
        let d = json(try await send(try await request("GET", "files/\(id)")))["data"] as? [String: Any] ?? [:]
        return item(d)
    }

    // MARK: upload (verified: upload-file, upload-large-file-250mb)

    func upload(fileURL: URL, name: String, parentID: String, overwrite: Bool, control: TransferControl,
                progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let delegate = ProgressDelegate(progress: progress, control: control)
        if size > streamThreshold {
            // POST {upload host}/workdrive-api/v1/stream/upload, raw bytes.
            var r = try await request("POST", "workdrive-api/v1/stream/upload", host: { $0.upload }, headers: [
                "x-filename": name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name,
                "x-parent_id": parentID, "upload-id": UUID().uuidString, "x-streammode": "1",
                "x-override-name-exist": overwrite ? "true" : "false"])
            r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            r.setValue("*/*", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await session.upload(for: r, fromFile: fileURL, delegate: delegate)
                _ = try check(data, response)
                // The stream answer is not the file's meta; find the file by name.
                if let found = try await listChildren(folderID: parentID).first(where: { $0.name == name }) { return found }
                return WDItem(id: "", name: name, isFolder: false, size: size)
            } catch { throw ShareProblemRules.map(error: error) }
        }
        // POST /upload multipart: parent_id, override-name-exist, content.
        let boundary = "greenroom-\(UUID().uuidString)"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("greenroom-upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        try Self.writeMultipart(boundary: boundary, fields: [("parent_id", parentID), ("override-name-exist", overwrite ? "true" : "false")],
                                fileName: name, file: fileURL, to: temp)
        var r = try await request("POST", "upload")
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await session.upload(for: r, fromFile: temp, delegate: delegate)
            let out = try check(data, response)
            // The upload answer's own "id" is not the file: the file's id is attributes.resource_id (live, 2026-12-18:
            // downloading by the outer id gives 401 URL_RULE_NOT_CONFIGURED).
            guard let d = (json(out)["data"] as? [[String: Any]])?.first else { return WDItem(id: "", name: name, isFolder: false, size: size) }
            var it = item(d)
            let a = d["attributes"] as? [String: Any] ?? [:]
            if let rid = a["resource_id"] as? String, !rid.isEmpty { it.id = rid }
            if it.name.isEmpty { it.name = (a["FileName"] as? String) ?? name }
            if it.size == 0 { it.size = size }
            return it
        } catch { throw ShareProblemRules.map(error: error) }
    }

    func upload(data: Data, name: String, parentID: String, overwrite: Bool) async throws -> WDItem {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("greenroom-small-\(UUID().uuidString)")
        try data.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        return try await upload(fileURL: temp, name: name, parentID: parentID, overwrite: overwrite, control: TransferControl(), progress: { _ in })
    }

    /// The multipart body goes to a temp file so a 250 MB layer is never held in memory.
    static func writeMultipart(boundary: String, fields: [(String, String)], fileName: String, file: URL, to out: URL) throws {
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let w = try FileHandle(forWritingTo: out)
        defer { try? w.close() }
        func put(_ s: String) { w.write(Data(s.utf8)) }
        for (k, v) in fields { put("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n") }
        let safe = fileName.replacingOccurrences(of: "\"", with: "'")
        put("--\(boundary)\r\nContent-Disposition: form-data; name=\"content\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
        let r = try FileHandle(forReadingFrom: file)
        defer { try? r.close() }
        while let chunk = try r.read(upToCount: 4 << 20), !chunk.isEmpty { w.write(chunk) }
        put("\r\n--\(boundary)--\r\n")
    }

    // MARK: download (the sharer's own files; verified: download-file; Range support UNVERIFIED, so a 200 restarts the file)

    func download(id: String, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        var headers: [String: String] = [:]
        if resumeFrom > 0 { headers["Range"] = "bytes=\(resumeFrom)-" }
        var r = try await request("GET", "v1/workdrive/download/\(id)", host: { $0.download }, headers: headers)
        r.setValue("*/*", forHTTPHeaderField: "Accept")
        let streamer = StreamDownload(destination: destination, resumeFrom: resumeFrom, control: control, progress: progress)
        do {
            let result = try await streamer.run(r)
            if let failure = result.failure {
                let e = ShareProblemRules.zohoError(in: failure.body)
                #if DEBUG
                // Live diagnosis (2026-12-18): the debug test's download came back "connect again"; show what WorkDrive said.
                let said = String(data: failure.body.prefix(300), encoding: .utf8) ?? ""
                throw ShareProblem.other("WorkDrive refused the download (\(failure.status)) at \(r.url?.host ?? "?"): \(said)")
                #else
                throw ShareProblemRules.map(status: failure.status, zohoID: e.id, text: e.text)
                #endif
            }
            return result.total
        } catch let p as ShareProblem { throw p } catch { throw ShareProblemRules.map(error: error) }
    }

    func trash(id: String) async throws {
        // Verified: PATCH /files/{id} with status "51" moves to Trash (files-folders.json).
        let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": ["status": "51"], "type": "files"]])
        _ = try await send(try await request("PATCH", "files/\(id)", body: body))
    }
}

/// Downloads from a short-lived address the Greenroom service made (an external link to one file). No token is sent: the
/// address is the permission. A 206 appends, a 200 restarts the file (a server that ignores Range still gives a whole file).
enum LinkDownload {
    static func run(url: URL, to destination: URL, resumeFrom: Int64, control: TransferControl,
                    progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        var r = URLRequest(url: url)
        r.setValue("*/*", forHTTPHeaderField: "Accept")
        if resumeFrom > 0 { r.setValue("bytes=\(resumeFrom)-", forHTTPHeaderField: "Range") }
        let streamer = StreamDownload(destination: destination, resumeFrom: resumeFrom, control: control, progress: progress)
        do {
            let result = try await streamer.run(r)
            if let failure = result.failure {
                let e = ShareProblemRules.zohoError(in: failure.body)
                // An expired or revoked address reads as 401/403/404: the person asks the service for a new one.
                throw ShareProblemRules.map(status: failure.status == 401 ? 403 : failure.status, zohoID: e.id, text: e.text)
            }
            return result.total
        } catch { throw ShareProblemRules.map(error: error) }
    }
}

/// Reports bytes sent and stops the transfer when asked.
private final class ProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: @Sendable (Int64) -> Void
    let control: TransferControl
    init(progress: @escaping @Sendable (Int64) -> Void, control: TransferControl) { self.progress = progress; self.control = control }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress(totalBytesSent)
        if control.isCancelled { task.cancel() }
    }
}

/// Streams a download to a file in big pieces (a byte-by-byte loop is too slow for gigabytes). A 206 appends, a 200
/// restarts the file, so a server that ignores Range still gives a whole file.
private final class StreamDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Result { var total: Int64; var failure: (status: Int, body: Data)? }
    private let destination: URL
    private let resumeFrom: Int64
    private let control: TransferControl
    private let progress: @Sendable (Int64) -> Void
    private var handle: FileHandle?
    private var total: Int64 = 0
    private var failure: (status: Int, body: Data)?
    private var continuation: CheckedContinuation<Result, Error>?
    private var session: URLSession?

    init(destination: URL, resumeFrom: Int64, control: TransferControl, progress: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination; self.resumeFrom = resumeFrom; self.control = control; self.progress = progress
    }

    func run(_ request: URLRequest) async throws -> Result {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Result, Error>) in
                continuation = c
                let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                session = s
                s.dataTask(with: request).resume()
            }
        } onCancel: { [weak self] in self?.session?.invalidateAndCancel() }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(status) { failure = (status, Data()); completionHandler(.allow); return }
        let append = status == 206 && resumeFrom > 0
        let fm = FileManager.default
        if !append { try? fm.removeItem(at: destination); fm.createFile(atPath: destination.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: destination)
        if append { _ = try? handle?.seekToEnd() }
        total = append ? resumeFrom : 0
        completionHandler(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if failure != nil { if failure!.body.count < 2000 { failure!.body.append(data) }; return }
        try? handle?.write(contentsOf: data)
        total += Int64(data.count)
        progress(total)
        if control.isCancelled { dataTask.cancel() }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        s.finishTasksAndInvalidate()
        guard let c = continuation else { return }
        continuation = nil
        if let error { c.resume(throwing: control.isCancelled ? CancellationError() : error) }
        else { c.resume(returning: Result(total: total, failure: failure)) }
    }
}
