//
//  RoomsImport.swift
//  Greenroom
//
//  The first start of Greenroom on a Mac that ran Greenroom Rooms: its rooms, pictures, past questions, shares
//  and room choices come into Greenroom's own places (plans/rooms/briefs/day-30-identity-move.md, part 3).
//  Copy only: nothing of Rooms' is changed or removed. Once. Where both have a value, Greenroom's wins.
//
//  Left behind, because it belongs to the test server, is queued work or is a cache: sign-ins and the Keychain
//  item (never read), rooms-web.json, the library and pending files, uploads and renders, Jobs, Photos, browser
//  history, the phone certificate, and each room's simple link. Recordings stay in Documents/Greenroom Rooms,
//  which is added to the folders Greenroom lists.
//
//  Each file is copied to a temporary name beside its destination and then renamed; rooms.json comes after the
//  pictures, and the marker is set only when everything arrived, so a start cut short is taken up by the next.
//  Foundation only, so the tests compile it.
//
import Foundation

struct RoomsImport {
    static let doneKey = "roomsImportDone"

    enum Outcome: Equatable {
        /// The marker is set.
        case alreadyDone
        /// Greenroom Rooms never ran here: nothing is written.
        case nothing
        /// Greenroom Rooms is running and may be writing: a later start does it.
        case postponed
        case done
        /// Something could not be copied: no marker, and the next start tries again.
        case incomplete
    }

