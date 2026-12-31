//
//  ShareManifestRules.swift
//
//  Lab's copy of App/Share/ShareManifestRules.swift: the package an uploaded recording is made of (docs/specs/lab-web.md
//  LW4). Lab's include rule keeps the session folder as it is, but for live logs and half-made files. Cut: chat,
//  questions, edit documents and the media they name outside the folder. The manifest's format is Greenroom's.
//
import CryptoKit
import Foundation

// MARK: - Manifest

struct ShareFile: Codable, Equatable {
    /// From the session folder, with "/" ("Take layers/screen.mp4").
    var path: String
    var size: Int64
    /// `ShareHash.digest`: "sha256:" for a whole small file, "sample:" for a big one.
    var hash: String
}

/// `greenroom-share.json`, at the root of the WorkDrive folder.
struct ShareManifest: Equatable {
    static let fileName = "greenroom-share.json"
    static let currentFormat = 1

    var format = ShareManifest.currentFormat
    var greenroomVersion = ""
    var title = ""
    var sharerName = ""
    var sharerZuid = ""
    /// ISO 8601, set on the first share and kept.
    var created = ""
    /// ISO 8601, set on every update. A receiver compares it with the one it downloaded.
    var updated = ""
    var includesChat = false
    var includesQuestions = false
    /// Seconds of the longest take (nil when unknown).
    var lengthSeconds: Double?
    var files: [ShareFile] = []

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

extension ShareManifest: Codable {
    private enum Key: String, CodingKey {
        case format, greenroomVersion, title, sharerName, sharerZuid, created, updated
        case includesChat, includesQuestions, lengthSeconds, files
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let f = try c.decodeIfPresent(Int.self, forKey: .format) ?? 1
        guard f <= Self.currentFormat else {
            throw DecodingError.dataCorruptedError(forKey: .format, in: c, debugDescription: "newer format")
        }
        format = f
        greenroomVersion = try c.decodeIfPresent(String.self, forKey: .greenroomVersion) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        sharerName = try c.decodeIfPresent(String.self, forKey: .sharerName) ?? ""
        sharerZuid = try c.decodeIfPresent(String.self, forKey: .sharerZuid) ?? ""
        created = try c.decodeIfPresent(String.self, forKey: .created) ?? ""
        updated = try c.decodeIfPresent(String.self, forKey: .updated) ?? ""
        includesChat = try c.decodeIfPresent(Bool.self, forKey: .includesChat) ?? false
        includesQuestions = try c.decodeIfPresent(Bool.self, forKey: .includesQuestions) ?? false
        lengthSeconds = try c.decodeIfPresent(Double.self, forKey: .lengthSeconds)
        files = try c.decodeIfPresent([ShareFile].self, forKey: .files) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(format, forKey: .format)
        try c.encode(greenroomVersion, forKey: .greenroomVersion)
        try c.encode(title, forKey: .title)
        try c.encode(sharerName, forKey: .sharerName)
        try c.encode(sharerZuid, forKey: .sharerZuid)
        try c.encode(created, forKey: .created)
        try c.encode(updated, forKey: .updated)
        try c.encode(includesChat, forKey: .includesChat)
        try c.encode(includesQuestions, forKey: .includesQuestions)
        try c.encodeIfPresent(lengthSeconds, forKey: .lengthSeconds)
        try c.encode(files, forKey: .files)
    }
}

enum ShareManifestCoding {
    static func encode(_ manifest: ShareManifest) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(manifest)
    }

    /// Nil for anything unreadable or newer than this app understands (the caller says "update Greenroom").
    static func decode(_ data: Data) -> ShareManifest? { try? JSONDecoder().decode(ShareManifest.self, from: data) }

    /// True for a manifest of a newer format (so the list can say so instead of "not a Greenroom share").
    static func isNewerFormat(_ data: Data) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let f = json["format"] as? Int else { return false }
        return f > ShareManifest.currentFormat
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text)
    }
}

// MARK: - What goes

enum ShareIncludeRules {
    enum Decision: Equatable {
        case include
        case skip(String)
    }

    /// Whether a file at `path` (from the session folder, "/" separated) goes into the package: the folder as it is, so a
    /// download opens in Lab (raw layers, voices, event and pointer files, transcript, `notes.jsonl`, `web/`,
    /// `lab-web.json`, `thumbnail.jpg`). Left out: hidden files, live logs (`.jsonl`; their final `.json` goes), the
    /// marker of a take in progress, half-written files, and a clip saved into the folder (it would be taken for the video).
    static func decide(_ path: String) -> Decision {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last else { return .skip("empty") }
        if parts.contains(where: { $0.hasPrefix(".") }) { return .skip("hidden") }
        if name == ShareManifest.fileName { return .skip("manifest") }
        if parts.count == 1, name.hasPrefix("Clip ") { return .skip("exported clip") }
        if name == "take-in-progress.json" || name == "pending-clips.json" { return .skip("unfinished") }
        if name.hasSuffix(".jsonl"), name != "notes.jsonl" { return .skip("live log") }
        if name.hasSuffix(".partial") || name.hasSuffix(".tmp") || name.hasSuffix(".part") || name.contains(".sb-") { return .skip("unfinished") }
        return .include
    }

