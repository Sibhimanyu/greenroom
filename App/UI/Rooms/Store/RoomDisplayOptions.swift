//
//  RoomDisplayOptions.swift
//  Greenroom Rooms
//
//  What one display can be: the room's screens, each a tile with its own layout drawn small, and Nothing. A display
//  is given a screen; its layout is changed on the screen itself (Edit layout). Pure.
//

import Foundation

struct RoomDisplayOption: Equatable, Identifiable {
    var title: String
    /// What a press gives the display.
    var role: RoomScreenRole
    /// What that screen shows.
    var show: DisplayShow
    var isNew = false
    var chosen = false
    var id: String { isNew ? "new" : role.word }
}

enum RoomDisplayOptions {
    static func screen(_ role: RoomScreenRole, _ setup: RoomSetup) -> RoomDisplayOption {
        let mine = setup.myScreens
        let show: DisplayShow
        switch role {
        case .audience: show = .audience(layout: setup.audience.layout.word)
        case .nothing: show = .nothing
        case .mine(let id): show = mine.first { $0.id == id }?.show ?? .mine(SecondPiece.first, own: nil)
        }
        return RoomDisplayOption(title: RoomScreenRoles.title(role, in: mine), role: role, show: show)
    }

    /// The Audience screen, yours, "New screen for me" while there is only the first of yours, and Nothing.
    static func screens(_ setup: RoomSetup, current: RoomScreenRole? = nil) -> [RoomDisplayOption] {
        let mine = setup.myScreens
        var out = ([.audience] + mine.map { .mine($0.id) }).map { screen($0, setup) }
        if mine.count == 1, let next = RoomScreenRoles.nextID(mine) {
            var made = screen(.mine(next), setup)
            (made.title, made.isNew) = (RoomScreenRoles.newTitle, true)
            out.append(made)
        }
        out.append(screen(.nothing, setup))
        return out.map { option in
            var option = option
            option.chosen = option.role == current
            return option
        }
    }
}
