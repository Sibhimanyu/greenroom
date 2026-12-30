//
//  RoomScreensRules+Roles.swift
//  Greenroom Rooms
//
//  Which screen of yours each display has. The layout is the screen's: a display is only given it, and several
//  displays may have the same one, each with a window of its own.
//

import Foundation

extension RoomScreens {
    /// The screens of yours that other displays show now: a layout chosen for a new one does not change theirs.
    func busy(except id: String) -> Set<String> {
        Set(shownRole.filter { $0.key != id }.values)
    }

    /// `uses` and `own` are the first screen\u{2019}s, for what reads only those.
    mutating func sync() {
        own = roles[0].own
        if uses != nil { uses?.pieces = roles[0].pieces }
    }

    /// Every display shows its screen as it is now.
    mutating func follow() {
        RoomScreenRoles.settle(&answers, with: roles)
        for (id, role) in shownRole {
            if let screen = roles.first(where: { $0.id == role }) { shown[id] = screen.show }
            else { (shown[id], shownRole[id]) = (nil, nil) }
        }
        for (id, away) in gone {
            guard let role = away.role else { continue }
            if let screen = roles.first(where: { $0.id == role }) { gone[id]?.show = screen.show }
            else { gone[id]?.show = nil; gone[id]?.role = nil }
        }
    }

    mutating func take(screens list: [RoomMyScreen]) {
        guard !list.isEmpty else { return }
        roles = list
        follow()
    }

    /// A press that names a layout: the display\u{2019}s screen gets it, or the display gets the screen that has it.
    mutating func choose(_ id: String, _ show: DisplayShow, _ log: inout [String]) {
        let here = screens.first { $0.id == id }
        guard let identity = here?.identity ?? answers.first(where: { $0.identity.uuid == id })?.identity else {
            log.append("ignored an answer: that display is gone")
            return
        }
        guard case .mine(let pieces, let layoutID) = show else { return place(id, identity, show, role: nil, &log) }
        let (role, changes) = pick(id, identity, pieces, layoutID)
        if changes {
            if let at = roles.firstIndex(where: { $0.id == role }) { (roles[at].pieces, roles[at].own) = (pieces, layoutID) }
            else { roles.append(RoomMyScreen(id: role, pieces: pieces, own: layoutID)) }
            follow()
        }
        give(id, .mine(role), &log)
    }

    /// Which screen a layout chosen for this display means, and whether that screen takes it on.
    private func pick(_ id: String, _ identity: ScreenIdentity, _ pieces: [SecondPiece],
                      _ layoutID: String?) -> (role: String, changes: Bool) {
        let mine = shownRole[id] ?? match(identity).flatMap { $0.use == .people ? $0.role : nil }
        if let mine, roles.contains(where: { $0.id == mine }) { return (mine, true) }
        let busy = busy(except: id), had = Set(answers.compactMap(\.role))
        if let found = roles.first(where: { RoomScreenRoles.same($0, pieces, layoutID) && !busy.contains($0.id) }) {
            return (found.id, false)
        }
        // A layout made before any display was there goes to the first one given that screen.
        if layoutID == nil, let found = roles.first(where: {
            Set($0.pieces) == Set(pieces) && !busy.contains($0.id) && !had.contains($0.id)
        }) { return (found.id, false) }
        if let free = roles.first(where: { !had.contains($0.id) && !busy.contains($0.id) }) { return (free.id, true) }
        if let next = RoomScreenRoles.nextID(roles) { return (next, true) }
        return ((roles.first { !busy.contains($0.id) } ?? roles[0]).id, true)
    }

    /// A press: this display is this screen.
    mutating func give(_ id: String, _ role: RoomScreenRole, _ log: inout [String]) {
        let here = screens.first { $0.id == id }
        guard let identity = here?.identity ?? answers.first(where: { $0.identity.uuid == id })?.identity else {
            log.append("ignored an answer: that display is gone")
            return
        }
        switch role {
        case .audience: place(id, identity, .audience(layout: layout), role: nil, &log)
        case .nothing: place(id, identity, .nothing, role: nil, &log)
        case .mine(let word):
            if !roles.contains(where: { $0.id == word }) {
                guard word == RoomScreenRoles.nextID(roles) else { return }
                roles.append(RoomMyScreen(id: word))
            }
            guard let screen = roles.first(where: { $0.id == word }) else { return }
            place(id, identity, screen.show, role: word, &log)
        }
    }

    private mutating func place(_ id: String, _ identity: ScreenIdentity, _ show: DisplayShow, role: String?,
                                _ log: inout [String]) {
        remember(identity, show, role: role)
        guard screens.contains(where: { $0.id == id }) else {
            // Changed while away: it is asked about when it is back, not put up.
            gone[id] = nil
            log.append("changed a display that is not here")
            return
        }
        put(id, show)
        shownRole[id] = show.use == .people ? role : nil
        log.append("\(label(id)) shows \(show.use.rawValue)")
    }
}
