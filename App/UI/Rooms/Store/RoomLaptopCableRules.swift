//
//  RoomLaptopCableRules.swift
//  Greenroom Rooms
//
//  Where the audience screen is plugged in: into this Mac, or into the laptop of somebody presenting
//  (plans/rooms/briefs/day-13-screen-on-their-laptop.md, Part M). Make before break: this Mac's picture stays until
//  their page says it is up, and nothing ever switches back by itself. Foundation only, so the test target compiles it.
//

import Foundation

/// What Displays draws on the laptops\u{2019} cards.
struct RoomLaptopPanel: Equatable {
    struct Row: Equatable, Identifiable {
        /// nil: My Mac.
        var slot: Int?
        var title: String
        var detail: String
        var selected = false
        /// Their browser can't drive a second screen: chosen, it is waited for until they open another.
        var needsChrome = false
        /// Reloading, or its connection dropped: `detail` says so, chosen or not.
        var reconnecting = false
        var hidden = false
        /// One click on that laptop is waited for: `detail` says so.
        var click = false
        var id: Int { slot ?? -1 }
    }
    var rows: [Row] = []
    /// Chosen and not up yet: who is waited for, to remind.
    var waiting: String?
    /// Up on their laptop: whose.
    var live: String?
    /// It came off their laptop: said until something is chosen.
    var lost: String?
    /// Whose it came off.
    var lostName: String?
    /// The one chosen is coming back.
    var reconnecting: String?

    /// It is chosen for a laptop, up on one, or has just come off one: the title bar's pill shows.
    var holdsScreen: Bool { waiting != nil || live != nil || lost != nil || reconnecting != nil }
}

/// The words asked and labelled in the views.
enum RoomLaptopWords {
    static func laptop(_ name: String) -> String { "\(name)\u{2019}s laptop" }
    static func sharing(_ name: String) -> String { "\(name) is sharing. Show it?" }
    static func questionWords(_ name: String) -> String {
        "\(laptop(name)) has a second display. Show the audience screen on it?"
    }
    static let yesWords = "Show it there"
    static let myMac = "My Mac"
    static let reconnecting = "Reconnecting\u{2026}"
    static let notConnected = "Not connected."
    static let screenHidden = "Presenter, screen hidden"
    static func needsClick(_ name: String) -> String { "Needs one click on \(laptop(name))" }
    /// On their card, when the audience screen is off a laptop that is here. Only what is known.
    static func card(_ name: String, why: StageBigReport.Why?) -> String {
        switch why {
        case .unplugged: return "The display was unplugged from \(laptop(name))."
        case .stopped: return "\(name) stopped showing it."
        case nil: return "Not on the audience screen"
        }
    }
    /// Said over the room, once.
    static func off(_ name: String, why: StageBigReport.Why?, gone: Bool) -> String {
        if gone { return "\(laptop(name)) is not connected." }
        return why == nil ? "The audience screen is not on \(laptop(name))." : card(name, why: why)
    }
}
