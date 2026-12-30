//
//  RoomPersonal.swift
//  Greenroom Rooms
//
//  Everybody's own room (plans/rooms/briefs/day-27-personal-room.md): one room marked `personal`, never deleted.
//  Which room it is, for a list from before there was one, what Start over leaves of it, and when a second one made
//  by mistake may go. Pure but for the list of those (`doubles`): the caller saves. Nothing here removes a room. Tests: `Tests/RoomPersonalTests.swift`.
//

import Foundation

enum RoomPersonal {
    /// Its field in a room's card on the web.
    static let field = "personal"
    /// Where its id is kept too: a build that does not know `personal` drops it from rooms.json, never from here.
    static let fileName = "rooms-personal.txt"

    /// Never opened, and nothing recorded in it.
    static func isUnused(_ room: SavedRoom) -> Bool {
        room.lastUsed == nil && room.openedAt.isEmpty && room.sessionIDs.isEmpty
    }

    /// Exactly as a first room is made: nothing in it anybody chose. "Include me" is a new room\u{2019}s from the Mac\u{2019}s
    /// old setting, so it says nothing. One that came from the web is another\u{2019}s to judge: only `evenFromWeb`.
    static func isPristine(_ room: SavedRoom, names: [String], evenFromWeb: Bool = false) -> Bool {
        var setup = room.setup ?? RoomSetup()
        setup.alwaysIncludeMe = false
        // Given, not chosen.
        setup.art = nil
        guard names.contains(room.name), isUnused(room), setup == RoomSetup() else { return false }
        var made = SavedRoom(id: room.id, name: room.name, tint: room.tint)
        (made.personal, made.setup) = (room.personal, room.setup)
        if evenFromWeb { made.fromWeb = room.fromWeb }
        return made == room
    }

    /// The most recently used; of those never used, the first.
    static func mostRecent(_ rooms: [SavedRoom]) -> SavedRoom? {
        rooms.max { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
    }

    /// The room that is really `own`\u{2019}s: an ordinary one with a first room\u{2019}s name that has something in it.
    static func another(for own: SavedRoom, in rooms: [SavedRoom], names: [String]) -> SavedRoom? {
        mostRecent(rooms.filter { $0.id != own.id && names.contains($0.name) && !isPristine($0, names: names) })
    }

    /// The ids of spare own rooms that were taken away, one to a line. Kept for good: never your own room again, and
    /// a card of one goes from the web whenever it is seen there.
    static let doublesName = "rooms-doubles.txt"

    static func doubles(in folder: URL) -> Set<UUID> {
        let text = (try? String(contentsOf: folder.appendingPathComponent(doublesName), encoding: .utf8)) ?? ""
        return Set(text.split(whereSeparator: \.isNewline).compactMap { UUID(uuidString: String($0)) })
    }

    /// False when it could not be written: the room then stays.
    static func noteDouble(_ id: UUID, in folder: URL) -> Bool {
        let lines = doubles(in: folder).union([id]).map(\.uuidString).sorted().joined(separator: "\n")
        return (try? Data(lines.utf8).write(to: folder.appendingPathComponent(doublesName), options: .atomic)) != nil
    }

    /// One at most: the known one, else the first. `known` is marked again when nothing is.
    static func keepOne(_ rooms: inout [SavedRoom], known: UUID?) {
        let marked = rooms.filter(\.isPersonal).map(\.id)
        let kept = marked.first { $0 == known } ?? marked.first ?? rooms.first { $0.id == known }?.id
        for i in rooms.indices {
            let personal: Bool? = rooms[i].id == kept ? true : nil
            if rooms[i].personal != personal { rooms[i].personal = personal }
        }
    }

    /// As at the start. The id, name, meeting links and recordings stay, and so does when it was used.
    static func startedOver(_ room: SavedRoom) -> SavedRoom {
        var made = SavedRoom(id: room.id, name: room.name, tint: room.tint)
        made.personal = room.personal
        made.setup = RoomSetup()
        // The room looks as it did: its picture is no setting.
        made.setup?.art = room.setup?.art
        made.setup?.cover = room.setup?.cover
        (made.guestLink, made.personalLink, made.simpleLink) = (room.guestLink, room.personalLink, room.simpleLink)
        (made.lastUsed, made.openedAt, made.sessionIDs) = (room.lastUsed, room.openedAt, room.sessionIDs)
        made.fromWeb = room.fromWeb
        return made
    }

    static let startOver = "Start over\u{2026}"
}

extension SavedRoom {
    /// The line under a room that was never used.
    var unusedLine: String { isPersonal ? "Your own room" : "Not used yet" }
}
