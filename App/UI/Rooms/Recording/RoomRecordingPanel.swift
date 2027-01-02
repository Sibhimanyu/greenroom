//
//  RoomRecordingPanel.swift
//  Greenroom Rooms
//
//  The recording\u{2019}s own layout, beside the picture or in its own window (day 28, with Next): what is recorded now,
//  what is got ready and the one press that takes it, the layouts, and "Pick a person" on a page of its own. Plain
//  values in; what a press does is the store\u{2019}s (`pressRecordingLayout`).
//

import SwiftUI

struct RoomRecordingPanel<Live: View>: View {
    let model: RoomModel
    let actions: RoomActions
    /// In its own window.
    var floating = false
    /// For pictures: the "Pick a person" page from the start, with this typed.
    var opensPeople = false
    var typed = ""
    /// Drawn as a picture of itself (`RoomRecordingPanelExample`): no key is its own.
    var example = false
    /// The recorded picture, live.
    @ViewBuilder var live: () -> Live

    private var view: RoomRecordingView { model.recordingLayoutPanel ?? RoomRecordingView() }
    private var next: RoomRecordingNextShown { view.next }
    /// "Separate" is chosen; otherwise your view is recorded and no layout is on.
    private var separate: Bool { model.separate != nil }
    private var time: String? { next.recording ? model.recording.map { RoomsClock.mmss($0.seconds) } : nil }

    /// The facts the layouts are offered on. A camera or a guest that drops for under two seconds moves nothing.
    @State private var held: RoomRecordingViewRules.Facts?
    /// The own layout being renamed under the layouts.
    @State private var renaming: String?
    /// The "Pick a person" page is up; nil until a press.
    @State private var page: Bool?

    private var onPeople: Bool { (page ?? opensPeople) && !next.people.isEmpty }
    private var facts: RoomRecordingViewRules.Facts { .of(model) }
    private var own: [RoomOwnLayout] { model.room.setup?.ownLayouts ?? [] }
    /// The id of the picture that is up on the audience screen.
    private var screenPicture: String? {
        RoomPictureRules.forScreen(model.room.setup ?? RoomSetup(), model.settingsPage.pictures)
    }
    /// "Same as audience screen" is drawn as that screen is set; nil while the room has no audience screen.
    private var audienceDrawing: [RoomRecordingViewRules.Tile]? {
        guard RoomAudienceLayouts.hasScreen(model.room.setup, isOn: model.audience?.isOn == true) else { return nil }
        let layout = model.audience?.show.layout ?? model.room.setup?.audience.layout ?? .room
        return RoomAudienceLayouts.tiles(for: layout, own: own, picture: screenPicture)
    }
    private var offer: RoomRecordingViewRules.Offer {
        RoomRecordingViewRules.offer(held ?? facts, chosen: separate ? view.mode : nil, own: own, people: view.people.count,
                                     audience: audienceDrawing)
    }
    /// Escape is somebody else\u{2019}s: the count down, the name being typed, or what this panel puts away first.
    private var escapeTaken: Bool { model.countdown != nil || renaming != nil }
    private var hasStepBack: Bool { next.ready != nil || onPeople }

    var body: some View {
        shell
            .task(id: facts) {
                if held != nil { try? await Task.sleep(for: .seconds(2)) }
                if !Task.isCancelled { held = facts }
            }
            // Escape clears Next, then leaves the second page, and only then closes the panel.
            .background {
                if hasStepBack && !escapeTaken && !example {
                    Button("Back") { if next.ready != nil { actions.clearNextLayout() } else { page = false } }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                }
            }
    }

    private var title: String { onPeople ? RoomRecordingNext.onePerson : RoomRecordingViewRules.panelTitle }
    private var back: (() -> Void)? { onPeople ? { page = false } : nil }

