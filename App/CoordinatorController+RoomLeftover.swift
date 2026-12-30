//
//  CoordinatorController+RoomLeftover.swift
//  Greenroom Rooms
//
//  The same room opened again after a crash starts what it had asked for, so the presenters, moderators and operators
//  carry on (RoomLeftovers).
//
import Foundation

extension CoordinatorController {

    func openRoomLeftover(_ roomID: String) {
        guard RoomLeftovers.shared.opening(roomID) else { return }
        Task { @MainActor [weak self] in
            // Once the room is up and the account is read; a room closed first, or another, is left alone.
            for _ in 0..<240 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.roomIsOpen, RoomLeftovers.shared.room == roomID else { return }
                guard self.roomIsLive, self.roomSignedIn, !self.roomServicesClosing else { continue }
                let had = RoomLeftovers.shared.toCarryOn
                if had.laptop { self.askForRoomLaptop() }
                if had.crew { self.askForRoomCrew() }
                return
            }
        }
    }
}
