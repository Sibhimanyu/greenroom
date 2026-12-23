//
//  PickedPeopleRules.swift
//  Greenroom
//
//  Who is spotlighted or pinned (pure). Zoom's lists of them are untyped arrays, and reading one strictly as numbers gave
//  "nobody" while someone was: the menu then only ever offered "Spotlight", never "Remove spotlight". So a list is read
//  whatever it holds, and what this Mac itself asked for is remembered until it is taken off.
//

import Foundation

struct PickedPeople: Equatable {
    /// Asked for from this Mac and accepted by Zoom.
    private(set) var asked: Set<UInt32> = []

    mutating func accepted(_ on: Bool, _ id: UInt32) { if on { asked.insert(id) } else { asked.remove(id) } }
    mutating func left(_ ids: [UInt32]) { asked.subtract(ids) }
    /// Ids are used again in the next meeting.
    mutating func reset() { asked = [] }

    /// `list`: what Zoom's list holds. `stillPicked`: Zoom's answer about one person this Mac asked for and the list does not
    /// name (someone else may have taken them off).
    mutating func current(list: Set<UInt32>, stillPicked: (UInt32) -> Bool) -> Set<UInt32> {
        asked = asked.filter { list.contains($0) || stillPicked($0) }
        return list.union(asked)
    }

    /// An id as a number or as text; `other` reads anything else (Zoom's person object).
    static func ids(_ list: [Any]?, other: (Any) -> UInt32? = { _ in nil }) -> Set<UInt32> {
        Set((list ?? []).compactMap { value in
            if let n = value as? NSNumber { return n.uint32Value }
            if let s = value as? String { return UInt32(s) }
            return other(value)
        })
    }
}
