//
//  RoomScreenPlan.swift
//  Greenroom Rooms
//
//  The one answer to "what is on each display": made from the rules' state and one read of the Mac's displays.
//  `RoomAudienceScreens` applies it and keeps the last one; every repair asks that one. Nothing else decides which
//  display a window is on. Foundation only, so the test target compiles it as it is.
//

import Foundation

/// The Mac's displays and where the room itself is.
struct RoomDesk: Equatable {
    var screens: [ScreenSeen] = []
    /// The displays the room's window and its folded bar are on.
    var window: String?
    var bar: String?
    var builtIn: String?
    var mirrored: Set<String> = []
    /// Which set each is in; a mirrored display not told of here is left out.
    var mirrors: [ScreenMirror] = []
    /// Each display\u{2019}s whole frame.
    var frames: [String: CGRect] = [:]
    /// The room\u{2019}s window has been put in front of a picture.
    var roomRaised = false
}

struct RoomScreenPlan: Equatable {
    enum Shows: Equatable {
        case nothing
        /// `first`: the Projector draws here; the others copy it.
        case audience(first: Bool, layout: String)
        case mine(RoomMineDisplay)
    }

    struct Display: Equatable {
        var id: String
        var shows: Shows
        var frame: CGRect
        /// The audience\u{2019}s window steps down, under the room\u{2019}s.
        var steppedDown = false
    }

    /// Every display of the read, in its order.
    var displays: [Display] = []
    /// The room\u{2019}s window is in front of a picture, with no display free.
    var roomInFront = false
    /// The picture a window must have been made for before it is seen (`RoomRevealGate`).
    var revision = 0

    var projector: String? {
        displays.first { if case .audience(true, _) = $0.shows { return true } else { return false } }?.id
    }
    var copies: [String] {
        displays.compactMap { if case .audience(false, _) = $0.shows { return $0.id } else { return nil } }
    }
    var mine: [RoomMineDisplay] {
        displays.compactMap { if case .mine(let display) = $0.shows { return display } else { return nil } }
    }
    func shows(_ id: String) -> Shows { displays.first { $0.id == id }?.shows ?? .nothing }

    /// `heldByLaptop`: a presenter\u{2019}s laptop draws the audience screen, so this Mac opens no window for it.
    /// A display the rules name that the read does not have gets nothing.
    static func make(_ rules: RoomScreens, heldByLaptop: Bool, desk: RoomDesk, revision: Int) -> RoomScreenPlan {
        let present = desk.screens.map(\.id)
        let audience = heldByLaptop ? [] : rules.audienceOn.filter(present.contains)
        // The first of the rules\u{2019} own order: a primary only just pulled leaves the next one to draw.
        let first = audience.first
        let mine = Dictionary(rules.mine.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var plan = RoomScreenPlan(roomInFront: desk.roomRaised, revision: revision)
        plan.displays = present.map { id in
            var shows = Shows.nothing
            if audience.contains(id) { shows = .audience(first: id == first, layout: rules.layout) }
            else if let display = mine[id] { shows = .mine(display) }
            return Display(id: id, shows: shows, frame: desk.frames[id] ?? .zero,
                           steppedDown: desk.roomRaised && audience.contains(id))
        }
        return plan
    }
}

/// When an audience window that has just been made comes into sight.
struct RoomRevealGate: Equatable {
    /// It waits this long for its picture, then shows the page\u{2019}s plain ground.
    static let wait: TimeInterval = 0.5
    var needed: Int
    var since: TimeInterval
    /// The display held a window of ours a moment ago: plain ground at once, never the desktop.
    var groundAtOnce = false

    enum Seen: Equatable { case hidden, ground, picture }

    /// `drawn`: the revision the newest finished picture was made for.
    func seen(drawn: Int?, now: TimeInterval) -> Seen {
        if let drawn, drawn >= needed { return .picture }
        return groundAtOnce || now - since >= Self.wait ? .ground : .hidden
    }
}
