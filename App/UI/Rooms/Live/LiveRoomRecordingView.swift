//
//  LiveRoomRecordingView.swift
//  Greenroom Rooms
//
//  A separate recording layout on the engine: whether it is on and the panel's window. The program draws both
//  pictures (`RoomViews`); this only says which one is recorded. Your view is not touched.
//

import AppKit
import SwiftUI

extension RoomFloatingWindow {
    nonisolated static let recordingIdentifier = "rooms.recordingPanel"
    static let recording = Kind(identifier: recordingIdentifier, title: RoomPanel.recording.title,
                                placesKey: recordingPlacesKey,
                                size: RoomRecordingViewRules.windowSize, smallest: RoomRecordingViewRules.windowSmallest)
}

/// The floating panel's page, drawn again as the room changes.
private struct RecordingWindowRoot: View {
    @ObservedObject var state: RoomWindowState
    let coordinator: CoordinatorController

    var body: some View {
        if let model = state.model {
            RoomRecordingPanel(model: model, actions: state.actions, floating: true) {
                LiveRoomPicture(coordinator: coordinator)
            }
            .environment(\.roomsNextPicture, LiveRoomNextPicture.handed(coordinator))
            .roomsGround(Brand.quiet)
            .environment(\.roomsOnCard, true)
        }
    }
}

extension LiveRoomStore {
    var layoutDoor: RoomLayoutDoor { recordingView.door }
}

