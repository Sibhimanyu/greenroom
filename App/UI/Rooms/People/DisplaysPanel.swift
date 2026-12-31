//
//  DisplaysPanel.swift
//  Greenroom Rooms
//
//  Displays: a card for each display that is here, a row for each one remembered, the presenters\u{2019} laptops, and
//  the page that gives one display one of the room\u{2019}s screens. Only here is a display called by its
//  name (day 28).
//

import SwiftUI

struct DisplaysPanel: View {
    enum Page: Equatable {
        case change(String)
        /// Blank, the picture and the chat lines of the audience screen.
        case controls
    }

    let model: RoomModel
    let actions: RoomActions
    var inWindow = false
    @State private var page: Page?

    init(model: RoomModel, actions: RoomActions, inWindow: Bool = false, page: Page? = nil) {
        self.model = model
        self.actions = actions
        self.inWindow = inWindow
        _page = State(initialValue: page)
    }

    private var audience: RoomAudience { model.audience ?? RoomAudience() }
    private var setup: RoomSetup { model.room.setup ?? RoomSetup() }
    private var recorded: [RoomRecordingViewRules.Tile]? {
        RoomLayoutTiles.recordingDrawing(model.separate?.mode, own: setup.ownLayouts)
    }
    private var lists: (here: [RoomDisplayCard], away: [RoomDisplayCard]) {
        RoomDisplaysRules.lists(audience.known, plugged: audience.displays, asking: audience.ask?.id)
    }

    var body: some View {
        switch page {
        // A laptop taking the screen leaves this Mac\u{2019}s audience page with nothing to change.
        case .controls? where !RoomDisplaysRules.laptopHasIt(audience):
            AudiencePanel(model: model, actions: actions, inWindow: inWindow, onBack: { page = nil })
        case .change(let id)?:
            if let card = (lists.here + lists.away).first(where: { $0.displayID == id }) {
                panel(card.name, back: { page = nil }) { change(card, id) }
            } else {
                panel(RoomDisplaysRules.title, back: nil) { overview }
            }
        default:
            panel(RoomDisplaysRules.title, back: nil) { overview }
        }
    }

