//
//  PeopleScreenView.swift
//  Greenroom Rooms
//
//  My second display: what you ticked, arranged by kind (`SecondDisplayLayout`). And the one tile of a person. Plain values in.
//  Everything here is the working kind (UI-RULES "Picture and working"), unless this display is being shared.
//

import SwiftUI

/// My second display: the ticked pieces in their fixed places. They are the room's own views, fully usable.
struct SecondDisplayView: View {
    let model: RoomModel
    let actions: RoomActions
    let people: RoomPeopleWindowContent
    var pictures = RoomLivePictures()
    /// The recording's panel, from whoever makes its live picture.
    var recording: AnyView? = nil
    /// This display is in the share: everyone sees it, so nothing on a person is pressed and nothing is only yours.
    var shared = false
    var appeared: (String) -> Void = { _ in }
    var left: (String) -> Void = { _ in }
    @State var choosing = false
    /// The arrangement on the screen now, kept while it is resized until the other is clearly better.
    @State private var stacked: Bool?
    @Environment(\.accessibilityReduceMotion) private var still

    private var pieces: [SecondPiece] { SecondDisplayRules.shown(model.audience?.ticked ?? []) }

    var body: some View {
        // In a window too small for it, the whole screen is drawn smaller: nothing is cut.
        GeometryReader { window in
            let scale = SecondDisplayLayout.fit(pieces, in: window.size, people: people.people.count,
                                                own: RoomMineLayouts.chosen(model.room.setup) != nil)
            screen
                .frame(width: window.size.width / scale, height: window.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: window.size.width, height: window.size.height, alignment: .topLeading)
        }
        .background { ZStack { Brand.ground; RoomWindowGrab() }.ignoresSafeArea() }
        .roomsBase()
    }

