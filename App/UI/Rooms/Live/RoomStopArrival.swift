//
//  RoomStopArrival.swift
//  Greenroom Rooms
//
//  Stop can be pressed in the menu bar, with a key or on another page: its question is brought to where it can be
//  seen. The sharing bar draws it itself.
//

import AppKit

@MainActor enum RoomStopArrival {
    static func page(from page: RoomsPage, coordinator: CoordinatorController) -> RoomsPage {
        if !NSApp.isActive || MainWindow.current?.isVisible != true { coordinator.showRooms() }
        return [.room, .roomSettings, .folded].contains(page) ? page : .room
    }
}

extension CoordinatorController {
    /// Stop again while its question is already up, with no window to see it in.
    func bringRoomStopForward() {
        NSApp.unhide(nil)
        // The sharing bar is up and draws the question itself: the room stays off the shared screen.
        if RoomsWindows.isUp(.bar) { return }
        showRooms()
        LiveRoomStore.shared(self).actions.showRoom()
    }

    /// End meeting from a shortcut, the menu bar or a meeting\u{2019}s own bar: the room\u{2019}s End question, on the sharing
    /// bar if that is up, else in the room brought forward.
    func askToCloseRoomFromOutside() {
        NSApp.unhide(nil)
        if !RoomsWindows.isUp(.bar) { showRooms() }
        LiveRoomStore.shared(self).actions.askToClose()
    }
}
