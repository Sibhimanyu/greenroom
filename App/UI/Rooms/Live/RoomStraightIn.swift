//
//  RoomStraightIn.swift
//  Greenroom Rooms
//
//  "Let people in automatically": who at the door comes in by themselves, and who is still asked about. Only guests of
//  the call and of the room\u{2019}s link; never somebody removed, turned away or put back in the waiting room in this
//  meeting, and never a presenter, a helper or a phone. Pure: Foundation only.
//

import Foundation

struct RoomStraightIn: Equatable {
    struct Person: Equatable {
        var id: UInt32
        var name: String
    }

    /// Asked for and still at the door this long: the call did not take it, and the host is asked.
    static let patience: TimeInterval = 5
    /// Gone from the call and at its door within this: put back there, not somebody coming again.
    static let moved: TimeInterval = 2
    /// Arrivals this close together are said on one line.
    static let together: TimeInterval = 4
    static let refusedDetail = "The call wouldn\u{2019}t let them in"

    private var here: [UInt32: String] = [:]
    private var beenIn: Set<UInt32> = []
    private var left: [String: Date] = [:]
    /// Put back in the waiting room, by knock and by name.
    private(set) var putBack: Set<String> = []
    private var putBackNames: Set<String> = []
    private(set) var asked: [String: (name: String, at: Date, turn: Int)] = [:]
    private var turns = 0
    private var refused: Set<String> = []
    private var recent: [(name: String, at: Date)] = []

    static func == (a: RoomStraightIn, b: RoomStraightIn) -> Bool {
        a.here == b.here && a.beenIn == b.beenIn && a.putBack == b.putBack && a.refused == b.refused
            && a.asked.keys.sorted() == b.asked.keys.sorted()
    }

    /// Those who came in by themselves through the call, as they are seen there. Read on every beat, whether or not
    /// the setting is on: somebody put back is known when it is turned on later. `inCall` nil: there is no call, and
    /// its numbers mean nothing in the next one.
    mutating func follow(inCall: [Person]?, waiting: [Person], now: Date) -> [String] {
        guard let inCall else {
            (here, beenIn, left) = ([:], [], [:])
            asked = asked.filter { !$0.key.hasPrefix("zoom:") }
            return []
        }
        let ids = Set(inCall.map(\.id))
        // A whole list that empties is the call reconnecting, not everybody being moved.
        if !inCall.isEmpty || here.count == 1 {
            for (id, name) in here where !ids.contains(id) { left[RoomDoor.same(name)] = now }
        }
        here = Dictionary(inCall.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        beenIn.formUnion(ids)
        left = left.filter { now.timeIntervalSince($0.value) <= Self.moved }
        for person in waiting where beenIn.contains(person.id) && !ids.contains(person.id)
            || left[RoomDoor.same(person.name)] != nil {
            putBack.insert("zoom:\(person.id)")
            putBackNames.insert(RoomDoor.same(person.name))
        }
        var arrived: [(name: String, turn: Int)] = []
        for (knock, one) in asked where knock.hasPrefix("zoom:") {
            guard let id = UInt32(knock.dropFirst("zoom:".count)), ids.contains(id) else { continue }
            arrived.append((one.name, one.turn))
            asked[knock] = nil
        }
        return arrived.sorted { $0.turn < $1.turn }.map(\.name)
    }

    /// The host let them in by hand: what was held against them is over.
    mutating func welcomed(_ knock: String, _ name: String) {
        putBack.remove(knock)
        putBackNames.remove(RoomDoor.same(name))
        refused.remove(knock)
    }

    private func held(_ knock: RoomKnock, _ door: RoomDoor) -> Bool {
        !RoomLetAll.isGuest(knock) || door.wasTurnedAway(knock.name) || putBack.contains(knock.id)
            || putBackNames.contains(RoomDoor.same(knock.name))
    }

    /// The setting is off, or nobody may be let in just now: what was asked for is forgotten.
    mutating func rest() {
        asked = [:]
        refused = []
    }

    /// Takes out of the door those who come in by themselves, and says which of them are to be asked for now, in the
    /// order they are listed. Those the call would not let in stay, with why, and are named in `failed` once.
    mutating func sort(_ knocks: inout [RoomKnock], _ waiting: inout [RoomKnock], door: RoomDoor,
                       now: Date) -> (ask: [RoomKnock], failed: [String]) {
        var ask: [RoomKnock] = []
        var failed: [String] = []
        let there = Set((knocks + waiting).map(\.id))
        refused.formIntersection(there)
        asked = asked.filter { there.contains($0.key) || now.timeIntervalSince($0.value.at) <= Self.patience * 2 }
        func stays(_ knock: inout RoomKnock) -> Bool {
            if held(knock, door) { return true }
            if !refused.contains(knock.id) {
                guard let one = asked[knock.id] else {
                    turns += 1
                    asked[knock.id] = (knock.name, now, turns)
                    ask.append(knock)
                    return false
                }
                if now.timeIntervalSince(one.at) <= Self.patience { return false }
                asked[knock.id] = nil
                refused.insert(knock.id)
                failed.append(knock.name)
            }
            knock.detail = Self.refusedDetail
            return true
        }
        func kept(_ list: [RoomKnock]) -> [RoomKnock] {
            list.compactMap { knock in
                var knock = knock
                return stays(&knock) ? knock : nil
            }
        }
        knocks = kept(knocks)
        waiting = kept(waiting)
        return (ask, failed)
    }

    /// The call refused the asking itself.
    mutating func wasRefused(_ knock: String) {
        asked[knock] = nil
        refused.insert(knock)
    }

    /// One line for those who have just arrived, with those of the last moments.
    mutating func line(_ names: [String], now: Date) -> String? {
        guard !names.isEmpty else { return nil }
        recent = recent.filter { now.timeIntervalSince($0.at) <= Self.together } + names.map { ($0, now) }
        return Self.joined(recent.map(\.name))
    }

    static func joined(_ names: [String]) -> String {
        let said = names.count > 3 ? Array(names.prefix(2)) + ["\(names.count - 2) more"] : names
        guard said.count > 1 else { return "\(said.first ?? "Someone") joined" }
        return said.dropLast().joined(separator: ", ") + " and \(said.last ?? "") joined"
    }
}
