//
//  CoordinatorController+RoomSpeaker.swift
//  Greenroom Rooms
//
//  The chosen speaker, put to work: the call, the guests\u{2019} voices and a presenter\u{2019}s sound. Everything that may
//  change it comes here: a pick, a device plugged in or out, the Mac\u{2019}s own output changed, the call coming up.
//

import Foundation

@MainActor
private enum RoomSpeakerState {
    static var watching = false
    /// The speaker the call was last told of; nil while it was never told one.
    static var told: String?
}

extension CoordinatorController {

    func followSpeaker() {
        if !RoomSpeakerState.watching {
            RoomSpeakerState.watching = true
            RoomSpeaker.watch { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    LiveRoomDevices.shared.forget()
                    self.followSpeaker()
                    self.objectWillChange.send()
                }
            }
        }
        let next = RoomSpeakerRules.inUse(chosen: speakerDeviceUID, present: RoomSpeaker.outputs().map(\.uid))
        if next != RoomSpeaker.inUse {
            RoomSpeaker.inUse = next
            log("Speaker: \(RoomSpeaker.outputs().first { $0.uid == next }?.name ?? "same as the Mac").")
            VoiceHub.shared.speakerChanged()
            PresenterSoundEars.restart()
        }
        tellCallTheSpeaker()
    }

    /// Also after the microphone is set, and as the call comes up: either puts the call back on the Mac\u{2019}s own.
    func tellCallTheSpeaker() {
        guard zoomChatClient.didInit else { return }
        let outputs = RoomSpeaker.outputs()
        guard case .device(let uid) = RoomSpeakerRules.call(inUse: RoomSpeaker.inUse, told: RoomSpeakerState.told,
                                                           macs: RoomSpeaker.macs()) else { return }
        if zoomChatClient.selectSpeaker(uid: uid, name: outputs.first { $0.uid == uid }?.name) {
            RoomSpeakerState.told = uid
        }
    }
}

/// Who may share in the open room\u{2019}s call, as the room keeps it; nil was never chosen, so the call keeps its own.
@MainActor enum RoomWhoMayShare {
    static var onlyYou: Bool?
}

extension CoordinatorController {

    func chooseRoomOnlyYouShare(_ on: Bool) {
        RoomWhoMayShare.onlyYou = on
        tellCallWhoShares()
    }

    func tellCallWhoShares() {
        guard roomIsCall, let onlyYou = RoomWhoMayShare.onlyYou else { return }
        let several = zoomChatClient.shareRule()?.concurrent ?? .one
        if !zoomChatClient.setShareRule(ShareRule(who: onlyYou ? .hostOnly : .everyone, concurrent: several)) {
            log("Who may share couldn\u{2019}t be set in the meeting.")
        }
    }
}
