//
//  ShareReceiver.swift
//  Greenroom
//
//  Receiver side, without any UI (docs/specs/workdrive-sharing.md W40 to W47, W80 to W89): download a package into
//  `Documents/Greenroom/Shared/<title> (from <name>)/`, small files first, each into a `.part` file that carries on where it
//  stopped. The person only needs a Greenroom sign-in: the service hands out short-lived addresses (`PackageSource`) for
//  the files in the sharer's WorkDrive, so the big files still go straight from WorkDrive to this Mac. Foundation only.
//
import Foundation

/// Kept in the downloaded folder (hidden, so a re-share never includes it): which share this folder came from and the hash
/// each file was downloaded with.
struct ShareReceivedState: Codable, Equatable {
    static let fileName = ".greenroom-shared.json"
    var sessionID: String
    var updated: String
    var hashes: [String: String]
}

final class ShareReceiver {
    private let source: PackageSource
    private let fm: FileManager

    init(source: PackageSource, fm: FileManager = .default) { self.source = source; self.fm = fm }

    static func state(in folder: URL) -> ShareReceivedState? {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent(ShareReceivedState.fileName)) else { return nil }
        return try? JSONDecoder().decode(ShareReceivedState.self, from: d)
    }

    /// Downloads what is missing or changed. `updated` is the package's `updated` the service reported when the download
    /// began; it is kept in the folder's state. Returns the manifest it matches. Throws `ShareProblem` or `CancellationError`;
    /// the `.part` files stay so the next call resumes.
    func download(sessionID: String, updated: String, into folder: URL, control: TransferControl,
                  progress: @escaping @Sendable (Double) -> Void) async throws -> ShareManifest {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try await links(sessionID, [ShareManifest.fileName])
        guard let mLink = first[ShareManifest.fileName] else { throw ShareProblem.accessRemoved }
        let manifestPart = folder.appendingPathComponent(ShareManifest.fileName + ".part")
        try? fm.removeItem(at: manifestPart)
        _ = try await fetch(mLink, to: manifestPart, resumeFrom: 0, control: control, progress: { _ in })
        let data = (try? Data(contentsOf: manifestPart)) ?? Data()
        try? fm.removeItem(at: manifestPart)
        guard let manifest = ShareManifestCoding.decode(data) else {
            throw ShareProblem.other(ShareManifestCoding.isNewerFormat(data)
                ? "This share was made by a newer Greenroom. Update Greenroom to open it." : "This is not a Greenroom share.")
        }
        var state = Self.state(in: folder) ?? ShareReceivedState(sessionID: sessionID, updated: "", hashes: [:])
        let plan = ShareDownloadRules.plan(manifest: manifest) { path in
            fm.fileExists(atPath: folder.appendingPathComponent(path).path) ? state.hashes[path] : nil
        }
        let wanted = plan.download.map(\.path).filter(ShareDownloadRules.isSafe)
        let tree = wanted.isEmpty ? [:] : try await links(sessionID, wanted)
        let total = max(plan.bytes, 1)
        var done: Int64 = 0
        for file in plan.download {
            try Task.checkCancellation()
            guard ShareDownloadRules.isSafe(file.path) else { continue }
            guard let remote = tree[file.path] else { throw ShareProblem.other("The share is incomplete: \(file.path) is not there yet.") }
            let dest = folder.appendingPathComponent(file.path)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let part = dest.appendingPathExtension("part")
            let have = (try? fm.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? 0
            let base = done
            let got = try await fetch(remote, to: part, resumeFrom: have < file.size ? have : 0, control: control) { n in
                progress(Double(base + n) / Double(total))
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
        state.updated = updated
        state.sessionID = sessionID
        if let d = try? JSONEncoder().encode(state) { try? d.write(to: folder.appendingPathComponent(ShareReceivedState.fileName), options: .atomic) }
        progress(1)
        return manifest
    }

    private func links(_ sessionID: String, _ paths: [String]) async throws -> [String: PackageLink] {
        do {
            var out: [String: PackageLink] = [:]
            for l in try await source.links(sessionID: sessionID, paths: paths) { out[l.path] = l }
            return out
        } catch { throw ShareProblemRules.map(error: error) }
    }

    private func fetch(_ link: PackageLink, to part: URL, resumeFrom: Int64, control: TransferControl,
                       progress: @escaping @Sendable (Int64) -> Void) async throws -> Int64 {
        do { return try await source.download(link, to: part, resumeFrom: resumeFrom, control: control, progress: progress) }
        catch {
            if control.isCancelled || error is CancellationError { throw CancellationError() }
            throw ShareProblemRules.map(error: error)
        }
    }
}

/// Saved versions that came from other people land in the session folder as ordinary version files, where the editor's
/// history already looks (`<take>.versions/<id>.version.json`, docs/specs/workdrive-sharing.md W90 to W99).
enum ShareVersionFiles {
    /// True when the file was new and has been written; false when it was already there or the path is not a version's.
    @discardableResult
    static func install(path: String, content: String, in folder: URL, fm: FileManager = .default) -> Bool {
        guard CarrierRules.isVersionPath(path) else { return false }
        let dest = folder.appendingPathComponent(path)
        guard !fm.fileExists(atPath: dest.path) else { return false }
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: dest, options: .atomic)
            return true
        } catch { return false }
    }
}
