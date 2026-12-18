//
//  WorkDriveClient.swift
//  Greenroom
//
//  The one door to Zoho WorkDrive (docs/specs/workdrive-sharing.md W50). Everything the sharing code needs is here as a
//  protocol, so the live client (`LiveWorkDriveClient`), the in-memory fake in the tests, and any fix to an unverified
//  call each live in one place. Foundation only.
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

struct WDPermission: Equatable {
    var id: String
    var email: String
    var roleID: Int
}

/// Cooperative pause and cancel for one transfer.
final class TransferControl: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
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
    func share(itemID: String, emails: [String], role: ShareRole, note: String) async throws
    func permissions(itemID: String) async throws -> [WDPermission]
    func removePermission(id: String) async throws
    /// Folders others shared with this person (and the files, for a share of one file).
    func sharedWithMe() async throws -> [WDItem]
    func trash(id: String) async throws
}

/// Role ids for the permissions call.
/// UNVERIFIED: Zoho's docs for POST /permissions were not reachable; these are best guesses. Fix here once the live
/// test (`WorkDriveDebugTest`) shows the answer.
enum WorkDriveRoles {
    static func id(for role: ShareRole) -> String {
        switch role {
        case .viewer: return "7"   // UNVERIFIED
        case .editor: return "6"   // UNVERIFIED
        }
    }
}
