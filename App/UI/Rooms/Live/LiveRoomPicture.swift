//
//  LiveRoomPicture.swift
//  Greenroom Rooms
//
//  The room's live picture: the program as the Stage console shows it, asked for only while it is on screen and no
//  page lies over it (`roomsPictureCovered`). The last image stays, so coming back never flashes.
//

import AppKit
import SwiftUI

struct LiveRoomPicture: View {
    let coordinator: CoordinatorController
    @ObservedObject private var feed: ProgramPreviewFeed
    /// It has had a picture: that one may stay up while there is none.
    @State private var had = false
    /// This picture\u{2019}s own word to `LiveRoomPictureDemand`.
    @State private var token = UUID()

    private let mine: Bool

    /// The call's own video over the program, while a guest's has not reached it.
    let callVideo: Bool
    let someoneShares: Bool
    /// The room\u{2019}s own picture: emoji and hands are laid over the people in it.
    var marks = false
    @Environment(\.roomsPictureCovered) private var covered
    @Environment(\.displayScale) private var displayScale
    @Environment(\.roomsPictureSeen) private var seen
    @State private var size = CGSize.zero

    /// `mine`: your own view, which stays as it is whatever the recording is set to; otherwise the recorded picture.
    init(coordinator: CoordinatorController, mine: Bool = false, callVideo: Bool = false, someoneShares: Bool = false,
         marks: Bool = false) {
        self.marks = marks
        self.coordinator = coordinator
        self.mine = mine
        self.callVideo = callVideo
        self.someoneShares = someoneShares
        feed = (mine ? coordinator.myViewPreview : coordinator.consolePreview).feed
    }

    var body: some View {
        // The last picture stays while the engine changes under the room, so it never goes blank.
        ProgramPicture(feed: feed, keeps: had) { EmptyView() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The picture of the window taken for the bar cannot see the video: it is put in from here.
            .background { if !callVideo { RoomMorphMark(kind: .live({ [weak feed] in feed?.lastImage })) } }
            // Over it, never instead of it: the program keeps a watcher, so the guest's video can still arrive.
            .overlay {
                if callVideo {
                    // Cropped to fill, the call\u{2019}s tiles take the part that can be seen, not the whole picture.
                    RoomCallPicture(coordinator: coordinator, someoneShares: someoneShares, covered: seen?.covered)
                        .frame(width: seen?.frame.width, height: seen?.frame.height)
                }
            }
            .overlay {
                if marks && !callVideo && !covered {
                    RoomProgramMarks(coordinator: coordinator, store: LiveRoomStore.shared(coordinator))
                }
            }
            .onChange(of: feed.shape, initial: true) { _, shape in
                guard shape != nil else { return }
                had = true
                RoomsOpening.shared.pictureIsUp()
            }
            // Drawn only while the window can be seen, or the sharing bar shows it.
            .background(WindowVisibility { [token] in LiveRoomPictureDemand.shared.windowSeen(token, $0) })
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size = $0; sharpen(mine) }
            .onChange(of: displayScale) { _, _ in sharpen(mine) }
            .onAppear { ask(mine) }
            .onChange(of: mine) { _, mine in ask(mine) }
            .onChange(of: covered) { _, _ in ask(mine) }
            .onDisappear { LiveRoomPictureDemand.shared.pictureGone(token) }
    }

    private func ask(_ mine: Bool) {
        if covered { LiveRoomPictureDemand.shared.pictureGone(token) }
        else {
            LiveRoomPictureDemand.shared.pictureShown(token, mine: mine, coordinator)
            sharpen(mine)
        }
    }

    private func sharpen(_ mine: Bool) {
        guard !covered, size.width > 0 else { return }
        let pixels = RoomPictureWidth.drawn(in: size, scale: displayScale)
        LiveRoomPictureDemand.shared.pictureDrawn(token, pixels: pixels, mine: mine, coordinator)
    }
}

/// The label over the tile of what participants get, where the program drew it (`RoomScreenBox.tile`).
struct LiveRoomParticipantsTile: View {
    let open: () -> Void
    @ObservedObject private var places = RoomScreenBox.shared

    var body: some View {
        if let place = places.tile { RoomParticipantsLabel(place: place, open: open) }
    }
}

/// Emoji and hands over the people the program drew (`RoomScreenBox.people`).
private struct RoomProgramMarks: View {
    let coordinator: CoordinatorController
    @ObservedObject var store: LiveRoomStore
    @ObservedObject private var places = RoomScreenBox.shared
    @Environment(\.roomsPictureSeen) private var seen

    var body: some View {
        let tiles = tiles
        GeometryReader { space in
            ForEach(tiles, id: \.person.id) { tile in
                let shown = shown(tile.place, in: space.size)
                RoomTileMarks(emoji: tile.person.reaction, handUp: tile.person.hand != nil,
                              height: shown.place.height, nameZone: shown.nameZone)
                    .frame(width: shown.place.width, height: shown.place.height)
                    .offset(x: shown.place.minX, y: shown.place.minY)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: tiles.map(\.person.id), initial: true) { _, ids in store.reacting.sees("picture", Set(ids)) }
        .onDisappear { store.reacting.sees("picture", []) }
    }

    /// Where the marks of one tile go, in this view\u{2019}s points (the whole picture), and what the program\u{2019}s own
    /// name, along the tile\u{2019}s bottom, takes of it.
    private func shown(_ tile: CGRect, in picture: CGSize) -> (place: CGRect, nameZone: CGFloat) {
        guard let seen else {
            let place = CGRect(x: tile.minX * picture.width, y: tile.minY * picture.height,
                               width: tile.width * picture.width, height: tile.height * picture.height)
            return (place, max(place.height * 0.16, 26))
        }
        let place = RoomMarkPlace.place(tile: tile, in: seen)
        return (place.offsetBy(dx: (picture.width - seen.frame.width) / 2, dy: (picture.height - seen.frame.height) / 2),
                RoomMarkPlace.nameZone(tile: tile, in: seen, place: place))
    }

    private var tiles: [(person: RoomPerson, place: CGRect)] {
        guard let people = store.current?.people else { return [] }
        return people.compactMap { person in
            let number = person.isYou ? SpeakerDwell.owner
                : RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID)
            return number.flatMap { places.people[$0] }.map { (person, $0) }
        }
    }
}
