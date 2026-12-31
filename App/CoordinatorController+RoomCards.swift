//
//  CoordinatorController+RoomCards.swift
//  Greenroom Rooms
//
//  A room\u{2019}s cards on what a call is sent beside the program\u{2019}s own pictures: the share, and the camera picture that
//  stands in for the room\u{2019}s. The program lays its own (`ProgramCompositor.cards`). Everything is off without
//  `roomIsOpen`, so the everyday app draws as before.
//
import Foundation

extension CoordinatorController {

    /// Called whenever the program's inputs are read again.
    func syncRoomCards() {
        PresentationFeed.shared.setRoomOwnsCards(roomIsOpen)
        let cards = RoomPlateCards(
            sequence: { RoomOverlay.pictures.sequence(at: ProcessInfo.processInfo.systemUptime) },
            over: { RoomOverlay.pictures.over($0, at: ProcessInfo.processInfo.systemUptime) ?? $0 })
        sharePlateCompositor?.cardDrawing = roomIsOpen && roomIsCall ? cards : nil
        // The second camera kept from the call: the cards go on the camera picture instead of the room\u{2019}s.
        cameraOnlyCompositor?.cardDrawing = roomKeepsSecondFromCall && sendsScene(keepsSecondOut: false) ? cards : nil
    }

    /// Whether the guests' video carries the picture with a card instead of the plain camera.
    var roomSendsSceneToGuests: Bool { sendsScene(keepsSecondOut: roomKeepsSecondFromCall) }

    private func sendsScene(keepsSecondOut: Bool) -> Bool {
        guard roomIsOpen else { return false }
        return RoomSessionRules.sendsSceneToGuests(
            roomIsOpen: roomIsOpen, roomIsCall: roomIsCall,
            cardUp: QuestionsService.shared.sessionStarted
                && (QuestionsService.shared.shown != nil || QuestionsService.shared.showJoinCard),
            sharesNothing: shareTarget.sharesNothing,
            keepsSecondOut: keepsSecondOut)
    }
}
