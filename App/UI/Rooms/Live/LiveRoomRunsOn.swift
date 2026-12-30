//
//  LiveRoomRunsOn.swift
//  Greenroom Rooms
//
//  "Say it runs on Greenroom", done: asked on each beat what to send (`RoomRunsOn`), sent through the call\u{2019}s chat
//  only, never to direct guests or a page. A line the call refuses is not said to the host. Nothing is logged.
//

import Foundation

extension LiveRoomStore {
    func sayRunsOn(_ m: RoomModel, facts: RoomScreenFacts, now: Date = Date()) {
        let call = facts.isCall && facts.onCallAndJoined && chat.source.isThere
        let helpers = Set(m.people.filter { $0.presence?.role != nil }.map(\.id))
        let present = call ? RoomRunsOn.participants(facts.callGuests.map { ($0.id, $0.name, $0.persistentID) },
                                                     helpers: helpers, myName: chat.source.myName) : nil
        let can = call ? coordinator.zoomChatClient.runsOnChat() : RoomRunsOn.Can()
        if let send = visit.state.runsOn.next(present: present, on: m.room.saysRunsOn == true, can: can, now: now) {
            let words = RoomRunsOn.words(RoomRunsOn.link(base: RoomNameLink.saidBase, origin: QuestionsRules.serviceOrigin))
            var to: UInt32 = 0
            if case .one(let id) = send { to = id }
            let went = chat.source.send(words, answering: nil, to: to) { _ in }
            visit.state.runsOn.answered(went: went, present: present ?? [], can: can, now: now)
        }
        chat.runsOnNote = visit.state.runsOn.note
    }
}
