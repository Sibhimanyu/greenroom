//
//  RoomCallPicture.swift
//  Greenroom Rooms
//
//  The stand-in for a call's picture while a guest's video has not reached the program (the room normally
//  shows the program itself): the meeting kit's own video on the room's tiles, everyone equal, with the shared
//  screen above while someone shares. Alone, you fill it. No words or tags but the names. The recording keeps
//  its own path.
//

import AppKit
import Combine
import SwiftUI

struct RoomCallPicture: View {
    let coordinator: CoordinatorController
    /// Someone else is sharing their screen.
    let someoneShares: Bool
    /// Set while the room\u{2019}s picture is cropped to fill: what the control bar lies over at the bottom.
    var covered: CGFloat? = nil

    var body: some View {
        CallTiles(client: coordinator.zoomChatClient, reacting: LiveRoomStore.shared(coordinator).reacting,
                  someoneShares: someoneShares, covered: covered)
            .background(Brand.ground)
            .onAppear { RoomsOpening.shared.pictureIsUp() }
    }
}

private struct CallTiles: NSViewRepresentable {
    let client: ZoomMeetingSDKClient
    let reacting: RoomReacting
    let someoneShares: Bool
    let covered: CGFloat?

    func makeNSView(context: Context) -> RoomCallTilesView { RoomCallTilesView(client: client, reacting: reacting) }
    func updateNSView(_ view: RoomCallTilesView, context: Context) {
        view.someoneShares = someoneShares
        view.covered = covered
    }
    static func dismantleNSView(_ view: RoomCallTilesView, coordinator: ()) { view.stop() }
}

extension RoomCallTile: RoomMorphVideo {
    var morphHides: [NSView] { video.map { [$0] } ?? [] }
}

extension RoomCallTilesView: RoomMorphVideo {
    var morphHides: [NSView] { share.subviews }
}

