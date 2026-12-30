//
//  RoomAskingRules.swift
//  Greenroom Rooms
//
//  The questions that come by themselves, one at a time, in the order they matter: someone at the door, then "Share
//  your screen?", then a new screen. Nothing lands on the count down. The room's window, the folded bar, Room
//  settings and the other pages ask here; none has a condition of its own. Foundation only.
//

import Foundation

enum RoomAsking: Equatable {
    case door, share, screen

    static func front(door: Bool, share: Bool, screen: Bool, countingDown: Bool) -> RoomAsking? {
        if countingDown { return nil }
        if door { return .door }
        if share { return .share }
        return screen ? .screen : nil
    }
}

extension RoomModel {
    /// In the room, a door whose card was closed (here or over the recording's layout) asks again only for someone new.
    private var doorAsksInTheRoom: Bool {
        guard hasSomeoneAtTheDoor, !knocks.allSatisfy({ doorSeen.contains($0.id) }) else { return false }
        return !(recordingLayoutPanel.map { panel in
            !panel.isOut && knocks.allSatisfy { panel.seenAtDoor.contains($0.id) }
        } ?? false)
    }

    /// The one question that may be up on `page`. Off the room's own pages the door's small card cannot be closed.
    func asking(on page: RoomsPage) -> RoomAsking? {
        RoomAsking.front(door: [.room, .roomSettings].contains(page) ? doorAsksInTheRoom : hasSomeoneAtTheDoor,
                         share: shareAsk != nil,
                         screen: audience.map { $0.ask != nil || $0.saysMirrored } ?? false,
                         countingDown: countdown != nil)
    }

    var asking: RoomAsking? { asking(on: .room) }

    /// The display\u{2019}s question.
    func showsScreenQuestion(on page: RoomsPage) -> Bool { asking(on: page) == .screen }
}

extension RoomBarCard {
    /// The folded bar's card for the question whose turn it is. Mirrored screens have no card on the bar.
    static func question(_ m: RoomModel) -> RoomBarCard? {
        switch m.asking(on: .folded) {
        case .door: return RoomLetAll.list(m.knocks).map(RoomBarCard.doors) ?? m.knocks.first.map(RoomBarCard.door)
        case .share: return m.shareAsk.map(RoomBarCard.shareAsk)
        case .screen: return m.audience?.ask.map(RoomBarCard.screen)
        case nil: return nil
        }
    }
}