    /// What Lab makes from the recording for the web (LW4). Not part of "has the recording changed since it was uploaded".
    static func isMadeForWeb(_ path: String) -> Bool {
        path.hasPrefix("web/") || path == "lab-web.json" || path == CloudCommitRules.posterName
    }
}

// MARK: - Hash

enum ShareHash {
    /// Up to 16 MiB: the whole file. Above: the size and three 1 MiB samples (start, middle, end). A change to a
    /// finished recording is a new file, and a cheap hash keeps "Update share" quick on multi-GB layers.
    static let wholeLimit: Int64 = 16 << 20
    static let sample: Int64 = 1 << 20

    /// Byte ranges to read for a file of `size`.
    static func ranges(size: Int64) -> [Range<Int64>] {
        if size <= wholeLimit { return size == 0 ? [] : [0..<size] }
        let mid = size / 2 - sample / 2
        return [0..<sample, mid..<(mid + sample), (size - sample)..<size]
    }

    /// `chunks` are the bytes of `ranges(size:)`, in order.
    static func digest(size: Int64, chunks: [Data]) -> String {
        var h = SHA256()
        if size > wholeLimit { h.update(data: Data("\(size)".utf8)) }
        for c in chunks { h.update(data: c) }
        let hex = h.finalize().map { String(format: "%02x", $0) }.joined()
        return (size > wholeLimit ? "sample:" : "sha256:") + hex
    }

    static func digest(of data: Data) -> String { digest(size: Int64(data.count), chunks: [data]) }
}

// MARK: - What an update uploads

struct SharePlan: Equatable {
    /// New or changed files, in upload order (small first).
    var upload: [ShareFile]
    var unchanged: [ShareFile]
    /// In the last upload, gone now.
    var remove: [String]
    var isEmpty: Bool { upload.isEmpty && remove.isEmpty }
    var uploadBytes: Int64 { upload.reduce(0) { $0 + $1.size } }
}

enum ShareDiffRules {
    /// What an update compares with: the cloud's own manifest, over what this Mac remembers uploading. A file where the two disagree (an
    /// update that was cancelled half way) is sent again: its hash is blanked. No manifest in the cloud: this Mac's memory alone.
    static func base(cloud: [ShareFile]?, record: [ShareFile]) -> [ShareFile] {
        var byPath: [String: ShareFile] = [:]
        for f in record where f.path != ShareManifest.fileName { byPath[f.path] = f }
        for f in cloud ?? [] where f.path != ShareManifest.fileName {
            if let mine = byPath[f.path] { if mine != f { byPath[f.path] = ShareFile(path: f.path, size: f.size, hash: "") } }
            else { byPath[f.path] = f }
        }
        return byPath.values.sorted { $0.path < $1.path }
    }

    static func plan(uploaded: [ShareFile], current: [ShareFile]) -> SharePlan {
        let old = Dictionary(uniqueKeysWithValues: uploaded.map { ($0.path, $0) })
        var up: [ShareFile] = [], same: [ShareFile] = []
        for f in current {
            if let o = old[f.path], o.hash == f.hash, o.size == f.size { same.append(f) } else { up.append(f) }
        }
        let now = Set(current.map(\.path))
        let gone = uploaded.map(\.path).filter { !now.contains($0) }.sorted()
        return SharePlan(upload: order(up), unchanged: same, remove: gone)
    }

    /// Small and meaningful files first (the manifest's neighbours: edits, versions, notes, transcript), then layers,
    /// then the biggest, so a receiver can open the structure early and an interrupted job has the useful part done.
    static func order(_ files: [ShareFile]) -> [ShareFile] {
        files.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : (a.size != b.size ? a.size < b.size : a.path < b.path)
        }
    }

    static func rank(_ f: ShareFile) -> Int {
        let lower = f.path.lowercased()
        if f.size <= 4 << 20, !lower.hasSuffix(".mp4"), !lower.hasSuffix(".mov"), !lower.hasSuffix(".m4a") { return 0 }
        if lower.hasSuffix(".m4a") { return 1 }
        if lower.contains(" layers/") { return 2 }
        return 3
    }
}

// MARK: - Sizes and words

enum ShareSizeRules {
    static func bytesLine(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: bytes)
    }

    /// WorkDrive's own plain-multipart upload takes up to 250 MB.
    static let multipartLimit: Int64 = 250 << 20

    /// A folder name WorkDrive takes.
    static func shareName(title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let clean = title.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return String((clean.isEmpty ? "Session" : clean).prefix(200))
    }
}
