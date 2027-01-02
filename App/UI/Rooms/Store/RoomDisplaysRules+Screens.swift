//
//  RoomDisplaysRules+Screens.swift
//  Greenroom Rooms
//
//  A screen of the room as the panel and Room settings say it: its name, where else it shows, and what Edit layout
//  opens. Pure.
//

import Foundation

extension RoomDisplaysRules {
    static let screensHeading = "Screens"
    static let displaysHeading = "Displays"
    static let addScreen = "Add a screen"
    static let rename = "Rename"
    static let remove = "Remove"
    static let closed = "Closed"
    static let openWindow = "Open window"
    static let showWindow = "Show window"
    static let closeWindow = "Close window"

    /// What is said under a display\u{2019}s name. `role` nil: none chosen yet.
    static func screenTitle(_ show: DisplayShow?, _ role: RoomScreenRole?, in screens: [RoomMyScreen]) -> String {
        guard let show, let role, role != .mine("") else { return notChosen }
        return show == .nothing ? leftAlone : RoomScreenRoles.title(role, in: screens)
    }

    /// "Show My screen again?"
    static func again(_ role: RoomScreenRole, in screens: [RoomMyScreen]) -> String {
        "Show \(role == .audience ? "the " : "")\(RoomScreenRoles.title(role, in: screens)) again?"
    }

    /// Where a screen shows, for Room settings\u{2019} Screens and before removing one.
    static func shownOn(_ role: RoomScreenRole, known: [DisplayKnown]) -> String? {
        let names = numbered(known.map(\.name))
        let same = known.indices.filter { known[$0].given == role }.map { names[$0] }
        return same.isEmpty ? nil : "On \(listed(same))."
    }

    /// An open card says one sentence of who sees it.
    static let audienceShort = "Everyone sees this."
    static let privateShort = "Only you see this."

    /// Under a closed card\u{2019}s layout: the display it is on, or how many, or that none is. `knowsPlugged`: false for a
    /// room that is not open, which says where it was. `window`: your screen as a window on this Mac, open or closed;
    /// then nothing is said here.
    static func whereShown(_ role: RoomScreenRole, known: [DisplayKnown], knowsPlugged: Bool,
                           window: Bool? = nil) -> String? {
        let names = numbered(known.map(\.name))
        let on = known.indices.filter { known[$0].given == role && (known[$0].isHere || !knowsPlugged) }.map { names[$0] }
        if on.count > 1 { return "On \(on.count) displays" }
        if let one = on.first { return "On \(one)" }
        return knowsPlugged && window == nil ? notHere : nil
    }

    private static func listed(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        let first = names.dropLast().joined(separator: ", ")
        return first.isEmpty ? last : "\(first) and \(last)"
    }

    /// What a request is made with, besides the screen itself.
    struct EditFacts {
        var room: UUID
        var setup: RoomSetup
        var fromSettings = false
        var secondCamera = false
        var pictures: [RoomPictureItem] = []
    }

    /// The editor for one screen\u{2019}s layout. `display` and `shape`: the display it was asked from, if any. Nil:
    /// Nothing has no layout.
    static func request(_ role: RoomScreenRole, display: String? = nil, shape: CGFloat? = nil,
                        _ facts: EditFacts) -> RoomLayoutEditRequest? {
        let setup = facts.setup
        var request: RoomLayoutEditRequest
        switch role {
        case .nothing: return nil
        case .audience:
            let ask: RoomLayoutAsk
            switch setup.audience.layout {
            case .own(let id) where setup.ownLayouts.contains(where: { $0.id == id }):
                ask = .edit(setup.ownLayouts.first { $0.id == id }!)
            case .parts(let parts) where !parts.isEmpty: ask = .audience(parts)
            default: ask = .audience(RoomSetupRules.wanted(setup))
            }
            request = .make(ask, room: facts.room, own: setup.ownLayouts, screen: true, others: 1,
                            place: .audience, fromSettings: facts.fromSettings, secondCamera: facts.secondCamera,
                            pictures: facts.pictures,
                            picture: RoomPictureRules.forScreen(setup, facts.pictures), shape: shape ?? 16.0 / 9)
        case .mine(let id):
            guard let screen = setup.myScreens.first(where: { $0.id == id }) else { return nil }
            request = RoomMineLayouts.request(setup.ownLayouts.first { $0.id == screen.own }, room: facts.room,
                                              setup: setup, fromSettings: facts.fromSettings, pieces: screen.pieces,
                                              shape: shape ?? 16.0 / 9)
            request.screen = id
        }
        request.display = display ?? RoomScreenRoles.title(role, in: setup.myScreens)
        return request
    }
}
