//
//  LiveRoomGallery.swift
//  Greenroom Rooms
//
//  The one owner of the Gallery window on the engine: when it is up, which page is seen, and its pictures, asked of
//  the call only for the tiles on that page and at their size. The rules are `RoomGalleryRules`.
//

import AppKit
import SwiftUI
import VideoToolbox

extension RoomFloatingWindow {
    nonisolated static let galleryIdentifier = "rooms.gallery"
    nonisolated static let galleryPlacesKey = "rooms.galleryWindow.places"
    static let gallery = Kind(identifier: galleryIdentifier, title: RoomPanel.gallery.title,
                              placesKey: galleryPlacesKey, size: RoomGalleryRules.size,
                              smallest: RoomGalleryRules.smallest, offersSeen: true, tellsPresses: true)
}

@MainActor final class LiveRoomGallery {
    /// The room draws again.
    var changed: () -> Void = {}
    private let coordinator: CoordinatorController
    private let window = RoomFloatingWindow(RoomFloatingWindow.gallery)
    private let state = RoomGalleryWindowState()
    private let card = RoomWindowCard()
    private let converter = RoomFrameConverter<CGImage> { LiveRoomGallery.image($0) }
    private let ownQueue = DispatchQueue(label: "rooms.gallery.own", qos: .userInitiated)
    private var makingOwn = false
    private var model: RoomModel?
    private var keep: (UUID, Bool) -> Void = { _, _ in }
    private var room: UUID?
    private var kept = false
    private var order = RoomGalleryOrder()
    /// The room's own rule for who is talking.
    private var auto = RoomAuto()
    private var clock: RoomsSeenTicks?
    private var page = 0
    /// Where it was before it filled its display.
    private var unfilled: CGRect?
    private var opening = false