@MainActor final class LiveRoomRecordingView {
    let door = RoomLayoutDoor()
    private lazy var shapes = LiveRoomLayoutShapes(coordinator: coordinator)
    /// The room draws again.
    var changed: () -> Void = {}
    private let coordinator: CoordinatorController
    private let window = RoomFloatingWindow(RoomFloatingWindow.recording)
    private let state = RoomWindowState()
    private var panel = RoomLayoutPanel()
    private var roomID: UUID?
    /// The open room\u{2019}s audience screen\u{2019}s shape, for its layout editor\u{2019}s canvas.
    private var audienceShape: (room: UUID, shape: CGFloat)?
    private var restoring = RoomLayoutRestore()
    /// The engine has been given the kept layout: what it records is this room’s from here.
    private var restored = false
    /// The room's setup, and how a change of it is kept.
    var setup: (UUID) -> RoomSetup = { _ in RoomSetup() }
    var keep: (UUID, (inout RoomSetup) -> Void) -> Void = { _, _ in }
    var say: (String) -> Void = { _ in }
    /// Who is talking now, by their row\u{2019}s id.
    var talking: () -> Set<String> = { [] }
    private var next = RoomRecordingNext()
    /// As the panel was last written: a press is read against these.
    private var recording = false
    private var people: [RoomRecordingNextShown.Person] = []

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        window.closedByPerson = { [weak self] in
            self?.panel.close()
            self?.next.clear()
            self?.putBack()
        }
    }

    func wire(_ actions: inout RoomActions) {
        actions.recordSeparately = { [weak self] on in
            self?.set(separate: on)
            self?.remember { setup in
                let before = setup
                setup.separateRecording = on
                RoomAudienceLayouts.keepAudience(&setup, before: before)
            }
        }
        // Pressing a layout is what turns it on.
        actions.chooseRecordingMode = { [weak self] mode in
            guard let self else { return }
            // A switch: whatever was kept as it was is not on any more.
            self.coordinator.roomHeldLayout = nil
            if case .own = mode, let id = self.roomID { self.coordinator.roomOwnLayouts = self.setup(id).ownLayouts }
            self.coordinator.roomRecordingMode = mode
            var kept: String?
            self.remember { setup in
                let before = setup
                setup.chose(mode)
                // Never each following the other: the screen keeps what it showed.
                if RoomAudienceLayouts.keepAudience(&setup, before: before) { kept = RoomAudienceLayouts.keptAudience(setup) }
                self.coordinator.roomOwnLayouts = setup.ownLayouts
            }
            if let kept { self.say(kept) }
            if self.panel.on { self.changed() } else { self.set(separate: true) }
        }
        actions.pressRecordingLayout = { [weak self, switchTo = actions.chooseRecordingMode,
                                        same = actions.recordSeparately] mode in
            guard let self else { return }
            let title = RoomRecordingViewRules.title(mode, people: self.people.map { .init(id: $0.id, name: $0.name) },
                                                     own: self.roomID.map { self.setup($0).ownLayouts } ?? [])
            let on = self.on
            self.apply(self.next.press(mode, title: title, on: on, recording: self.recording), switchTo, same)
        }
        actions.stageRecordingLayout = { [weak self, switchTo = actions.chooseRecordingMode,
                                          same = actions.recordSeparately] mode in
            guard let self else { return }
            let own = self.roomID.map { self.setup($0).ownLayouts } ?? []
            let title = RoomRecordingViewRules.title(mode, people: [], own: own)
            let on = self.on
            self.apply(self.next.stage(mode, title: title, on: on, live: self.recording), switchTo, same)
        }
        actions.keepRecordingLayout = { [weak self] old in
            guard let self, self.recording, self.panel.on, self.coordinator.roomRecordingMode == .own(old.id) else { return }
            // Saved over twice before it was taken: the recording still has the first.
            if self.coordinator.roomHeldLayout?.id != old.id { self.coordinator.roomHeldLayout = old }
            let on = self.on
            self.next.renamed(on)
            _ = self.next.stage(.own(old.id), title: old.name, on: on, live: true)
            self.changed()
        }
        actions.takeNextLayout = { [weak self, switchTo = actions.chooseRecordingMode, same = actions.recordSeparately] in
            guard let self else { return }
            let on = self.on
            self.apply(self.next.take(on: on), switchTo, same)
        }
        actions.goBackLayout = { [weak self, switchTo = actions.chooseRecordingMode, same = actions.recordSeparately] in
            guard let self else { return }
            self.apply(self.next.goBack(), switchTo, same)
        }
        actions.clearNextLayout = { [weak self] in
            self?.next.clear()
            self?.changed()
        }
        actions.editLayout = { [weak self] in
            guard let self else { return }
            self.door.open($0.shaped(self.audienceShape?.shape, openRoom: self.audienceShape?.room))
            self.door.editor?.arriving = { [shapes = self.shapes] in shapes.now() }
        }
        actions.editedLayout = { [weak self] in self?.door.editor?.request.layout.id }
        actions.toggleAlwaysIncludeMe = { [weak self] in
            guard let self else { return }
            let on = !self.coordinator.roomAlwaysIncludeMe
            self.coordinator.roomAlwaysIncludeMe = on
            self.remember { $0.alwaysIncludeMe = on }
            self.changed()
        }
        actions.openRecordingLayout = { [weak self] in
            guard let self else { return }
            self.panel.ask()
            if self.panel.isOut { self.window.front() } else { self.changed() }
        }
        actions.closeRecordingPanel = { [weak self] in
            self?.panel.close()
            self?.next.clear()
            self?.changed()
        }
        actions.recordingPanelPopOut = { [weak self] in
            guard let self else { return }
            self.panel.popOut()
            self.changed()
            self.window.front()
        }
        actions.recordingPanelBringBack = { [weak self] in
            self?.window.close()
            self?.putBack()
        }
    }


    /// Another panel was asked for: nothing of this one waits behind it.
    func putAway() { panel.putAway() }

    /// The "Recording" pill, pressed: whether this panel, the one showing what is recorded, is what comes up.
    func wantsForward(_ now: RoomModel?, onRoom: Bool) -> Bool {
        guard panel.on, let now else { return false }
        if panel.isOut { window.front(); return false }
        return panel.hidden || !(onRoom && now.card == .recordingView)
    }

    /// It takes its place again.
    func bringForward() { panel.ask() }

    /// "Record only them" from a person's menu: the recording alone changes.
    func showOnly(_ id: UInt32) {
        coordinator.roomRecordingMode = .person(id)
        set(separate: true)
        changed()
    }

    /// What is recorded now.
    private var on: RoomRecordingNext.On {
        guard panel.on else { return .myView }
        let mode = coordinator.roomRecordingMode
        // The recording has it as it was: the saved one is another layout, which Next may hold.
        if let held = coordinator.roomHeldLayout, mode == .own(held.id) { return .layout(.own(RoomViewChoice.saved(held.id))) }
        return .layout(mode)
    }

    /// A switch, or nothing: the recording is only touched for a switch.
    private func apply(_ to: RoomRecordingNext.On?, _ switchTo: (RoomRecordingMode) -> Void, _ same: (Bool) -> Void) {
        switch to {
        case .layout(let mode): switchTo(mode)
        case .myView: same(false)
        case nil: break
        }
        changed()
    }

    private func remember(_ change: (inout RoomSetup) -> Void) {
        if let roomID { keep(roomID, change) }
    }

    /// The layout the room was left with, once a visit. The panel stays away.
    func restore(_ kept: RoomSetup) {
        coordinator.roomAlwaysIncludeMe = kept.alwaysIncludeMe
        coordinator.roomOwnLayouts = kept.ownLayouts
        coordinator.roomRecordingMode = kept.recordingLayout
        set(separate: kept.separateRecording)
        restored = coordinator.roomIsOpen
    }

    func write(into model: inout RoomModel) {
        roomID = model.room.id
        if !coordinator.roomIsOpen { restored = false }
        if restoring.due(model.room.id, engineHasRoom: coordinator.roomIsOpen) {
            let id = model.room.id
            // Not while the room is being drawn: the engine publishes.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.roomID == id else { return }
                self.restore(self.setup(id))
            }
        }
        model.separate = nil
        model.layoutPanel = nil
        let shown = coordinator.roomRecordingShown
        let people: [RoomRecordingView.Person] = model.onStage.compactMap { person in
            guard !person.isYou, let id = person.isSecondCamera ? RoomSecondTile.id
                    : RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID)
            else { return nil }
            return .init(id: id, name: person.name, tint: person.tint, onScreen: shown.contains(id))
        }
        if restored {
            model.setupPage?.recording = RoomLiveRecording(separate: coordinator.roomRecordingSeparate,
                                                           mode: coordinator.roomRecordingMode, people: people)
        }
        recording = model.recording != nil
        self.people = nextPeople(model)
        let own = model.room.setup?.ownLayouts ?? []
        let facts = RoomRecordingViewRules.Facts(
            others: max(people.count, model.onStage.filter { !$0.isYou }.count),
            screen: model.sharer != nil || model.iAmSharing)
        let audience = RoomAudienceLayouts.hasScreen(model.room.setup, isOn: model.audience?.isOn == true)
        let ids = self.people.map(\.id)
        let waited = next.waiting
        next.update(recording: recording, on: on, now: ProcessInfo.processInfo.systemUptime) {
            RoomRecordingNext.can($0, facts: facts, own: own, people: ids, audience: audience)
        }
        // Nothing else may draw the room again when the wait is over.
        if next.waiting, !waited {
            DispatchQueue.main.asyncAfter(deadline: .now() + RoomRecordingNext.wait + 0.05) { [weak self] in self?.changed() }
        }
        guard panel.exists else { return }
        var view = RoomRecordingView(
            isOut: panel.isOut, isHidden: panel.hidden, mode: coordinator.roomRecordingMode,
            alwaysIncludeMe: coordinator.roomAlwaysIncludeMe, sentence: sentence,
            screen: model.sharer != nil || model.iAmSharing,
            people: people,
            differs: coordinator.roomRecordingDiffers,
            own: own,
            followed: coordinator.roomFollowedLayout)
        view.next = RoomRecordingNextShown(
            recording: recording, ready: next.ready, readyTitle: next.ready == nil ? "" : next.readyTitle,
            blocked: next.blocked, canGoBack: next.canGoBack, gone: next.gone,
            more: RoomRecordingNext.more(facts, chosen: panel.on ? coordinator.roomRecordingMode : nil, own: own),
            people: self.people)
        if panel.on { model.separate = view } else { model.layoutPanel = view }
    }

    /// Participants alone: the ones a press may record alone.
    private func nextPeople(_ model: RoomModel) -> [RoomRecordingNextShown.Person] {
        let talking = talking()
        return RoomRecordingNext.ordered(model.people.compactMap { person in
            guard !person.isYou, !person.isAway, person.tier == .participant,
                  let id = RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID) else { return nil }
            return .init(id: id, name: person.name, tint: person.tint,
                         talking: person.micOn && talking.contains(person.id), cameraOn: person.cameraOn)
        })
    }

    /// Following the audience screen is said as that, not as the layout made for it.
    private var sentence: String {
        guard coordinator.roomRecordingMode == .audience else { return coordinator.roomRecordingSentence }
        return coordinator.roomFollowedLayout == nil ? "The audience sees what you see, so your view is recorded."
            : "Recording what the audience sees"
    }

    func present(_ m: RoomModel, actions: RoomActions) {
        // Known only while the audience screen is on; else the page\u{2019}s shape is 16:9.
        audienceShape = m.audience.map { (m.room.id, $0.pageShape) }
        // Whatever changed the room\u{2019}s layouts (a removed picture too), the program draws them as they are.
        // Only with the room open: the engine drops it otherwise, and each try would draw the room again.
        if coordinator.roomIsOpen { coordinator.roomOwnLayouts = m.room.setup?.ownLayouts ?? [] }
        let removed = m.audience?.chatRemoved ?? []
        coordinator.setRoomPanels(chat: removed.isEmpty ? m.chat : m.chat.filter { !removed.contains($0.id) }, question: m.questionOnScreen, colours: RoomPersonColours.shared,
                                  people: RoomNamesRules.people(m) { RoomPeopleScreenContent.pictureID($0, direct: coordinator.oneLinkID) })
        // Kept as it was only while it is what is recorded.
        if let held = coordinator.roomHeldLayout,
           !recording || coordinator.roomRecordingMode != .own(held.id) || m.room.setup?.ownLayouts.contains(where: { $0.id == held.id }) != true {
            coordinator.roomHeldLayout = nil
        }
        // Asked for only while there is a panel to show it in.
        coordinator.roomRecordingNext = panel.isUp ? next.ready : nil
        guard panel.exists else { return }
        if panel.isOut {
            state.actions = actions
            state.show(m)
            if !window.isUp { window.show(AnyView(RecordingWindowRoot(state: state, coordinator: coordinator))) }
        }
    }

    /// The room closed: the next one records what you see.
    func end() {
        window.close()
        state.clear()
        coordinator.roomRecordingSeparate = false
        panel = RoomLayoutPanel()
        next = RoomRecordingNext()
        recording = false
        people = []
        roomID = nil
        restoring = RoomLayoutRestore()
        restored = false
    }

    private func set(separate: Bool) {
        // The engine's too: it may have dropped what the panel already says.
        guard separate != panel.on || separate != coordinator.roomRecordingSeparate else { return }
        panel.set(separate: separate)
        coordinator.roomRecordingSeparate = separate
        changed()
    }

    private func putBack() {
        state.clear()
        panel.windowGone()
        changed()
    }
}
