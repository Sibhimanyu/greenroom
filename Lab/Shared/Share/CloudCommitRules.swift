//
//  CloudCommitRules.swift
//
//  Lab's copy of the commit and progress rules in App/Share/CloudLifecycleRules.swift. The difference: Lab's video is a
//  screen in `web/` and its poster is `thumbnail.jpg` (docs/specs/lab-web.md LW4). Foundation only.
//
import Foundation

struct CloudCommitFile: Equatable {
    var path: String
    var id: String
    var size: Int64
    var poster = false
}

/// What `POST .../package/commit` carries. The server checks WorkDrive for each file (same size) before it says ready.
struct CloudCommit: Equatable {
    var folderID: String
    var size: Int64
    var lengthSeconds: Double?
    var title: String
    var fileCount: Int
    var files: [CloudCommitFile]
}

enum CloudCommitRules {
    static let posterName = "thumbnail.jpg"

    /// The video that stands for the recording: the biggest of the screens directly in `web/` (the cameras are a folder
    /// deeper, the raw layers are the editor's). nil when there is none.
    static func mainVideo(in files: [ShareFile]) -> ShareFile? {
        files.filter { f in
            let parts = f.path.split(separator: "/")
            return parts.count == 2 && parts[0] == "web" && f.path.lowercased().hasSuffix(".mp4")
        }.sorted { a, b in a.size != b.size ? a.size > b.size : a.path < b.path }.first
    }

    /// The commit for a finished upload: the manifest, the main video and the poster, with the ids WorkDrive gave them.
    static func make(uploaded: [ShareFile], ids: [String: String], folderID: String, lengthSeconds: Double?, title: String) -> CloudCommit {
        func file(_ f: ShareFile, poster: Bool = false) -> CloudCommitFile { CloudCommitFile(path: f.path, id: ids[f.path] ?? "", size: f.size, poster: poster) }
        var files: [CloudCommitFile] = []
        if let m = uploaded.first(where: { $0.path == ShareManifest.fileName }) { files.append(file(m)) }
        if let v = mainVideo(in: uploaded) { files.append(file(v)) }
        if let p = uploaded.first(where: { $0.path == posterName }) { files.append(file(p, poster: true)) }
        let bytes = uploaded.reduce(Int64(0)) { $0 + $1.size }
        return CloudCommit(folderID: folderID, size: bytes, lengthSeconds: lengthSeconds, title: title, fileCount: uploaded.count, files: files)
    }
}

// MARK: - Telling the server how far it got

enum CloudProgressRules {
    static let minGap: TimeInterval = 5

    /// Tell the server at most every five seconds, and only when the percent moved.
    static func shouldSend(lastAt: Date?, lastPercent: Int?, now: Date, percent: Int) -> Bool {
        guard let lastAt, let lastPercent else { return true }
        return percent != lastPercent && now.timeIntervalSince(lastAt) >= minGap
    }

    static func percent(done: Int64, total: Int64) -> Int {
        guard total > 0 else { return 0 }
        return min(100, max(0, Int(Double(done) / Double(total) * 100)))
    }
}
