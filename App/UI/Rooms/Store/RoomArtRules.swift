//
//  RoomArtRules.swift
//  Greenroom Rooms
//
//  The picture a room keeps (`RoomSetup.art`, one of `RoomWebCard.photos`; `RoomSetup.cover`, one of its own). A new
//  room gets the one the fewest of the person's rooms have; rooms made before get one once. Nothing but a choice of
//  the person's changes it. The same rooms give the same answer on every copy. The web repeats `fewest`
//  (`R.next`, server/short-link/site/rooms/rules.js): both read server/questions/test/room-photos.json. Pure.
//

import Foundation

enum RoomArtRules {
    static let title = "Picture"
    static let change = "Change picture\u{2026}"
    static let useYourOwn = "Use your own\u{2026}"
    static let ownName = "Your own"

    /// "Two armchairs" for two-armchairs.
    static func name(_ art: String) -> String {
        let words = art.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func valid(_ art: String?) -> String? { art.flatMap { RoomWebCard.photos.contains($0) ? $0 : nil } }

    /// An own picture as a `RoomChange.picture` names it, by its id.
    static let keyStart = "cover-"
    static func key(_ id: String) -> String { keyStart + id }
    static func id(ofKey key: String) -> String? { key.hasPrefix(keyStart) ? String(key.dropFirst(keyStart.count)) : nil }

    /// The one of the ten that the fewest of `taken` are; of equals, the first.
    static func fewest(_ taken: [String]) -> String {
        var count: [String: Int] = [:]
        for art in taken { count[art, default: 0] += 1 }
        return RoomWebCard.photos.min { (count[$0] ?? 0, RoomWebCard.photos.firstIndex(of: $0)!)
            < (count[$1] ?? 0, RoomWebCard.photos.firstIndex(of: $1)!) }!
    }

    /// Every room in `rooms` without a picture gets one. Those made before (all but `new`): one whose picture as it
    /// showed until now is nobody else's keeps it; of those that shared one, the longest used keeps it and the others
    /// are spread. Then the new ones.
    static func give(_ rooms: inout [SavedRoom], new: Set<UUID> = []) {
        var taken = rooms.compactMap { valid($0.setup?.art) }
        let without = rooms.indices.filter { valid(rooms[$0].setup?.art) == nil }
        guard !without.isEmpty else { return }
        // Longest used first: opened longest ago, then most often, then made first.
        let old = without.filter { !new.contains(rooms[$0].id) }.sorted { a, b in
            let x = since(rooms[a]), y = since(rooms[b])
            if x != y { return x < y }
            if rooms[a].openedAt.count != rooms[b].openedAt.count { return rooms[a].openedAt.count > rooms[b].openedAt.count }
            return a < b
        }
        func set(_ i: Int, _ art: String) {
            var setup = rooms[i].setup ?? RoomSetup()
            setup.art = art
            rooms[i].setup = setup
            taken.append(art)
        }
        let shown = Dictionary(uniqueKeysWithValues: old.map { ($0, RoomWebCard.photo(of: rooms[$0])) })
        var rest: [Int] = []
        // All the keepers first, so nothing spread takes a picture somebody keeps.
        for i in old {
            if let art = shown[i], !taken.contains(art) { set(i, art) } else { rest.append(i) }
        }
        for i in rest { set(i, fewest(taken)) }
        for i in without where new.contains(rooms[i].id) { set(i, fewest(taken)) }
    }

    private static func since(_ room: SavedRoom) -> Date {
        (room.openedAt + [room.lastUsed].compactMap { $0 }).min() ?? .distantFuture
    }
}
