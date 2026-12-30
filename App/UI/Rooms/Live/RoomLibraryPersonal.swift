//
//  RoomLibraryPersonal.swift
//  Greenroom Rooms
//
//  Which room of a list is your own (`RoomPersonal`), the deleted ones among what it looks at. Test-compiled.
//

import Foundation

extension RoomPersonal {
    /// There is exactly one afterwards, and read again it is the same one. In order: the one marked or known by id;
    /// one of the deleted that was it; the most recently used room with a first room's name; else a new one.
    /// A deleted room is brought back only if it was the personal one already. No room of another name is ever made it.
    static func settle(_ rooms: inout [SavedRoom], deleted: inout [RoomLibrary.DeletedRoom], known: UUID?,
                       names: [String]) {
        keepOne(&rooms, known: known)
        if rooms.contains(where: \.isPersonal) { return }
        if let i = deleted.firstIndex(where: { $0.room.id == known })
            ?? deleted.firstIndex(where: { $0.room.isPersonal }) {
            var back = deleted.remove(at: i).room
            back.personal = true
            rooms.append(back)
        } else if let first = mostRecent(rooms.filter { names.contains($0.name) }),
                  let i = rooms.firstIndex(where: { $0.id == first.id }) {
            rooms[i].personal = true
        } else {
            // Last in the file (the list puts it first), so nothing that was there moves.
            var made = SavedRoom(id: known ?? UUID(), name: names.first ?? "My room")
            made.personal = true
            rooms.append(made)
        }
    }
}

extension RoomLibrary {
    /// Null and missing are the same; what `now` has beyond `was` is a newer field\u{2019}s default.
    static func holds(_ now: Any?, _ was: Any) -> Bool {
        switch was {
        case is NSNull:
            return true
        case let was as [String: Any]:
            guard let now = now as? [String: Any] else { return false }
            return was.allSatisfy { holds(now[$0.key], $0.value) }
        case let was as [Any]:
            guard let now = now as? [Any], now.count == was.count else { return false }
            return zip(now, was).allSatisfy { holds($0, $1) }
        default:
            return (now as? NSObject)?.isEqual(was) ?? false
        }
    }

    static func merged<T: Equatable>(_ ours: [T], base: [T], theirs: [T], id: (T) -> UUID) -> [T] {
        func byID(_ list: [T]) -> [UUID: T] { Dictionary(list.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a }) }
        let was = byID(base), mine = byID(ours), now = byID(theirs)
        let inTheirOrder: [T] = theirs.compactMap { their in
            guard let our = mine[id(their)] else { return was[id(their)] == nil ? their : nil }   // new to us, or we deleted it
            return our != was[id(their)] ? our : their
        }
        // Not in theirs: kept if we made or changed it, else they deleted it.
        return inTheirOrder + ours.filter { now[id($0)] == nil && $0 != was[id($0)] }
    }
}

extension RoomLibrary {
    /// The change changes nothing.
    static func leaves(_ setup: RoomSetup, _ change: (inout RoomSetup) -> Void) -> Bool {
        var next = setup
        change(&next)
        return next == setup
    }
}
