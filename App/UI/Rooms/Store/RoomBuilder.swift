//
//  RoomBuilder.swift
//  Greenroom Rooms
//
//  "Describe it": what the page is for, a new room or one you have, and what a room not made yet may be given.
//

import Foundation

extension RoomChangeFacts {
    /// For a room not made yet: strict, so what can\u{2019}t be had is not set.
    static func forBuilder() -> RoomChangeFacts {
        var facts = RoomChangeFacts()
        facts.strict = true
        return facts
    }
}

enum RoomBuilderTarget: Equatable {
    case new
    case room(UUID)
}
