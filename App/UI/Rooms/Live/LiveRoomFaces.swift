//
//  LiveRoomFaces.swift
//  Greenroom Rooms
//
//  The one owner of the Faces window on the engine (day 26): when it is up, who is in it, and their pictures, asked of
//  the call only for the faces drawn and at their size. The rules are `RoomFacesRules`.
//

import AppKit
import SwiftUI
import VideoToolbox

@MainActor final class LiveRoomFaces {
    /// The room draws again.
    var changed: () -> Void = {}
    private let coordinator: CoordinatorController
    private let window = RoomFloatingWindow(RoomFloatingWindow.faces)
    private let state = RoomFacesWindowState()
    private let converter = RoomFrameConverter<CGImage> { LiveRoomFaces.image($0) }
    private var model: RoomModel?
    private var keep: (UUID, RoomFacesKept) -> Void = { _, _ in }
    private var room: UUID?
    private var kept = RoomFacesKept()
    private var order = RoomFacesOrder()
    /// The room's own rule for who is talking: a second of it, and laughter counts for nobody.
    private var auto = RoomAuto()
    private var clock: RoomsSeenTicks?
    /// The shape of each face drawn, one each: the window is fitted to them.
    private var shapes: [CGFloat] = []
    /// A drag says where it is at every step; it is written once it rests.
    private var saving: Timer?
    /// Inside `open` or `end`: the room may draw again from what Faces asks of the call, and that draw must not
    /// open one more.
    private var busy = false

