//
//  RoomPictureStore.swift
//  Greenroom Rooms
//
//  The one owner of rooms' picture files: <app data>/RoomPictures/<room id>/<picture id>.jpg or .png, beside
//  rooms.json. A picture is copied in turned the right way up, at most 3840 on the long side, with nothing of where
//  or how it was taken, and written whole or not at all. The folder is the list of a room's pictures, so a build
//  that rewrites rooms.json without knowing of them loses none. Its id is made from its bytes. A picture a room
//  gives up is moved to RoomPictures/removed/, never deleted: a recording made with it is rebuilt with it.
//  Foundation only.
//

import CryptoKit
import Foundation
import ImageIO

struct RoomPictureStore {
    static let folderName = "RoomPictures"
    /// The pictures for rooms\u{2019} cards, apart: none is ever offered behind you or on a screen.
    static let coversName = "RoomCovers"
    /// Not a room\u{2019}s folder, so nothing in it is offered; `url(forKey:)` still finds it.
    static let removedName = "removed"
    static let longSide = 3840
    static let most = 12
    /// What must stay free beyond the picture itself.
    static let spare: Int64 = 200_000_000
    private static let types: Set<String> = ["public.png", "public.jpeg", "public.heic", "public.heif", "public.tiff",
                                             "org.webmproject.webp"]

    enum Failure: Error, Equatable {
        case unreadable, noSpace, notSaved, full

        var words: String {
            switch self {
            case .unreadable: return RoomPictureRules.unreadable
            case .noSpace: return RoomPictureRules.noSpace
            case .notSaved: return RoomPictureRules.notSaved
            case .full: return RoomPictureRules.full
            }
        }
    }

