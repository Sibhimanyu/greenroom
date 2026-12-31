//
//  RoomEntrance+Security.swift
//  Greenroom Rooms
//
//  "Lock the room" and who may share their screen (day 31), where the host manages people: the call\u{2019}s own and
//  those who came by link. A lock is this visit\u{2019}s and ends with the meeting; "only you" stays with the room.
//

import Foundation

extension RoomEntrance {
    /// Before anyone is let straight in: while locked nobody new is at the door.
    func security(_ m: inout RoomModel, facts: RoomScreenFacts) {
        let call = facts.isCall && facts.onCallAndJoined && facts.hostsCall
        let hosts = canAct && (call || facts.directCount > 0)
        // Locked or unlocked from elsewhere (another host): the call\u{2019}s own word, when it changes.
        if facts.callLocked != visit.state.callLockSeen {
            visit.state.callLockSeen = facts.callLocked
            if call { visit.state.locked = facts.callLocked }
        }
        // The meeting is over, so the lock is too.
        if !hosts { visit.state.locked = false }
        m.offersSecurity = hosts
        m.locked = visit.state.locked
        m.onlyYouShare = m.room.onlyYouShare ?? (call && facts.callOnlyHostShares)
        guard hosts else { return }
        if m.locked {
            // Your own team asks with the team\u{2019}s code, and is still asked about.
            let outside: (RoomKnock) -> Bool = { $0.helper == nil && !$0.id.hasPrefix("crew:") }
            m.waitingOutside = m.knocks.filter(outside).count + m.waiting.filter(outside).count
            m.knocks.removeAll(where: outside)
            m.waiting.removeAll(where: outside)
        }
        if m.onlyYouShare {
            for person in m.people where person.id.hasPrefix("direct:") && person.menu?.contains(.stopSharing) == true {
                _ = engine.actOnOneLink(person.id, .stopSharing)
            }
        }
    }

    func setLocked(_ on: Bool) {
        guard canAct else { return }
        if engine.roomFacts.isCall && !engine.lockCall(on) {
            toast(on ? "The room couldn\u{2019}t be locked." : "The room couldn\u{2019}t be unlocked.")
        } else {
            visit.state.locked = on
        }
        redraw()
    }

    func setOnlyYouShare(_ on: Bool) {
        guard canAct, let id = visit.openID else { return }
        RoomChanger.press(.onlyYouShare(on), in: id, of: visit)
        engine.chooseRoomOnlyYouShare(on)
        redraw()
    }
}
