//
//  RoomLibrary.swift
//  Greenroom Rooms
//
//  The rooms, saved as rooms.json in AppIdentity's app data folder. Written atomically, with the last good
//  file kept beside it and read when the file is damaged. A file this build would lose something of by writing it again
//  is copied aside under a dated name first; one that can't be read at all is left alone. What another copy of the app
//  wrote is merged in by room. A new install gets "<First name>'s room" ("My room" with no name), on the Mac's own
//  camera and mic (nil). Foundation only; compiled by the tests.
//
import Foundation

struct RoomLibrary {
    static let fileName = "rooms.json"
    static let backupName = "rooms.backup.json"
    /// The start of a dated copy's name. These are never removed or replaced.
    static let asidePrefix = "rooms.kept-"
    /// A new install's one room: the signed-in account's first name, else the Mac user's. Saved rooms keep theirs.
    static func firstRoomName(account: String? = nil, user: String = "") -> String {
        let name = [account ?? "", user].lazy
            .filter { !$0.contains("@") }
            .compactMap(RoomsWords.firstWord)
            .first
        return name.map { "\($0)\u{2019}s room" } ?? "My room"
    }

    fileprivate struct File: Codable {
        var version = 1
        var rooms: [SavedRoom]
        /// The countdown's length while the switch is off.
        var countdownLength: Int? = nil
        /// Deleted rooms, for 30 days. Their recordings are never deleted with them.
        var deleted: [DeletedRoom]? = nil
        /// A room in the file could not be read and was left out.
        var dropped = false

        fileprivate enum CodingKeys: String, CodingKey { case version, rooms, countdownLength, deleted }
    }

    private enum OnDisk {
        case missing, unreadable, damaged(Data), read(File, Data)
    }

    struct DeletedRoom: Codable, Equatable {
        var room: SavedRoom
        var at: Date
    }

    static let deletedKept: TimeInterval = 30 * 24 * 60 * 60

    let folder: URL
    /// A room with a link of its own was renamed (the new name) or deleted (nil): its meeting follows.
    var linkedRoomChanged: ((RoomGuestLink, _ newName: String?) -> Void)?
    /// The rooms could not be saved. Once per run of failures. Called from inside a change to the library, so
    /// whoever reads the library back must do it on a later turn.
    var saveFailed: (() -> Void)?
    /// The room open in this copy: it stays until it is left, whatever another copy does with it.
    var openRoom: UUID? {
        didSet {
            guard openRoom == nil, oldValue != nil else { return }
            // Read again: what another copy did to it holds from here.
            seen = nil
            catchUp()
        }
    }
    private(set) var rooms: [SavedRoom]
    /// Newest first; none older than 30 days.
    private(set) var deleted: [DeletedRoom]
    private let firstName: String
    /// The names a first room may have had here; the first is what a new one is called.
    let firstNames: [String]
    private var countdown: Int?
    var countdownLength: Int? {
        get { countdown }
        set { if newValue != countdown { countdown = newValue; save() } }
    }
    /// The file as last read or written: what a change of ours is measured against.
    private var base = File(rooms: [])
    /// rooms.json's bytes then. Other bytes mean another copy wrote it.
    private var seen: Data?
    /// What we last put in rooms.json and in the backup: known whole, so not looked at again.
    private var wrote: Data?
    private var backedUp: Data?
    private var saidFailed = false

    private var file: URL { folder.appendingPathComponent(Self.fileName) }
    private var backup: URL { folder.appendingPathComponent(Self.backupName) }
    private var personalFile: URL { folder.appendingPathComponent(RoomPersonal.fileName) }
    private var knownPersonal: UUID?

    init(folder: URL, firstName: String = RoomLibrary.firstRoomName(), alsoFirstNames: [String] = []) {
        self.folder = folder
        self.firstName = firstName
        firstNames = [firstName] + alsoFirstNames + [RoomLibrary.firstRoomName()]
        var found: File?
        var bytes: Data?
        var main: (file: File, data: Data)?
        if case .read(let read, let data) = Self.read(folder.appendingPathComponent(Self.fileName)) {
            (found, bytes, main) = (read, data, (read, data))
        } else if case .read(let other, _) = Self.read(folder.appendingPathComponent(Self.backupName)) {
            found = other
        }
        seen = bytes
        rooms = found?.rooms ?? []
        countdown = found?.countdownLength
        deleted = Self.kept(found?.deleted ?? [], at: Date())
        dropGone()
        // Gone for good: their pictures go now. Only those this file names, so a file not read loses none.
        for gone in found?.deleted ?? [] where !deleted.contains(gone) && !rooms.contains(where: { $0.id == gone.room.id }) {
            RoomPictureStore(appData: folder).removeAll(of: gone.room.id)
            RoomPastFiles(appData: folder).remove(gone.room.id)
        }
        // A folder nobody names, too: only when rooms.json itself was read whole.
        if let main, isWhole(main.file, main.data) {
            RoomPictureStore(appData: folder).removeAll(exceptOf: Set(rooms.map(\.id) + deleted.map(\.room.id)))
        }
        knownPersonal = (try? String(contentsOf: folder.appendingPathComponent(RoomPersonal.fileName), encoding: .utf8))
            .flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let new = rooms.isEmpty
        if new { rooms = [firstRoom()] }
        // The stand-in room is part of the base, so it goes if a file turns out to have rooms after all.
        base = File(rooms: rooms, countdownLength: countdown, deleted: deleted)
        // Not part of the base: your own room is ours, whatever another copy writes meanwhile. It goes into rooms.json
        // with the first change; its id is kept at once, so it is the same room next time.
        RoomPersonal.settle(&rooms, deleted: &deleted, known: knownPersonal, names: firstNames)
        if new { save() } else { notePersonal() }
        heal()
    }

