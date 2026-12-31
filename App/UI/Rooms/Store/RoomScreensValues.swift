//
//  RoomScreensValues.swift
//  Greenroom Rooms
//
//  What the displays' state machine (`RoomScreens`) takes and keeps: a display, what it showed, the Mac's screens.
//

import Foundation

/// Which screen it is, so it is still known after another port, a restart or an adapter.
struct ScreenIdentity: Equatable, Codable {
    var uuid: String
    var name = ""
    var vendor: UInt32 = 0
    var model: UInt32 = 0
    var serial: UInt32 = 0

    func sameDevice(_ other: ScreenIdentity) -> Bool {
        vendor == other.vendor && model == other.model && serial == other.serial
    }
}

struct ScreenSeen: Equatable {
    var identity: ScreenIdentity
    /// Its left edge, to tell two of a kind apart.
    var x: Double = 0
    /// How many points it has, width by height.
    var size: Double = 0
    var id: String { identity.uuid }
}

/// `people` is private: only you see it; its name is kept for what is stored. `nothing`: left alone.
enum ScreenUse: String, Codable { case audience, people, nothing }

/// What can be on a private display, in the order that decides which gets the large place.
enum SecondPiece: String, Codable, CaseIterable {
    case everyone, speaker, recording, questions, list, chat
    /// Ticked the first time, and what an old "People and chat" reads as.
    static let first: [SecondPiece] = [.everyone, .chat]
}

/// One display this room has met, and what it showed.
struct ScreenAnswer: Equatable {
    var identity: ScreenIdentity
    var show: DisplayShow
    /// What could be chosen then: a "Nothing" from before a choice existed is asked again.
    var offered: [ScreenUse] = RoomScreens.offered
    var choices: [String] = RoomScreens.offered.map(\.rawValue)
    /// What it last held while private, kept while it is something else.
    var pieces: [SecondPiece]? = nil
    /// Which screen of yours it has (`RoomMyScreen.id`), while what it shows is yours.
    var role: String? = nil
    var use: ScreenUse { show.use }
    /// Left alone, by a choice that still stands.
    var leftAlone: Bool { show == .nothing && Set(RoomScreens.offered).isSubset(of: offered) }
    /// What a private display would start with again.
    var held: [SecondPiece]? {
        if case .mine(let now, _) = show { return now }
        return pieces
    }
}

/// What the web and Room settings read of a room\u{2019}s displays. It puts nothing on a display by itself.
struct RoomScreenUses: Codable, Equatable {
    var audience = false
    var second = false
    /// What a private display starts with.
    var pieces: [SecondPiece] = SecondPiece.first
}

struct ScreenWorld: Equatable {
    var screens: [ScreenSeen]
    /// The screen the room's window is on. It is never covered.
    var roomScreen: String
    /// Nothing but mirrored screens: there is nothing to put up.
    var mirrored = false
    /// Some screens are mirrored and are left out; the others work.
    var someMirrored = false
}

/// Day 30: a screen of yours is an ordinary window. Where one opens, and whether it is left shut.
enum RoomMineWindowRules {
    static let smallest = CGSize(width: 480, height: 320)

    /// Where it was: its place as a share of a display\u{2019}s free part (`RoomChatPlacement.saved`). Only a place: `on`,
    /// the display it was on then, is still stored for older builds and decides nothing.
    struct Kept: Equatable {
        var at: [Double]
        var full = false
        var on: String

        var stored: [String: Any] { ["at": at, "full": full, "on": on] }

        init(at: [Double], full: Bool = false, on: String) { (self.at, self.full, self.on) = (at, full, on) }
        init?(stored: Any?) {
            guard let d = stored as? [String: Any], let at = d["at"] as? [Double], at.count == 4,
                  let on = d["on"] as? String else { return nil }
            self.init(at: at, full: d["full"] as? Bool ?? false, on: on)
        }
    }

    static func key(room: UUID, role: String, display: String) -> String { "\(room.uuidString)|\(role)|\(display)" }

    /// Where it opens. `free`: each display\u{2019}s free part. Always on its own display, the one the rules give it: the
    /// first time it fills it, after that it is at the same place on it.
    static func opening(_ kept: Kept?, own: String, free: [String: CGRect]) -> CGRect? {
        guard let mine = free[own] else { return nil }
        guard let kept else { return mine }
        return RoomChatPlacement.frame(saved: kept.at, screen: mine, size: mine.size, smallest: smallest)
    }

    /// A move or a size is yours, and worth keeping, only while you are doing it. macOS moves windows as displays
    /// change. `clicked`: this window was just pressed (its green button, a tiling menu).
    static func byYou(liveResize: Bool, mouseDown: Bool, clicked: Bool = false) -> Bool {
        liveResize || mouseDown || clicked
    }

    /// Where an open window is to be put back, nil to leave it. One you dragged to another display stays for this
    /// visit; one macOS moved goes back to its own; one no display shows any of comes back either way.
    static func rescued(_ frame: CGRect, own: CGRect, screens: [CGRect], movedByYou: Bool = true) -> CGRect? {
        if !screens.contains(where: { $0.intersects(frame) }) { return own }
        if movedByYou || own.contains(CGPoint(x: frame.midX, y: frame.midY)) { return nil }
        return own
    }
}

/// The screens of yours whose windows you closed, by display. One stays shut until you open it, the room is opened
/// again, or its display is plugged in again.
struct RoomMineShut: Equatable {
    private(set) var displays: Set<String> = []

    func isShut(_ display: String) -> Bool { displays.contains(display) }
    mutating func shut(_ display: String) { displays.insert(display) }
    mutating func open(_ display: String) { displays.remove(display) }
    /// The displays plugged in now.
    mutating func plugged(_ there: (String) -> Bool) { displays = displays.filter(there) }
    mutating func roomGone() { displays = [] }

    /// For the cards, by screen of yours: false while its window is shut. Only screens up on a display are in it.
    func windows(_ known: [DisplayKnown]) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for display in known where display.isHere {
            guard case .mine(let pieces, _) = display.show, !pieces.isEmpty, let role = display.role else { continue }
            out[role] = (out[role] ?? false) || !isShut(display.id)
        }
        return out
    }
}

enum RoomMineWindowPress: Equatable { case open, show, close }

/// A private display and what is on it now.
struct RoomMineDisplay: Equatable {
    var id: String
    var pieces: [SecondPiece]
    var own: String?
}
