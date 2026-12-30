//
//  RoomPlugRule.swift
//  Greenroom Rooms
//
//  What a room keeps of its displays, and what the displays are opened with. Pure.
//

import Foundation

extension ScreenIdentity {
    /// The name is only for reading.
    var displayName: String { name.isEmpty ? "A display" : name }
}

extension RoomSetup {
    /// The displays this room remembers, for Room settings over the list.
    var displaysKnown: [DisplayKnown] {
        screens.filter { $0.show != .nothing || $0.leftAlone }.map { DisplayKnown(id: $0.identity.uuid, name: $0.identity.displayName, show: $0.show, role: $0.role) }
    }

    /// What the screens are opened with.
    var opening: RoomScreens.Event {
        .open(screens, uses: uses, layout: audience.layout.word, own: mineLayout, screens: myScreens)
    }

    /// Room settings over the list: a display is given a screen. Nothing is on a screen.
    mutating func give(display id: String, _ role: RoomScreenRole) {
        var rules = RoomScreens()
        rules.handle(opening)
        rules.handle(.give(id, role))
        took(rules)
    }

    /// Room settings over the list: a display is given something else, or forgotten (nil). Nothing is on a screen.
    mutating func set(display id: String, _ show: DisplayShow?) {
        var rules = RoomScreens()
        rules.handle(opening)
        rules.handle(show.map { .show(id, $0) } ?? .forget(id))
        took(rules)
        // One picture for the audience, whichever display it was chosen for.
        guard case .audience(let word) = show, let layout = RoomAudienceLayout(word: word) else { return }
        audience.layout = layout
        for i in screens.indices where screens[i].use == .audience { screens[i].show = .audience(layout: word) }
    }

    /// What the screens came to hold in a visit.
    mutating func took(_ now: RoomScreens) {
        screens = now.answers
        uses = now.uses
        myScreens = now.roles
    }

    /// A layout picked for the recording. One person is for this visit only.
    mutating func chose(_ layout: RoomRecordingMode) {
        separateRecording = true
        if case .person = layout { return }
        recordingLayout = layout
    }
}
