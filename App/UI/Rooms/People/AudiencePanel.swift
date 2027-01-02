//
//  AudiencePanel.swift
//  Greenroom Rooms
//
//  The audience screen, chosen like the recording (`RoomLayoutChooser`): what the audience sees, the layouts,
//  reactions, and Turn it off. Draws `RoomModel`, calls `RoomActions`.
//

import SwiftUI

struct AudiencePanel: View {
    let model: RoomModel
    let actions: RoomActions
    /// In its own window, which has its own header.
    var inWindow = false
    /// Back to Displays, which this is a page of.
    var onBack: (() -> Void)? = nil
    /// The live view, set by the app's room; the sample has none.
    @MainActor static var livePreview: (() -> AnyView)?
    /// Next\u{2019}s live picture, the same way.
    @MainActor static var nextPicture: (() -> AnyView)?
    @State private var pictureNote: String?
    /// The own layout being renamed under the tiles.
    @State private var renaming: String?
    /// What is there, for the waiting line: a camera that drops for a moment changes no words.
    @State private var held: RoomAudienceFacts?

    private var audience: RoomAudience { model.audience ?? RoomAudience() }
    private var own: [RoomOwnLayout] { model.room.setup?.ownLayouts ?? [] }
    private var layout: RoomAudienceLayout { audience.show.layout }
    private var next: RoomAudienceNextShown { audience.next }
    /// The displays that are here, and the one the audience sees.
    private var here: [DisplayKnown] { audience.known.filter(\.isHere) }
    private var onDisplay: DisplayKnown? { here.first { $0.show.use == .audience } }
    private var noScreen: Bool { here.isEmpty && !audience.isMirrored }
    private var mirrored: Bool { audience.isMirrored && here.isEmpty }

    var body: some View {
        content.modifier(RoomAudienceEscape(next: next, on: renaming == nil && model.countdown == nil,
                                            clear: actions.audience.clearNext))
        .task(id: audience.facts) {
            if held != nil { try? await Task.sleep(for: .seconds(RoomAudienceHold.seconds)) }
            if !Task.isCancelled { held = audience.facts }
        }
    }

