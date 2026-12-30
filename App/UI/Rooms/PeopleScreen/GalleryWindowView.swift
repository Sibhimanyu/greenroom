//
//  GalleryWindowView.swift
//  Greenroom Rooms
//
//  The Gallery window: everyone's picture in a grid, a page at a time, and a person's card in its place when one
//  is pressed. Plain values in.
//

import SwiftUI

@MainActor final class RoomGalleryWindowState: ObservableObject {
    /// This page's people only.
    @Published var people: [RoomPeopleScreenPerson] = []
    let pictures = RoomLivePictures()
    @Published var page = 0
    @Published var pages = 1
    @Published var perPage = 1
    @Published var filled = false
    /// The room, for the card and the menus.
    @Published var model: RoomModel?
    var actions = RoomActions()
    /// Where the pictures and the arrows go, as last drawn: how many fit comes from it.
    var area = CGSize(width: RoomGalleryRules.size.width - 24, height: RoomGalleryRules.size.height - 70)
}

struct RoomGalleryWindowRoot: View {
    @ObservedObject var state: RoomGalleryWindowState

    var body: some View {
        if let model = state.model {
            GalleryWindowPage(model: model, people: state.people, pictures: state.pictures, page: state.page,
                              pages: state.pages, perPage: state.perPage, filled: state.filled, actions: state.actions,
                              measured: { state.area = $0 })
        }
    }
}

struct GalleryWindowPage: View {
    let model: RoomModel
    let people: [RoomPeopleScreenPerson]
    var pictures = RoomLivePictures()
    var page = 0
    var pages = 1
    var perPage = 1
    var filled = false
    var actions = RoomActions()
    var measured: (CGSize) -> Void = { _ in }
    @Environment(\.roomsSeen) private var seen

    /// Shown to everyone: nothing is pressed on a person, and no card is up.
    private var isShown: Bool { seen?.look.out == true }
    private var card: RoomPerson? { isShown ? nil : model.openPerson }

    var body: some View {
        Group {
            if let card {
                PersonCard(person: card, actions: actions).padding(.horizontal, RoomsSpace.x1)
                    .padding(.bottom, RoomsSpace.x2)
            } else {
                grid
            }
        }
        .onChange(of: isShown) { _, shown in if shown && model.openPerson != nil { actions.closePerson() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsGround(Brand.quiet)
        .environment(\.roomsOnCard, true)
    }

    private var grid: some View {
        VStack(spacing: 0) {
            RoomWindowHeader(title: RoomPanel.gallery.title, putBack: nil, close: actions.gallery.close,
                             accessory: AnyView(fillButton))
                .padding(.leading, 6)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: actions.gallery.fill)
            GeometryReader { space in
                VStack(spacing: 0) {
                    tiles(in: CGSize(width: space.size.width,
                                     height: space.size.height - (pages > 1 ? RoomGalleryRules.footer : 0)))
                    if pages > 1 { turner }
                }
                .onChange(of: space.size, initial: true) { _, size in measured(size) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var fillButton: some View {
        RoomPanelButton(icon: filled ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        name: filled ? "Leave full display" : "Fill this display", action: actions.gallery.fill)
    }

    private func tiles(in area: CGSize) -> some View {
        let places = RoomGalleryRules.places(people.count, perPage: pages > 1 ? perPage : people.count, in: area)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(people, places)), id: \.0.id) { person, place in
                tile(person, place)
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
                    .transition(.opacity)
            }
        }
        .frame(width: area.width, height: max(area.height, 0), alignment: .topLeading)
        .animation(.easeInOut(duration: 0.25), value: people.map(\.id))
    }

    @ViewBuilder private func tile(_ person: RoomPeopleScreenPerson, _ place: CGRect) -> some View {
        let picture = LivePeopleTile(pictures: pictures, tile: PeopleTile(person: person, height: place.height,
                                                                          corner: RoomsCorner.tile,
                                                                          mirrored: person.isYou, short: true))
        picture.modifier(RoomPersonPress(person: isShown ? nil : model.people.first { $0.id == person.id },
                                         actions: actions, button: false))
    }

    private var turner: some View {
        HStack(spacing: RoomsSpace.x2) {
            arrow(RoomsSymbol.back, "Previous page", to: page - 1)
            if pages > RoomGalleryRules.mostDots {
                Text("\(page + 1) of \(pages)").font(.rooms(.small)).roomsQuietWords().monospacedDigit()
            } else {
                HStack(spacing: RoomsSpace.x1) {
                    ForEach(0..<pages, id: \.self) { number in
                        Button { actions.gallery.page(number) } label: {
                            Circle().fill(number == page ? Brand.ink : Brand.line).frame(width: 8, height: 8)
                                .frame(width: 16, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(number + 1) of \(pages)")
                        .accessibilityAddTraits(number == page ? .isSelected : [])
                    }
                }
            }
            arrow("chevron.right", "Next page", to: page + 1)
        }
        .frame(height: RoomGalleryRules.footer)
    }

    /// At the first and the last page there is no further, so no button: its place is kept.
    @ViewBuilder private func arrow(_ icon: String, _ name: String, to number: Int) -> some View {
        if number >= 0 && number < pages {
            RoomPanelButton(icon: icon, name: name) { actions.gallery.page(number) }
        } else {
            Color.clear.frame(width: 36, height: 34).accessibilityHidden(true)
        }
    }
}
