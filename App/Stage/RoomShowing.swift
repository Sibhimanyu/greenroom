//
//  RoomShowing.swift
//  Greenroom Rooms
//
//  A room\u{2019}s picture before it has places (`RoomAuto` makes it, `RoomStageLook.place` places it), and which layouts
//  wait for a screen.
//
//  Pure: Foundation only; the tests compile this file as it is.
//

import Foundation

/// A room's picture, before it has places.
struct RoomShowing: Equatable {
    enum Kind: Equatable {
        /// One person fills it.
        case full
        /// An equal place each.
        case grid
        /// One large, the rest at the side.
        case large
        /// Two large side by side, the rest small underneath.
        case pair
        /// The screen, with its people at the side.
        case screen
        /// A layout of the host\u{2019}s own: each part where it was put.
        case own
    }
    var kind: Kind
    /// The large or equal places, in their order.
    var main: [UInt32] = []
    /// The small places, in their order.
    var side: [UInt32] = []
    /// How many more there are than have a place (Everyone).
    var more = 0
    /// An own layout, and who is in each of its parts by the part\u{2019}s id; a part with no entry is not there.
    var layout: RoomOwnLayout? = nil
    var placed: [String: [UInt32]] = [:]
    /// The editor\u{2019}s draft: a part that is not there shows its name.
    var editing = false

    var shown: [UInt32] { main + side }
}

extension RoomRecordingMode {
    /// A layout with a screen in it. With none coming in it waits: the pick stays, and the picture is Auto until then.
    var needsScreen: Bool {
        switch self {
        case .screenOnly, .screenAndSpeaker, .screenAndMe, .meCorner: return true
        default: return false
        }
    }
    /// The same, for a layout of the host\u{2019}s own too.
    func needsScreen(in own: RoomOwnLayout?) -> Bool {
        if case .own = self { return own?.hasScreen == true }
        return needsScreen
    }
}
