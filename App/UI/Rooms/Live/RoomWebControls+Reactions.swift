//
//  RoomWebControls+Reactions.swift
//  Greenroom Rooms
//
//  Day 28: what the helpers’ pages are told of emoji, hands and the two switches. The names are in
//  `plans/rooms/briefs/day-28-reactions-types.md`.
//

import Foundation

extension RoomWebControls {
    /// Hands first, in the order they went up; the rest as they were.
    static func byHand(_ people: [RoomPerson]) -> [RoomPerson] {
        people.enumerated().sorted { ($0.element.hand ?? Int.max, $0.offset) < ($1.element.hand ?? Int.max, $1.offset) }
            .map(\.element)
    }

    static func addReactions(_ out: inout CoHostRules.WebRoom, _ m: RoomModel) {
        if !m.crowd.isEmpty { out.crowd = m.crowd.map { .init(emoji: $0.emoji, count: $0.count) } }
        if out.people?.contains(where: { $0.lowerHand == true }) == true { out.can.append("lowerHand") }
        if let on = m.audienceReactions {
            out.can.append("audienceReactions")
            out.audienceReactions = on
        }
        if let on = m.recordingReactions {
            out.can.append("recordingReactions")
            out.recordingReactions = on
        }
        if m.audienceReactions != nil || m.recordingReactions != nil {
            out.can.append("shownReactions")
            out.shownReactions = .init(list: m.shownReactions.list, everything: m.shownReactions.everything,
                                       came: m.reactionsCame.map { .init(emoji: $0.emoji, count: $0.count) })
        }
    }
}
