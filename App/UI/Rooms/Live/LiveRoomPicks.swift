//
//  LiveRoomPicks.swift
//  Greenroom Rooms
//
//  Who the open room can make a helper: those in the call (RoomPickRules), and the presenter's laptop invite.
//

import Foundation

extension LiveRoomStore {
    /// Those in the call who are, or can be made, a moderator or operator too: one row for one person.
    func pickedHelpers(_ m: inout RoomModel, facts: RoomScreenFacts, room: SavedRoom) {
        var refs: [String: String] = [:]
        for guest in facts.isCall ? facts.callGuests : [] {
            refs["zoom:\(guest.id)"] = RoomPickRules.ref(persistentID: guest.persistentID, userID: guest.id)
        }
        for person in m.people where person.id.hasPrefix("direct:") { refs[person.id] = RoomPickRules.ref(direct: person.id) }
        // A link needs you signed in, the room on the web, and a private way to say it.
        let can = coordinator.roomSignedIn && room.webControl != false && facts.isUp && visit.openID != nil
        let offers = can ? Set(refs.keys.filter { $0.hasPrefix("direct:") || coordinator.zoomChatBridge.isAttached }) : []
        let seats = (facts.crewAsked ? facts.crew : []).filter { !$0.isOwner }.map {
            RoomPickSeat(id: $0.id, connected: $0.connected, isOperator: $0.role == CoHostRules.roleOperator,
                         inView: $0.inView ?? true)
        }
        RoomPickRules.apply(&m.people, picks: facts.helperCode?.picks ?? [], seats: seats,
                            refs: refs, offers: offers, runTaken: facts.runTaken)
    }

    var laptopInvite: RoomInvite {
        RoomModel.laptopInvite(signedIn: coordinator.roomSignedIn, asked: coordinator.roomLaptopAsked,
                               problem: PresenterRTC.shared.problem, code: PresenterRTC.shared.presenterCode)
    }
}
