//
//  RoomWindowState.swift
//  Greenroom Rooms
//
//  A window's copy of the room, beside the main one: it draws again only for a changed room.
//

import Foundation

@MainActor class RoomWindowState: ObservableObject {
    @Published private(set) var model: RoomModel?
    var actions = RoomActions()

    func show(_ next: RoomModel) {
        if model != next { model = next }
    }

    func clear() { model = nil }
}
