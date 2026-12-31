//
//  LabCloudFakes.swift
//
//  A service and a WorkDrive in memory for LabCloudTests. No test here touches the network, the Keychain or the real
//  folders.
//
import Foundation
import XCTest

/// Stands for Lab's server, which has no address yet.
let labTestOrigin = "https://lab.example.test"

final class LabMemoryTokens: LabTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    init(_ token: String? = nil) { self.token = token }
    func read() -> String? { lock.lock(); defer { lock.unlock() }; return token }
    func save(_ token: String) -> Bool { lock.lock(); self.token = token; lock.unlock(); return true }
    func remove() { lock.lock(); token = nil; lock.unlock() }
}

/// The routes Lab calls, answered from memory.
final class LabFakeService: ServiceTransport, @unchecked Sendable {
    struct Call { var method: String; var host: String; var path: String; var body: [String: Any]; var headers: [String: String] }
    private let lock = NSLock()
    private var _calls: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return _calls }
    func calls(_ path: String) -> [Call] { calls.filter { $0.path == path } }

    var user = "u1"
    var connected = true
    /// Paths that answer this status and body, whatever else.
    var refuse: [String: (Int, String)] = [:]
    var people: [[String: Any]] = [["email": "me@example.com", "role": "owner"]]
    var mail = "sent"
    var mine = ["s1"]
    /// No network at all.
    var offline = false
    let token = String(repeating: "a", count: 64)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        if offline { throw URLError(.notConnectedToInternet) }
        let body = request.httpBody.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        lock.lock()
        _calls.append(Call(method: request.httpMethod ?? "GET", host: url.host ?? "", path: url.path, body: body, headers: request.allHTTPHeaderFields ?? [:]))
        let (status, answer) = route(url.path, body: body)
        lock.unlock()
        let data = (answer as? String).map { Data($0.utf8) } ?? (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
        return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func route(_ path: String, body: [String: Any]) -> (Int, Any) {
        if let r = refuse[path] { return (r.0, r.1) }
        return (path.hasPrefix("/api/lab/") ? lab(path, body: body) : account(path)) ?? (404, "{}")
    }

    private func ok(_ answer: [String: Any] = [:]) -> (Int, Any) { (200, answer) }

    private func account(_ path: String) -> (Int, Any)? {
        let device = String(repeating: "b", count: 40)
        switch path {
        case "/api/account/me": return ok(["signedIn": true, "userId": user, "email": "me@example.com", "name": "Asha Rao"])
        case "/api/account/link":
            let start: [String: Any] = ["deviceCode": device, "userCode": "ABCD-EFGH", "url": "/app/link?d=" + device,
                                        "expiresIn": 600, "interval": 1]
            return ok(start)
        case "/api/account/link/" + device: return ok(["state": "approved", "token": token])
        case "/api/account/devices/current/revoke": return ok()
        case "/api/account/connections":
            let drive: [String: Any] = ["id": "workdrive", "connected": connected, "label": "me@example.com"]
            let youtube: [String: Any] = ["id": "youtube", "connected": false]
            return ok(["vaultReady": true, "services": [drive, youtube]])
        case "/api/workdrive/status": return ok(["configured": true, "connected": connected, "dc": "in"])
        case "/api/workdrive/connect": return ok(["url": "https://accounts.zoho.in/oauth"])
        case "/api/workdrive/disconnect": connected = false; return ok()
        default: return nil
        }
    }

    private func lab(_ path: String, body: [String: Any]) -> (Int, Any)? {
        switch path {
        case "/api/lab/packages":
            let list: [[String: String]] = mine.map { ["id": $0] }
            return ok(["id": "s1", "sessionId": "s1", "session": ["id": "s1"], "packages": list])
        case "/api/lab/sessions/s1": return ok(["session": ["id": "s1"], "people": people])
        case "/api/lab/sessions/s1/share":
            let email = body["email"] as? String ?? ""
            let new = !people.contains { $0["email"] as? String == email }
            people.removeAll { $0["email"] as? String == email }
            people.append(["email": email, "role": body["role"] as? String == "edit" ? "editor" : "invited"])
            let delivery: [String: Any] = ["email": email, "mail": mail]
            return ok(new ? ["delivery": delivery] : [:])
        case "/api/lab/sessions/s1/unshare":
            people.removeAll { $0["email"] as? String == body["email"] as? String }
            return ok()
        case "/api/lab/sessions/s1/package/cancel": return ok(["removed": true])
        default: return path.hasPrefix("/api/lab/sessions/s1/package/") ? ok() : nil
        }
    }
}