    /// Application Support/Greenroom Rooms and Application Support/Greenroom.
    let from, to: URL
    /// Documents/Greenroom Rooms.
    let roomsRecordings: URL
    /// Greenroom Rooms' preferences domain (empty when there is none), and Greenroom's own.
    let roomsDomain: [String: Any]
    let defaults: UserDefaults
    let roomsRunning: () -> Bool
    /// Replaced by tests to fail part-way.
    var copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }

    static let folders = ["PastQuestions", "RoomPictures", "RoomCovers", "CameraBackground", "OwnSlides"]
    private static let rooms = "rooms.json", roomsBackup = "rooms.backup.json", keptPrefix = "rooms.kept-"
    private static let marks = ["rooms-personal.txt", "rooms-doubles.txt"]
    private static let shares = "Sharing/shares.json"

    private static let keys: Set<String> = [
        "rooms.shortcuts", "rooms.shortcuts.overOtherApps", "rooms.describe.assistant", "rooms.sharingBar.places",
        "rooms.myScreen.places", "roomsWatchReactions", "rooms.recordingsFolder", "rooms.earlierRecordingsFolders",
    ]
    private static let prefixes = ["rooms.audienceShow.", "rooms.screens.", "rooms.audienceDisplay.", "greenScreen."]

    static func carries(_ key: String) -> Bool {
        keys.contains(key) || prefixes.contains { key.hasPrefix($0) }
            || (key.hasPrefix("rooms.") && key.hasSuffix("Window.places"))
    }

    private var fm: FileManager { .default }

    func run() -> Outcome {
        if defaults.bool(forKey: Self.doneKey) { return .alreadyDone }
        guard fm.fileExists(atPath: from.path) || !roomsDomain.isEmpty else { return .nothing }
        if roomsRunning() { return .postponed }
        var whole = true
        func attempt(_ work: () throws -> Void) {
            do { try work() } catch { whole = false }
        }
        for folder in Self.folders where !bringFolder(folder) { whole = false }
        for name in names(in: from) where name.hasPrefix(Self.keptPrefix) { attempt { try bring(name) } }
        attempt { try mergeShares() }
        attempt { try mergeRooms() }
        // After the rooms: ahead of them, a start cut short would make a new own room under Rooms' own room's id,
        // which would then win over it.
        for name in Self.marks { attempt { try bring(name) } }
        bringChoices()
        guard whole else { return .incomplete }
        defaults.set(true, forKey: Self.doneKey)
        return .done
    }

    // MARK: Files

    private func names(in folder: URL) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// Every file under `folder` that Greenroom does not have. False when any of it could not be brought.
    private func bringFolder(_ folder: String) -> Bool {
        let source = from.appendingPathComponent(folder)
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isFolder), isFolder.boolValue else { return true }
        guard let names = try? fm.contentsOfDirectory(atPath: source.path).sorted() else { return false }
        var whole = true
        for name in names where !name.hasPrefix(".") {
            let path = folder + "/" + name
            var inner: ObjCBool = false
            _ = fm.fileExists(atPath: from.appendingPathComponent(path).path, isDirectory: &inner)
            if inner.boolValue {
                if !bringFolder(path) { whole = false }
            } else {
                do { try bring(path) } catch { whole = false }
            }
        }
        return whole
    }

    /// One file, only if Greenroom has none of that name.
    private func bring(_ path: String) throws {
        let source = from.appendingPathComponent(path), destination = to.appendingPathComponent(path)
        guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: destination.path) else { return }
        try place(at: destination) { try copy(source, $0) }
    }

    /// Writes beside `destination`, then renames, so there is never half a file under its name.
    private func place(at destination: URL, replacing: Bool = false, _ write: (URL) throws -> Void) throws {
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(".import-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: part) }
        try write(part)
        if replacing, fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: part)
        } else {
            try fm.moveItem(at: part, to: destination)
        }
    }

    private struct Unreadable: Error {}

    // MARK: The rooms

    /// The file's rooms as they are written, so nothing this build does not know is lost. Nil: no file.
    private func file(_ folder: URL) throws -> [String: Any]? {
        var damaged = false
        for name in [Self.rooms, Self.roomsBackup] {
            let url = folder.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path) else { continue }
            if let object = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
               object["rooms"] is [[String: Any]] {
                return object
            }
            damaged = true
        }
        if damaged { throw Unreadable() }
        return nil
    }

    private static func id(_ room: [String: Any]?) -> String? { (room?["id"] as? String)?.uppercased() }

    /// The simple link is an address on the test server.
    private static func cleaned(_ room: [String: Any]) -> [String: Any] {
        var room = room
        room["simpleLink"] = nil
        return room
    }

    private func mergeRooms() throws {
        guard var theirs = try file(from), let brought = theirs["rooms"] as? [[String: Any]] else { return }
        let gone = (theirs["deleted"] as? [[String: Any]] ?? []).compactMap { entry -> [String: Any]? in
            guard let room = entry["room"] as? [String: Any] else { return nil }
            var entry = entry
            entry["room"] = Self.cleaned(room)
            return entry
        }
        var next: [String: Any]
        if var mine = try file(to) {
            var rooms = mine["rooms"] as? [[String: Any]] ?? []
            var deleted = mine["deleted"] as? [[String: Any]] ?? []
            var known = Set(rooms.compactMap(Self.id) + deleted.compactMap { Self.id($0["room"] as? [String: Any]) })
            let before = known.count
            for room in brought {
                if let id = Self.id(room), known.insert(id).inserted { rooms.append(Self.cleaned(room)) }
            }
            for entry in gone {
                if let id = Self.id(entry["room"] as? [String: Any]), known.insert(id).inserted { deleted.append(entry) }
            }
            var added = known.count != before
            if mine["countdownLength"] == nil, let length = theirs["countdownLength"] {
                mine["countdownLength"] = length
                added = true
            }
            guard added else { return }
            mine["rooms"] = rooms
            if !deleted.isEmpty { mine["deleted"] = deleted }
            next = mine
        } else {
            theirs["rooms"] = brought.map(Self.cleaned)
            if !gone.isEmpty { theirs["deleted"] = gone }
            next = theirs
        }
        let data = try JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .sortedKeys])
        try place(at: to.appendingPathComponent(Self.rooms), replacing: true) { try data.write(to: $0) }
    }

    // MARK: Shares

    private func mergeShares() throws {
        let source = from.appendingPathComponent(Self.shares), destination = to.appendingPathComponent(Self.shares)
        guard fm.fileExists(atPath: source.path) else { return }
        guard fm.fileExists(atPath: destination.path) else { return try bring(Self.shares) }
        func records(_ url: URL) throws -> [[String: Any]] {
            guard let list = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] else { throw Unreadable() }
            return list
        }
        var mine = try records(destination)
        let known = Set(mine.compactMap { $0["folderPath"] as? String })
        let new = try records(source).filter { ($0["folderPath"] as? String).map { !known.contains($0) } ?? false }
        guard !new.isEmpty else { return }
        mine += new
        let data = try JSONSerialization.data(withJSONObject: mine, options: [.prettyPrinted, .sortedKeys])
        try place(at: destination, replacing: true) { try data.write(to: $0) }
    }

    // MARK: Choices and recording folders

    private func bringChoices() {
        let custom = roomsDomain["rooms.recordingsFolder"] as? String
        for (key, value) in roomsDomain where Self.carries(key) && key != "rooms.earlierRecordingsFolders" {
            if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
        // Every folder Rooms saved into is still listed; none of them moves.
        let mine = defaults.stringArray(forKey: "rooms.earlierRecordingsFolders") ?? []
        var folders = mine + (roomsDomain["rooms.earlierRecordingsFolders"] as? [String] ?? [])
        if let custom, !custom.isEmpty, defaults.string(forKey: "rooms.recordingsFolder") != custom { folders.append(custom) }
        if fm.fileExists(atPath: roomsRecordings.path) { folders.append(roomsRecordings.path) }
        var seen: Set<String> = []
        folders = folders.filter { seen.insert($0).inserted }
        if folders != mine { defaults.set(folders, forKey: "rooms.earlierRecordingsFolders") }
    }
}
