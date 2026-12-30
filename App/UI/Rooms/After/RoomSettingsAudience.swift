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
        if chosen == .room {
            white {
                Text(RoomAudienceLayouts.sameSentence).font(.rooms(.small))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
            }
            QuietButton(RoomAudienceLayouts.choose, icon: "rectangle.3.group", fillsWidth: true) {
                actions.setup.audienceLayout(.auto)
            }
        } else {
            RoomsTileGrid(tiles: audienceTiles)
            if let layout = setup.ownLayouts.first(where: { $0.id == renamingLayout }) {
                RoomLayoutNameField(layout: layout, save: { actions.setup.own.rename(layout.id, $0) },
                                    done: { renamingLayout = nil })
                    .id(layout.id)
            }
            RoomLayoutFoot(back: RoomAudienceLayouts.useRoom, spoken: "Show the room to the audience",
                           make: { askAudience(copyOfChosen) }, goBack: { actions.setup.audienceLayout(.room) })
                .frame(maxWidth: .infinity)
        }
    }

    private var audienceTiles: [RoomsTile] {
        let recording = setup.separateRecording ? setup.recordingLayout : nil
        let cards = RoomAudienceLayouts.cards(
            nil, chosen: chosen, own: setup.ownLayouts,
            never: RoomAudienceLayouts.never(separate: setup.separateRecording, questions: page.room.questionsOn),
            recording: RoomLayoutTiles.recordingDrawing(recording, own: setup.ownLayouts))
        return cards.map { card in
            // Picture with none yet asks for one.
            let asks = card.layout == .parts([.picture]) && page.pictures.isEmpty
            var tile = RoomLayoutTiles.tile(card, chosen: card.layout == chosen) {
                if asks { actions.pictures.add(.audience, false) { pictureNote = $0 } }
                else { actions.setup.audienceLayout(card.layout) }
            }
            tile.context = {
                RoomLayoutTiles.menu(card, lit: RoomSetupRules.wanted(setup), own: setup.ownLayouts, actions: actions.setup.own,
                                     editing: actions.editedLayout(), ask: askAudience, rename: { renamingLayout = $0 })
            }
            return tile
        }
    }

    private var copyOfChosen: RoomLayoutAsk {
        if case .own(let id) = chosen { return .make(.own(id)) }
        return .audience(RoomSetupRules.wanted(setup))
    }

    /// With no room open there is no telling what will be there: a screen and one other stand in.
    private func askAudience(_ ask: RoomLayoutAsk) {
        actions.editLayout(.make(ask, room: page.room.id, own: setup.ownLayouts, screen: true,
                                 others: page.recording?.people.count ?? 1, fromSettings: true,
                                 secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures,
                                 forAudience: true))
    }
}