    private func firstRoom() -> SavedRoom {
        var room = SavedRoom(id: knownPersonal ?? UUID(), name: firstName)
        room.personal = true
        return room
    }

    private mutating func notePersonal() {
        guard let id = personal?.id, id != knownPersonal else { return }
        if (try? Data(id.uuidString.utf8).write(to: personalFile, options: .atomic)) != nil { knownPersonal = id }
    }

    private static func read(_ url: URL) -> OnDisk {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .unreadable
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data),
              !(file.rooms.isEmpty && file.dropped) else { return .damaged(data) }
        return .read(file, data)
    }

    /// False when the file could not be written; what is in memory stays.
    @discardableResult
    mutating func save() -> Bool {
        let done = write()
        if done {
            notePersonal()
            saidFailed = false
        } else if !saidFailed, let saveFailed {
            saidFailed = true
            saveFailed()
        }
        return done
    }

    private mutating func write() -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let found = catchUp()   // first: what another copy wrote goes into what is written
            let next = File(rooms: rooms, countdownLength: countdown, deleted: deleted.isEmpty ? nil : deleted)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(next)
            switch found {
            case .unreadable:
                // It may be fine: never written over or moved.
                return false
            case .missing:
                break
            case .damaged(let data):
                try setAside(data)
            case .read(let main, let old):
                // The file already says this, and a backup is there: nothing is written.
                if old == data, FileManager.default.fileExists(atPath: backup.path) { (base, seen, wrote) = (next, data, data); return true }
                if !isWhole(main, old) {
                    try setAside(old)
                    break
                }
                // Only a file that reads whole becomes the backup.
                switch Self.read(backup) {
                case .unreadable:
                    break
                case .damaged(let kept):
                    try setAside(kept)
                    try old.write(to: backup, options: .atomic)
                case .read(let other, let kept):
                    if !isWhole(other, kept) { try setAside(kept) }
                    if kept != old { try old.write(to: backup, options: .atomic) }
                case .missing:
                    try old.write(to: backup, options: .atomic)
                }
                backedUp = old
            }
            try data.write(to: file, options: .atomic)
            (base, seen, wrote) = (next, data, data)
            return true
        } catch {
            return false
        }
    }

    /// Written by this build or an older one, and nothing in it is lost by writing it again: every value in the file
    /// is still there, the same, once it has been read and encoded.
    private func isWhole(_ file: File, _ data: Data) -> Bool {
        if data == wrote || data == backedUp { return true }
        guard file.version <= 1, !file.dropped,
              let was = try? JSONSerialization.jsonObject(with: data),
              let again = try? JSONEncoder().encode(file),
              let now = try? JSONSerialization.jsonObject(with: again) else { return false }
        return Self.holds(now, was)
    }

    private func setAside(_ data: Data) throws {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        let start = Self.asidePrefix + stamp.string(from: Date())
        var url = folder.appendingPathComponent("\(start).json")
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            n += 1
            url = folder.appendingPathComponent("\(start)-\(n).json")
        }
        try data.write(to: url, options: .withoutOverwriting)
    }

    /// Takes in what another copy of the app wrote since we last looked. Returns the file as it is now.
    @discardableResult
    private mutating func catchUp() -> OnDisk {
        let found = Self.read(file)
        if case .read(let theirs, let data) = found, data != seen {
            merge(theirs)
            seen = data
        }
        return found
    }

    /// What we changed since `base` is ours; everything else is theirs.
    private mutating func merge(_ theirs: File) {
        // The open room, deleted over there: kept here, and measured later against what it was before that.
        let held = theirs.rooms.contains { $0.id == openRoom } ? nil : openRoom.flatMap(room)
        let was = base.rooms.first { $0.id == held?.id }
        rooms = Self.merged(rooms, base: base.rooms, theirs: theirs.rooms, id: \.id)
        deleted = Self.merged(deleted, base: base.deleted ?? [], theirs: theirs.deleted ?? [], id: \.room.id)
        deleted = Self.kept(deleted.filter { room($0.room.id) == nil }, at: Date()).sorted { $0.at > $1.at }
        dropGone()
        if rooms.isEmpty { rooms = [firstRoom()] }
        RoomPersonal.keepOne(&rooms, known: knownPersonal)
        if countdown == base.countdownLength { countdown = theirs.countdownLength }
        base = theirs
        guard let held else { return }
        if room(held.id) == nil { rooms.append(held) }
        deleted.removeAll { $0.room.id == held.id }
        if let was {
            base.rooms.append(was)
            base.deleted?.removeAll { $0.room.id == held.id }
        }
    }

    func room(_ id: UUID) -> SavedRoom? { rooms.first { $0.id == id } }

    mutating func update(_ id: UUID, _ change: (inout SavedRoom) -> Void) {
        let mine = room(id)
        catchUp()
        // Another copy deleted a room we are changing: ours wins.
        if let mine, room(id) == nil, !goneIDs.contains(id) {
            var next = mine
            change(&next)
            if next == mine { return }
            rooms.append(mine)
            deleted.removeAll { $0.room.id == id }
        }
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        let old = rooms[i].name
        change(&rooms[i])
        let new = rooms[i]
        save()
        if new.name != old, let link = new.guestLink { linkedRoomChanged?(link, new.name) }
    }

    /// Asked many times a second: the file is read, and written, only for a real change.
    mutating func keep(_ id: UUID, _ change: (inout RoomSetup) -> Void) {
        if let now = room(id)?.setup, Self.leaves(now, change) { return }
        catchUp()
        guard let room = room(id) else { return }
        var setup = room.setup ?? RoomSetup()
        change(&setup)
        if setup != room.setup { update(id) { $0.setup = setup } }
    }

    /// Rooms from before the setup lived with the room get it now, once.
    mutating func adoptSetups(_ read: (UUID) -> RoomSetup) {
        let missing = rooms.indices.filter { rooms[$0].setup == nil }
        for i in missing { rooms[i].setup = read(rooms[i].id) }
        let before = rooms
        RoomArtRules.give(&rooms)
        if !missing.isEmpty || rooms != before { save() }
    }

    @discardableResult
    mutating func add(name: String) -> SavedRoom {
        let tints = RoomTint.allCases
        let room = SavedRoom(name: name, tint: tints[rooms.count % tints.count])
        rooms.append(room)
        RoomArtRules.give(&rooms, new: [room.id])
        save()
        return self.room(room.id) ?? room
    }

    /// A room made elsewhere, under its own id. False when it is here or among the deleted already.
    @discardableResult
    mutating func add(id: UUID, name: String) -> Bool {
        catchUp()
        guard room(id) == nil, !deleted.contains(where: { $0.room.id == id }), !goneIDs.contains(id) else { return false }
        let tints = RoomTint.allCases
        var room = SavedRoom(id: id, name: name, tint: tints[rooms.count % tints.count])
        (room.setup, room.fromWeb) = (RoomSetup(), true)
        rooms.append(room)
        RoomArtRules.give(&rooms, new: [id])
        save()
        return true
    }

    /// The setup, without the sessions or when it was used.
    @discardableResult
    mutating func duplicate(_ id: UUID) -> SavedRoom? {
        guard var copy = room(id) else { return nil }
        copy.id = UUID()
        copy.name = "\(copy.name) copy"
        copy.sessionIDs = []
        copy.guestLink = nil
        copy.personalLink = nil
        copy.simpleLink = nil
        copy.lastUsed = nil
        copy.openedAt = []
        (copy.personal, copy.fromWeb) = (nil, nil)
        rooms.append(copy)
        RoomPictureStore(appData: folder).copy(from: id, to: copy.id)
        save()
        return copy
    }

    var personal: SavedRoom? { rooms.first(where: \.isPersonal) }

    /// Everything as at the start but its id, name, links and recordings (`RoomPersonal.startedOver`).
    mutating func startOver(_ id: UUID) { update(id) { $0 = RoomPersonal.startedOver($0) } }

    /// The web\u{2019}s own room is `id`, which is here: it is this Mac\u{2019}s too. The one that was becomes an ordinary
    /// room, or goes without a trace when it was `neverSent` anywhere and nothing in it was ever chosen or used.
    mutating func takePersonal(_ id: UUID, neverSent: Bool) {
        catchUp()
        guard room(id) != nil else { return }
        let old = personal
        if let old, old.id != id, neverSent, old.id != openRoom, isPristine(old) {
            rooms.removeAll { $0.id == old.id }
        }
        mark(id)
        save()
    }

    private mutating func mark(_ id: UUID) {
        for i in rooms.indices {
            let own: Bool? = rooms[i].id == id ? true : nil
            if rooms[i].personal != own { rooms[i].personal = own }
        }
    }

    private func isPristine(_ room: SavedRoom, evenFromWeb: Bool = false) -> Bool {
        RoomPersonal.isPristine(room, names: firstNames, evenFromWeb: evenFromWeb)
            && RoomPictureStore(appData: folder).pictures(of: room.id).isEmpty
    }

    var doubles: Set<UUID> { RoomPersonal.doubles(in: folder) }

    /// A spare own room beside the one in use goes without a trace, and that one is your own (`RoomPersonal.another`).
    @discardableResult
    mutating func heal() -> Bool {
        catchUp()
        guard let own = personal, own.id != openRoom, isPristine(own),
              let real = RoomPersonal.another(for: own, in: rooms, names: firstNames),
              RoomPersonal.noteDouble(own.id, in: folder) else { return false }
        rooms.removeAll { $0.id == own.id }
        mark(real.id)
        save()
        return true
    }

    /// One of two rooms with a first room\u{2019}s name.
    func isOneOfTwo(_ room: SavedRoom) -> Bool {
        firstNames.contains(room.name) && rooms.contains { $0.id != room.id && firstNames.contains($0.name) }
    }

    /// Such a one was taken off the web by another Mac. Untouched here it goes without a trace; else it stays, as an
    /// ordinary room.
    mutating func letGo(_ id: UUID) {
        catchUp()
        guard let room = room(id), id != openRoom, isOneOfTwo(room) else { return }
        let other = RoomPersonal.mostRecent(rooms.filter { $0.id != id && firstNames.contains($0.name) })
        if isPristine(room, evenFromWeb: true) { rooms.removeAll { $0.id == id } }
        if room.isPersonal, let other { mark(other.id) }
        save()
    }

    /// Your own room is never deleted. Recordings are not touched.
    mutating func delete(_ id: UUID, at date: Date = Date()) {
        // Their latest copy of it, link and all, is what goes.
        catchUp()
        guard room(id)?.isPersonal != true else { return }
        let link = room(id)?.guestLink
        if var gone = room(id) {
            // Its guest link stops with it; a new one is made when it is wanted again.
            gone.guestLink = nil
            deleted = Self.kept([DeletedRoom(room: gone, at: date)] + deleted.filter { $0.room.id != id }, at: date)
        }
        rooms.removeAll { $0.id == id }
        if rooms.isEmpty { rooms = [firstRoom()] }
        save()
        if let link { linkedRoomChanged?(link, nil) }
    }

    private static func kept(_ rooms: [DeletedRoom], at date: Date) -> [DeletedRoom] {
        rooms.filter { date.timeIntervalSince($0.at) < deletedKept }
    }

    /// A deleted room comes back as it was, its recordings still its own.
    mutating func restore(_ id: UUID, at date: Date = Date()) {
        catchUp()
        guard let found = Self.kept(deleted, at: date).first(where: { $0.room.id == id }),
              room(id) == nil else { return }
        deleted.removeAll { $0.room.id == id }
        rooms.append(found.room)
        RoomArtRules.give(&rooms)
        RoomPersonal.keepOne(&rooms, known: personal?.id)
        save()
    }

    /// Deleted rooms, gone with no way back, with their pictures. Only those offered now: any other is left alone.
    mutating func deleteForGood(_ ids: [UUID]) {
        catchUp()
        let going = Set(offeredDeleted.map(\.room.id)).intersection(ids)
        guard !going.isEmpty, noteGone(going) else { return }
        dropGone()
        for id in going {
            RoomPictureStore(appData: folder).removeAll(of: id)
            RoomPastFiles(appData: folder).remove(id)
        }
        // The backup is the file as it was before, with them in it.
        if save(), let seen, (try? seen.write(to: backup, options: .atomic)) != nil { backedUp = seen }
    }

    /// Rooms deleted for good stay gone, whatever a file or another copy still says of them.
    private mutating func dropGone() {
        let gone = goneIDs
        rooms.removeAll { gone.contains($0.id) && $0.id != openRoom }
        deleted.removeAll { gone.contains($0.room.id) }
    }
}

extension RoomLibrary.File {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = try c.decode([RoomReadable<SavedRoom>].self, forKey: .rooms)
        let gone = try c.decodeIfPresent([RoomReadable<RoomLibrary.DeletedRoom>].self, forKey: .deleted) ?? []
        self.init(version: c.contains(.version) ? c.kept(.version) ?? .max : 1, rooms: all.compactMap(\.value),
                  countdownLength: c.kept(.countdownLength), deleted: gone.compactMap(\.value),
                  dropped: all.contains { $0.value == nil } || gone.contains { $0.value == nil })
    }
}
