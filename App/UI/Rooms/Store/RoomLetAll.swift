//
//  RoomLetAll.swift
//  Greenroom Rooms
//
//  Several at the door at once: who one press lets in, and what is said.
//

import Foundation

enum RoomLetAll {
    /// Those one press can let in: guests, however they came. Someone who wants to help is let in by name, one at a
    /// time, and so is anyone turned away earlier in this room.
    static func guests(_ knocks: [RoomKnock]) -> [RoomKnock] {
        knocks.filter { !$0.id.hasPrefix("crew:") && $0.helper == nil && !$0.wasTurnedAway }
    }

    /// A guest of the call or of the room\u{2019}s link: the only ones a room ever lets in by itself.
    static func isGuest(_ knock: RoomKnock) -> Bool {
        knock.helper == nil && (knock.id.hasPrefix("zoom:") || knock.id.hasPrefix("direct:"))
    }

    /// The list to show; nil while there is nobody to let in together.
    static func list(_ knocks: [RoomKnock]) -> [RoomKnock]? {
        let all = guests(knocks)
        return all.count > 1 ? all : nil
    }

    /// At the door beside a list of guests, each to be answered by name.
    static func others(_ knocks: [RoomKnock]) -> [RoomKnock] {
        guard list(knocks) != nil else { return [] }
        let listed = Set(guests(knocks).map(\.id))
        return knocks.filter { !listed.contains($0.id) }
    }

    /// Of the names that were on the list when it was pressed, those still waiting. Nobody who knocked since.
    static func asked(_ shown: [String], of knocks: [RoomKnock]) -> [RoomKnock] {
        guests(knocks).filter { shown.contains($0.id) }
    }

    /// Up to three names are all said; beyond that the list is opened to see them.
    static func namesEveryone(_ count: Int) -> Bool { count <= 3 }

    static func words(_ names: [String]) -> String {
        guard names.count > 1 else { return "\(names.first ?? "Someone") is here" }
        let said = namesEveryone(names.count) ? names : Array(names.prefix(2)) + ["\(names.count - 2) more"]
        return said.dropLast().joined(separator: ", ") + " and \(said.last ?? "") are waiting"
    }

    /// "3 people", where the names would not fit a spoken label.
    static func count(_ names: [String]) -> String {
        namesEveryone(names.count) ? names.joined(separator: ", ") : "\(names.count) people"
    }

    static func button(_ count: Int) -> String { "Let all \(count) in" }

    static let presentersFull = "Four people are presenting already. Remove one first."

    /// Who one press could not let in; nil when everyone came.
    static func said(failed: [String]) -> String? {
        guard let last = failed.last else { return nil }
        let names = failed.count == 1 ? last : failed.dropLast().joined(separator: ", ") + " and " + last
        return "\(names) couldn\u{2019}t be let in. Try again."
    }
}
