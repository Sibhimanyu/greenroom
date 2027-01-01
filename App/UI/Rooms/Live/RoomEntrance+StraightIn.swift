//
//  RoomEntrance+StraightIn.swift
//  Greenroom Rooms
//
//  "Let people in automatically", done: while the room is open and up, whoever waits is let in as the page is made,
//  so no card is put up for them. Zoom\u{2019}s waiting room stays on. Who is left to the host: `RoomStraightIn`.
//

import Foundation

extension RoomEntrance {
    func comeStraightIn(_ m: inout RoomModel, facts: RoomScreenFacts, now: Date = Date()) {
        let call = facts.isCall && facts.onCallAndJoined
        var arrived = visit.state.straightIn.follow(
            inCall: call ? facts.callGuests.map { .init(id: $0.id, name: $0.name) } : nil,
            waiting: facts.callWaiting.map { .init(id: $0.id, name: $0.name) }, now: now)
        // End pressed, with its question still up, or the room on its way out: nobody comes in.
        var ending = false
        if case .endCall = m.sheet { ending = true }
        let going = ending || engine.roomFacts.isStopping || visit.state.closeAsked
        guard m.room.autoAdmit == true, canAct, !going else {
            visit.state.straightIn.rest()
            return
        }
        // The call\u{2019}s own are asked about until this Mac is in it.
        // Those the host is letting in already are not asked for again.
        let byHand = { (knock: RoomKnock) in self.visit.state.lettingIn.has(knock.id) }
        let notYet = m.knocks.filter { !call && $0.id.hasPrefix("zoom:") || byHand($0) }
        let notYetIDs = Set(notYet.map(\.id))
        m.knocks.removeAll { notYetIDs.contains($0.id) }
        var waiting = m.waiting.filter { !notYetIDs.contains($0.id) }
        let sorted = visit.state.straightIn.sort(&m.knocks, &waiting, door: visit.state.door, now: now)
        m.knocks += notYet
        m.waiting = waiting + m.waiting.filter { notYetIDs.contains($0.id) }
        var failed = sorted.failed
        for knock in sorted.ask {
            visit.state.door.answered(knock.id)
            if !letStraightIn(knock, arrived: &arrived) {
                visit.state.straightIn.wasRefused(knock.id)
                var back = knock
                back.detail = RoomStraightIn.refusedDetail
                m.knocks.append(back)
                failed.append(knock.name)
            }
        }
        if let words = RoomLetAll.said(failed: failed) { toast(words) }
        if let line = visit.state.straightIn.line(arrived, now: now) { sayBriefly?(line) }
    }

    /// False when the call refused. One who came by the link and is in at once is in `arrived`; one sent on to the
    /// call is said when they get there.
    private func letStraightIn(_ knock: RoomKnock, arrived: inout [String]) -> Bool {
        switch engine.answerDirectKnock(knock.id, allow: true) {
        case .done:
            if !engine.roomFacts.isCall { arrived.append(knock.name) }
            return true
        case .needsCall:
            // No page is put up for it: where guests can\u{2019}t be added by itself, the link\u{2019}s line is told.
            if case .add = guest { addGuest() } else if !engine.roomFacts.isCall { engine.oneLinkCallFailed() }
            return true
        case .notOurs:
            guard case (.call, let key)? = RoomDoor.way(knock.id), let id = UInt32(key) else { return true }
            return engine.admitToCall(id)
        }
    }
}
