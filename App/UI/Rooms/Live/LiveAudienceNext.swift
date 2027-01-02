//
//  LiveAudienceNext.swift
//  Greenroom Rooms
//
//  Next for the audience screen on the engine (plans/rooms/briefs/jan-2-audience-next.md): the presses
//  (`RoomAudienceStaging`) and the small live picture of what is next. The picture is made by a second
//  `LiveAudiencePicture`, the screen\u{2019}s own code with nowhere to put it but here, and only while somebody can see it.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import SwiftUI

@MainActor final class LiveAudienceNext {
    private let coordinator: CoordinatorController
    private let screen: LiveAudiencePicture
    var changed: () -> Void = {}
    private(set) var staging = RoomAudienceStaging()
    /// As the room was last drawn: a press is read against these.
    private var live = false
    private var show = RoomAudienceShow()
    private var picture: String?
    private var own: [RoomOwnLayout] = []
    private var pictures: [RoomPictureItem] = []
    private var put: (RoomAudienceChoice) -> Void = { _ in }
    private var panelShown = false

    private var preview: LiveAudiencePicture?
    private var page: RoomAudienceFeed.Content?
    private var watchers: Set<ObjectIdentifier> = []
    private let newest = Newest()
    private weak var attached: ProgramCompositor?
    private var guests: [UInt32: (time: Int64, picture: CIImage)] = [:]
    private var pool: (size: CGSize, pool: StageBufferPool?) = (.zero, nil)
    private var made: (at: TimeInterval, frame: CVPixelBuffer)?
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(coordinator: CoordinatorController, screen: LiveAudiencePicture) {
        self.coordinator = coordinator
        self.screen = screen
    }

    // MARK: Presses

    /// After whoever wires `audience.put`.
    func wire(_ a: inout RoomActions) {
        put = a.audience.put
        a.audience.pressLayout = { [weak self] layout in
            self?.act { $0.press(RoomAudienceChoice(layout: layout), title: $1.title(layout), on: $1.on, live: $1.live) }
        }
        a.audience.pressPicture = { [weak self] id in
            self?.act { $0.press(.picked(id, over: $1.show), title: $1.name(id), on: $1.on, live: $1.live) }
        }
        a.audience.stage = { [weak self] layout in
            self?.act { $0.stage(RoomAudienceChoice(layout: layout), title: $1.title(layout), on: $1.on, live: $1.live) }
        }
        a.audience.takeNext = { [weak self] in self?.act { $0.take(on: $1.on) } }
        a.audience.goBack = { [weak self] in self?.act { staging, _ in staging.goBack() } }
        a.audience.clearNext = { [weak self] in self?.act { staging, _ in staging.clear(); return nil } }
        a.audience.keepLayout = { [weak self] old in
            guard let self, self.staging.keep(old, title: old.name, layout: self.show.layout, picture: self.picture,
                                              live: self.live) else { return }
            self.screen.held = self.staging.held
            self.changed()
        }
    }

    /// A picture added in the panel: ready in Next while the screen is up. False: put it up as anywhere else.
    func take(picture id: String) -> Bool {
        guard live else { return false }
        // The shelf has it before the room is drawn again.
        _ = staging.stage(.picked(id, over: show), title: name(id), on: on, live: true)
        changed()
        return true
    }

    private func act(_ body: (inout RoomAudienceStaging, LiveAudienceNext) -> RoomAudienceChoice?) {
        var staged = staging
        let up = body(&staged, self)
        staging = staged
        screen.held = staging.held
        if let up { put(up) }
        changed()
    }

    private var on: RoomNext<RoomAudienceChoice>.On { staging.on(show.layout, picture: picture) }
    private func title(_ layout: RoomAudienceLayout) -> String { RoomAudienceLayouts.title(layout, own: own) }
    private func name(_ id: String) -> String {
        // A picture just added is not in the list as last drawn: it is the next one.
        RoomPictureRules.name(pictures.firstIndex { $0.id == id } ?? pictures.count)
    }

    // MARK: The room

    /// Writes the panel\u{2019}s part of Next, and draws its picture again where somebody looks. After the screen was written.
    func write(into audience: inout RoomAudience, from m: RoomModel, facts: RoomAudienceFacts, live isLive: Bool,
               talking: Set<String>, shape: CGSize?) {
        live = isLive
        show = audience.show
        picture = audience.picture
        pictures = audience.pictures
        own = m.room.setup?.ownLayouts ?? []
        let waited = staging.next.waiting
        staging.update(live: live, layout: show.layout, picture: picture, own: own, pictures: pictures.map(\.id),
                       separate: m.separate != nil, now: ProcessInfo.processInfo.systemUptime)
        screen.held = staging.held
        // Nothing else may draw the room again when the wait is over.
        if staging.next.waiting, !waited {
            DispatchQueue.main.asyncAfter(deadline: .now() + RoomNext<RoomAudienceChoice>.wait + 0.05) { [weak self] in self?.changed() }
        }
        audience.next = staging.shown(live: live)
        guard live, let ready = staging.next.ready, !watchers.isEmpty else { return rest() }
        let first = preview == nil
        let drawing = preview ?? LiveAudiencePicture(coordinator: coordinator)
        if first {
            drawing.next = { [weak self] in self?.page = $0 }
            drawing.again = { [weak self] in self?.changed() }
            preview = drawing
        }
        var wanted = screen.show
        wanted.layout = ready.layout
        drawing.adopt(screen, show: wanted, first: first)
        var shown = audience
        shown.picture = ready.picture ?? audience.picture
        var facts = facts
        facts.picture = shown.picture != nil
        drawing.write(into: &shown, from: m, facts: facts, on: true, talking: talking, display: shape)
        askForPeople()
    }