    @ViewBuilder private func panel<Inside: View>(_ title: String, back: (() -> Void)?,
                                                  @ViewBuilder _ inside: () -> Inside) -> some View {
        let content = ScrollView {
            VStack(alignment: .leading, spacing: RoomsSpace.x3, content: inside)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], RoomsSpace.x1)
        }
        .scrollBounceBehavior(.basedOnSize)
        if inWindow {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                if let back {
                    RoomsLinkButton("Back to \(RoomDisplaysRules.title)", action: back)
                    Text(title).font(.rooms(.body, weight: 640)).lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                }
                content
            }
            .padding(.horizontal, RoomsSpace.x3)
        } else {
            RoomSidePanel(title: title, onBack: back, popOut: RoomPanelPopOut { actions.popOut(.audience) },
                          escapes: model.countdown == nil,
                          onClose: actions.audience.closeCard) { content }
        }
    }

    @ViewBuilder private var overview: some View {
        let (here, away) = lists
        let laptops = RoomDisplaysRules.laptopCards(audience, remembered: setup.laptop != nil)
        if audience.isMirrored && here.isEmpty {
            words(RoomAudienceRules.mirrored)
            QuietButton(RoomAudienceRules.mirroredButton, size: .small, action: actions.audience.openDisplaySettings)
        }
        // The question is asked in one place: here there is only a word that it is.
        if let ask = audience.ask { words("\(ask.name) is waiting for your answer.") }
        // By what they are for, as in Room settings: each with its layout, whichever display it is on or none.
        RoomSettingsDisplayList(page: model.settingsPage, actions: actions, known: audience.known, screensOnly: true, recorded: recorded,
                                windows: audience.mineWindows)
        Text(RoomDisplaysRules.displaysHeading).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            .padding(.horizontal, RoomsSpace.x1).accessibilityAddTraits(.isHeader)
        if here.isEmpty && away.isEmpty && laptops.isEmpty && audience.ask == nil && !audience.isMirrored {
            words(RoomDisplaysRules.empty)
        }
        ForEach(here) { card in
            RoomDisplayRow(card: card, screens: setup.myScreens, saysAway: false,
                           change: { if let id = card.displayID { page = .change(id) } })
            if card.show?.use == .audience && audience.laptop?.holdsScreen == true {
                MainButton(RoomDisplaysRules.useMyMac, fillsWidth: true) { actions.audience.useLaptop(nil) }
            }
        }
        ForEach(laptops) { laptop($0) }
        ForEach(away) { card in
            RoomDisplayRow(card: card, screens: setup.myScreens,
                           change: { if let id = card.displayID { page = .change(id) } },
                           forget: {
                               guard let id = card.displayID else { return }
                               RoomDisplayForget.ask(card.name) { actions.audience.forgetDisplay(id) }
                           })
        }
    }

    /// One display\u{2019}s page: the same tiles the question has.
    @ViewBuilder private func change(_ card: RoomDisplayCard, _ id: String) -> some View {
        RoomDisplayTiles(setup: setup, current: card.role, columns: inWindow ? 4 : 3, recorded: recorded) { role in
            actions.audience.give(id, role)
            page = nil
        }
        if card.isHere, card.show?.use == .audience, !RoomDisplaysRules.laptopHasIt(audience) {
            QuietButton(RoomDisplaysRules.screenControls, fillsWidth: true) { page = .controls }
        }
        if card.show?.use == .people { words(RoomDisplaysRules.privateFoot) }
    }

    private func laptop(_ card: RoomDisplayCard) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            RoomDisplayName(name: card.name, icon: "laptopcomputer")
            if !card.choices.isEmpty {
                RoomsSegments(items: card.choices.map { choice in
                    RoomsSegments.Item(title: choice.title, isChosen: choice == card.chosen) { press(choice, card) }
                }, fills: true)
            }
            if let line = card.line { words(line) }
            if let name = card.remind {
                HStack(spacing: RoomsSpace.x2) {
                    QuietButton("Remind \(name)", size: .small, action: actions.audience.remindLaptop)
                    QuietButton("Cancel", size: .small) { actions.audience.useLaptop(nil) }
                }
            }
            if card.takeBack {
                MainButton(RoomDisplaysRules.useMyMac, fillsWidth: true) { actions.audience.useLaptop(nil) }
            }
            if let chat = card.chat {
                SwitchRow(title: RoomAudiencePart.chat.title, isOn: chat) { actions.audience.press(.chat) }
            }
        }
        .modifier(RoomDisplayPlate(name: card.name))
    }

    private func press(_ choice: RoomDisplayChoice, _ card: RoomDisplayCard) {
        for send in RoomDisplaysRules.press(choice, on: card, audience) {
            switch send {
            case .laptop(let slot): actions.audience.useLaptop(slot)
            case .turnOffLaptop: actions.audience.turnOffLaptop()
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// My display\u{2019}s ready-made layouts, as tiles.
struct RoomMinePresets: View {
    let pieces: [SecondPiece]
    let questions: Bool
    /// The room\u{2019}s own layouts, after the ready-made ones; with one of them on, no ready-made one is marked.
    var own: [RoomsTile] = []
    let pick: ([SecondPiece]) -> Void

    var body: some View {
        let ready = RoomMinePreset.offered(questions: questions, pieces: pieces).map { preset in
            RoomsTile(id: preset.rawValue, title: preset.title,
                      chosen: !own.contains(where: \.chosen) && RoomMinePreset.matching(pieces) == preset,
                      drawing: AnyView(RoomScreenDrawing(second: preset.pieces))) { pick(preset.pieces) }
        }
        RoomsTileGrid(tiles: ready + own)
    }
}

/// My display\u{2019}s page: the ready-made layouts, the room\u{2019}s own, and "Make your own".
struct RoomMineTiles: View {
    let room: UUID
    let setup: RoomSetup
    let questions: Bool
    let fromSettings: Bool
    let pick: ([SecondPiece], String?) -> Void
    let own: RoomOwnActions
    let edit: (RoomLayoutEditRequest) -> Void
    var editing: String? = nil
    @State private var renaming: String?

    var body: some View {
        RoomMinePresets(pieces: setup.uses?.pieces ?? SecondPiece.first, questions: questions, own: tiles) {
            pick($0, nil)
        }
        if let layout = setup.ownLayouts.first(where: { $0.id == renaming }) {
            RoomLayoutNameField(layout: layout, save: { own.rename(layout.id, $0) }, done: { renaming = nil })
                .id(layout.id)
        }
        RoomMakeYourOwn { ask(nil) }
    }

    private var tiles: [RoomsTile] {
        let chosen = RoomMineLayouts.chosen(setup)?.id
        return setup.ownLayouts.compactMap { layout in
            let pieces = RoomMineLayouts.pieces(layout)
            if pieces.isEmpty { return nil }
            var tile = RoomLayoutTiles.tile(RoomRecordingViewRules.card(layout, mine: true), chosen: chosen == layout.id) {
                pick(pieces, layout.id)
            }
            tile.context = {
                RoomLayoutTiles.ownMenu(layout.id, own: setup.ownLayouts, actions: own, editing: editing,
                                        ask: { if case .edit(let kept) = $0 { ask(kept) } }, rename: { renaming = $0 })
            }
            return tile
        }
    }

    private func ask(_ kept: RoomOwnLayout?) {
        edit(RoomMineLayouts.request(kept, room: room, setup: setup, fromSettings: fromSettings))
    }
}

/// What a display shows, in small and true.
struct RoomDisplayDrawing: View {
    let use: ScreenUse
    let setup: RoomSetup
    /// The recording\u{2019}s layout, drawn where the audience sees what is recorded.
    var recorded: [RoomRecordingViewRules.Tile]? = nil

    var body: some View {
        Group {
            if use == .people, let own = RoomMineLayouts.chosen(setup) {
                RoomsLayoutDrawing(tiles: RoomRecordingViewRules.card(own, mine: true).tiles)
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            } else if use == .people {
                RoomScreenDrawing(second: setup.uses?.pieces ?? SecondPiece.first)
            } else if setup.audience.layout == .recording, let recorded {
                RoomsLayoutDrawing(tiles: recorded)
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            } else {
                switch setup.audience.layout {
                case .auto, .own:
                    RoomsLayoutDrawing(tiles: RoomAudienceLayouts.tiles(for: setup.audience.layout, own: setup.ownLayouts))
                        .aspectRatio(16.0 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
                case .room, .recording, .parts:
                    RoomScreenDrawing(audience: RoomSetupRules.wanted(setup))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}
