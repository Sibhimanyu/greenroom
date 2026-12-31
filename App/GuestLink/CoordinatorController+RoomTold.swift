//
//  CoordinatorController+RoomTold.swift
//  Greenroom Rooms
//
//  Day 18: what a presenter's laptop is told about the room: whether the host is recording, and whether its screen
//  is the one the room shows. The words reach its page in `caps` (`StageRoomFacts`).
//

import Combine
import Foundation

@MainActor
private enum RoomToldState {
    static var watching: [AnyCancellable] = []
}

extension CoordinatorController {

    /// Called while a room is up. The first call starts watching, so every change goes out at once.
    func tellLaptopsTheTake() {
        if RoomToldState.watching.isEmpty {
            // One turn later: `objectWillChange` speaks before the value has changed.
            let again: () -> Void = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.sayTheTake() } }
            }
            RoomToldState.watching = [objectWillChange.sink { _ in again() },
                                      PresenterRTC.shared.$onAirSlot.sink { _ in again() }]
        }
        sayTheTake()
    }

    private func sayTheTake() {
        let rtc = PresenterRTC.shared
        let sharesLaptop = roomIsOpen && shareTarget.kind == .presentation
        rtc.setRoomTake(.init(recording: roomIsOpen && isRecording, keeps: roomKeepsLastFive, shownSlot: sharesLaptop ? rtc.onAirSlot : nil,
                              separate: roomViewChoice.separate, mode: roomViewChoice.mode))
    }
}
