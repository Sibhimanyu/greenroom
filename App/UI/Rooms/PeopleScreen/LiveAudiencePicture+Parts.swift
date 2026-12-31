//
//  LiveAudiencePicture+Parts.swift
//  Greenroom Rooms
//
//  What goes into two of the page\u{2019}s places: the people, and a chosen layout\u{2019}s placeholder for a laptop.
//

import AppKit
import CoreImage
import Foundation

extension LiveAudiencePicture {
    /// Everybody, you first; beside a share, the few who spoke last.
    func people(_ m: RoomModel, _ lit: Set<RoomAudiencePart>, talking: Set<String>,
                        at time: TimeInterval) -> [RoomPeopleScreenPerson] {
        let you = RoomPeopleScreenPerson(id: "you", name: coordinator.zoomChatClient.myName ?? coordinator.roomFaces.ownerName,
                                         hasCamera: m.cameraOn, tint: .sage)
        var guests = RoomPeopleScreenContent.from(m, talking: []).people
        // Auto never puts you up: the hall sees you already. Beside the screen it is the one talking.
        if show.pick != nil, show.layout == .auto {
            return lit.contains(.sharedScreen) ? guests.filter { $0.id == auto.person } : guests
        }
        guard RoomAudienceRules.peopleAreAColumn(lit) else { return [you] + guests }
        let few = AudienceScreenLayout.faces(lit)
        // With room for one face, a guest before you: whoever looks at this screen can see you.
        let mine = m.cameraOn ? [you] : []
        let present = few == 1 ? guests + mine : mine + guests
        let ids = faces.step(present.map(\.id), talking: talking, slots: few, at: time)
        return ids.compactMap { id in present.first { $0.id == id } }
    }

    /// A chosen layout\u{2019}s placeholder where the shared screen is: a laptop that shows its own screen there has it under.
    func standIn(_ page: AudienceScreenContent, _ place: CGRect?) -> CIImage? {
        guard case .parts = show.layout, let place, page.parts.contains(.sharedScreen) else { return nil }
        return RoomPlaceholderArt.image(.screen, room: page.roomName, size: place.size).map { CIImage(cgImage: $0) }
    }
}

/// The ready-made page\u{2019}s chat messages over it, moving while they arrive. A timer only for the length of that.
@MainActor struct LiveAudienceChat {
    private var flow = RoomChatFlow()
    private var pieces: [String: CIImage] = [:]
    private var area = CGRect.zero, card = CGRect.zero
    private var shown = false
    /// The messages the page has room for.
    private(set) var inView: Set<String> = []
    private var clock: Timer?

    mutating func clear() {
        clock?.invalidate()
        self = LiveAudienceChat()
    }

    mutating func follow(_ page: AudienceScreenContent, tick: @escaping @MainActor () -> Void) {
        guard page.places.chat != nil || page.places.page == .chat else { clear(); return }
        let made = AudienceScreenView(content: page, layer: .under).chatPieces()
        // Another place or page: what is there already does not arrive.
        let new = made?.card ?? page.places.chat ?? CGRect(origin: .zero, size: page.page)
        if shown, new != card { clear() }
        card = new
        inView = Set(made?.items.map(\.id) ?? [])
        area = made?.area ?? area
        let now = ProcessInfo.processInfo.systemUptime
        flow.set(made?.items ?? [], at: now, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        shown = true
        let staying = Set(flow.frame(at: now).map(\.id))
        pieces = pieces.filter { staying.contains($0.key) }.merging(made?.images ?? [:]) { _, new in new }
        clock?.invalidate()
        guard flow.moving(at: now) else { return }
        let until = now + RoomChatFlow.seconds
        clock = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { timer in
            if ProcessInfo.processInfo.systemUptime >= until { timer.invalidate() }
            MainActor.assumeIsolated { tick() }
        }
    }

    func over(_ under: CIImage, page: AudienceScreenContent, alpha: CGFloat) -> CIImage {
        guard shown, !pieces.isEmpty else { return under }
        func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: page.page.height - r.maxY, width: r.width, height: r.height) }
        return RoomChatFlow.compose(flow.frame(at: ProcessInfo.processInfo.systemUptime), pieces, area: up(area), card: up(card),
                                    band: 24, over: under, alpha: alpha)
    }
}