    private var screen: some View {
        let shown = pieces
        return GeometryReader { space in
            let mine = RoomMineLayouts.chosen(model.room.setup).map { RoomMineLayouts.places($0, in: space.size) }
            let arranged = SecondDisplayLayout.arrange(shown, in: space.size, people: people.people.count, wasStacked: stacked)
            ZStack(alignment: .topLeading) {
                ForEach(shown, id: \.self) { piece in
                    let place = mine?[piece] ?? arranged.places[piece] ?? .zero
                    card(piece)
                        .frame(width: place.width, height: place.height)
                        .offset(x: place.minX, y: place.minY)
                        // Day 5 D: who goes fades first, what stays glides, who comes fades in once there is room.
                        .transition(still ? .opacity.animation(.easeInOut(duration: 0.3)) : .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.94)).animation(.easeOut(duration: 0.3).delay(still ? 0 : 0.3)),
                            removal: .opacity.animation(.easeOut(duration: 0.15))))
                }
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
            .animation(still ? nil : .easeInOut(duration: 0.45).delay(0.1), value: shown)
            .onChange(of: arranged.stacked, initial: true) { _, new in stacked = new }
        }
        .overlay(alignment: .bottomTrailing) {
            // The button has the strip under the pieces to itself.
            Button { choosing = true } label: {
                RoomsIcon("square.grid.2x2").frame(width: 36, height: 36).background(Brand.quietDeep, in: Circle())
            }
            .buttonStyle(RoomsHoverStyle(corner: 18))
            .accessibilityLabel("Change what is here")
            .roomsTip("Change what is here", above: true)
            .padding(.trailing, SecondDisplayLayout.margin)
            .padding(.bottom, (SecondDisplayLayout.strip - 36) / 2)
        }
        .overlay {
            if choosing {
                SecondDisplayStep(ticked: model.audience?.ticked ?? [], questions: model.room.questionsOn,
                                  back: { choosing = false }) {
                    choosing = false
                    // A ready-made one: the room\u{2019}s own layout, if one was on, is put down.
                    actions.audience.pieces($0, nil)
                }
            }
        }
        .overlay { if !shared, let person = model.openPerson { card(of: person) } }
    }

    /// The side panel\u{2019}s own card of a person, over the pieces; a press beside it goes back.
    private func card(of person: RoomPerson) -> some View {
        ZStack {
            Brand.ink.opacity(0.18).contentShape(Rectangle()).onTapGesture { actions.closePerson() }
                .accessibilityHidden(true)
            PersonCard(person: person, actions: actions)
                .padding(RoomsSpace.x2)
                .frame(maxWidth: 380, maxHeight: 560)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
                .environment(\.roomsOnCard, true)
                .padding(SecondDisplayLayout.margin)
        }
    }

    /// Whoever is talking, large; nobody talking, the first of the others.
    @ViewBuilder private var speaker: some View {
        if let one = people.people.first(where: { $0.isTalking }) ?? people.people.first(where: { !$0.isYou })
            ?? people.people.first {
            GeometryReader { space in
                LivePeopleTile(pictures: pictures, tile: PeopleTile(person: one, height: space.size.height))
                    .modifier(RoomPersonPress(person: people.roster[one.id], actions: actions))
                    .frame(width: space.size.width, height: space.size.height)
            }
            .onAppear { appeared(one.id) }
            .onDisappear { left(one.id) }
            .id(one.id)
        }
    }

    /// One card for every piece: the same ground, margins and heading, as the side panel's (the recording's panel is one).
    @ViewBuilder private func card(_ piece: SecondPiece) -> some View {
        let shape = RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous)
        if piece == .recording {
            Group { if let recording { recording } }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Brand.quiet, in: shape)
                .clipShape(shape)
                .environment(\.roomsOnCard, true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(SecondDisplayRules.title(piece)).font(.rooms(.heading, weight: 640))
                    .accessibilityAddTraits(.isHeader)
                    .frame(minHeight: 44)
                    .padding(.leading, 14)
                    .padding(.bottom, RoomsSpace.x2)
                Group {
                    switch piece {
                    case .everyone:
                        PeoplePiece(content: people, fills: true, pictures: pictures, actions: actions,
                                    appeared: appeared, left: left)
                    case .speaker: speaker
                    case .list:
                        PeopleTab(model: shared ? RoomSeenRules.listForEveryone(model) : model, actions: actions,
                                  opensCards: !shared)
                    case .chat:
                        // In a short place the older lines fade out under the heading rather than being cut.
                        RoomChatView(model: model, actions: actions, fadesTop: true)
                    case .questions: QuestionsTab(model: model, actions: actions)
                    case .recording: EmptyView()
                    }
                }
                // A card as wide as the screen still reads as a column.
                .frame(maxWidth: piece == .everyone || piece == .speaker ? .infinity : SecondDisplayLayout.words.alone)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(SecondDisplayLayout.cardSides / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Brand.quiet, in: shape)
            .clipShape(shape)
            .environment(\.roomsOnCard, true)
        }
    }
}

/// Behind everything on a screen of yours: its empty parts move the window, as its top strip does.
struct RoomWindowGrab: NSViewRepresentable {
    private final class Grab: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            window.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> NSView { Grab(frame: .zero) }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// The live pictures of one window, apart from everything else it shows. A new frame goes straight to its tile's
/// layer; SwiftUI hears only when a picture comes, goes or changes its size, and then the tiles alone are drawn again.
/// A page that drew itself for every frame could lose a press on its buttons.
@MainActor final class RoomLivePictures: ObservableObject, LiveSurfaceSource {
    /// Still pictures, drawn by SwiftUI: what the renders and samples give.
    let all: [String: CGImage]
    /// Whose live picture there is, and its size in pixels.
    @Published private(set) var sizes: [String: CGSize] = [:]
    private(set) var frames: [String: CVPixelBuffer] = [:]
    private var views: [String: NSHashTable<LiveSurfaceView>] = [:]

    init(_ all: [String: CGImage] = [:]) { self.all = all }

    func join(_ view: LiveSurfaceView, key: String) {
        for (other, table) in views where other != key { table.remove(view) }
        let table = views[key] ?? .weakObjects()
        views[key] = table
        table.add(view)
        if let frame = frames[key] { view.show(frame) }
    }

    /// The newest frames of some of them.
    func show(_ made: [String: CVPixelBuffer]) {
        var next = sizes
        for (id, frame) in made {
            frames[id] = frame
            next[id] = CGSize(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame))
            views[id]?.allObjects.forEach { $0.show(frame) }
        }
        if next != sizes { sizes = next }
    }

