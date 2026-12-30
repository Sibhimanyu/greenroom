//
//  LiveRoomStore+CallEnd.swift
//  Greenroom Rooms
//
//  The live side of `RoomCallEndRules`: the warning\u{2019}s presses, and who can see your screen just now. App only.
//

import Foundation

extension LiveRoomStore {

    func wireCallEnd(_ a: inout RoomActions) {
        a.tellCallEnding = { [weak self] in
            guard let self else { return }
            // An ordinary line of yours in the call\u{2019}s chat, on this press only.
            self.visit.state.callWarning.tell(link: self.current?.joinLink, now: Date()) {
                self.chat.sayEveryone($0, replyingTo: nil)
            }
            self.sync()
        }
        a.closeCallEnding = { [weak self] in
            self?.visit.state.callWarning.close()
            self?.sync()
        }
        a.closeCallOnAgain = { [weak self] in
            self?.visit.state.callAgain = false
            self?.sync()
        }
    }

    func screenViewers(_ m: RoomModel) -> RoomScreenViewers {
        var refused = false
        if case .refused = coordinator.shareChannelState { refused = true }
        return RoomScreenViewers(call: coordinator.roomIsCall, callRefused: refused,
                                 directGuests: coordinator.oneLinkGuestCount,
                                 presenters: coordinator.roomLaptopAsked ? PresenterRTC.shared.presenters.count : 0,
                                 audienceScreen: m.audience?.isOn == true || m.audience?.laptop?.live != nil)
    }
}
