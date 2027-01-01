//
//  CoordinatorController+RoomSharedSound.swift
//  Greenroom Rooms
//
//  The engine's side of `SharedSoundReport`: asked twice a second while a room is open, it logs what the shared
//  screen's sound did, and when sound is captured and none of it reaches the call it makes the way again.
//

import Foundation

extension CoordinatorController {

    func followRoomSharedSound(onAudio: Bool, now: Date) {
        guard RoomsSurface.isOn else { return }
        let client = zoomChatClient
        var facts = SharedSoundReport.Facts()
        facts.sharing = roomIsOpen && OwnSharedSoundRules.wantsCapture(for: shareTarget.kind.soundKind)
        facts.voiceHeld = client.ownSound.voiceHeld
        if facts.sharing, onAudio {
            var running = false
            if case .running = shareChannelState { running = true }
            facts.expected = ShareDeliveryRules.soundDestination(shareDeliveryState, shareChannelRunning: running) == .microphone
                && !client.iAmMuted
            facts.originalSound = client.originalSoundOn
        }
        let answer = roomSoundReport.look(client.ownSound.meter.take(), facts, now: now.timeIntervalSinceReferenceDate)
        if let line = answer.line { log(line) }
        guard answer.retry else { return }
        log("Shared sound: captured for \(Int(SharedSoundReport.stuckAfter)) s and none of it reached the call. "
            + "Making its way again (\(roomSoundReport.faults) of \(SharedSoundReport.limit)).")
        refreshSoundRoutes()
        // The call keeps our microphone, so a muted room is never heard: only our reading of it is made again.
        if client.sharedSoundMicActive {
            client.rereadSharedSoundMicrophone(micUID: micDeviceUID)
        } else {
            syncSharedSound(shareDeliveryState)
        }
    }
}