/// One rounded tile: the name's colour and initials, the video cropped to fill over them, the name pill on top.
@MainActor fileprivate final class RoomCallTile: NSView {
    private let under = NSHostingView(rootView: AnyView(EmptyView()))
    private let pill = NSHostingView(rootView: AnyView(EmptyView()))
    /// Their emoji and hand, over the video.
    private let marks = NSHostingView(rootView: AnyView(EmptyView()))
    fileprivate private(set) weak var video: NSView?
    private var drawn: (RoomPeopleScreenPerson, CGFloat, Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = RoomsCorner.tile
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        under.sizingOptions = []
        addSubview(under)
        addSubview(pill)
        marks.sizingOptions = []
        addSubview(marks)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The video is 16 by 9: large enough to cover the tile, the overflow clipped.
    static func covering(_ tile: CGSize) -> CGSize {
        let width = max(tile.width, tile.height * 16 / 9)
        return CGSize(width: width, height: width * 9 / 16)
    }

    /// `covered`: non-nil while the tile fills the cropped picture; the name and marks clear the bar and corners.
    func show(_ person: RoomPeopleScreenPerson, video new: NSView?, covered hidden: CGFloat? = nil) {
        let inset = hidden == nil ? 0 : RoomMarkPlace.clear
        let lift = hidden ?? 0
        if video !== new {
            video?.removeFromSuperview()
            video = new
        }
        if let new {
            let size = Self.covering(bounds.size)
            if new.superview !== self { addSubview(new, positioned: .below, relativeTo: pill) }
            new.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                               width: size.width, height: size.height)
        }
        under.frame = bounds
        // Not flipped: y is from the bottom.
        marks.frame = NSRect(x: inset, y: inset + lift, width: max(bounds.width - 2 * inset, 0),
                             height: max(bounds.height - 2 * inset - lift, 0))
        marks.rootView = AnyView(RoomTileMarks(emoji: person.reaction, handUp: person.handUp, height: marks.frame.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        layer?.borderWidth = person.isTalking ? 3 : 0
        layer?.borderColor = NSColor(Brand.live).cgColor
        let covered = new != nil
        if drawn?.0 != person || drawn?.1 != bounds.height || drawn?.2 != covered {
            drawn = (person, bounds.height, covered)
            var bare = person
            (bare.reaction, bare.handUp) = (nil, false)
            under.rootView = AnyView(PeopleTile(person: bare, height: bounds.height, corner: 0, short: true))
            pill.rootView = AnyView(ScreenNameTag(name: person.name, font: .rooms(.small, weight: 600),
                                                  muted: person.isMuted))
        }
        pill.isHidden = !covered
        pill.frame = NSRect(origin: NSPoint(x: RoomsSpace.x2 + inset, y: RoomsSpace.x2 + inset + lift), size: pill.fittingSize)
    }
}

@MainActor fileprivate final class RoomCallTilesView: NSView {
    /// More than this and the rest show their initials.
    private static let videos = 16
    private let client: ZoomMeetingSDKClient
    private var tiles: [UInt32: RoomCallTile] = [:]
    fileprivate let share = NSView()
    private var timer: Timer?
    private let reacting: RoomReacting
    private var watching: AnyCancellable?
    var covered: CGFloat? { didSet { if covered != oldValue { tick() } } }
    var someoneShares = false { didSet { if someoneShares != oldValue { tick() } } }

    init(client: ZoomMeetingSDKClient, reacting: RoomReacting) {
        self.client = client
        self.reacting = reacting
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        share.wantsLayer = true
        share.layer?.cornerRadius = RoomsCorner.tile
        share.layer?.masksToBounds = true
        share.layer?.backgroundColor = NSColor(Brand.night).cgColor
        addSubview(share)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // An emoji or a hand is drawn at once, not at the next second.
        watching = reacting.$reactions.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.tick() }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        tick()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        watching = nil
        reacting.sees("call", [])
        client.releaseViewVideo(of: .gallery)
        client.releaseViewVideo(of: .selfView)
        client.shareViewer.releaseElement()
    }

    private func tick() {
        guard timer != nil, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        let roster = client.meetingRoster()
        // Guests first, you last; alone, you are the whole picture.
        let people = roster.filter { !$0.isMyself } + roster.filter(\.isMyself)

        var area = bounds
        share.isHidden = !someoneShares
        if someoneShares {
            let height = (bounds.height * 0.7).rounded()
            share.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
            if let view = client.shareViewer.stageView(frame: share.bounds) {
                if view.superview !== share { share.addSubview(view) }
                view.frame = share.bounds
                client.shareViewer.renderIfReady()
            }
            area = NSRect(x: 0, y: height + RoomsSpace.x2, width: bounds.width,
                          height: max(bounds.height - height - RoomsSpace.x2, 0))
        } else {
            client.shareViewer.releaseElement()
        }

        let places: [CGRect] = people.count == 1 && !someoneShares
            ? [CGRect(origin: .zero, size: area.size)]
            : RoomPeopleScreenContent.places(people.count, in: area.size, gap: RoomsSpace.x2)
        let scale = window?.backingScaleFactor ?? 2
        var seen: Set<UInt32> = []
        var keep: Set<ViewVideoKey> = []
        var withVideo = 0
        for (person, place) in zip(people, places) {
            seen.insert(person.id)
            let tile = tiles[person.id] ?? {
                let made = RoomCallTile(frame: .zero)
                tiles[person.id] = made
                addSubview(made)
                return made
            }()
            tile.frame = place.offsetBy(dx: area.minX, dy: area.minY)
            var video: NSView?
            if person.videoOn && (person.isMyself || withVideo < Self.videos) {
                let key = person.isMyself ? ViewVideoKey(view: .selfView, slot: .selfView)
                    : ViewVideoKey(view: .gallery, slot: .user(person.id))
                if !person.isMyself { withVideo += 1 }
                keep.insert(key)
                let tier: VideoTier = people.count <= 2 ? .p360 : people.count <= 17 ? .p180 : .p90
                video = client.viewVideoView(key, userID: person.id, frame: NSRect(origin: .zero, size: RoomCallTile.covering(place.size)),
                                             tier: tier, scale: scale)
            }
            let name = person.isMyself ? "You" : RoomChatRules.firstName(person.name)
            tile.show(RoomPeopleScreenPerson(id: "\(person.id)", name: name, hasCamera: video != nil,
                                             isTalking: person.isTalking, tint: RoomPersonColours.shared.tint(for: person.name),
                                             isMuted: person.isMuted, isYou: person.isMyself,
                                             reaction: reacting.reactions.byPerson[person.isMyself ? "you" : "zoom:\(person.id)"]?.emoji,
                                             handUp: reacting.reactions.hand("zoom:\(person.id)") != nil),
                      video: video, covered: covered)
        }
        reacting.sees("call", Set(people.map { $0.isMyself ? "you" : "zoom:\($0.id)" }))
        for (id, tile) in tiles where !seen.contains(id) {
            tile.removeFromSuperview()
            tiles[id] = nil
        }
        client.releaseViewVideo(of: .gallery, keeping: keep)
        client.releaseViewVideo(of: .selfView, keeping: keep)
        client.checkViewVideoDrawing()
    }
}
