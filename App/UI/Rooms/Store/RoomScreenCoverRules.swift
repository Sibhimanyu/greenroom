//
//  RoomScreenCoverRules.swift
//  Greenroom Rooms
//
//  The room in full screen on the display that is shared. Our windows are left out of the share, so all that is left
//  of that screen is black; a calm card goes there instead. Decided from the window and the display, never from
//  what the pixels look like. Pure.
//

import Foundation

enum RoomScreenFilled {
    static let words = "Greenroom fills this screen, so there is nothing to share here."
    static let button = "Fold"

    struct Facts: Equatable {
        /// The display shared as a whole; nil for a window, an app, the board or nothing.
        var shared: String?
        /// The room's window, and the display it is on.
        var window: String?
        var fullScreen = false
        var visible = false
        /// Its full-screen space is the one in front on that display.
        var inFront = false
        /// It takes all of the display: not one half of a split view.
        var fills = false
        /// On its way out of full screen: the screen can be seen again.
        var leaving = false
    }

    static func hides(_ f: Facts) -> Bool {
        guard let shared = f.shared, shared == f.window else { return false }
        return f.fullScreen && f.visible && f.inFront && f.fills && !f.leaving
    }
}

/// The card comes after the screen has been hidden for a moment, and goes at once.
struct RoomScreenFilledClock: Equatable {
    static let wait: TimeInterval = 0.4
    private var since: TimeInterval?

    mutating func follow(_ hides: Bool, at now: TimeInterval) -> Bool {
        guard hides else { since = nil; return false }
        let began = since ?? now
        since = began
        return now - began >= Self.wait
    }
}
