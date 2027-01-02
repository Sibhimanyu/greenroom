//
//  RoomDisplayPlan.swift
//  Greenroom Rooms
//
//  What each real display shows in a room, kept with the display itself (day 27, displays by device). The words
//  the engine and the pages share. Foundation only, so the test target compiles it as it is.
//

import Foundation

/// What one display shows. The layout goes with the display, never with "the audience" or "me" in general.
enum DisplayShow: Codable, Hashable {
    /// `RoomAudienceLayout.word`: everyone in the room sees it.
    case audience(layout: String)
    /// Only you see it: these pieces, or the room\u{2019}s own layout of that id.
    case mine([SecondPiece], own: String?)
    /// Left alone, and not asked about again in this room.
    case nothing

    var use: ScreenUse {
        switch self {
        case .audience: return .audience
        case .mine: return .people
        case .nothing: return .nothing
        }
    }
}

/// A display this room has met. `isHere` is false while it is not plugged in.
struct DisplayKnown: Equatable, Identifiable {
    var id: String
    var name: String
    var show: DisplayShow
    var isHere = false
    /// Which screen of yours it has.
    var role: String? = nil
    var given: RoomScreenRole {
        switch show.use {
        case .audience: return .audience
        case .nothing: return .nothing
        case .people: return .mine(role ?? "")
        }
    }
}

/// The one display being asked about.
struct DisplayAsk: Equatable, Identifiable {
    var id: String
    var name: String
    /// What it showed in this room before: the card is then a confirmation. Nil: "What should this display show?"
    var last: DisplayShow?
    /// "Display 1 of 2" while several wait; nil for one.
    var at: Int?
    var of: Int?
    /// Which screen of yours `last` is.
    var role: String? = nil
    /// Every display of this asking, in order, with what those before it were given. Empty for one.
    var round: [DisplayTurn] = []
    /// The number on the display itself.
    var number: Int? = nil
}

/// One display of several asked about in a row.
struct DisplayTurn: Equatable, Identifiable {
    var id: String
    var number: Int
    var name: String
    /// What it was given. Nil: not asked yet, being asked about, or put off.
    var show: DisplayShow? = nil
    var role: RoomScreenRole? = nil
    var putOff = false
}
