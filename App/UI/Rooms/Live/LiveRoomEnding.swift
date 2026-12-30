//
//  LiveRoomEnding.swift
//  Greenroom Rooms
//
//  What the closing still (RoomEndingStill) reads and presses of the live store.
//

import AppKit
import SwiftUI

extension LiveRoomStore {
    func makeEnding() -> RoomEndingStill {
        let made = RoomEndingStill()
        made.window = { RoomsWindows.main }
        made.onRoomPage = { [weak self] in self.map { [.room, .roomSettings].contains($0.page) } ?? false }
        made.putQuestionAway = { [weak self] in self?.putCloseQuestionAway() }
        made.turnToList = { [weak self] in self?.turnToList() }
        made.isHero = { [weak self] in self?.list.next.room.id == $0 }
        return made
    }
}
