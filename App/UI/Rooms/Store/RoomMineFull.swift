//
//  RoomMineFull.swift
//  Greenroom Rooms
//
//  A screen of yours that was left in full screen: asked back only once the displays are still, looked at after, and
//  never left half way. Pure.
//

import Foundation

enum RoomMineFull {
    /// How long the displays are still before it is asked.
    static let still: TimeInterval = 2
    /// How long after an ask it is looked at.
    static let check: TimeInterval = 2

    enum Step: Equatable {
        /// Nothing more: it is in full screen, or an ordinary window that is left one.
        case leave
        case ask
        /// Still on its way: looked at once more.
        case wait
        /// Half way: back to the ordinary window.
        case putBack
    }

    /// `full`: macOS says it is in full screen. `entered`: and that it got there. `home`: it is where the ordinary
    /// window was. `asks`: how often it has been asked, `waits`: how often it was waited for since.
    static func after(full: Bool, entered: Bool, home: Bool, asks: Int, waits: Int) -> Step {
        if full && entered { return .leave }
        if full { return waits < 2 ? .wait : .putBack }
        if home { return asks < 2 ? .ask : .leave }
        return .putBack
    }
}
