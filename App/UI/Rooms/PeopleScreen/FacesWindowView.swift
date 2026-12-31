//
//  FacesWindowView.swift
//  Greenroom Rooms
//
//  The Faces window (day 26): the popped-out window's header with the one-or-a-few switch, then the people screen's own
//  tiles, edge to edge. Plain values in.
//

import SwiftUI

@MainActor final class RoomFacesWindowState: ObservableObject {
    @Published var people: [RoomPeopleScreenPerson] = []
    let pictures = RoomLivePictures()
    @Published var onlyTalking = false
    /// How many in a row, and how many more there are than are shown.
    @Published var across = 1
    @Published var more = 0
    var actions = RoomActions()
}

struct RoomFacesWindowRoot: View {
    @ObservedObject var state: RoomFacesWindowState

    var body: some View {
        FacesWindowPage(people: state.people, pictures: state.pictures, onlyTalking: state.onlyTalking,
                        across: state.across, more: state.more, actions: state.actions)
    }
}

struct FacesWindowPage: View {
    let people: [RoomPeopleScreenPerson]
    var pictures = RoomLivePictures()
    var onlyTalking = false
    var across = 1
    var more = 0
    var actions = RoomActions()

    var body: some View {
        VStack(spacing: 0) {
            RoomWindowHeader(title: RoomPanel.faces.title, note: more > 0 ? "+\(more)" : nil, putBack: nil,
                             close: actions.faces.close, accessory: AnyView(toggle), titleMayGo: true)
                .padding(.leading, 6)
            GeometryReader { space in tiles(in: space.size) }
        }
        .padding(.horizontal, RoomFacesRules.inset)
        .padding(.bottom, RoomFacesRules.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsGround(Brand.quiet)
        .environment(\.roomsOnCard, true)
    }

    /// Says what a press does.
    private var toggle: some View {
        RoomPanelButton(icon: onlyTalking ? RoomsSymbol.people : RoomsSymbol.person,
                        name: onlyTalking ? "Show a few people" : "Active speaker only") {
            actions.faces.onlyTalking(!onlyTalking)
        }
    }

    private func tiles(in area: CGSize) -> some View {
        let places = RoomFacesRules.places(people.count, in: area, across: across)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(people, places)), id: \.0.id) { person, place in
                // A head is above the middle of its picture, so that is where a tile cuts least.
                LivePeopleTile(pictures: pictures, tile: PeopleTile(person: person, height: place.height, corner: RoomsCorner.tile,
                                                                   short: true, focus: 0.35))
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
                    .transition(.opacity)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.25), value: people.map(\.id))
    }
}
