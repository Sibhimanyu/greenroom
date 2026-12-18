import Foundation

/// An in-memory WorkDrive for the sharing tests: a tree of folders and files, failure switches and call logs.
final class FakeWorkDriveClient: WorkDriveClient {
    struct Node { var item: WDItem; var data: Data? }
    var nodes: [String: Node] = [:]
    private var counter = 0
    var user = WDUser(zuid: "100", name: "Sam Sharer", email: "sam@example.com")
    let myFolders = "myfolders"

    /// Fails the next `times` uploads of a file with this name (nil: any name) with `error`.
    var uploadFailures: [(name: String?, error: ShareProblem, times: Int)] = []
    var shareFailure: ShareProblem?
    private(set) var uploadLog: [String] = []
    private(set) var shareCalls: [(item: String, emails: [String], role: ShareRole, note: String)] = []
    private(set) var trashed: [String] = []
    private(set) var removedPermissions: [String] = []
    var permissionList: [WDPermission] = []
    var sharedItems: [WDItem] = []
    var honoursRange = true
    var downloadFailure: ShareProblem?
    private(set) var downloadResumes: [Int64] = []

    init() { nodes[myFolders] = Node(item: WDItem(id: myFolders, name: "My Folders", isFolder: true), data: nil) }

    private func newID() -> String { counter += 1; return "id\(counter)" }

    func currentUser() async throws -> WDUser { user }
    func myFoldersID() async throws -> String { myFolders }

    func createFolder(name: String, parentID: String) async throws -> WDItem {
        let item = WDItem(id: newID(), name: name, isFolder: true, parentID: parentID)
        nodes[item.id] = Node(item: item, data: nil)
        return item
    }

    func listChildren(folderID: String) async throws -> [WDItem] {
        nodes.values.filter { $0.item.parentID == folderID && !trashed.contains($0.item.id) }.map(\.item).sorted { $0.name < $1.name }
    }

    func itemInfo(id: String) async throws -> WDItem {
        guard let n = nodes[id] else { throw ShareProblem.accessRemoved }
        return n.item
    }

    private func put(name: String, parent: String, data: Data, overwrite: Bool) throws -> WDItem {
        uploadLog.append(name)
        if let i = uploadFailures.firstIndex(where: { ($0.name == nil || $0.name == name) && $0.times > 0 }) {
            uploadFailures[i].times -= 1
            throw uploadFailures[i].error
        }
        if let existing = nodes.values.first(where: { $0.item.parentID == parent && $0.item.name == name && !trashed.contains($0.item.id) }) {
            guard overwrite else { throw ShareProblem.nameExists }
            nodes[existing.item.id]?.data = data
            nodes[existing.item.id]?.item.size = Int64(data.count)
            return nodes[existing.item.id]!.item
        }
        let item = WDItem(id: newID(), name: name, isFolder: false, size: Int64(data.count), parentID: parent)
        nodes[item.id] = Node(item: item, data: data)
        return item
    }

    func upload(fileURL: URL, name: String, parentID: String, overwrite: Bool, control: TransferControl,
                progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem {
        let data = try Data(contentsOf: fileURL)
        let item = try put(name: name, parent: parentID, data: data, overwrite: overwrite)
        progress(Int64(data.count))
        return item
    }

    func upload(data: Data, name: String, parentID: String, overwrite: Bool) async throws -> WDItem {
        try put(name: name, parent: parentID, data: data, overwrite: overwrite)
    }

    func download(id: String, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        if let f = downloadFailure { throw f }
        guard let data = nodes[id]?.data else { throw ShareProblem.accessRemoved }
        downloadResumes.append(resumeFrom)
        if resumeFrom > 0, honoursRange {
            let h = try FileHandle(forWritingTo: destination)
            try h.seekToEnd()
            try h.write(contentsOf: data.suffix(from: Int(resumeFrom)))
            try h.close()
        } else {
            try data.write(to: destination)
        }
        progress(Int64(data.count))
        return Int64(data.count)
    }

    func share(itemID: String, emails: [String], role: ShareRole, note: String) async throws {
        if let f = shareFailure { throw f }
        shareCalls.append((itemID, emails, role, note))
    }

    func permissions(itemID: String) async throws -> [WDPermission] { permissionList }
    func removePermission(id: String) async throws { removedPermissions.append(id) }
    func sharedWithMe() async throws -> [WDItem] { sharedItems }
    func trash(id: String) async throws { trashed.append(id) }

    /// The names of every file in the tree under `folderID`, as paths.
    func tree(_ folderID: String, prefix: String = "") -> [String: Data] {
        var out: [String: Data] = [:]
        for n in nodes.values where n.item.parentID == folderID && !trashed.contains(n.item.id) {
            if n.item.isFolder { out.merge(tree(n.item.id, prefix: prefix + n.item.name + "/")) { a, _ in a } }
            else { out[prefix + n.item.name] = n.data }
        }
        return out
    }
}

final class FakeTransport: HTTPTransport {
    var responses: [(Int, String)] = []
    private(set) var requests: [URLRequest] = []
    var delay: UInt64 = 0
    var failure: Error?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        if let failure { throw failure }
        let (code, body) = responses.isEmpty ? (200, "{}") : responses.removeFirst()
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}
