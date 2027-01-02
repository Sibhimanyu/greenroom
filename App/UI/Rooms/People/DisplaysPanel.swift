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
    /// For pictures: the card that is open from the start.
    private let opened: RoomScreenRole?

    init(model: RoomModel, actions: RoomActions, inWindow: Bool = false, page: Page? = nil,
         opened: RoomScreenRole? = nil) {
        self.opened = opened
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
                .modifier(RoomAudienceEscape(next: audience.next, on: model.countdown == nil, clear: actions.audience.clearNext))
        }
    }

    @ViewBuilder private func panel<Inside: View>(_ title: String, back: (() -> Void)?,
                                                  @ViewBuilder _ inside: () -> Inside) -> some View {
        let content = RoomsCuedScroll {
            VStack(alignment: .leading, spacing: RoomsSpace.x3, content: inside)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], RoomsSpace.x1)
        }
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
                          escapes: model.countdown == nil && audience.next.ready == nil,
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
        RoomSettingsDisplayList(page: model.settingsPage, actions: actions, known: audience.known, opened: opened, screensOnly: true,
                                recorded: recorded,
                                windows: audience.mineWindows, audience: audience)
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
        RoomDisplayTiles(setup: setup, current: card.role, columns: inWindow ? 4 : 3, recorded: recorded,
                         picture: RoomPictureRules.forScreen(setup, model.settingsPage.pictures)) { role in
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

/// A page that scrolls, says when there is more below, and can be taken to one of its cards.
private struct RoomsCuedScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var wanted: CGFloat = 0
    @State private var given: CGFloat = 0

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wanted = $0 }
                    .environment(\.roomsScrollTop) { scroll.scrollTo($0, anchor: .top) }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { given = $0 }
            .modifier(RoomsMoreBelow(more: wanted > given + 1))
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// My display\u{2019}s ready-made layouts, as tiles: what a new display may be given.
struct RoomMinePresets: View {
    let pieces: [SecondPiece]
    let questions: Bool
    let pick: ([SecondPiece]) -> Void

    var body: some View {
        RoomsLayoutButtons(tiles: RoomMinePreset.offered(questions: questions, pieces: pieces).map { preset in
            RoomsTile(id: preset.rawValue, title: preset.title, chosen: RoomMinePreset.matching(pieces) == preset,
                      drawing: AnyView(RoomScreenDrawing(second: preset.pieces))) { pick(preset.pieces) }
        })
    }
}

/// One of your screens\u{2019} layouts: in the room\u{2019}s Displays and in Room settings.
struct RoomMineLayoutChoices: View {
    let screen: RoomMyScreen
    let page: RoomSetupPage
    let actions: RoomActions
    let openRoom: Bool
    var shape: CGFloat = 16.0 / 9
    var resets = true
    @State private var renaming: String?

    private var setup: RoomSetup { page.setup }
    private var own: RoomOwnActions { openRoom ? actions.own : actions.setup.own }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            RoomPanelSection(title: RoomRecordingViewRules.layoutsHeading,
                             reset: resets ? actions.layoutReset(setup, kept: !openRoom) : nil)
            RoomLayoutChoices(tiles: tiles, own: setup.ownLayouts, renaming: $renaming, save: own.rename,
                              make: { ask(nil) })
        }
    }

    private var tiles: [RoomsTile] {
        RoomMineLayouts.cards(screen, own: setup.ownLayouts, questions: page.room.questionsOn).map { card in
            let kept = setup.ownLayouts.first { $0.id == card.own }
            let drawing = kept.map {
                AnyView(RoomsLayoutDrawing(tiles: RoomRecordingViewRules.card($0, mine: true).tiles))
            } ?? AnyView(RoomScreenDrawing(second: card.pieces))
            var tile = RoomsTile(id: card.id, title: card.title, chosen: card.chosen,
                                 spoken: kept == nil ? nil : "\(card.title), your own layout", drawing: drawing) {
                actions.audience.editScreen(.layout(screen.id, card.pieces, own: card.own))
            }
            tile.own = kept != nil
            tile.context = {
                if let id = card.own {
                    return RoomLayoutTiles.ownMenu(id, own: setup.ownLayouts, actions: own,
                                                   editing: actions.editedLayout(),
                                                   ask: { if case .edit(let layout) = $0 { ask(layout) } },
                                                   rename: { renaming = $0 })
                }
                return [RoomsMenuRow(title: RoomRecordingViewRules.editCopy, action: { ask(nil, copying: card) })]
            }
            return tile
        }
    }

    private func ask(_ kept: RoomOwnLayout?, copying: RoomMineLayouts.Card? = nil) {
        var request = RoomMineLayouts.request(kept, room: page.room.id, setup: setup, fromSettings: !openRoom,
                                              pieces: copying?.pieces ?? screen.pieces, copying: copying?.title,
                                              shape: shape)
        request.screen = screen.id
        request.display = RoomScreenRoles.title(.mine(screen.id), in: setup.myScreens)
        actions.editLayout(request)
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