    nonisolated private static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        var made: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made)
        return made
    }

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        window.closedByPerson = { [weak self] in
            Self.log("closed", "\u{2318}W")
            self?.closed()
        }
        window.keptFrame = { [weak self] screen in
            RoomFacesRules.frame(self?.kept ?? RoomFacesKept(), screen: screen, aspects: self?.shapes ?? [])
        }
        window.keepFrame = { [weak self] frame, screen, _ in
            guard let self else { return }
            RoomFacesRules.keep(frame, screen: screen, aspects: self.shapes, in: &self.kept)
            self.saveSoon()
        }
        // Held by an edge, the faces fill what is dragged, in the arrangement it would settle in.
        window.resizing = { [weak self] size in
            guard let self else { return }
            let across = RoomFacesRules.nearest(RoomFacesRules.area(size), aspects: self.shapes)
            if across != self.state.across { self.state.across = across }
        }
        window.sizedByEdge = { [weak self] was, now, screen in
            guard let self else { return }
            RoomFacesRules.dragged(from: was, to: now, screen: screen, aspects: self.shapes, in: &self.kept)
            self.save()
            self.refresh()
        }
    }

    func wire(_ actions: inout RoomActions) {
        actions.faces.show = { [weak self] in
            guard let self else { return }
            if self.kept.open == false {
                Self.log("asked for", "toolbar or menu")
                self.kept.open = true
                self.save()
            }
            if self.window.isUp { self.window.front() } else { self.changed() }
        }
        actions.faces.close = { [weak self] in self?.close("toolbar or menu") }
        actions.faces.onlyTalking = { [weak self] only in
            guard let self else { return }
            self.window.did(only ? "active speaker only" : "a few people")
            self.kept.one = only
            self.save()
            self.state.onlyTalking = only
            self.refresh()
        }
    }

    func write(into model: inout RoomModel) { model.facesIsOut = window.isUp }

    func present(_ m: RoomModel, actions: RoomActions) {
        keep = actions.faces.keep
        if room != m.room.id {
            if window.isUp { Self.log("closed", "room closed") }
            stop()
            room = m.room.id
            kept = RoomFacesRules.read(m.room.setup?.faces ?? RoomFacesKept())
            (order, auto) = (RoomFacesOrder(), RoomAuto())
        }
        model = m
        let wanted = RoomFacesRules.wanted(sharing: m.iAmSharing, board: m.boardUp,
                                           someone: m.people.contains(where: RoomFacesRules.isFace), kept: kept)
        if wanted != window.isUp && !busy {
            if wanted {
                open(actions)
            } else {
                if window.isUp { Self.log("closed", !m.iAmSharing ? "sharing stopped" : m.boardUp ? "whiteboard up"
                                          : !m.people.contains(where: RoomFacesRules.isFace) ? "nobody left" : "closed before") }
                stop()
            }
            // The toolbar's button fills or empties; a turn later, as this is inside a draw.
            DispatchQueue.main.async { [weak self] in self?.changed() }
        }
        if window.isUp { refresh() }
    }

    private func open(_ actions: RoomActions) {
        busy = true
        defer { busy = false }
        state.actions = actions
        // The window's own X, apart from the toolbar's button.
        state.actions.faces.close = { [weak self] in
            self?.window.did("Close")
            self?.close("X")
        }
        state.onlyTalking = kept.one == true
        refresh()
        window.show(AnyView(RoomFacesWindowRoot(state: state)))
        Self.log("opened", "sharing, with others in")
        // Often enough to look like video; only new frames are turned into pictures. Unseen, only who is talking
        // and their order go on, so both are right as it is seen again.
        clock?.stop()
        clock = window.panelWindow.map {
            RoomsSeenTicks($0, every: 1.0 / 15, unseen: { [weak self] in self?.refresh() }) { [weak self] in
                self?.refresh()
            }
        }
    }

    private static func log(_ what: String, _ why: String) { CoordinatorController.sessionLog("Faces: \(what) (\(why))") }

    private func close(_ why: String) {
        Self.log("closed", why)
        // Said before the window goes, so a draw from inside its going does not open another.
        kept.open = false
        window.close()
        closed()
    }

    /// The room closed: the window goes, and what was chosen stays.
    func end() {
        busy = true
        defer { busy = false }
        if window.isUp { Self.log("closed", "room closed") }
        stop()
        (model, room) = (nil, nil)
    }

    private func closed() {
        kept.open = false
        save()
        stop()
        changed()
    }

    private func save() {
        saving?.invalidate()
        saving = nil
        if let room { keep(room, kept) }
    }

    private func saveSoon() {
        saving?.invalidate()
        saving = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    private func stop() {
        window.close()
        if saving != nil { save() }
        guard clock != nil else { return }
        clock?.stop()
        clock = nil
        converter.reset()
        state.pictures.all = [:]
        state.people = []
        LiveRoomStore.shared(coordinator).reacting.sees("faces", [])
        ask([])
    }

    private func ask(_ faces: [(id: UInt32, tier: PeopleTier)]) {
        guard !faces.elementsEqual(RoomPeopleScreenDemand.faces, by: ==) else { return }
        RoomPeopleScreenDemand.faces = faces
        coordinator.syncDirectorFeed()
    }

    private func refresh() {
        guard let model else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let others = model.people.filter(RoomFacesRules.isFace)
        var numbers: [String: UInt32] = [:]
        for person in others {
            numbers[person.id] = RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID)
        }
        let muted = Set(others.filter { !$0.micOn }.compactMap { numbers[$0.id] })
        let sounding = (coordinator.program?.roomSounding() ?? []).subtracting(muted)
        let heard = auto.step(RoomAuto.Inputs(others: others.compactMap { numbers[$0.id] },
                                              sounding: sounding.subtracting([SpeakerDwell.owner])), now: now).talking
        let talking = Set(others.filter { numbers[$0.id].map(heard.contains) == true }.map(\.id))
        let ids = order.step(present: others.map(\.id), talking: talking, places: RoomFacesRules.most,
                             onlyTalking: kept.one == true, now: now)
        let shown = ids.compactMap { id in others.first { $0.id == id } }.map {
            RoomPeopleScreenPerson(id: $0.id, name: $0.name, hasCamera: $0.cameraOn, isTalking: talking.contains($0.id),
                                   tint: $0.tint, isMuted: !$0.micOn, reaction: $0.reaction, handUp: $0.hand != nil)
        }
        // Hidden or covered, nothing is drawn or made for nobody; who is asked for still follows, for a take.
        if !window.isUp || RoomsSeenTicks.isSeen(window.panelWindow) { draw(shown, numbers: numbers) }

        shapes = shown.map { person in
            RoomFacesRules.aspect(state.pictures.all[person.id].map { CGSize(width: $0.width, height: $0.height) })
        }
        let more = kept.one == true ? 0 : max(0, others.count - shown.count)
        if more != state.more { state.more = more }
        let screen = window.panelWindow?.screen ?? NSScreen.main
        if let screen, !window.isResizing {
            let across = RoomFacesRules.arrange(kept, screen: screen.visibleFrame.size, aspects: shapes).across
            if across != state.across { state.across = across }
        }
        // Someone in or out, a camera turned, one face or a few: the window takes the shape that fits.
        window.followKeptSize()

        // The call's guests are asked for, the talking one first; a direct guest's picture comes by itself.
        let size = window.panelWindow?.frame.size
            ?? screen.map { RoomFacesRules.frame(kept, screen: $0.visibleFrame, aspects: shapes).size } ?? .zero
        let places = RoomFacesRules.places(shown.count, in: RoomFacesRules.area(size), across: state.across)
        let scale = screen?.backingScaleFactor ?? 2
        let drawn = zip(shown, places).filter { $0.0.hasCamera && $0.0.id.hasPrefix("zoom:") }
            .sorted { $0.0.isTalking && !$1.0.isTalking }
        ask(drawn.compactMap { person, place in
            numbers[person.id].map { (id: $0, tier: RoomPeopleScreenDemand.tier(faceLines: place.height * scale)) }
        })
    }

    private func draw(_ shown: [RoomPeopleScreenPerson], numbers: [String: UInt32]) {
        if shown != state.people { state.people = shown }
        LiveRoomStore.shared(coordinator).reacting.sees("faces", window.isUp ? Set(shown.map(\.id)) : [])

        let seen = shown.filter(\.hasCamera)
        for key in state.pictures.all.keys where !seen.contains(where: { $0.id == key }) { state.pictures.all[key] = nil }
        var wanted: [UInt32: String] = [:]
        for person in seen { if let number = numbers[person.id] { wanted[number] = person.id } }
        converter.offer(coordinator.program?.newestPeopleFrames() ?? [:], wanted: Set(wanted.keys)) { [weak self] made in
            guard let self else { return }
            var pictures = self.state.pictures.all
            for (number, picture) in made {
                if let person = wanted[number], self.state.people.contains(where: { $0.id == person }) {
                    pictures[person] = picture
                }
            }
            self.state.pictures.all = pictures
        }
    }
}
