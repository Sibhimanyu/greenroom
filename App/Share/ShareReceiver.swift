//
//  ShareReceiver.swift
//  Greenroom
//
//  Receiver side, without any UI (docs/specs/workdrive-sharing.md W40 to W47): read a shared folder's manifest for the
//  Shared list, and download the package into `Documents/Greenroom/Shared/<title> (from <name>)/`, small files first,
//  each into a `.part` file that carries on where it stopped. Edits made here stay here. Foundation only.
//
import Foundation

/// Kept in the downloaded folder (hidden, so a re-share never includes it): which manifest this folder came from and
/// the hash each file was downloaded with.
struct ShareReceivedState: Codable, Equatable {
    static let fileName = ".greenroom-shared.json"
    var remoteFolderID: String
    var updated: String
    var hashes: [String: String]
}

final class ShareReceiver {
    private let client: WorkDriveClient
    private let fm: FileManager

    init(client: WorkDriveClient, fm: FileManager = .default) { self.client = client; self.fm = fm }

    // MARK: the list

    /// The Shared list's row for one folder others shared, or nil when it is not a Greenroom share. One listing and one
    /// small download.
    func entry(for folder: WDItem) async throws -> SharedEntry? {
        let children = try await client.listChildren(folderID: folder.id)
        guard let file = children.first(where: { !$0.isFolder && $0.name == ShareManifest.fileName }) else { return nil }
        let temp = fm.temporaryDirectory.appendingPathComponent("greenroom-manifest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        _ = try await client.download(id: file.id, to: temp, resumeFrom: 0, control: TransferControl(), progress: { _ in })
        let data = (try? Data(contentsOf: temp)) ?? Data()
        guard let m = ShareManifestCoding.decode(data) else {
            if ShareManifestCoding.isNewerFormat(data) {
                return SharedEntry(remoteFolderID: folder.id, title: folder.name, fromName: folder.createdBy, sharedAt: nil,
                                   updated: "", lengthSeconds: nil, sizeBytes: 0, needsNewerGreenroom: true)
            }
            return nil
        }
        let shared = folder.sharedMillis > 0 ? Date(timeIntervalSince1970: Double(folder.sharedMillis) / 1000) : nil
        return SharedEntry(remoteFolderID: folder.id, title: m.title.isEmpty ? folder.name : m.title,
                           fromName: m.sharerName.isEmpty ? folder.createdBy : m.sharerName,
                           sharedAt: shared ?? ShareManifestCoding.date(m.updated), updated: m.updated,
                           lengthSeconds: m.lengthSeconds, sizeBytes: m.totalBytes)
    }

    // MARK: download

    /// Every file under `folderID`, by its path from that folder.
    func remoteTree(folderID: String) async throws -> [String: WDItem] {
        var out: [String: WDItem] = [:]
        func walk(_ id: String, _ prefix: String) async throws {
            for c in try await client.listChildren(folderID: id) {
                let path = prefix + c.name
                if c.isFolder { try await walk(c.id, path + "/") } else { out[path] = c }
            }
        }
        try await walk(folderID, "")
        return out
    }

    static func state(in folder: URL) -> ShareReceivedState? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent(ShareReceivedState.fileName)) else { return nil }
        return try? JSONDecoder().decode(ShareReceivedState.self, from: d)
    }

    /// Downloads what is missing or changed. Returns the manifest's `updated` it matches. Throws `ShareProblem` or
    /// `CancellationError`; the `.part` files stay so the next call resumes.
    func download(remoteFolderID: String, into folder: URL, control: TransferControl,
                  progress: @escaping @Sendable (Double) -> Void) async throws -> ShareManifest {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let tree = try await remoteTree(folderID: remoteFolderID)
        guard let mItem = tree[ShareManifest.fileName] else { throw ShareProblem.accessRemoved }
        let manifestPart = folder.appendingPathComponent(ShareManifest.fileName + ".part")
        _ = try await client.download(id: mItem.id, to: manifestPart, resumeFrom: 0, control: control, progress: { _ in })
        let data = (try? Data(contentsOf: manifestPart)) ?? Data()
        try? fm.removeItem(at: manifestPart)
        guard let manifest = ShareManifestCoding.decode(data) else {
            throw ShareProblem.other(ShareManifestCoding.isNewerFormat(data)
                ? "This share was made by a newer Greenroom. Update Greenroom to open it." : "This is not a Greenroom share.")
        }
        var state = Self.state(in: folder) ?? ShareReceivedState(remoteFolderID: remoteFolderID, updated: "", hashes: [:])
        let plan = ShareDownloadRules.plan(manifest: manifest) { path in
            fm.fileExists(atPath: folder.appendingPathComponent(path).path) ? state.hashes[path] : nil
        }
        let total = max(plan.bytes, 1)
        var done: Int64 = 0
        for file in plan.download {
            try Task.checkCancellation()
            guard ShareDownloadRules.isSafe(file.path) else { continue }
            guard let remote = tree[file.path] else { throw ShareProblem.other("The share is incomplete: \(file.path) is not in WorkDrive yet.") }
            let dest = folder.appendingPathComponent(file.path)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let part = dest.appendingPathExtension("part")
            let have = (try? fm.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? 0
            let base = done
            let got: Int64
            do {
                got = try await client.download(id: remote.id, to: part, resumeFrom: have < file.size ? have : 0, control: control) { n in
                    progress(Double(base + n) / Double(total))
                }
            } catch {
                if control.isCancelled || error is CancellationError { throw CancellationError() }
                throw ShareProblemRules.map(error: error)
            }
            guard got == file.size else {
                try? fm.removeItem(at: part)
                throw ShareProblem.other("A file came down the wrong size (\(file.path)). Try again.")
            }
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: part, to: dest)
            if ShareDownloadRules.needsLocalizing(file.path), let d = try? Data(contentsOf: dest) {
                try? SharePathRules.localize(d, sessionFolder: folder).write(to: dest, options: .atomic)
            }
            state.hashes[file.path] = file.hash
            done += file.size
            progress(Double(done) / Double(total))
        }
        state.updated = manifest.updated
        state.remoteFolderID = remoteFolderID
        if let d = try? JSONEncoder().encode(state) { try? d.write(to: folder.appendingPathComponent(ShareReceivedState.fileName), options: .atomic) }
        progress(1)
        return manifest
    }
}