    @ViewBuilder private var content: some View {
        if inWindow {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                if let onBack { RoomsLinkButton("Back to \(RoomDisplaysRules.title)", action: onBack) }
                page
            }
            .padding(.horizontal, RoomsSpace.x3)
        } else {
            RoomSidePanel(title: RoomDisplaysRules.audience, onBack: onBack,
                          popOut: RoomPanelPopOut { actions.popOut(.audience) },
                          escapes: model.countdown == nil && renaming == nil && next.ready == nil,
                          onClose: actions.audience.closeCard) {
                page.padding([.horizontal, .bottom], RoomsSpace.x1)
            }
        }
    }

    @ViewBuilder private var page: some View {
        if mirrored {
            PanelPage {
                words(RoomAudienceRules.mirrored)
                QuietButton(RoomAudienceRules.mirroredButton, fillsWidth: true,
                            action: actions.audience.openDisplaySettings)
            } footer: { EmptyView() }
        } else if audience.isOn {
            chooser(cards) { width in preview(width) } extras: { onExtras }
        } else if here.isEmpty {
            chooser(cards) { width in unplugged.frame(width: width) } extras: { pictures; reactions }
        } else {
            PanelPage { off } footer: { EmptyView() }
        }
    }

    // MARK: The layouts

    private var cards: [RoomAudienceLayouts.Card] {
        let separate = model.separate
        return RoomAudienceLayouts.cards(chosen: layout, own: own,
                                         never: RoomAudienceLayouts.never(separate: separate != nil, questions: model.room.questionsOn),
                                         recording: RoomLayoutTiles.recordingDrawing(separate?.mode, own: own),
                                         picture: audience.picture)
    }

    /// The same shape as the Recording panel: the picture, its sentence, the tiles, and Blank and Turn it off.
    private func chooser<Shown: View, Extras: View>(_ cards: [RoomAudienceLayouts.Card],
                                                    @ViewBuilder shown: @escaping (CGFloat) -> Shown,
                                                    @ViewBuilder extras: @escaping () -> Extras) -> some View {
        let all = RoomLayoutChoices.all(cards.map(tile), make: { ask(copyOfNow) })
        let reset = actions.layoutReset(model.room.setup)
        return RoomLayoutChooser(needs: RoomsLayoutButtons.needs(all), longer: true, fitsWindow: inWindow,
                                 reserve: next.live ? 130 : 0) { width in
            shown(width)
        } under: {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                if next.live { RoomAudienceSection(next: next, goBack: actions.audience.goBack, reset: reset) }
                else { RoomPanelSection(title: RoomRecordingViewRules.layoutsHeading, reset: reset) }
                RoomLayoutChoices(tiles: cards.map(tile), own: own, renaming: $renaming,
                                  save: actions.own.rename, make: { ask(copyOfNow) })
            }
            extras()
        } foot: {
            if audience.isOn { foot }
        }
    }

    private func tile(_ card: RoomAudienceLayouts.Card) -> RoomsTile {
        let on = card.layout == layout
        var made = RoomLayoutTiles.tile(card, chosen: on) {
            if next.live { actions.audience.pressLayout(card.layout) } else { actions.audience.choose(card.layout) }
        }
        made.next = next.ready?.layout == card.layout
        if next.live { made.state = on ? "On now" : made.next ? RoomRecordingNext.nextTitle : nil }
        made.context = {
            RoomLayoutTiles.menu(card, lit: audience.lit, own: own, actions: actions.own,
                                 editing: actions.editedLayout(), ask: ask, rename: { renaming = $0 })
        }
        return made
    }

    private func ask(_ ask: RoomLayoutAsk) {
        if case .edit(let edited) = ask, edited.id == renaming { renaming = nil }
        let others = model.recordingLayoutPanel?.people.count ?? model.onStage.filter { !$0.isYou }.count
        actions.editLayout(.make(ask, room: model.room.id, own: own, screen: audience.facts?.sharing == true,
                                 others: others, place: .audience, secondCamera: model.secondCamera.isThere,
                                 pictures: audience.pictures, picture: audience.picture, shape: audience.pageShape))
    }

    /// "Make your own" starts from what is on.
    private var copyOfNow: RoomLayoutAsk { .copyOfNow(layout, shown: audience.lit) }

    /// Always in reach.
    private var foot: some View {
        HStack(spacing: RoomsSpace.x2) {
            if !audience.offered.isEmpty {
                // Nothing up: Blank is what brings it back.
                if audience.lit.isEmpty && audience.waiting.isEmpty && isBlankable {
                    MainButton("Blank", fillsWidth: true, action: actions.audience.blank)
                } else {
                    QuietButton("Blank", fillsWidth: true, action: actions.audience.blank)
                }
            }
            QuietButton("Turn it off", fillsWidth: true, action: actions.audience.turnOff)
        }
        .padding(.top, RoomsSpace.x3)
    }

    /// An own layout lights no part, blanked or not.
    private var isBlankable: Bool { if case .own = layout { return false } else { return true } }

    // MARK: The picture

    private func preview(_ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: RecordingFit.spacing) {
            if next.live {
                RoomAudienceTop(next: next, pageShape: audience.pageShape, returnTakes: renaming == nil,
                                take: actions.audience.takeNext) { Self.livePreview?() }
            } else if let preview = Self.livePreview {
                // The page\u{2019}s own shape, inside the recorded picture\u{2019}s place. The picture takes the size it is given.
                Color.clear
                    .aspectRatio(audience.pageShape, contentMode: .fit)
                    .overlay { preview() }
                    .roomsLayoutPicture()
                    .frame(width: width, height: width * 9 / 16)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("What the audience sees, on \(onDisplay?.name ?? audience.displayName)")
            }
            why.lineLimit(3)
        }
        .frame(width: width)
        .padding(.top, RoomsSpace.x1)
    }

    /// A layout with nothing of its own to show yet says so: what is next first, else what is on.
    @ViewBuilder private var why: some View {
        if let ready = next.ready, let line = waiting(ready.layout) {
            RoomLayoutWhy(title: next.title, sentence: line)
        } else {
            RoomLayoutWhy(title: RoomAudienceLayouts.titled(layout, own: own),
                          sentence: waiting(layout) ?? RoomAudienceLayouts.sentence(layout, lit: audience.lit, own: own,
                                                                                    separate: model.separate != nil))
        }
    }

    private func waiting(_ layout: RoomAudienceLayout) -> String? {
        audience.isOn ? RoomAudienceLayouts.waiting(layout, facts: held ?? audience.facts, own: own) : nil
    }

    // MARK: Under the tiles

    /// The room\u{2019}s pictures, and "Add a picture": the one way to bring the first.
    private var pictures: some View {
        RoomPictureShelf(pictures: audience.pictures, chosen: audience.picture, place: next.live ? .audienceNext : .audience,
                         ready: next.ready?.picture, noScreen: noScreen, note: $pictureNote,
                         actions: next.live ? actions.stagingPictures : actions)
    }

    @ViewBuilder private var onExtras: some View {
        if audience.offered.isEmpty { words(RoomAudienceRules.nothingThere) }
        pictures
        reactions
        if !audience.chatLines.isEmpty {
            small("On the screen")
            ForEach(audience.chatLines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(line.name): \(line.text)").font(.rooms(.small)).lineLimit(2)
                    QuietButton(RoomChatLineButton.takeOff.words(line), size: .small) { actions.audience.takeOffChat(line.id) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, RoomsSpace.x2)
            }
        }
        if let onDisplay, here.count > 1 {
            small("On \(onDisplay.name).")
            ForEach(here.filter { $0.id != onDisplay.id }) { other in
                QuietButton("Also on \(other.name)") { put(on: other.id) }
                    .frame(maxWidth: .infinity)
            }
        }
        // Where it is stopped for good, and what it starts with.
        QuietButton("Room settings", fillsWidth: true, action: { actions.showRoomSettingsAt(.audience) })
            .padding(.top, RoomsSpace.x2)
    }

    /// Day 28: emoji rising over the screen. Off until asked for.
    @ViewBuilder private var reactions: some View {
        if let on = model.audienceReactions {
            RoomReactionsRow(isOn: on, shown: model.shownReactions,
                             toggle: { actions.setAudienceReactions(!on) }, open: actions.openReactions)
        }
    }

    /// No second screen yet: what is chosen is what comes on with one.
    private var unplugged: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let note = audience.note { words(note) }
            words(RoomAudienceRules.noDisplay)
            why
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.rooms(.body))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, RoomsSpace.x3)
    }

    @ViewBuilder private var off: some View {
        words("What the people in the room see.")
        screens(pick: put(on:))
    }

    private func put(on id: String) { actions.audience.showOn(id, .audience(layout: layout.word)) }

    /// One button for each display that is here.
    @ViewBuilder private func screens(pick: @escaping (String) -> Void) -> some View {
        VStack(spacing: RoomsSpace.x2) {
            ForEach(here) { display in
                MainButton(here.count > 1 ? "Show on \(display.name)" : "Turn it on") { pick(display.id) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).roomsQuietWords()
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
    }
}
