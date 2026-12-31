//
//  RoomWindowScreens.swift
//  Greenroom Rooms
//
//  Which display a popped-out window may be on: the toolbar\u{2019}s rule (`RoomBarPlacement.display`), asked for a window.
//

import Foundation

extension RoomBarPlacement {
    /// The same rule for a popped-out window: it opens, and comes back, on `wanted` unless that display is showing the
    /// audience screen or your second display.
    static func window(wanted: UInt32, laptop: UInt32?, present: [UInt32], audience: Set<UInt32>,
                       second: UInt32?) -> UInt32 {
        let used = audience.union(second.map { [$0] } ?? [])
        guard used.contains(wanted) else { return wanted }
        return display(roomOn: wanted, laptop: laptop, used: used, present: present, people: second)
    }

    /// An open window moves only off a display that has just come into use: one you dragged there later stays.
    static func movesOff(_ on: UInt32, used: Set<UInt32>, before: Set<UInt32>) -> Bool {
        used.contains(on) && !before.contains(on)
    }
}
