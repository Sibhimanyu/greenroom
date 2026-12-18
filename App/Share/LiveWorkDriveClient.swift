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

    func currentUser() async throws -> WDUser {
        if let u = cachedUser { return u }
        let data = try await send(try await request("GET", "users/me"))
        let d = json(data)["data"] as? [String: Any] ?? [:]
        let a = d["attributes"] as? [String: Any] ?? [:]
        let u = WDUser(zuid: d["id"] as? String ?? "", name: a["display_name"] as? String ?? "", email: a["email_id"] as? String ?? "")
        cachedUser = u
        return u
    }

    private func teamMemberID() async throws -> String {
        if let t = cachedTeamMember { return t }
        let user = try await currentUser()
        let teams = json(try await send(try await request("GET", "users/\(user.zuid)/teams")))["data"] as? [[String: Any]] ?? []
        guard let team = teams.first?["id"] as? String else { throw ShareProblem.other("Your Zoho account has no WorkDrive team.") }
        let me = json(try await send(try await request("GET", "teams/\(team)/currentuser")))["data"] as? [String: Any]
        guard let id = me?["id"] as? String else { throw ShareProblem.other("WorkDrive did not say who you are in your team.") }
        cachedTeamMember = id
        return id
    }

    func myFoldersID() async throws -> String {
        if let m = cachedMyFolders { return m }
        let tm = try await teamMemberID()
        let list = json(try await send(try await request("GET", "users/\(tm)/privatespace")))["data"] as? [[String: Any]]
        guard let id = list?.first?["id"] as? String else { throw ShareProblem.other("WorkDrive did not give your My Folders.") }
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
            return (json(out)["data"] as? [[String: Any]])?.first.map(item) ?? WDItem(id: "", name: name, isFolder: false, size: size)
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

    // MARK: download (verified: download-file; Range support UNVERIFIED, so a 200 restarts the file)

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
                throw ShareProblemRules.map(status: failure.status, zohoID: e.id, text: e.text)
            }
            return result.total
        } catch { throw ShareProblemRules.map(error: error) }
    }

    // MARK: sharing

    func share(itemID: String, emails: [String], role: ShareRole, note: String) async throws {
        // UNVERIFIED: POST /permissions with this body is from memory of Zoho's "share" call; the attribute names match
        // the Permissions schema in files-folders.json (resource_id, email_id, role_id, shared_type, message,
        // send_notification_mail). The role ids (WorkDriveRoles) are guesses.
        for email in emails {
            var attrs: [String: Any] = ["resource_id": itemID, "shared_type": "personal", "email_id": email,
                                        "role_id": WorkDriveRoles.id(for: role), "send_notification_mail": true]
            if !note.isEmpty { attrs["message"] = note }
            let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": attrs, "type": "permissions"]])
            _ = try await send(try await request("POST", "permissions", body: body))
        }
    }

    func permissions(itemID: String) async throws -> [WDPermission] {
        // Verified path: GET /files/{id}/permissions (files-folders.json, "Get Shared Users of File").
        let list = json(try await send(try await request("GET", "files/\(itemID)/permissions")))["data"] as? [[String: Any]] ?? []
        return list.map { d in
            let a = d["attributes"] as? [String: Any] ?? [:]
            return WDPermission(id: a["permissionid"] as? String ?? d["id"] as? String ?? "",
                                email: a["email_id"] as? String ?? "", roleID: a["role_id"] as? Int ?? 0)
        }
    }

    func removePermission(id: String) async throws {
        // UNVERIFIED: DELETE /permissions/{permissionid}.
        _ = try await send(try await request("DELETE", "permissions/\(id)"))
    }

    func sharedWithMe() async throws -> [WDItem] {
        // Verified: get-files-in-shared-with-me (users/{tm}/incomingfiles) and team-member-files.json (incomingfolders).
        let tm = try await teamMemberID()
        var out: [WDItem] = []
        for kind in ["incomingfolders", "incomingfiles"] {
            var offset = 0
            while true {
                let q = [URLQueryItem(name: "page[limit]", value: "50"), URLQueryItem(name: "page[offset]", value: "\(offset)")]
                let page = items(try await send(try await request("GET", "users/\(tm)/\(kind)", query: q)))
                out += page
                if page.count < 50 { break }
                offset += 50
            }
        }
        return out
    }

    func trash(id: String) async throws {
        // Verified: PATCH /files/{id} with status "51" moves to Trash (files-folders.json).
        let body = try JSONSerialization.data(withJSONObject: ["data": ["attributes": ["status": "51"], "type": "files"]])
        _ = try await send(try await request("PATCH", "files/\(id)", body: body))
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