    @ViewBuilder private var shell: some View {
        if floating {
            VStack(spacing: 0) {
                RoomWindowHeader(title: title, putBack: { actions.putBack(.recording) },
                                 close: { actions.closeWindow(.recording, in: model) }, onBack: back)
                content
            }
            .padding(.horizontal, RoomsSpace.x4)
            .padding(.bottom, RoomsSpace.x4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // X only closes the panel: "Use my view" below is what turns the layout off.
            RoomSidePanel(title: title, onBack: back, popOut: RoomPanelPopOut { actions.popOut(.recording) },
                          escapes: !escapeTaken && !hasStepBack && !example, onClose: actions.closeRecordingPanel) {
                content.padding([.horizontal, .bottom], RoomsSpace.x1)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if onPeople { people } else { layouts }
    }

    // MARK: The layouts

    private var layouts: some View {
        let offer = offer
        // While recording, the room kept under the picture in a wide window is the same with Next and without.
        return RoomLayoutChooser(needs: RoomsLayoutButtons.needs(tiles(offer)), longer: true, reserve: next.recording ? 130 : 0) { width in
            VStack(alignment: .leading, spacing: RecordingFit.spacing) {
                top(offer)
                // Two lines, said or not: a switch changes the words and nothing under them may move.
                ZStack(alignment: .topLeading) {
                    Text(" ").font(.rooms(.small)).lineLimit(2, reservesSpace: true).hidden().accessibilityHidden(true)
                    why.lineLimit(2)
                }
            }
            .frame(width: width)
        } under: {
            under(offer)
        } foot: {
            VStack(spacing: RoomsSpace.x2) {
                RoomLayoutFoot(tiles: tiles(offer), make: { ask(copyOfNow) },
                               reset: actions.layoutReset(model.room.setup))
                // Its place is kept while your view is recorded: a switch turns the layout on, and nothing may move.
                QuietButton(RoomRecordingViewRules.backToSame, icon: "arrow.uturn.backward", size: .small,
                            spoken: "Record my view instead") { actions.recordSeparately(false) }
                    .modifier(RoomLayoutFootPlace(shown: separate))
            }
            .padding(.top, RoomsSpace.x3)
        }
    }

    /// What is recorded, or what the recording starts on, and what is next.
    private func top(_ offer: RoomRecordingViewRules.Offer) -> some View {
        RoomRecordingTop(next: next, paused: model.recording?.paused == true, time: time, drawing: drawing(next.ready, offer),
                         returnTakes: renaming == nil && !example, take: actions.takeNextLayout, live: live)
    }

    @ViewBuilder private var why: some View {
        let waits = separate && view.waitsForScreen
        // Alone, a layout\u{2019}s own words would name a difference nobody can see yet; "3 more when" says it where it can.
        if separate, RoomRecordingViewRules.saysNoLayouts(alone: (held ?? facts).alone, waits: waits, chosen: view.mode) {
            if next.more == 0 {
                Text(RoomRecordingViewRules.noLayouts).font(.rooms(.small)).roomsQuietWords()
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if !separate || waits || !view.sentence.isEmpty {
            // A name with nothing to say about it is on the green tile already.
            RoomLayoutWhy(title: separate ? RoomRecordingViewRules.title(view.mode, people: view.people, own: own) : "",
                          sentence: !separate ? RoomRecordingViewRules.sameSentence
                              : waits ? RoomAuto.waitsForScreen : view.sentence)
        }
    }

    /// The layouts and what is put on the recording.
    @ViewBuilder private func under(_ offer: RoomRecordingViewRules.Offer) -> some View {
        if !tiles(offer).isEmpty {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                section("Layouts", next.recording ? "Press one to get it ready. Press twice to switch at once."
                            : "Press one to start on it.")
                RoomLayoutChoices(tiles: tiles(offer), own: own, renaming: $renaming,
                                  save: actions.own.rename)
            }
        }
        if let line = RoomRecordingNext.moreLine(next.more) {
            Text(line).font(.rooms(.small)).roomsQuietWords().frame(maxWidth: .infinity, alignment: .leading)
        }
        onRecording
    }

    /// The line over the choices: "Go back" at its end, and why Next was cleared in place of the hint.
    private func section(_ title: String, _ hint: String) -> some View {
        RoomPanelSection(title: title, detail: next.recording ? next.gone ?? hint : hint,
                         goBack: next.recording && next.canGoBack ? actions.goBackLayout : nil)
    }

    /// The small drawing of what is got ready, for where there is no live picture of it.
    private func drawing(_ mode: RoomRecordingMode?, _ offer: RoomRecordingViewRules.Offer) -> [RoomRecordingViewRules.Tile] {
        if case .person = mode { return RoomRecordingViewRules.personDrawing }
        return (offer.cards + offer.own).first { $0.mode == mode }?.tiles ?? []
    }

    /// The ready-made ones, "Pick a person" last of them, then the room\u{2019}s own. On now is deep green; got ready has the yellow edge.
    private func tiles(_ offer: RoomRecordingViewRules.Offer) -> [RoomsTile] {
        var made = RoomRecordingViewRules.inOrder(offer.cards, own: offer.own).map { card in
            let on = separate && card.mode == view.mode
            var made = RoomLayoutTiles.tile(card, chosen: on) { actions.pressRecordingLayout(card.mode) }
            made.next = next.ready == card.mode
            made.state = on ? (next.recording ? "On now" : "The recording starts on this")
                : made.next ? RoomRecordingNext.nextTitle : nil
            made.context = { RoomLayoutTiles.menu(card, own: own, actions: actions.own, editing: actions.editedLayout(), ask: ask,
                                                  rename: { renaming = $0 }) }
            return made
        }
        if !next.people.isEmpty { made.insert(pickAPerson, at: made.count - offer.own.count) }
        return made
    }

    /// While one person is recorded, or is next, it has their name.
    private var pickAPerson: RoomsTile {
        var on: String?
        if separate, case .person = view.mode {
            on = RoomRecordingViewRules.title(view.mode, people: view.people, own: own)
        }
        var ready: String?
        if case .person = next.ready { ready = next.readyTitle }
        let word = RoomRecordingNext.onePerson
        return RoomsTile(id: word, title: ready ?? on ?? word, chosen: on != nil && ready == nil, spoken: word,
                         drawing: AnyView(RoomsPersonDrawing()), press: { page = true }, opens: word, next: ready != nil,
                         state: ready.map { "\(RoomRecordingNext.nextTitle): \($0)" }
                             ?? on.map { "\(next.recording ? "On now" : "The recording starts on"): \($0)" })
    }

    @ViewBuilder private var onRecording: some View {
        let includeMe = separate && RoomRecordingViewRules.offersIncludeMe(held ?? facts, mode: view.mode,
                                                                            on: view.alwaysIncludeMe)
        if model.recordingReactions != nil || includeMe {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                RoomPanelSection(title: RoomRecordingNext.onRecording)
                // Day 28: emoji rising over the recording, whichever picture it takes.
                if let on = model.recordingReactions {
                    HStack(spacing: RoomsSpace.x2) {
                        switchRow(RoomSetupRules.reactions, on) { actions.setRecordingReactions(!on) }
                        if on { QuietButton("Choose which", size: .small, action: actions.openReactions).fixedSize() }
                    }
                }
                if includeMe {
                    switchRow(RoomRecordingViewRules.includeMe, view.alwaysIncludeMe, actions.toggleAlwaysIncludeMe)
                }
            }
            .padding(.top, RoomsSpace.x2)
        }
    }

    private func switchRow(_ title: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        SwitchRow(title: title, isOn: isOn, action: action)
            .padding(.horizontal, 14)
            .padding(.vertical, RoomsSpace.x3)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
    }

    // MARK: Pick a person

    private var people: some View {
        let offer = offer
        var on: UInt32?
        if separate, case .person(let id) = view.mode { on = id }
        var ready: UInt32?
        if case .person(let id) = next.ready { ready = id }
        return RoomRecordingPeople(people: next.people, on: on, ready: ready, typed: typed,
                                   press: { actions.pressRecordingLayout(.person($0)) }) {
            top(offer)
        } heading: {
            section("Participants", next.recording ? "Press one to get them ready. Press twice to switch at once."
                        : "Press one to start on them.")
        }
    }

    /// "Make your own" starts from what is on; following the screen, from what that screen shows.
    private var copyOfNow: RoomLayoutAsk {
        .copyOfNow(view.mode, audience: model.audience?.show.layout ?? .room, shown: model.audience?.lit ?? [])
    }

    private func ask(_ ask: RoomLayoutAsk) {
        let now = facts
        if case .edit(let layout) = ask, layout.id == renaming { renaming = nil }
        let request = RoomLayoutEditRequest.make(ask, room: model.room.id, own: own, screen: now.screen,
                                                 others: now.others, place: .recording,
                                                 secondCamera: model.secondCamera.isThere,
                                                 pictures: model.settingsPage.pictures, picture: screenPicture)
        actions.editLayout(request)
    }
}
