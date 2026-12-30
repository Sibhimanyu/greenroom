//
//  WaitingNotice.swift
//  Greenroom
//
//  Someone reaches the waiting room: the island says "<Name> is waiting to join" with
//  Admit, and with two or more waiting also Admit all (docs/specs/waiting-room-admit.md
//  R1.4). Both go through the one WaitingAdmitModel the People lists use. The island
//  closes the moment a button is pressed (that is its feedback); if Zoom then fails,
//  one plain failure toast says so, because nobody is looking at a list.
//
import Foundation
import Combine

@MainActor
final class WaitingNotice {

    private let model: WaitingAdmitModel
    private var shownPrompt: UUID?
    private var shownPerson: UInt32?
    private var askedFromIsland = false
    private var sub: AnyCancellable?

    init(model: WaitingAdmitModel = .shared) {
        self.model = model
        sub = model.$state.map(\.notice).removeDuplicates().sink { [weak self] notice in
            guard let self, let notice, self.askedFromIsland else { return }
            self.askedFromIsland = false
            ToastController.show(notice, kind: .failure)
        }
    }

    /// Someone arrived; `waiting` is everyone waiting now, the newcomer included.
    func show(_ person: WaitingPerson, waiting: [WaitingPerson]) {
        // The room or its bar asks, while on screen.
        if RoomQuiet.onScreen() { return hide() }
        let words = WaitingRoomWords.joined(person.name, total: waiting.count)
        let several = waiting.count >= 2
        let place = RoomQuiet.roomIsOpen ? "room" : "meeting"
        let prompt = IslandPrompt(
            title: words.title,
            detail: several ? "\(waiting.count) people are waiting." : "Let them into the \(place).",
            help: several ? "Admit lets \(person.name.isEmpty ? "them" : person.name) in. Admit all lets everyone waiting in."
                          : "Admit lets them into the \(place).",
            uploadTitle: "Admit",
            timeout: 30,
            style: .waiting,
            dismissTitle: "Not now",
            alsoTitle: several ? "Admit all" : nil)
        NotchStatusController.shared.replacePrompt(
            shownPrompt, with: prompt,
            onUpload: { [weak self] in
                self?.askedFromIsland = true
                self?.model.admit(person)
            },
            onDismiss: { [weak self] in self?.forget() },
            onAlso: { [weak self] in
                self?.askedFromIsland = true
                self?.model.admitAll(waiting)
            })
        shownPrompt = prompt.id
        shownPerson = person.id
    }

    /// The people waiting now. Takes the notice away once its person is no longer at the door
    /// (admitted from a list, or gone), and re-counts nothing else.
    func sync(waiting ids: Set<UInt32>) {
        guard let id = shownPrompt, let who = shownPerson, !ids.contains(who) || RoomQuiet.onScreen() else { return }
        NotchStatusController.shared.removePrompt(id)
        forget()
    }

    func hide() {
        if let id = shownPrompt { NotchStatusController.shared.removePrompt(id) }
        forget()
        askedFromIsland = false
    }

    private func forget() { shownPrompt = nil; shownPerson = nil }
}
