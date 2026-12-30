//
//  LiveRoomStore+Energy.swift
//  Greenroom Rooms
//
//  Tells the energy lines (`RoomEnergyLog`) what the app is doing: after every beat of the room, and when the window
//  comes forward, goes behind or out of sight. Nothing is read while it stays the same.
//

import AppKit
import Combine

extension LiveRoomStore {
    func startEnergy() {
        visit.stalls.energy = RoomEnergyLog(read: RoomEnergyReading.sample) { CoordinatorController.sessionLog($0) }
        let names: [Notification.Name] = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                                          NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification]
        for name in names {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.noteEnergy() }.store(in: &bag)
        }
        noteEnergy()
    }

    func noteEnergy() {
        guard let energy = visit.stalls.energy else { return }
        let facts = coordinator.roomFacts
        let window = MainWindow.current
        let seen = window?.occlusionState.contains(.visible) == true && window?.isMiniaturized == false
        energy.note(RoomEnergyState(room: facts.isOpen, call: facts.isCall,
                                    sharing: coordinator.shareChannelState == .running || sharingBar.isBar,
                                    recording: facts.isRecording,
                                    window: !seen ? .hidden : NSApp.isActive ? .front : .behind))
    }
}