    let folder: URL
    var freeSpace: (URL) -> Int64? = {
        (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    /// `appData`: the folder rooms.json is in.
    init(appData: URL) { self.init(appData: appData, name: Self.folderName) }
    static func covers(appData: URL) -> RoomPictureStore { RoomPictureStore(appData: appData, name: coversName) }

    private init(appData: URL, name: String) { folder = appData.appendingPathComponent(name, isDirectory: true) }

    /// The covers go wherever the room\u{2019}s pictures go; nil for the covers themselves.
    private var beside: RoomPictureStore? {
        folder.lastPathComponent == Self.folderName
            ? RoomPictureStore.covers(appData: folder.deletingLastPathComponent()) : nil
    }

    /// The room has a picture of either kind.
    func hasAny(_ room: UUID) -> Bool { !pictures(of: room).isEmpty || beside?.pictures(of: room).isEmpty == false }

    private func folder(of room: UUID) -> URL { folder.appendingPathComponent(room.uuidString, isDirectory: true) }

    // MARK: Reading

    /// The room's pictures that can be read, oldest first. Kept in memory: the screens ask on every redraw, and the
    /// folder is listed again only after a change here or as the room opens.
    func pictures(of room: UUID) -> [RoomPictureItem] {
        let path = folder(of: room).path
        Self.lock.lock()
        let had = Self.listed[path]
        Self.lock.unlock()
        if let had { return had }
        let found = list(room)
        Self.lock.lock(); Self.listed[path] = found; Self.lock.unlock()
        return found
    }

    /// Looked at afresh at the next ask: a room opening, and each change made here.
    func reload(_ room: UUID) {
        Self.lock.lock(); Self.listed[folder(of: room).path] = nil; Self.lock.unlock()
    }

    private static var listed: [String: [RoomPictureItem]] = [:]

    private func list(_ room: UUID) -> [RoomPictureItem] {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(of: room), includingPropertiesForKeys: keys,
                                                                  options: .skipsHiddenFiles)) ?? []
        return files.filter { ["jpg", "png"].contains($0.pathExtension) && Self.reads($0) }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) }
            .sorted { ($0.1, $0.0.lastPathComponent) < ($1.1, $1.0.lastPathComponent) }
            .map { RoomPictureItem(id: $0.0.deletingPathExtension().lastPathComponent, url: $0.0) }
    }

    /// The file a background's key names, in whichever room has it (the same id is the same picture).
    func url(forKey key: String) -> URL? {
        guard let id = RoomPictureRules.id(ofKey: key), !id.isEmpty, id.allSatisfy(\.isHexDigit) else { return nil }
        let rooms = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for room in rooms {
            for end in ["jpg", "png"] {
                let file = room.appendingPathComponent("\(id).\(end)")
                if Self.reads(file) { return file }
            }
        }
        return nil
    }

    /// The file of a key among the pictures listed so far: what a tile draws. Nil: it is not on this Mac.
    static func listedURL(forKey key: String) -> URL? {
        guard let id = RoomPictureRules.id(ofKey: key) else { return nil }
        lock.lock(); defer { lock.unlock() }
        return listed.values.lazy.flatMap { $0 }.first { $0.id == id }?.url
    }

    /// Width over height as drawn (turned the right way up); nil when it can't be read. Only the header is read.
    static func shape(of file: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Double,
              let height = facts[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        return (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? height / width : width / height
    }

    private static var read: [String: Bool] = [:]
    private static let lock = NSLock()

    /// Decodes whole. Looked at once for a file of one size and date.
    private static func reads(_ file: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return false }
        let stamp = "\(file.path)|\(attributes[.size] ?? 0)|\(attributes[.modificationDate] ?? "")"
        lock.lock(); defer { lock.unlock() }
        if let known = read[stamp] { return known }
        let ok = picture(at: file, longSide: 64) != nil
        read[stamp] = ok
        return ok
    }

    /// The picture, turned the right way up, never larger than `longSide`. Nil when it can't be read.
    static func picture(at file: URL, longSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let type = CGImageSourceGetType(source), types.contains(type as String),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ] as CFDictionary)
    }

    // MARK: Changing

    /// A picture read and encoded, ready to be put in a room.
    struct Prepared: Sendable {
        let data: Data
        let clear: Bool
        let id: String
    }

    /// More pixels than this and reading it is felt: `prepare` belongs off the main thread. Only the header is read.
    static func isLarge(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let wide = facts[kCGImagePropertyPixelWidth] as? Int, let high = facts[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return wide * high > 8_000_000
    }

    /// The slow part of `add`: touches nothing of the rooms', so any thread may run it.
    static func prepare(_ source: URL) -> Result<Prepared, Failure> {
        guard let image = picture(at: source, longSide: longSide) else { return .failure(.unreadable) }
        let clear = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) == false
        return encoded(image, clear: clear)
    }

    private static func encoded(_ image: CGImage, clear: Bool) -> Result<Prepared, Failure> {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, (clear ? "public.png" : "public.jpeg") as CFString, 1, nil)
        else { return .failure(.notSaved) }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return .failure(.notSaved) }
        let bytes = data as Data
        let id = SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
        return .success(Prepared(data: bytes, clear: clear, id: id))
    }

    /// A card\u{2019}s picture: its middle, 16:9, no larger than a card ever draws it. Cropped, never stretched.
    static func prepareCover(_ source: URL) -> Result<Prepared, Failure> {
        guard let whole = picture(at: source, longSide: longSide) else { return .failure(.unreadable) }
        let wide = min(whole.width, whole.height * 16 / 9), high = max(wide * 9 / 16, 1)
        guard wide > 0, let middle = whole.cropping(to: CGRect(x: (whole.width - wide) / 2, y: (whole.height - high) / 2,
                                                                width: wide, height: high))
        else { return .failure(.unreadable) }
        let small = min(wide, 1200)
        let size = CGSize(width: small, height: max(small * 9 / 16, 1))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let paper = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return .failure(.notSaved) }
        // What is see-through in it shows paper, not black.
        paper.setFillColor(CGColor(gray: 1, alpha: 1))
        paper.fill(CGRect(origin: .zero, size: size))
        paper.interpolationQuality = .high
        paper.draw(middle, in: CGRect(origin: .zero, size: size))
        return paper.makeImage().map { encoded($0, clear: false) } ?? .failure(.notSaved)
    }

    /// Copies a picture into the room. The same picture twice is one.
    func add(_ source: URL, to room: UUID) -> Result<String, Failure> {
        Self.prepare(source).flatMap { keep($0, in: room) }
    }

    func keep(_ picture: Prepared, in room: UUID) -> Result<String, Failure> {
        let (bytes, clear, id) = (picture.data, picture.clear, picture.id)
        let into = folder(of: room)
        let had = pictures(of: room)
        if had.contains(where: { $0.id == id }) { return .success(id) }
        guard had.count < Self.most else { return .failure(.full) }
        do {
            try FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
            if let free = freeSpace(into), free < Int64(bytes.count) + Self.spare { return .failure(.noSpace) }
            try bytes.write(to: into.appendingPathComponent("\(id).\(clear ? "png" : "jpg")"), options: .atomic)
        } catch CocoaError.fileWriteOutOfSpace {
            return .failure(.noSpace)
        } catch {
            return .failure(.notSaved)
        }
        reload(room)
        return .success(id)
    }

    func remove(_ id: String, of room: UUID) {
        for end in ["jpg", "png"] { putAside("\(id).\(end)", of: room) }
        reload(room)
    }

    func removeAll(of room: UUID) {
        beside?.removeAll(of: room)
        let files = FileManager.default
        let had = (try? files.contentsOfDirectory(atPath: folder(of: room).path)) ?? []
        for name in had where name.hasSuffix(".jpg") || name.hasSuffix(".png") { putAside(name, of: room) }
        // One that could not be moved stays where it is, and so does its folder.
        let left = (try? files.contentsOfDirectory(atPath: folder(of: room).path)) ?? []
        if left.allSatisfy({ $0.hasPrefix(".") }) { try? files.removeItem(at: folder(of: room)) }
        reload(room)
    }

    /// Folders no room in `rooms` names, their pictures put aside. Only for a list that was read whole.
    func removeAll(exceptOf rooms: Set<UUID>) {
        beside?.removeAll(exceptOf: rooms)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            if let room = UUID(uuidString: name), !rooms.contains(room) { removeAll(of: room) }
        }
    }

    private func putAside(_ name: String, of room: UUID) {
        let files = FileManager.default
        let from = folder(of: room).appendingPathComponent(name)
        let aside = folder.appendingPathComponent(Self.removedName, isDirectory: true)
        let to = aside.appendingPathComponent(name)
        guard files.fileExists(atPath: from.path) else { return }
        // The same name is the same picture: one already aside and readable is enough.
        if Self.reads(to) {
            try? files.removeItem(at: from)
        } else {
            try? files.createDirectory(at: aside, withIntermediateDirectories: true)
            try? files.removeItem(at: to)
            try? files.moveItem(at: from, to: to)
        }
    }

    /// A copied room has its own copies.
    func copy(from: UUID, to: UUID) {
        beside?.copy(from: from, to: to)
        guard FileManager.default.fileExists(atPath: folder(of: from).path) else { return }
        try? FileManager.default.copyItem(at: folder(of: from), to: folder(of: to))
        reload(to)
    }
}
