//
//  RoomEntrance+Waits.swift
//  Greenroom Rooms
//
//  The door\u{2019}s side of `RoomPressWaits`: a press begins it, a "no" gives the button back, and each look at the
//  room writes it on the people it is about.
//

import Foundation

extension RoomEntrance {
    /// A press that has to wait. False while it is already waiting: nothing is asked again.
    @discardableResult
    func startWaiting(_ who: String, _ press: RoomPressWaits.Press) -> Bool {
        guard visit.state.presses.begin(who, press, now: Date()) else { return false }
        // A failure of the same press still waiting to be said is over.
        if visit.state.toast?.text == press.kind.failed(press.name) { visit.state.toast = nil }
        lookAgain(RoomPressWaits.spinnerAfter + 0.02)
        lookAgain(RoomPressWaits.patience + 0.05)
        return true
    }

    /// The meeting or the service said no: the button is back, and it is said.
    func couldNot(_ who: String, _ kind: RoomWaitKind, _ name: String, words: String? = nil) {
        toast(visit.state.presses.refused(who, kind, name: name, words: words))
    }

    /// As the page is made, once its people and their roles are all on it.
    func waits(_ m: inout RoomModel, now: Date = Date()) {
        let (done, late) = visit.state.presses.sync(m, now: now)
        for press in done {
            guard let words = RoomPersonMenu.stopVideo.said(press.name, done: true) else { continue }
            if let sayBriefly { sayBriefly(words) } else { visit.state.toast = RoomToast(text: words, button: "OK", passes: true) }
        }
        if !late.isEmpty { toast(late.joined(separator: " ")) }
        if !done.isEmpty || !late.isEmpty {
            (m.toast, m.toastsSaid, m.lastToast) = (visit.state.toast, visit.state.toastsSaid, visit.state.lastToast)
        }
        visit.state.presses.mark(&m, now: now)
    }
}
