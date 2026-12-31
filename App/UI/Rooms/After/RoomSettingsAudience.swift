//
//  RoomSettingsAudience.swift
//  Greenroom Rooms
//
//  Room settings' Audience screen: the Audience screen panel's layouts, with nothing open to show yet.
//

import SwiftUI

extension RoomSettingsView {
    private var chosen: RoomAudienceLayout { setup.audience.layout }

    /// Where the chosen layout puts things; a set of parts shows the room's picture on it too.
    @ViewBuilder var audienceDrawing: some View {
        switch chosen {
        case .auto, .own:
            RoomsLayoutDrawing(tiles: RoomAudienceLayouts.tiles(for: chosen, own: setup.ownLayouts))
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: Self.drawingHeight)
        case .room, .recording, .parts:
            RoomScreenDrawing(audience: RoomSetupRules.wanted(setup),
                              picture: page.pictures.first { $0.id == RoomPictureRules.forScreen(setup, page.pictures) })
                .frame(maxHeight: Self.drawingHeight)
        }
    }

    @ViewBuilder var audienceLayouts: some View {
        let words = RoomAudienceLayouts.kept(chosen, own: setup.ownLayouts, separate: setup.separateRecording)
        RoomLayoutWhy(title: words.title, sentence: words.sentence).padding(.horizontal, 14)
        RoomAudienceLayoutChoices(page: page, actions: actions, openRoom: false, note: $pictureNote)
    }
}

/// The audience screen\u{2019}s layouts with nothing to show yet: Room settings, and its card in Displays.
struct RoomAudienceLayoutChoices: View {
    let page: RoomSetupPage
    let actions: RoomActions
    /// The open room\u{2019}s Displays: a press is on the room, not only kept.
    let openRoom: Bool
    var columns: Int? = nil
    var resets = true
    @Binding var note: String?
    @State private var renaming: String?

    private var setup: RoomSetup { page.setup }
    private var chosen: RoomAudienceLayout { setup.audience.layout }
    private var own: RoomOwnActions { openRoom ? actions.own : actions.setup.own }

    var body: some View {
        RoomLayoutChoices(tiles: tiles, columns: columns, own: setup.ownLayouts, renaming: $renaming, save: own.rename)
        RoomLayoutFoot(tiles: tiles, make: { ask(copyOfChosen) },
                       reset: actions.layoutReset(setup, kept: !openRoom), resets: resets)
    }

    private func choose(_ layout: RoomAudienceLayout) {
        if openRoom { actions.audience.choose(layout) } else { actions.setup.audienceLayout(layout) }
    }

    private var tiles: [RoomsTile] {
        let recording = setup.separateRecording ? setup.recordingLayout : nil
        let cards = RoomAudienceLayouts.cards(
            nil, chosen: chosen, own: setup.ownLayouts,
            never: RoomAudienceLayouts.never(separate: setup.separateRecording, questions: page.room.questionsOn),
            recording: RoomLayoutTiles.recordingDrawing(recording, own: setup.ownLayouts))
        return cards.map { card in
            // Picture with none yet asks for one.
            let asks = card.layout == .parts([.picture]) && page.pictures.isEmpty
            var tile = RoomLayoutTiles.tile(card, chosen: card.layout == chosen) {
                if asks { actions.pictures.add(.audience, false) { note = $0 } }
                else { choose(card.layout) }
            }
            tile.context = {
                RoomLayoutTiles.menu(card, lit: RoomSetupRules.wanted(setup), own: setup.ownLayouts, actions: own,
                                     editing: actions.editedLayout(), ask: ask, rename: { renaming = $0 })
            }
            return tile
        }
    }

    private var copyOfChosen: RoomLayoutAsk {
        if case .own(let id) = chosen { return .make(.own(id)) }
        return .audience(RoomSetupRules.wanted(setup))
    }

    /// With no room open there is no telling what will be there: a screen and one other stand in.
    private func ask(_ ask: RoomLayoutAsk) {
        actions.editLayout(.make(ask, room: page.room.id, own: setup.ownLayouts, screen: true,
                                 others: page.recording?.people.count ?? 1, place: .audience, fromSettings: !openRoom,
                                 secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures))
    }
}
