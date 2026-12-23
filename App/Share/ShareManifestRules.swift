//
//  ShareManifestRules.swift
//  Greenroom
//
//  The package a shared session is made of (docs/specs/workdrive-sharing.md W10 to W19): which files go, the small
//  `greenroom-share.json` that lists them, how a change is found (a hash per file), what an update uploads, and how paths
//  that point outside the session folder are rewritten in the uploaded copy. Pure: Foundation and CryptoKit only
//  (Tests/ShareManifestRulesTests.swift). Reading is tolerant, writing atomic, like the saved versions.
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
    /// Seconds of the longest take, for the Shared list (nil when unknown).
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

struct ShareOptions: Equatable, Codable {
    var includeChat = true
    /// Audience questions carry names: off unless asked for.
    var includeQuestions = false
}

enum ShareIncludeRules {
    enum Decision: Equatable {
        case include
        case skip(String)
    }

    /// Whether a file at `path` (from the session folder, "/" separated) goes into the package.
    ///
    /// Skipped because the app can rebuild them or they were never finished: stills for the report (`frames/`), the
    /// transcription WAV, a buffer dump (`Replay ...`), exported clips (`Clip ...`, rebuilt from the marks), the render
    /// with notes, live logs (`.jsonl`; their final `.json` goes), the take marker and pending marks, hidden files and
    /// half-written ones. Kept although big: layers and masks (editing needs them), voices, the take's MP4.
    static func decide(_ path: String, options: ShareOptions) -> Decision {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last else { return .skip("empty") }
        if parts.contains(where: { $0.hasPrefix(".") }) { return .skip("hidden") }
        if parts.first == "frames" { return .skip("report stills") }
        if parts.first == ShareSharedMedia.folder, parts.count == 1 { return .skip("folder") }
        if name == ShareManifest.fileName { return .skip("manifest") }
        if name == "audio-for-transcription.wav" { return .skip("transcription audio") }
        if name.hasPrefix("Replay ") { return .skip("buffer dump") }
        if parts.count == 1, name.hasPrefix("Clip ") { return .skip("exported clip") }
        if name == "presentation-with-notes.mp4" { return .skip("render") }
        if name == TakeFilesNames.marker || name == TakeFilesNames.pendingClips { return .skip("unfinished") }
        if name.hasSuffix(".jsonl"), name != "notes.jsonl" { return .skip("live log") }
        if name.contains(TakeFilesNames.unreadable), name.hasSuffix(".json") { return .skip("damaged edit, kept aside") }
        if name.hasSuffix(".partial") || name.hasSuffix(".tmp") || name.hasSuffix(".part") { return .skip("unfinished") }
        let lower = name.lowercased()
        // R149.8: a take's chat pictures go only with the chat.
        if (lower.contains(".chat.") || parts.dropLast().contains { $0.hasSuffix(TakeFilesNames.chatFolderSuffix) }),
           !options.includeChat { return .skip("chat") }
        if lower.contains(".questions.") && !options.includeQuestions { return .skip("questions") }
        return .include
    }

    /// Names the include rule needs from `TakeFiles` (kept here as plain strings so this file stands alone).
    enum TakeFilesNames {
        static let marker = "take-in-progress.json"
        static let pendingClips = "pending-clips.json"
        static let chatFolderSuffix = " chat"
        /// `DraftAside.mark`.
        static let unreadable = ".unreadable-"
    }
}

/// Files the package gains that are not in the session folder.
enum ShareSharedMedia {
    static let folder = "shared-media"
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
        if lower.contains(" layers/") || lower.hasPrefix(ShareSharedMedia.folder) { return 2 }
        return 3
    }
}

// MARK: - Paths outside the session folder

struct MediaCopy: Equatable {
    /// Where the file is on the sharer's Mac. Never written into the package.
    var original: String
    /// Where it sits in the package ("shared-media/ab12cd34-music.mp3").
    var shared: String
}

enum SharePathRules {
    struct Rewritten: Equatable {
        var data: Data
        var copies: [MediaCopy]
        var changed: Bool
    }