    nonisolated private static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        var made: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made)
        return made
    }

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        card.panel = .gallery
        card.changed = { [weak self] in self?.changed() }
        window.closedByPerson = { [weak self] in self?.closed() }
    }

    func wire(_ actions: inout RoomActions) {
        actions.gallery.show = { [weak self] in
            guard let self else { return }
            if !self.kept {
                self.kept = true
                self.save()
            }
            if self.window.isUp { self.window.front() } else { self.changed() }
        }
        actions.gallery.close = { [weak self] in
            self?.window.did("Close")
            self?.close()
        }
        actions.gallery.page = { [weak self] number in
            guard let self else { return }
            self.page = number
            self.refresh()
        }
        actions.gallery.fill = { [weak self] in
            self?.window.did("fill the display")
            self?.fill()
        }
    }

    func write(into model: inout RoomModel) { model.galleryIsOut = window.isUp }

    /// `opened`: the presses the window's own menus and card make.
    func present(_ m: RoomModel, actions: RoomActions, opened: RoomActions) {
        keep = actions.gallery.keep
        if room != m.room.id {
            stop()
            room = m.room.id
            kept = m.room.setup?.gallery == true
            (order, auto, page, unfilled) = (RoomGalleryOrder(), RoomAuto(), 0, nil)
        }
        model = m
        let wanted = RoomGalleryRules.wanted(someone: RoomGalleryRules.offered(m), kept: kept)
        if wanted != window.isUp && !opening {
            if wanted { open() } else { stop() }
            // The buttons fill or empty; a turn later, as this is inside a draw.
            DispatchQueue.main.async { [weak self] in self?.changed() }
        }
        guard window.isUp else { return }
        state.actions = card.actions(opened, room: m)
        let drawn = card.model(m)
        if state.model != drawn { state.model = drawn }
        refresh()
    }

    private func open() {
        opening = true
        defer { opening = false }
        window.show(AnyView(RoomGalleryWindowRoot(state: state)))
        clock?.stop()
        clock = window.panelWindow.map {
            RoomsSeenTicks($0, every: 1.0 / 15, unseen: { [weak self] in self?.letGo() }) { [weak self] in
                self?.refresh()
            }
        }
    }

    /// The room closed: the window goes, and what was chosen stays.
    func end() {
        stop()
        (model, room) = (nil, nil)
    }

    private func close() {
        putBackSize()
        window.close()
        closed()
    }

    private func closed() {
        kept = false
        save()
        stop()
        changed()
    }

    private func save() { if let room { keep(room, kept) } }

    private func stop() {
        putBackSize()
        window.close()
        card.forget()
        state.model = nil
        guard clock != nil else { return }
        clock?.stop()
        clock = nil
        letGo()
        state.people = []
        LiveRoomStore.shared(coordinator).reacting.sees("gallery", [])
    }

    /// Nobody can see it: nothing is asked for or kept.
    private func letGo() {
        converter.reset()
        makingOwn = false
        if !state.pictures.all.isEmpty { state.pictures.all = [:] }
        LiveRoomStore.shared(coordinator).reacting.sees("gallery", [])
        ask([])
    }

    private func fill() {
        guard let panel = window.panelWindow, let visible = panel.screen?.visibleFrame else { return }
        if RoomGalleryRules.isFilled(panel.frame, visible) {
            panel.setFrame(RoomGalleryRules.unfilled(unfilled, visible: visible), display: true)
            unfilled = nil
        } else {
            unfilled = panel.frame
            panel.setFrame(visible, display: true)
        }
        panel.invalidateShadow()
        refresh()
    }

    /// The place it remembers is never the whole display.
    private func putBackSize() {
        guard let had = unfilled, let panel = window.panelWindow, let visible = panel.screen?.visibleFrame else { return }
        unfilled = nil
        if RoomGalleryRules.isFilled(panel.frame, visible) { panel.setFrame(had, display: false) }
    }

    private func ask(_ tiles: [(id: UInt32, tier: PeopleTier)]) {
        guard !tiles.elementsEqual(RoomPeopleScreenDemand.gallery, by: ==) else { return }
        RoomPeopleScreenDemand.gallery = tiles
        coordinator.syncDirectorFeed()
    }

    private func refresh() {
        guard let model, let panel = window.panelWindow, RoomsSeenTicks.isSeen(panel) else { return }
        if let visible = panel.screen?.visibleFrame {
            let filled = RoomGalleryRules.isFilled(panel.frame, visible)
            if state.filled != filled { state.filled = filled }
        }
        // A card is up: no tile is drawn.
        if card.person != nil && !window.isOut { return letGo() }
        let now = ProcessInfo.processInfo.systemUptime
        let everyone = RoomPeopleWindowRules.people(model, talking: [])
        var numbers: [String: UInt32] = [:]
        for person in everyone where !person.isYou {
            numbers[person.id] = RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID)
        }
        let muted = Set(everyone.filter { $0.isMuted && !$0.isYou }.compactMap { numbers[$0.id] })
        let sounding = (coordinator.program?.roomSounding() ?? []).subtracting(muted)
        let heard = auto.step(RoomAuto.Inputs(others: Array(numbers.values),
                                              sounding: sounding.subtracting([SpeakerDwell.owner])), now: now).talking
        var talking = Set(numbers.filter { heard.contains($0.value) }.map(\.key))
        if model.micOn && sounding.contains(SpeakerDwell.owner), let you = everyone.first(where: \.isYou) {
            talking.insert(you.id)
        }

        let (perPage, pages) = RoomGalleryRules.paged(everyone.count, in: state.area)
        page = max(0, min(page, pages - 1))
        let line = order.step(everyone.map { (id: $0.id, hasCamera: $0.hasCamera) }, talking: talking,
                              perPage: perPage, now: now)
        let shown = RoomGalleryRules.page(line, page, of: perPage).compactMap { id -> RoomPeopleScreenPerson? in
            guard var person = everyone.first(where: { $0.id == id }) else { return nil }
            person.isTalking = talking.contains(id)
            return person
        }
        if state.page != page { state.page = page }
        if state.pages != pages { state.pages = pages }
        if state.perPage != perPage { state.perPage = perPage }
        if state.people != shown { state.people = shown }
        LiveRoomStore.shared(coordinator).reacting.sees("gallery", window.isUp ? Set(shown.map(\.id)) : [])

        let area = CGSize(width: state.area.width,
                          height: state.area.height - (pages > 1 ? RoomGalleryRules.footer : 0))
        let places = RoomGalleryRules.places(shown.count, perPage: pages > 1 ? perPage : shown.count, in: area)
        let scale = panel.backingScaleFactor
        // The call's guests are asked for, the talking first; a direct guest's picture comes by itself.
        let asked = zip(shown, places).filter { $0.0.hasCamera && $0.0.id.hasPrefix("zoom:") }
            .sorted { $0.0.isTalking && !$1.0.isTalking }
        ask(asked.compactMap { person, place in
            numbers[person.id].map { (id: $0, tier: RoomPeopleScreenDemand.tier(faceLines: place.height * scale)) }
        })
        draw(shown, numbers: numbers)
    }

    private func draw(_ shown: [RoomPeopleScreenPerson], numbers: [String: UInt32]) {
        let seen = shown.filter(\.hasCamera)
        for key in state.pictures.all.keys where !seen.contains(where: { $0.id == key }) { state.pictures.all[key] = nil }
        var wanted: [UInt32: String] = [:]
        for person in seen where !person.isYou { if let number = numbers[person.id] { wanted[number] = person.id } }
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
        if let you = seen.first(where: \.isYou), !makingOwn, let stage = coordinator.stage {
            makingOwn = true
            nonisolated(unsafe) let source = stage
            ownQueue.async { [weak self] in
                let picture = source.latestCameraPicture(slot: 0).flatMap { Self.image($0) }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.makingOwn else { return }
                        self.makingOwn = false
                        self.state.pictures.all[you.id] = picture
                    }
                }
            }
        }
    }
}
