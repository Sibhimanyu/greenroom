//
//  RoomCallStatusMaking.swift
//  Greenroom Rooms
//
//  `RoomCallStatus` from what the room already knows: the facts, where the participants are (`RoomGuests`) and what
//  this opening has seen. Nothing is asked for. Pure.
//

import Foundation

extension RoomCallStatus {
    /// Nil until the call has truly been on in this opening: not while it is asked for or connecting for the first
    /// time, and not when that first try fails (the room\u{2019}s own line says that and offers the press).
    static func make(_ room: SavedRoom, facts: RoomScreenFacts, visit: RoomVisitState, link: String?) -> RoomCallStatus? {
        let guests = visit.guests
        let state: State
        if facts.isCall {
            state = facts.reconnecting ? .reconnecting : .on
        } else {
            guard visit.callSeen.was || guests == .dropped else { return nil }
            switch guests {
            case .joining, .retrying, .comingBack: state = .starting
            // Waiting for an account that is not there is not a call starting.
            case .wanted where !facts.isUp || facts.accountReady: state = .starting
            case .failed, .dropped, .notBack, .none, .wanted: state = .off
            }
        }
        var status = RoomCallStatus(state: state)
        status.direct = facts.directCount
        if state == .off {
            // The same line and press as the room's own, from the one table.
            let line = guests.problem(after: facts.callEnd)
            // Where the last try failed, what it said is the why.
            let tried = guests == .failed || guests == .notBack ? visit.guestsWhy : nil
            // While it is down for why it ended, the card says that in its own short words.
            status.why = tried ?? (guests == .dropped ? nil : line?.text) ?? facts.callEnd.brief
            status.again = line?.button ?? RoomCallWords.restart
            return status
        }
        status.link = link
        status.linkCopied = visit.linkCopied
        status.idCopied = visit.callIDCopied
        status.meetingID = visit.linkInForce(room).map { ZoomPersonalRoom.spaced(String($0.meetingID)) }
        if status.isUp {
            status.since = visit.callSeen.since
            status.people = facts.callGuests.count
            status.waiting = facts.callWaiting.count
            status.account = facts.callAccount
            status.endsAt = facts.callEndsAt
        }
        return status
    }
}
