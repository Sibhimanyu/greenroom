//
//  RoomEndingRules.swift
//  Greenroom Rooms
//
//  A room letting go into its card (day 27): the times, the curve, which way it goes and where it lands. The still
//  and its layers are in Live/RoomEndingStill.
//

import CoreGraphics
import Foundation

enum RoomEndingRules {
    /// The room into its card, on the curve a room opens on.
    static let move = 0.45
    static let curve: (Float, Float, Float, Float) = (0.7, 0, 0.15, 1)
    /// The question fading with its shade.
    static let question = 0.18
    /// With Reduce Motion: only this.
    static let fade = 0.2
    /// With nothing on the page to go into.
    static let shrink: CGFloat = 0.96
    static let barSinks: CGFloat = 40

    enum Landing: Equatable {
        /// The picture goes here, in the window\u{2019}s own space (from the top left).
        case card(CGRect)
        case shrink
        case fade
    }

    /// The room\u{2019}s card; else the big picture when it stands for this room; else nothing to go into.
    static func landing(reduceMotion: Bool, card: CGRect?, hero: CGRect?, heroIsRoom: Bool, window: CGSize,
                        titleBar: CGFloat) -> Landing {
        if reduceMotion { return .fade }
        let page = CGRect(x: 0, y: titleBar, width: window.width, height: max(window.height - titleBar, 0))
        func seen(_ rect: CGRect?) -> CGRect? {
            guard let rect, rect.width > 1, rect.height > 1 else { return nil }
            let shown = rect.intersection(page)
            return !shown.isNull && shown.width * shown.height >= rect.width * rect.height / 2 ? rect : nil
        }
        if let found = seen(card) ?? (heroIsRoom ? seen(hero) : nil) { return .card(found) }
        return .shrink
    }

    /// A rectangle counted from the top, as layers that count from the bottom have it.
    static func flipped(_ rect: CGRect, in height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Where one room\u{2019}s ending stands.
struct RoomEnding: Equatable {
    /// `waiting`: taken as the room goes by itself, until the list is up under it.
    enum Phase: Equatable { case idle, moving, waiting }
    private(set) var phase = Phase.idle
    private(set) var room: UUID?

    var isUp: Bool { phase != .idle }

    /// Close was pressed. True when a still goes into its card: the window is on the screen and on the room\u{2019}s page,
    /// and no still is up already.
    mutating func press(_ room: UUID, seen: Bool) -> Bool {
        guard seen, phase == .idle else { return false }
        self.room = room
        phase = .moving
        return true
    }

    /// The room has gone and the list is the page. True when a waiting still is now to go into its card.
    mutating func left() -> Bool {
        guard phase == .waiting else { return false }
        phase = .moving
        return true
    }

    /// A still taken as the room goes by itself (a call ended by somebody else): it moves once the list is up.
    mutating func ending(_ room: UUID, seen: Bool) -> Bool {
        guard seen, phase == .idle else { return false }
        self.room = room
        phase = .waiting
        return true
    }

    /// Landed, or taken away: the window changed, or a room was opened again.
    mutating func over() {
        phase = .idle
        room = nil
    }
}
