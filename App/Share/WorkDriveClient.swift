//
//  WorkDriveClient.swift
//  Greenroom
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

extension PackageService {
    func createPackage(key: String, title: String, lengthSeconds: Double?, sessionID: String?, started: Date?, mode: String?) async throws -> String {
        try await createPackage(key: key, title: title, lengthSeconds: lengthSeconds)
    }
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

/// The Greenroom service's side of sharing (docs/specs/workdrive-sharing.md W70 to W79): it knows who a session is shared
/// with and where its package lives. The files themselves go straight to the sharer's WorkDrive.
protocol PackageService: AnyObject {
    /// Finds or makes the library session for a local session (`key`), and answers its id.
    func createPackage(key: String, title: String, lengthSeconds: Double?) async throws -> String
    /// The same, attached to the folder's library row (`sessionID`), dated by `started` (library-sync.md) and labelled with the folder's
    /// `mode` ("meeting" | "stage" | "record").
    func createPackage(key: String, title: String, lengthSeconds: Double?, sessionID: String?, started: Date?, mode: String?) async throws -> String
    /// The upload starts (or starts again): the service moves the copy to "uploading". Legal from every state.
    func beginUpload(sessionID: String, folderID: String, totalBytes: Int64) async throws
    /// How far the upload got (best effort; the service shows it and reads a silent upload as stale).
    func reportProgress(sessionID: String, doneBytes: Int64, totalBytes: Int64) async throws
    /// Everything is uploaded: the service checks WorkDrive (the manifest, the main video, the poster, their sizes) and only
    /// then calls the copy ready, so others may open it. Never inferred from anything else.
    func commitUpload(sessionID: String, commit: CloudCommit) async throws
    /// The person canceled. A first upload is forgotten (the partial folder is trashed): answers true. An update keeps the
    /// previous version live: answers false.
    func cancelUpload(sessionID: String) async throws -> Bool
    /// The upload failed for good.
    func failUpload(sessionID: String) async throws
    func share(sessionID: String, email: String, role: ShareRole) async throws
    /// With a section limit (sections.md SC12); an implementation that cannot limit shares the whole session only when `scope` is nil.
    func share(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?) async throws
    /// Shares, and answers what the service said about the invitation email (nil: nothing, or an older service). `resend`: send the
    /// email again (from the sender's own address once Zoho Mail is allowed). Default: `share`, no delivery.
    func shareReportingDelivery(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?, resend: Bool) async throws -> InviteDelivery?
    func unshare(sessionID: String, email: String) async throws
    /// Ends the sharing. `deleteCopy` also removes the copy in the sharer's WorkDrive.
    func removePackage(sessionID: String, deleteCopy: Bool) async throws
}

extension PackageService {
    func share(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?) async throws {
        try await share(sessionID: sessionID, email: email, role: role)
    }
    func shareReportingDelivery(sessionID: String, email: String, role: ShareRole, scope: SharePersonScope?, resend: Bool) async throws -> InviteDelivery? {
        try await share(sessionID: sessionID, email: email, role: role, scope: scope)
        return nil
    }
}

/// Where a person who was invited gets a package's files: short-lived addresses from the service.
protocol PackageSource: AnyObject {
    /// `paths` nil: every file.
    func links(sessionID: String, paths: [String]?) async throws -> [PackageLink]
    /// Downloads to `destination` (which may already hold the first `resumeFrom` bytes). Returns the bytes now in the file.
    func download(_ link: PackageLink, to destination: URL, resumeFrom: Int64, control: TransferControl,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64
}

/// The Greenroom service's side of editing in the owner's WorkDrive folder directly (docs/specs/workdrive-sharing.md W160 to W172).
/// This Mac writes the files with its own WorkDrive token (`WorkDriveClient`) and tells the service what it wrote, so the service
/// can check it (with the writer's token) and list it for everyone.
protocol DirectService: AnyObject {
    /// Where this person may write, and what is there. `recheck`: ask the service to look at the person's grant again first
    /// (after a refusal from WorkDrive).
    func direct(sessionID: String, recheck: Bool) async throws -> DirectInfo
    /// A version file and the media it names are in the package: the service checks them and lists the version.
    func registerVersion(sessionID: String, fileID: String, name: String, size: Int64, media: [DirectFileRef]) async throws
    /// A render is about to be uploaded to `renders/`. The same sender, name and size while uploading answers the same render.
    func createRender(sessionID: String, name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws -> RenderStart
    func renderProgress(sessionID: String, renderID: String, doneBytes: Int64, fileID: String?) async throws
    /// The file is in `renders/`: the service checks its size and folder and calls the render ready.
    func commitRender(sessionID: String, renderID: String, fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws
    /// The service trashes the partial file by `fileID`, else by name.
    func cancelRender(sessionID: String, renderID: String, fileID: String?) async throws
    func renders(sessionID: String) async throws -> RenderList
    /// "Use for preview and YouTube": `source` is "render:<id>", "export", "recording", or "" for automatic.
    func setPlay(sessionID: String, source: String) async throws
}
