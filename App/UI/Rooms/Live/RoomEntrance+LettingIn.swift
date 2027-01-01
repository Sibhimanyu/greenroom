//
//  RoomEntrance+LettingIn.swift
//  Greenroom Rooms
//
//  The door\u{2019}s side of `RoomLettingIn`: a press begins it, and each look at the room writes it on the people at
//  the door, and says who could not be let in.
//

import Foundation

extension RoomEntrance {
    /// "Let in" was pressed. False while they are already being let in.
    func startLettingIn(_ knock: String, _ name: String) -> Bool {
        guard visit.state.lettingIn.begin(knock, name, now: Date()) else { return false }
        visit.state.presses.answered(knock, .turnAway)
        // A failure still waiting to be said is over.
        if visit.state.toast?.text == RoomLetAll.said(failed: [name]) { visit.state.toast = nil }
        lookAgain(RoomLettingIn.patience + 0.05)
        return true
    }

    /// As the page is made, before the door is drawn anywhere.
    func lettingIn(_ m: inout RoomModel, now: Date = Date()) {
        // Not now\u{2019}d and then let in: they stay under Waiting, and come to the door if it fails.
        let late = visit.state.lettingIn.sync(present: Set((m.knocks + m.waiting).map(\.id)), now: now)
        for one in late { visit.state.door.answered(one.knock) }
        if let words = RoomLetAll.said(failed: late.map(\.name)) {
            toast(words)
            (m.toast, m.toastsSaid, m.lastToast) = (visit.state.toast, visit.state.toastsSaid, visit.state.lastToast)
        }
        let back = Set(late.map(\.knock))
        m.knocks += m.waiting.filter { back.contains($0.id) }
        m.waiting.removeAll { back.contains($0.id) }
        visit.state.lettingIn.mark(&m.knocks)
        visit.state.lettingIn.mark(&m.waiting)
    }
}