    static func sharedName(for original: String) -> String {
        let base = (original as NSString).lastPathComponent
        let clean = String(base.map { $0 == "/" || $0 == ":" ? "-" : $0 })
        let h = SHA256.hash(data: Data(original.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(ShareSharedMedia.folder)/\(h)-\(clean)"
    }

    /// Where a file an edit uses sits in the package when it is named by what it holds (a direct edit, W168):
    /// `shared-media/<first 8 hex of its content hash>-<name>`. The same bytes make the same name on every Mac, so a second
    /// editor using the same music finds it already there. `digest` is `ShareHash.digest` ("sha256:..." or "sample:...").
    static func contentName(original: String, digest: String) -> String {
        let hex = digest.split(separator: ":").last.map(String.init) ?? digest
        let base = (original as NSString).lastPathComponent
        let clean = String(base.map { $0 == "/" || $0 == ":" ? "-" : $0 })
        return "\(ShareSharedMedia.folder)/\(String(hex.prefix(8)))-\(clean)"
    }

    /// The part of `path` below `folder`, or nil when it is not inside it.
    static func inside(_ path: String, folder: URL) -> String? {
        let base = folder.standardizedFileURL.pathComponents
        let target = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard target.count > base.count, Array(target.prefix(base.count)) == base else { return nil }
        return target.dropFirst(base.count).joined(separator: "/")
    }

    /// Edit documents and saved versions hold `joins` and `music` with an absolute `path` (and in versions a
    /// `relativePath`). In the uploaded copy: files inside the session folder get that relative path; anything else
    /// (another folder, a sibling session, Music) becomes a `shared-media/` copy and is named in `copies`. The sharer's
    /// own path never leaves the Mac. Nil when `data` is not a JSON object. The original file is never touched.
    /// `naming` says where a file outside the folder goes in the package (default: named by its path, `sharedName`; a direct edit
    /// names it by its content, `contentName`).
    static func rewrite(_ data: Data, sessionFolder: URL, naming: (String) -> String = SharePathRules.sharedName(for:)) -> Rewritten? {
        guard var root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        guard root is [String: Any] || root is [Any] else { return nil }
        var copies: [MediaCopy] = []
        var changed = false

        func media(_ dict: inout [String: Any]) {
            guard let path = dict["path"] as? String, path.hasPrefix("/") else { return }
            if let rel = inside(path, folder: sessionFolder) {
                dict["relativePath"] = rel
                dict["path"] = rel
            } else {
                let shared = naming(path)
                if !copies.contains(where: { $0.original == path }) { copies.append(MediaCopy(original: path, shared: shared)) }
                dict["relativePath"] = shared
                dict["path"] = shared
            }
            changed = true
        }

        func walk(_ any: Any) -> Any {
            if var d = any as? [String: Any] {
                for (k, v) in d {
                    if k == "joins", var arr = v as? [Any] {
                        for i in arr.indices { if var j = arr[i] as? [String: Any] { media(&j); arr[i] = j } }
                        d[k] = arr
                    } else if k == "music", var m = v as? [String: Any] {
                        media(&m)
                        d[k] = walk(m)
                    } else {
                        d[k] = walk(v)
                    }
                }
                return d
            }
            if let a = any as? [Any] { return a.map(walk) }
            return any
        }

        root = walk(root)
        guard changed else { return Rewritten(data: data, copies: [], changed: false) }
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return nil }
        return Rewritten(data: out, copies: copies, changed: true)
    }

    /// On the receiver's Mac, for the current edit document: `path` becomes the real place of a relative file.
    static func localize(_ data: Data, sessionFolder: URL) -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return data }
        func fix(_ dict: inout [String: Any]) {
            guard let rel = dict["relativePath"] as? String ?? (dict["path"] as? String), !rel.hasPrefix("/"),
                  !rel.contains(".."), !rel.isEmpty else { return }
            dict["path"] = sessionFolder.appendingPathComponent(rel).path
            dict["relativePath"] = rel
        }
        func walk(_ any: Any) -> Any {
            if var d = any as? [String: Any] {
                for (k, v) in d {
                    if k == "joins", var arr = v as? [Any] {
                        for i in arr.indices { if var j = arr[i] as? [String: Any] { fix(&j); arr[i] = j } }
                        d[k] = arr
                    } else if k == "music", var m = v as? [String: Any] {
                        fix(&m); d[k] = m
                    } else { d[k] = walk(v) }
                }
                return d
            }
            if let a = any as? [Any] { return a.map(walk) }
            return any
        }
        guard let out = try? JSONSerialization.data(withJSONObject: walk(root), options: [.sortedKeys]) else { return data }
        return out
    }

    /// The sentence for a file that cannot be copied because it is gone.
    static func missingLine(_ names: [String]) -> String {
        let list = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        return "These files are used by the edit but are not on this Mac any more: \(list)."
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

    static func usesStreamUpload(size: Int64) -> Bool { size > multipartLimit }

    /// "Wanted a 3 GB file on a plan that stops at 1 GB" is told by Zoho (413); this is only the warning before.
    static func shareName(title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let clean = title.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return String((clean.isEmpty ? "Session" : clean).prefix(200))
    }
}

enum ShareAgoRules {
    static func line(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { let h = Int(s / 3600); return h == 1 ? "1 hour ago" : "\(h) hours ago" }
        let d = Int(s / 86400)
        return d == 1 ? "yesterday" : "\(d) days ago"
    }

    static func people(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }
}