    /// The panel was closed: Next goes with it.
    func present(shown: Bool) {
        defer { panelShown = shown }
        guard panelShown, !shown, staging.next.ready != nil || staging.next.gone != nil else { return }
        staging.clear()
        changed()
    }

    /// The room closed.
    func close() {
        staging = RoomAudienceStaging()
        screen.held = nil
        live = false
        panelShown = false
        rest()
    }

    /// Nothing is drawn, asked for or kept for the picture.
    private func rest() {
        preview?.close()
        preview = nil
        page = nil; made = nil; guests = [:]
        attach(nil)
        askForPeople()
    }

    /// The people in it, asked for behind everyone on air.
    private func askForPeople() {
        var wanted: [PeopleFeedRules.Drawn] = []
        if let page {
            let scale = RoomAudienceNextDraw.size(of: page.size).height / page.size.height
            wanted = page.slots.compactMap { slot in
                guard case .person(let id) = slot.source, id != RoomSecondTile.id else { return nil }
                return .init(id: id, height: slot.rect.height * scale)
            }
        }
        let own = page?.showsOwn == true && preview?.ownPeople == true
        guard wanted != RoomPeopleScreenDemand.next || own != RoomPeopleScreenDemand.nextOwn else { return }
        RoomPeopleScreenDemand.next = wanted
        RoomPeopleScreenDemand.nextOwn = own
        coordinator.syncDirectorFeed()
    }

    // MARK: The picture

    /// A view of it came into sight, or went.
    func watch(_ view: AnyObject, _ seen: Bool) {
        let had = watchers.isEmpty
        if seen { watchers.insert(ObjectIdentifier(view)) } else { watchers.remove(ObjectIdentifier(view)) }
        // Not while a view is being laid out.
        if had != watchers.isEmpty { DispatchQueue.main.async { [weak self] in self?.changed() } }
    }

    /// The picture now, made at most 10 times a second however many look. Nil until there is one.
    func frame() -> CVPixelBuffer? {
        guard var content = page else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let made, now - made.at < 0.095 { return made.frame }
        let program = coordinator.program
        attach(content.showsOwn ? program : nil)
        if content.showsOwn {
            guard let latest = newest.frame else { return made?.frame }
            content.own = { latest }
        }
        let filled = ProjectorRenderer.withGuests(content, frames: program?.newestPeopleFrames() ?? [:], held: &guests) {
            program?.newestSecondCamera()
        }
        let image = RoomAudienceFeed.compose(filled, screen: content.wantsScreen ? program?.projectorScreen() : nil,
                                             me: content.ownCamera?())
        let size = RoomAudienceNextDraw.size(of: content.size)
        if pool.size != size { pool = (size, StageBufferPool(size: size)) }
        guard let buffer = pool.pool?.make() else { return made?.frame }
        let scale = size.width / content.size.width
        context.render(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)), to: buffer,
                       bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        made = (now, buffer)
        return buffer
    }

    /// The program draws an own layout only while it is asked.
    private func attach(_ program: ProgramCompositor?) {
        guard program !== attached else { return }
        attached?.removeAudienceNextSink(newest)
        newest.drop()
        program?.addAudienceNextSink(newest)
        attached = program
    }

    private final class Newest: StageFrameSink {
        private let lock = NSLock()
        private var held: CVPixelBuffer?
        var frame: CVPixelBuffer? { lock.withLock { held } }
        func drop() { lock.withLock { held = nil } }
        func stageDidRender(_ frame: CVPixelBuffer, at time: CMTime) { lock.withLock { held = frame } }
    }
}

/// Next\u{2019}s picture in a panel: looked at 10 times a second, and only made while its window can be seen.
struct LiveAudienceNextPicture: NSViewRepresentable {
    let owner: LiveAudienceNext

    func makeNSView(context: Context) -> Looking { Looking(owner) }
    func updateNSView(_ view: Looking, context: Context) {}

    final class Looking: NSView {
        private weak var owner: LiveAudienceNext?
        private var timer: Timer?

        init(_ owner: LiveAudienceNext) {
            self.owner = owner
            super.init(frame: .zero)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            layer?.contentsGravity = .resizeAspect
            timer?.invalidate()
            timer = nil
            guard window != nil else { owner?.watch(self, false); return }
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
            look()
        }

        private func look() {
            let seen = RoomsSeenTicks.isSeen(window)
            owner?.watch(self, seen)
            guard seen, let frame = owner?.frame(), let surface = CVPixelBufferGetIOSurface(frame)?.takeUnretainedValue() else { return }
            layer?.contents = surface
        }
    }
}
