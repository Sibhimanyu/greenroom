//
//  LiveRoomPeopleWindow.swift
//  Greenroom Rooms
//
//  The participants' own floating window on the engine: the side panel's list, over other apps. Their pictures are
//  the Faces window's.
//

import AppKit
import SwiftUI

@MainActor final class LiveRoomPeopleWindow {
    /// The room draws again.
    var changed: () -> Void = {}
    private let coordinator: CoordinatorController
    /// The Faces window (day 26): the same people, so it goes with this one.
    private lazy var faces: LiveRoomFaces = {
        let made = LiveRoomFaces(coordinator: coordinator)
        made.changed = { [weak self] in self?.changed() }
        return made
    }()
    /// The Gallery window: the same people and the same card, so it goes with this one too.
    private lazy var gallery: LiveRoomGallery = {
        let made = LiveRoomGallery(coordinator: coordinator)
        made.changed = { [weak self] in self?.changed() }
        return made
    }()
    private let window = RoomFloatingWindow(RoomFloatingWindow.people)
    private let state = RoomPanelWindowState()
    private var isOut = false
    private let card = RoomWindowCard()

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        window.closedByPerson = { [weak self] in self?.putBack() }
        card.changed = { [weak self] in self?.changed() }
    }

    func wire(_ actions: inout RoomActions) {
        faces.wire(&actions)
        gallery.wire(&actions)
        actions.peoplePopOut = { [weak self] in
            guard let self else { return }
            self.isOut = true
            self.changed()
            self.window.front()
        }
        actions.peopleBringBack = { [weak self] in
            self?.window.close()
            self?.putBack()
        }
    }

    func write(into model: inout RoomModel) {
        model.peopleIsOut = isOut
        faces.write(into: &model)
        gallery.write(into: &model)
    }

    /// Remove asks, and Message writes, in the room\u{2019}s own window: it comes to the front with them.
    private func opening(_ actions: RoomActions) -> RoomActions {
        var made = actions
        made.personMenu = { [weak self] id, entry in
            actions.personMenu(id, entry)
            guard entry == .remove || entry == .message else { return }
            actions.unfold()
            self?.coordinator.bringMainWindowForward()
        }
        return made
    }

    func present(_ m: RoomModel, actions: RoomActions) {
        faces.present(m, actions: actions)
        gallery.present(m, actions: actions, opened: opening(actions))
        guard isOut else { return }
        state.actions = opening(card.actions(actions, room: m))
        let shown = card.model(m)
        if state.model != shown { state.model = shown }
        if !window.isUp { window.show(AnyView(RoomPanelWindowRoot(panel: .people, state: state))) }
    }

    /// The room closed.
    func end() {
        faces.end()
        gallery.end()
        window.close()
        isOut = false
        card.forget()
        state.model = nil
    }

    private func putBack() {
        isOut = false
        card.forget()
        state.model = nil
        changed()
    }
}
