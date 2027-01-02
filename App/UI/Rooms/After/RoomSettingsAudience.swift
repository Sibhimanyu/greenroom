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
        RoomAudienceLayoutChoices(page: page, actions: actions, openRoom: false)
    }
}

/// The audience screen\u{2019}s layouts with nothing to show yet: Room settings, and its card in Displays.
struct RoomAudienceLayoutChoices: View {
    let page: RoomSetupPage
    let actions: RoomActions
    /// The open room\u{2019}s Displays: a press is on the room, not only kept.
    let openRoom: Bool
    var resets = true
    /// The open room\u{2019}s Displays: what is got ready while the screen is up.
    var next = RoomAudienceNextShown()
    var pageShape: CGFloat = 16.0 / 9
    @State private var renaming: String?

    private var setup: RoomSetup { page.setup }
    private var chosen: RoomAudienceLayout { setup.audience.layout }
    private var own: RoomOwnActions { openRoom ? actions.own : actions.setup.own }

    private var staged: Bool { openRoom && next.live }

    var body: some View {
        if staged {
            RoomAudienceTop(next: next, pageShape: pageShape, returnTakes: renaming == nil,
                            take: actions.audience.takeNext) { AudiencePanel.livePreview?() }
            RoomAudienceSection(next: next, goBack: actions.audience.goBack)
        }
        RoomLayoutChoices(tiles: tiles, own: setup.ownLayouts, renaming: $renaming, save: own.rename)
        RoomLayoutFoot(tiles: tiles, make: { ask(copyOfChosen) },
                       reset: actions.layoutReset(setup, kept: !openRoom), resets: resets)
    }

    private func choose(_ layout: RoomAudienceLayout) {
        if staged { actions.audience.pressLayout(layout) }
        else if openRoom { actions.audience.choose(layout) }
        else { actions.setup.audienceLayout(layout) }
    }

    private var tiles: [RoomsTile] {
        let recording = setup.separateRecording ? setup.recordingLayout : nil
        let cards = RoomAudienceLayouts.cards(
            nil, chosen: chosen, own: setup.ownLayouts,
            never: RoomAudienceLayouts.never(separate: setup.separateRecording, questions: page.room.questionsOn),
            recording: RoomLayoutTiles.recordingDrawing(recording, own: setup.ownLayouts),
            picture: RoomPictureRules.forScreen(setup, page.pictures))
        return cards.map { card in
            var tile = RoomLayoutTiles.tile(card, chosen: card.layout == chosen) { choose(card.layout) }
            if staged {
                tile.next = next.ready?.layout == card.layout
                tile.state = card.layout == chosen ? "On now" : tile.next ? RoomRecordingNext.nextTitle : nil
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
                                 secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures,
                                 picture: RoomPictureRules.forScreen(setup, page.pictures)))
    }
}
