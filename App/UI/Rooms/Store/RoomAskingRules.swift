//
//  RoomAskingRules.swift
//  Greenroom Rooms
//
//  The one question the room itself still asks by itself: "Share your screen?", as it opens. Someone at the door and
//  a new display are asked on the island (`RoomIslandRules`). Nothing lands on the count down. Foundation only.
//

import Foundation

enum RoomAsking: Equatable {
    case share

    static func front(share: Bool, countingDown: Bool) -> RoomAsking? {
        share && !countingDown ? .share : nil
    }
}

extension RoomModel {
    var asking: RoomAsking? { RoomAsking.front(share: shareAsk != nil, countingDown: countdown != nil) }
}