/// My Folders in memory.
final class LabFakeDrive: WorkDriveClient, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: WDItem] = [:]
    private var contents: [String: Data] = [:]
    private var next = 0
    private var _uploaded: [String] = []
    private var _sent: [String] = []
    /// Where each file was sent, as `paths` writes it, in order.
    var sent: [String] { locked { _sent } }
    /// Names sent, in order (each send, also repeated ones).
    var uploaded: [String] { lock.lock(); defer { lock.unlock() }; return _uploaded }
    /// An upload of this name waits until it is let go or the job is stopped.
    var hold: String?
    private(set) var holding = false
    var failure: ShareProblem?

    private func locked<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }

    /// "Greenroom Lab/<folder>/web/a.mp4" for every file.
    var paths: [String] {
        locked { items.values.filter { !$0.isFolder }.map { path(of: $0.name, in: $0.parentID) }.sorted() }
    }

    private func path(of name: String, in parent: String) -> String {
        items[parent].map { path(of: $0.name, in: $0.parentID) + "/" + name } ?? name
    }

    private func put(_ name: String, _ parent: String, folder: Bool, data: Data) -> WDItem {
        locked {
            let old = items.values.first { $0.parentID == parent && $0.name == name }
            var item = old ?? WDItem(id: "", name: name, isFolder: folder, parentID: parent)
            if old == nil { next += 1; item.id = "f\(next)" }
            item.size = Int64(data.count)
            items[item.id] = item
            contents[item.id] = data
            return item
        }
    }

    func currentUser() async throws -> WDUser { WDUser(zuid: "1", name: "Asha", email: "me@example.com") }
    func myFoldersID() async throws -> String { if let failure { throw failure }; return "my" }
    func createFolder(name: String, parentID: String) async throws -> WDItem { put(name, parentID, folder: true, data: Data()) }
    func listChildren(folderID: String) async throws -> [WDItem] { locked { items.values.filter { $0.parentID == folderID } } }
    func itemInfo(id: String) async throws -> WDItem {
        guard let i = locked({ items[id] }) else { throw ShareProblem.accessRemoved }
        return i
    }

    func upload(fileURL: URL, name: String, parentID: String, overwrite: Bool, control: TransferControl,
                progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem {
        if let failure { throw failure }
        while hold == name {
            holding = true
            if control.isCancelled || Task.isCancelled { holding = false; throw CancellationError() }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        let data = try Data(contentsOf: fileURL)
        locked { _uploaded.append(name); _sent.append(path(of: name, in: parentID)) }
        progress(Int64(data.count))
        return put(name, parentID, folder: false, data: data)
    }

    func upload(data: Data, name: String, parentID: String, overwrite: Bool) async throws -> WDItem {
        locked { _uploaded.append(name) }
        return put(name, parentID, folder: false, data: data)
    }

    func download(id: String, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        let data = locked { contents[id] ?? Data() }
        try data.write(to: destination)
        return Int64(data.count)
    }

    func trash(id: String) async throws { locked { items[id] = nil; contents[id] = nil } }
}

final class LabFakeWake: LabWakeHolding {
    private(set) var held = false
    private(set) var holds = 0
    func hold() { if !held { holds += 1 }; held = true }
    func release() { held = false }
}

/// Writes what the real step writes: a playable copy, a thumbnail and `lab-web.json`.
struct LabFakeWebCopies: LabWebCopying {
    func prepare(session: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let web = session.appendingPathComponent("web/cameras")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 40).write(to: session.appendingPathComponent("web/Take 1 - Mac.mp4"))
        try Data(repeating: 2, count: 90).write(to: web.appendingPathComponent("Take 1 - Mac.mp4"))
        try Data(repeating: 3, count: 10).write(to: session.appendingPathComponent("thumbnail.jpg"))
        try Data(#"{"v":1,"takes":[{"no":1,"name":"Take 1","seconds":12.5}]}"#.utf8).write(to: session.appendingPathComponent("lab-web.json"))
        progress(1)
    }
}
