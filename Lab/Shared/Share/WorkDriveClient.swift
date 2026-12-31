//
//  WorkDriveClient.swift
//
//  Lab's copy of App/Share/WorkDriveClient.swift. Cut: `PackageSource` and `DirectService` (Lab neither downloads a
//  package nor edits one in place), and from `PackageService` the section, progress-free and remove calls.
//
//  The one door to the sharer's own Zoho WorkDrive (docs/specs/workdrive-sharing.md W50), plus the two doors to the
//  Greenroom service that make it a hidden carrier (`PackageService`, `PackageSource`). Everything the sharing code needs
//  is here as a protocol, so the live clients, the in-memory fakes in the tests, and any fix to an unverified call each
//  live in one place. Foundation only.
//
import Foundation

struct WDUser: Equatable {
    var zuid: String
    var name: String
    var email: String
}

/// A file or folder in WorkDrive.
struct WDItem: Equatable {
    var id: String
    var name: String
    var isFolder: Bool
    var size: Int64 = 0
    /// Milliseconds since 1970.
    var modifiedMillis: Int64 = 0
    var sharedMillis: Int64 = 0
    /// Who made it (WorkDrive's display name). For a shared folder: who shared it.
    var createdBy: String = ""
    var parentID: String = ""
}

/// Cooperative pause and cancel for one transfer.
final class TransferControl: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _suspended = false
    /// Stopped because the account left, not by the person: the job is kept for its owner.
    var isSuspended: Bool { lock.lock(); defer { lock.unlock() }; return _suspended }
    func suspend() { lock.lock(); _suspended = true; _cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
}

protocol WorkDriveClient: AnyObject {
    func currentUser() async throws -> WDUser
    /// The id of the person's My Folders (users/me, teams, currentuser, privatespace), remembered by the client.
    func myFoldersID() async throws -> String
    func createFolder(name: String, parentID: String) async throws -> WDItem
    func listChildren(folderID: String) async throws -> [WDItem]
    func itemInfo(id: String) async throws -> WDItem
    /// Uploads one file. `overwrite` puts a new top version over a file of the same name. `progress` gets the bytes
    /// sent so far. Throws `ShareProblem`.
    func upload(fileURL: URL, name: String, parentID: String, overwrite: Bool, control: TransferControl,
                progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem
    /// Uploads bytes held in memory (the manifest, rewritten edit files).
    func upload(data: Data, name: String, parentID: String, overwrite: Bool) async throws -> WDItem
    /// Downloads to `destination` (a file that may already hold the first `resumeFrom` bytes). Returns the bytes now in
    /// the file. A server that ignores Range restarts the file from zero.
    func download(id: String, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64
    func trash(id: String) async throws
    /// Free bytes in the person's WorkDrive; nil when it cannot be read.
    func freeBytes() async throws -> Int64?
}

extension WorkDriveClient {
    /// Stays nil on purpose (checked 2026-12-20 against the WorkDrive v1 docs, "Get team info"): the team answer has `storage_info.storage_used_in_bytes`
    /// (used) and `license_obj.allowed_space_bytes` (allowed), but the docs never say what the allowed figure means (their sample is 0, which could be
    /// "no limit") and no field gives free space. Guessing free = allowed - used could block every upload, so it is not done until a live answer from
    /// a real account proves the meaning. The auto-upload check then relies on the upload failing with `ShareProblem` (storage full) instead.
    func freeBytes() async throws -> Int64? { nil }
}

/// What the live client needs to call WorkDrive: a current access token for this person's WorkDrive and the data
/// centre it lives in. `CarrierClient` gets it from the Greenroom service; nothing on this Mac holds a Zoho secret.
protocol ZohoTokenProviding: AnyObject {
    func accessToken() async throws -> (token: String, region: ZohoRegion)
}

/// The service's side of sharing, on Lab's routes (`/api/lab/...`): it knows who a recording is shared with and where its
/// package lives. The files themselves go straight to the owner's WorkDrive.
protocol PackageService: AnyObject {
    /// Finds or makes the session for a local recording (`key`), and answers its id.
    func createPackage(key: String, title: String, lengthSeconds: Double?, started: Date?) async throws -> String
    /// The upload starts (or starts again).
    func beginUpload(sessionID: String, folderID: String, totalBytes: Int64) async throws
    /// How far the upload got (best effort).
    func reportProgress(sessionID: String, doneBytes: Int64, totalBytes: Int64) async throws
    /// Everything is uploaded: the service checks WorkDrive and only then calls the copy ready.
    func commitUpload(sessionID: String, commit: CloudCommit) async throws
    /// The person canceled. A first upload is forgotten (the partial folder is trashed): answers true. An update keeps the
    /// previous version live: answers false.
    func cancelUpload(sessionID: String) async throws -> Bool
    /// The upload failed for good.
    func failUpload(sessionID: String) async throws
}