    /// Those no longer here lose theirs.
    func keep(_ ids: Set<String>) {
        guard sizes.keys.contains(where: { !ids.contains($0) }) else { return }
        frames = frames.filter { ids.contains($0.key) }
        sizes = sizes.filter { ids.contains($0.key) }
    }

    func clear() { keep([]) }
}

/// A person's tile with their live picture: the only view that is drawn again as pictures come and go. Pages pass
/// `RoomLivePictures` on and never observe it.
struct LivePeopleTile: View {
    @ObservedObject var pictures: RoomLivePictures
    let tile: PeopleTile

    var body: some View {
        var now = tile
        if tile.person.hasCamera {
            if pictures.sizes[tile.person.id] != nil { now.live = pictures }
            else { now.picture = pictures.all[tile.person.id] }
        }
        return now
    }
}

/// One person: their picture, else their initials on their colour; the name, a mute mark, and a lit edge while
/// they talk. The people screen and the people window draw the same.
struct PeopleTile: View {
    let person: RoomPeopleScreenPerson
    var picture: CGImage? = nil
    /// Their picture as it moves, in place of `picture`.
    var live: RoomLivePictures? = nil
    let height: CGFloat
    var corner: CGFloat = 26
    var mirrored = false
    /// In a small window: the first name, and no words for a camera that the initials already show is off.
    var short = false
    /// Where a picture that does not fit is cut: 0 keeps its top, 0.5 its middle. Nil: its middle.
    var focus: CGFloat? = nil

    private var tag: String {
        short ? RoomChatRules.firstName(person.name) : (person.isYou ? person.name : person.label)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Color.clear
            .overlay {
                if let live {
                    RoomsLiveSurface(source: live, key: person.id, fit: .fill(fromTop: focus ?? 0.5),
                                     mirrored: mirrored, corner: corner)
                        .allowsHitTesting(false)
                } else if let picture, let focus {
                    RoomsFilledPicture(picture, fromTop: focus, mirrored: mirrored)
                } else if let picture {
                    RoomsFilledPicture(Image(decorative: picture, scale: 1), mirrored: mirrored)
                } else if height >= 76 {
                    // On a small tile the name would cover them: smaller and higher, and smaller still left out.
                    let small = height < 110
                    Text(person.initials).font(.system(size: min(60, height * (small ? 0.26 : 0.34)), weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .padding(.bottom, small ? height * 0.26 : height < 200 ? height * 0.12 : 0)
                }
            }
            .background(person.tint.color)
            .clipShape(shape)
            .overlay(alignment: .bottomLeading) {
                ScreenNameTag(name: tag,
                              font: .rooms(height < 110 ? .small : .body, weight: 600), muted: person.isMuted)
                    .padding(height < 64 ? RoomsSpace.x1 : height < 200 ? RoomsSpace.x2 : RoomsSpace.x4)
            }
            .overlay { if person.isTalking { shape.strokeBorder(Brand.live, lineWidth: 3) } }
            .overlay { RoomTileMarks(emoji: person.reaction, handUp: person.handUp, height: height) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(person.label + (person.isMuted ? ", muted" : "") + (person.isTalking ? ", talking" : "")
                                + (person.handUp ? ", hand raised" : "") + (person.reaction.map { ", reacted \($0)" } ?? ""))
    }
}

/// A name on a picture: the dark pill the room's own picture uses, readable over anything.
struct ScreenNameTag: View {
    let name: String
    let font: Font
    var scale: CGFloat = 1
    var muted = false

    var body: some View {
        HStack(spacing: 4 * scale) {
            if muted { Image(systemName: "mic.slash").accessibilityHidden(true) }
            Text(name).lineLimit(1)
        }
            .font(font).foregroundStyle(Brand.paper)
            .padding(.horizontal, 10 * scale).padding(.vertical, 4 * scale)
            .background(Brand.tagScrim, in: RoundedRectangle(cornerRadius: RoomsCorner.tag * scale, style: .continuous))
    }
}
