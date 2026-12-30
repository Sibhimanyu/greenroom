//
//  RoomChatFiles.swift
//  Greenroom Rooms
//
//  The one owner of the room chat's files. Everyone's sit in one temporary folder of our own, removed when the room
//  closes and, after a crash, at the next launch. A private one is held in memory only (at most
//  `RoomChatMediaRules.memoryLimit`, the oldest going first): nothing of it is ever written by us, and what the call
//  must write to a path is read and deleted at once. A picture's place of taking is taken out before it is sent.
//

import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor final class RoomChatFiles {
    /// A private file let go to make room: its line says it is no longer here.
    var dropped: (String) -> Void = { _ in }

    let folder: URL
    private let memoryLimit: Int
    private var kept: [String: RoomChatContent] = [:]
    /// The private ones, oldest first.
    private var inMemory: [String] = []

    /// Every copy of the app has a folder of its own, by its process.
    nonisolated static var root: URL { AppIdentity.temporaryFolder("room-chat") }

    init(folder: URL? = nil, memoryLimit: Int = RoomChatMediaRules.memoryLimit) {
        self.folder = folder ?? Self.root.appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)")
        self.memoryLimit = memoryLimit
    }

    /// The bytes of a file by its `media.id`; nil once it has gone.
    func content(_ id: String) -> RoomChatContent? { kept[id] }

    // MARK: Yours

    enum Taken: Equatable {
        case ready(RoomChatMedia)
        case refused(String)
    }

    /// Reads a file you chose, dropped or pasted: what it is by its first bytes, its place taken out, HEIC as JPEG.
    /// `limit` for its kind is checked before anything is kept.
    func take(_ url: URL, isPrivate: Bool, limit: (RoomChatMediaKind) -> Int = RoomChatMediaRules.limit) -> Taken {
        let name = url.lastPathComponent
        let looked = Self.look(url, limit: limit)
        guard case .ready(let media) = looked else { return looked }
        guard let data = try? Data(contentsOf: url) else { return .refused("\(name) can\u{2019}t be read.") }
        return take(data, name: media.name, isPrivate: isPrivate, limit: limit)
    }

    /// The same for bytes (a pasted picture).
    func take(_ raw: Data, name: String, isPrivate: Bool, limit: (RoomChatMediaKind) -> Int = RoomChatMediaRules.limit) -> Taken {
        let sniffed = RoomChatMediaRules.sniff(raw.prefix(64))
        var data = raw
        var media = RoomChatMedia(id: UUID().uuidString, name: RoomChatMediaRules.cleanName(name),
                                  kind: sniffed?.kind ?? .file, type: sniffed?.type ?? "application/octet-stream",
                                  bytes: raw.count)
        if let why = RoomChatMediaRules.refusal(media, limit: limit(media.kind)) { return .refused(why) }
        if media.kind == .picture {
            guard let clean = Self.withoutPlace(data, type: media.type) else {
                return .refused("\(name) can\u{2019}t be read.")
            }
            data = clean.data
            media.type = clean.type
            (media.width, media.height) = Self.size(of: data)
            if sniffed?.type == "image/heic" { media.name = (media.name as NSString).deletingPathExtension + ".jpg" }
        }
        // Where a video was taken is blanked in place: the same size, nothing encoded again.
        if media.kind == .video { data = RoomVideoPlace.blank(data) }
        media.bytes = data.count
        media.name = RoomChatMediaRules.cleanName(media.name, type: media.type)
        if let why = RoomChatMediaRules.refusal(media, limit: limit(media.kind)) { return .refused(why) }
        guard keep(data, media: media, isPrivate: isPrivate) != nil else { return .refused("\(name) can\u{2019}t be read.") }
        return .ready(media)
    }

    /// What a chosen file is and whether it may go, without keeping anything.
    nonisolated static func look(_ url: URL, limit: (RoomChatMediaKind) -> Int) -> Taken {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        guard values?.isDirectory != true, let size = values?.fileSize, let handle = try? FileHandle(forReadingFrom: url)
        else { return .refused("\(name) can\u{2019}t be read.") }
        let head = (try? handle.read(upToCount: 64)) ?? Data()
        try? handle.close()
        let sniffed = RoomChatMediaRules.sniff(head)
        let media = RoomChatMedia(id: UUID().uuidString, name: RoomChatMediaRules.cleanName(name),
                                  kind: sniffed?.kind ?? .file, type: sniffed?.type ?? "application/octet-stream",
                                  bytes: size)
        if let why = RoomChatMediaRules.refusal(media, limit: limit(media.kind)) { return .refused(why) }
        return .ready(media)
    }

    // MARK: Coming in

    /// One file coming in pieces. A private one never touches the disk.
    @MainActor final class Incoming {
        private(set) var media: RoomChatMedia
        let isPrivate: Bool
        private(set) var data = Data()
        private unowned let files: RoomChatFiles

        fileprivate init(_ media: RoomChatMedia, isPrivate: Bool, files: RoomChatFiles) {
            self.media = media
            self.isPrivate = isPrivate
            self.files = files
        }

        var percent: Int { min(99, data.count * 100 / max(media.bytes, 1)) }

        /// False when it is more than it said it would be: stop it.
        func add(_ piece: Data) -> Bool {
            guard data.count + piece.count <= media.bytes else { data = Data(); return false }
            data.append(piece)
            return true
        }

        /// The whole of it, kept under `media.id`; nil when it is short or is not what it said it was. `media` then
        /// says what it really is.
        func finish() -> RoomChatContent? {
            guard data.count == media.bytes, let checked = files.checked(media, data) else { return nil }
            media = checked
            defer { data = Data() }
            return files.keep(data, media: media, isPrivate: isPrivate)
        }
    }

    /// nil when it says it is too large. `media.id` is made new if it is not a plain one.
    func begin(_ media: RoomChatMedia, isPrivate: Bool) -> Incoming? {
        guard media.bytes > 0, media.bytes <= RoomChatMediaRules.limit(for: media.kind) else { return nil }
        var media = media
        media.name = RoomChatMediaRules.cleanName(media.name)
        if kept[media.id] != nil { media.id = UUID().uuidString }
        return Incoming(media, isPrivate: isPrivate, files: self)
    }

    /// A file the call wrote to `url` (in `folder`, see `path(for:)`): checked, kept, and a private one read into
    /// memory with the file deleted at once.
    func received(_ url: URL, id: String, name: String, isPrivate: Bool) -> (RoomChatMedia, RoomChatContent)? {
        defer { if isPrivate { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
        guard let data = try? Data(contentsOf: url, options: isPrivate ? [] : .mappedIfSafe), !data.isEmpty else { return nil }
        let sniffed = RoomChatMediaRules.sniff(data.prefix(64))
        var media = RoomChatMedia(id: id, name: RoomChatMediaRules.cleanName(name), kind: sniffed?.kind ?? .file,
                                  type: sniffed?.type ?? "application/octet-stream", bytes: data.count)
        if media.kind == .picture { (media.width, media.height) = Self.size(of: data) }
        if isPrivate {
            hold(.data(data), id: media.id)
            return (media, .data(data))
        }
        kept[media.id] = .file(url)
        return (media, .file(url))
    }

    /// Where the call may write one: a folder of its own, so no two share a name.
    func path(for name: String) -> URL? {
        let own = folder.appendingPathComponent(UUID().uuidString)
        guard make(own) else { return nil }
        return own.appendingPathComponent(RoomChatMediaRules.cleanName(name))
    }

    // MARK: Keeping

    fileprivate func checked(_ media: RoomChatMedia, _ data: Data) -> RoomChatMedia? {
        var media = media
        let sniffed = RoomChatMediaRules.sniff(data.prefix(64))
        if media.kind == .file {
            media.type = "application/octet-stream"
        } else {
            guard let sniffed, sniffed.kind == media.kind else { return nil }
            media.type = sniffed.type
            if media.kind == .picture { (media.width, media.height) = Self.size(of: data) }
        }
        media.name = RoomChatMediaRules.cleanName(media.name, type: media.type)
        return media
    }

    fileprivate func keep(_ data: Data, media: RoomChatMedia, isPrivate: Bool) -> RoomChatContent? {
        if isPrivate {
            hold(.data(data), id: media.id)
            return .data(data)
        }
        guard let url = path(for: media.name), (try? data.write(to: url)) != nil else { return nil }
        kept[media.id] = .file(url)
        return .file(url)
    }

    private func hold(_ content: RoomChatContent, id: String) {
        kept[id] = content
        inMemory.removeAll { $0 == id }
        inMemory.append(id)
        func held() -> Int {
            inMemory.reduce(0) { sum, id in
                if case .data(let data)? = kept[id] { return sum + data.count }
                return sum
            }
        }
        // The one just taken stays, whatever its size.
        while inMemory.count > 1 && held() > memoryLimit {
            let old = inMemory.removeFirst()
            kept[old] = nil
            dropped(old)
        }
    }

    private func make(_ url: URL) -> Bool {
        (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                  attributes: [.posixPermissions: 0o700])) != nil
    }

    /// Save: the one way a file stays. Never over another.
    func save(_ id: String, name: String, into downloads: URL) -> URL? {
        guard let data = kept[id]?.bytes else { return nil }
        let clean = RoomChatMediaRules.cleanName(name) as NSString
        var url = downloads.appendingPathComponent(clean as String)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            let ext = clean.pathExtension.isEmpty ? "" : ".\(clean.pathExtension)"
            url = downloads.appendingPathComponent("\(clean.deletingPathExtension) \(n)\(ext)")
            n += 1
        }
        return (try? data.write(to: url, options: .withoutOverwriting)) != nil ? url : nil
    }

    // MARK: Pictures and videos

    /// Something to play, from the folder or from memory. Keep the answer while it plays.
    func asset(for content: RoomChatContent, type: String) -> RoomChatAsset {
        switch content {
        case .file(let url): return RoomChatAsset(AVURLAsset(url: url), memory: nil)
        case .data(let data):
            let asset = AVURLAsset(url: URL(string: "greenroom-memory://\(UUID().uuidString)")!)
            let memory = RoomChatMemoryLoader(data: data, type: type)
            asset.resourceLoader.setDelegate(memory, queue: memory.queue)
            return RoomChatAsset(asset, memory: memory)
        }
    }

    /// A still of a picture or video for its line, and a video's length.
    func poster(for content: RoomChatContent, media: RoomChatMedia) async -> (image: CGImage?, seconds: Double?) {
        let side = RoomChatMediaRules.lineSide * 3
        switch media.kind {
        case .picture:
            return (content.bytes.flatMap { Self.still($0, side: side) }, nil)
        case .video:
            let held = asset(for: content, type: media.type)
            let seconds = (try? await held.asset.load(.duration))?.seconds
            let maker = AVAssetImageGenerator(asset: held.asset)
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: side, height: side)
            let image = try? await maker.image(at: .zero).image
            return (image, seconds.flatMap { $0.isFinite ? $0 : nil })
        case .file:
            return (nil, nil)
        }
    }

    nonisolated static func still(_ data: Data, side: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// As it is shown: a picture on its side has its width and height swapped.
    nonisolated static func size(of data: Data) -> (Int?, Int?) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let is_ = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = is_[kCGImagePropertyPixelWidth] as? Int, let h = is_[kCGImagePropertyPixelHeight] as? Int
        else { return (nil, nil) }
        let turned = (is_[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return turned ? (h, w) : (w, h)
    }

    /// The picture with where it was taken removed. HEIC becomes JPEG; a WebP that names a place becomes PNG, as
    /// ImageIO cannot write WebP. nil when it is not a picture at all.
    nonisolated static func withoutPlace(_ data: Data, type: String) -> (data: Data, type: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let is_ = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              is_[kCGImagePropertyPixelWidth] != nil else { return nil }
        let tags = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        let placed = is_[kCGImagePropertyGPSDictionary] != nil || ["exif:GPSLatitude", "exif:GPSLongitude"].contains {
            path in tags.flatMap { CGImageMetadataCopyTagWithPath($0, nil, path as CFString) } != nil
        }
        if type != "image/heic" && !placed { return (data, type) }
        let out = NSMutableData()
        let to: (UTType, String) = type == "image/png" || type == "image/webp" ? (.png, "image/png")
            : type == "image/gif" ? (.gif, "image/gif") : (.jpeg, "image/jpeg")
        let count = to.0 == .gif ? CGImageSourceGetCount(source) : 1
        guard let target = CGImageDestinationCreateWithData(out, to.0.identifier as CFString, count, nil) else { return nil }
        for index in 0 ..< count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { return nil }
            // Drawn afresh, carrying only which way up it goes: nothing else of the original comes along.
            var keep: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
            if let turn = is_[kCGImagePropertyOrientation] { keep[kCGImagePropertyOrientation] = turn }
            CGImageDestinationAddImage(target, image, keep as CFDictionary)
        }
        return CGImageDestinationFinalize(target) ? (out as Data, to.1) : nil
    }

    // MARK: The end

    func endRoom() {
        kept = [:]
        inMemory = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// Folders left by a copy of the app that has gone.
    nonisolated static func cleanAtLaunch(root: URL? = nil) {
        let root = root ?? Self.root
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            if let pid = pid_t(name), pid != getpid(), kill(pid, 0) == 0 { continue }
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }
}

/// An asset with what feeds it from memory.
struct RoomChatAsset {
    let asset: AVURLAsset
    private let memory: AnyObject?
    fileprivate init(_ asset: AVURLAsset, memory: AnyObject?) { (self.asset, self.memory) = (asset, memory) }
}

/// Gives the player a video that is in memory.
private final class RoomChatMemoryLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "greenroom.chat.memory")
    private let data: Data
    private let type: String

    init(data: Data, type: String) { (self.data, self.type) = (data, type) }

    func resourceLoader(_ loader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = UTType(mimeType: type)?.identifier ?? AVFileType.mp4.rawValue
            info.contentLength = Int64(data.count)
            info.isByteRangeAccessSupported = true
        }
        if let wanted = request.dataRequest {
            let from = Int(wanted.currentOffset)
            let to = wanted.requestsAllDataToEndOfResource ? data.count
                : min(data.count, Int(wanted.requestedOffset) + wanted.requestedLength)
            if from >= 0, from < to { wanted.respond(with: data.subdata(in: data.startIndex + from ..< data.startIndex + to)) }
        }
        request.finishLoading()
        return true
    }
}
