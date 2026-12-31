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
    private(set) var uploadLog: [String] = []
    private(set) var trashed: [String] = []
    var honoursRange = true
    var downloadFailure: ShareProblem?
    var onDownload: (() -> Void)?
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
        onDownload?()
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

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { value = v }
}

/// The Greenroom service for the sharing tests: records what the engine tells it, and (as a PackageSource) hands out
/// "addresses" that are file ids in a FakeWorkDriveClient, the way the real service hands out WorkDrive links.
final class FakePackageService: PackageService, PackageSource {
    let drive: FakeWorkDriveClient
    var folderID: String?
    private(set) var created: [(key: String, title: String)] = []
    private(set) var published: [(session: String, folder: String, size: Int64)] = []
    /// What the engine told the service about the upload's life, in order ("begin", "progress", "commit", "cancel", "fail").
    private(set) var events: [String] = []
    private(set) var commits: [CloudCommit] = []
    /// What `cancelUpload` answers (true: a first upload, forgotten).
    var cancelRemoves = true
    var commitFailure: ShareProblem?
    private(set) var shared: [(session: String, email: String, role: ShareRole)] = []
    private(set) var removed: [(session: String, deleteCopy: Bool)] = []
    var failure: ShareProblem?
    var linkFailure: ShareProblem?

    init(drive: FakeWorkDriveClient) { self.drive = drive }

    func createPackage(key: String, title: String, lengthSeconds: Double?) async throws -> String {
        if let failure { throw failure }
        created.append((key, title))
        return "S1"
    }
    func beginUpload(sessionID: String, folderID: String, totalBytes: Int64) async throws {
        if let failure { throw failure }
        events.append("begin")
    }
    func reportProgress(sessionID: String, doneBytes: Int64, totalBytes: Int64) async throws { events.append("progress") }
    func commitUpload(sessionID: String, commit: CloudCommit) async throws {
        if let failure { throw failure }
        if let commitFailure { throw commitFailure }
        events.append("commit")
        commits.append(commit)
        self.folderID = commit.folderID
        published.append((sessionID, commit.folderID, commit.size))
    }
    func cancelUpload(sessionID: String) async throws -> Bool { events.append("cancel"); return cancelRemoves }
    func failUpload(sessionID: String) async throws { events.append("fail") }
    var deliveryAnswer: InviteDelivery?
    func shareReportingDelivery(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?, resend: Bool) async throws -> InviteDelivery? {
        try await share(sessionID: sessionID, email: email, role: role)
        return deliveryAnswer
    }
    func share(sessionID: String, email: String, role: ShareRole) async throws {
        if let failure { throw failure }
        shared.append((sessionID, email, role))
    }
    func unshare(sessionID: String, email: String) async throws {}
    func removePackage(sessionID: String, deleteCopy: Bool) async throws {
        if let failure { throw failure }
        removed.append((sessionID, deleteCopy))
    }

    func links(sessionID: String, paths: [String]?) async throws -> [PackageLink] {
        if let linkFailure { throw linkFailure }
        guard let folder = folderID else { throw ShareProblem.accessRemoved }
        var out: [PackageLink] = []
        func walk(_ id: String, _ prefix: String) async throws {
            for c in try await drive.listChildren(folderID: id) {
                if c.isFolder { try await walk(c.id, prefix + c.name + "/") }
                else if paths == nil || paths!.contains(prefix + c.name) { out.append(PackageLink(path: prefix + c.name, size: c.size, location: c.id)) }
            }
        }
        try await walk(folder, "")
        return out
    }
    func download(_ link: PackageLink, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        try await drive.download(id: link.location, to: destination, resumeFrom: resumeFrom, control: control, progress: progress)
    }
}
