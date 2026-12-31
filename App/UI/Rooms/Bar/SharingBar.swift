//
//  SharingBar.swift
//  Greenroom Rooms
//
//  The room while you share your screen: the room's own pill, slim, and one card above it
//  for what needs you (step 13). A view only; SharingBarWindow floats it.
//

import SwiftUI

struct SharingBar<Picture: View>: View {
    let model: RoomModel
    let actions: RoomActions
    let picture: Picture
    /// Near the top of the screen the cards and menus open below the pill.
    var opensDown = false
    /// How tall a menu may be on the side it opens.
    var room: CGFloat = 464
    /// Shrunk to the small G, and how to shrink or open it (nil: it cannot be).
    var small = false
    var setSmall: ((Bool) -> Void)? = nil
    /// More was open when the bar was dragged: gone at once, though the next drawing waits for the drag to end.
    @State private var shutMore = false
    @Environment(\.roomBarOverhang) private var overhang
    /// Questions already looked at, so only new ones come up.
    @State private var seen: Set<String>?
    /// The G grew for the Stop question, and goes back once it is answered.
    @State private var grewToAsk = false
    @ObservedObject private var menus = RoomsMenus.shared
    @State private var clicks = RoomOutsideClicks()
    @State private var window = RoomsWindowBox()
    /// Where the smile button is along the bar, and how wide the bar\u{2019}s column is.
    @State private var smile: CGFloat?
    @State private var column: CGFloat = 0
    /// The "not sending" card of one microphone, put away for this recording.
    @State private var putAway: String?

    var body: some View {
        // One view for both, so what it remembers (the questions seen) outlives the G.
        Group {
            if small {
                RoomBarSmall(shows: RoomBarG(model), rows: { gRows }) { menus.close(); setSmall?(false) }
            } else {
                whole
            }
        }
        .onAppear { if seen == nil { seen = questionIDs } }
        .onChange(of: model.menuOpen) { _, open in if !open { shutMore = false } }
        .onChange(of: model.callStatus) { _, now in
            RoomCallCard.follow(now, actions.openingTheRoom(for: model), owner: RoomCallCard.barOwner)
        }
        .onChange(of: model.recording == nil) { _, stopped in if stopped { putAway = nil } }
        // A press in the app underneath closes More and a menu; one of the two is open at a time.
        .onChange(of: model.menuOpen || model.reactCardOpen || menus.open != nil, initial: true) { _, open in
            clicks.close = { menus.close(); actions.closeMenu(); actions.closeReactCard() }
            clicks.follow(open: open)
        }
        .onChange(of: menus.open?.id) { _, id in if id != nil && model.menuOpen { actions.closeMenu() } }
        .onDisappear { clicks.follow(open: false); menus.close() }
        // The G has no room for a question.
        .onChange(of: model.sheet?.asksOnTheBar == true, initial: true) { _, asks in
            if asks && small {
                grewToAsk = true
                setSmall?(false)
            } else if !asks && grewToAsk {
                grewToAsk = false
                setSmall?(true)
            }
        }
    }

    private var gRows: [RoomsMenuRow] {
        RoomGMenu.rows(sharing: model.iAmSharing, open: { setSmall?(false) }, stopShare: actions.stopShare,
                       end: actions.askToClose)
    }

    private var questionIDs: Set<String> { Set(model.questions.map(\.id)) }
    private func seeQuestions() { seen = questionIDs.union(seen ?? []) }

    private var whole: some View {
        let inBar = actions.openingTheRoom(for: model)
        return VStack(spacing: RoomsSpace.x3) {
            if opensDown { pill(inBar) }
            if model.sheet == .close {
                RoomBarKept(over: overhang) { endQuestion(model.closeSheet) }
            } else if case .stopRecording(let title, let text)? = model.sheet {
                RoomBarKept(over: overhang) { stopQuestion(title, text) }
            } else if model.countsDownToAnotherPicture, let seconds = model.countdown {
                RoomBarKept(over: overhang) { willBeRecorded(seconds, inBar) }
            } else if model.menuOpen && !shutMore {
                RoomBarKept(over: overhang) {
                    RoomMoreMenu(model: model, actions: inBar, maxHeight: min(464, max(room, 200)),
                                 onBar: true, opensDown: opensDown)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else if model.reactCardOpen {
                RoomBarKept(over: overhang, above: smile.map { ($0, column) }) { RoomReactCard(actions: inBar) }
            } else if let card = RoomBarCard.current(model, seenQuestions: seen ?? questionIDs, putAway: putAway) {
                RoomBarKept(over: overhang) {
                    if case .shareAsk(let ask) = card { shareCard(ask, inBar) } else { view(card, inBar) }
                }
            }
            // Step 20 C: a message came while you share; pressing opens chat in its own window. Its words only:
            // the count is on the Chat button.
            if !model.chatPanel.isOut && model.chatPanel.preview != nil {
                RoomBarKept(over: overhang) { RoomChatPill(panel: model.chatPanel) { actions.chatOpenNews(); actions.chatPopOut() } }
            }
            if !opensDown { pill(inBar) }
        }
        .coordinateSpace(name: RoomSmileSpot.space)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { column = $0 }
        .onPreferenceChange(RoomSmileSpot.self) { smile = $0 }
    }

    /// The last button of the bar: the small G.
    private var collapse: (() -> Void)? {
        // The G has no room for a question that is up.
        guard let setSmall, model.sheet?.asksOnTheBar != true else { return nil }
        return { if model.menuOpen { actions.toggleMenu() }; setSmall(true) }
    }

    private func pill(_ actions: RoomActions) -> some View {
        RoomControls(model: model, actions: actions, ends: AnyView(open), collapse: collapse,
                     tipsBelow: opensDown) {
            guard model.menuOpen else { return }
            shutMore = true
            actions.toggleMenu()
        }
    }

    /// First on the bar.
    private var open: some View {
        RoomBarEndButton(icon: RoomsSymbol.open, spoken: "Open the room", tipsBelow: opensDown, action: actions.unfold)
    }

    /// Stop, asked here so the room stays folded.
    private func stopQuestion(_ title: String, _ text: String) -> some View {
        question(title, text, RoomAskFirst.stop(text), yes: actions.confirmStop)
    }

    /// End, asked here too: what ending does with what is so now, and everything goes in the turn that says yes.
    private func endQuestion(_ said: RoomCloseWords) -> some View {
        question(said.title, said.text, RoomAskFirst.close(said), yes: actions.confirmClose)
    }

    private func question(_ title: String, _ text: String, _ prompt: RoomPrompt, yes: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            words(title, text)
            HStack(spacing: RoomsSpace.x3) {
                RoomPromptButtons(prompt: prompt, size: .small) { if $0 == 0 { yes() } else { actions.cancelSheet() } }
            }
        }
        .padding(RoomsSpace.x4)
        .frame(width: 420, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 16, y: 10)
        .accessibilityElement(children: .contain)
        // Asked by a key: Return and Escape both leave things as they are, and the app in front stays in front.
        .background {
            Group {
                Button("", action: actions.cancelSheet).keyboardShortcut(.defaultAction)
                Button("", action: actions.cancelSheet).keyboardShortcut(.cancelAction)
            }.opacity(0).accessibilityHidden(true)
        }
        .background(RoomsWindowReader(box: window))
        .onAppear {
            guard model.keyAsks.stop else { return }
            DispatchQueue.main.async { (window.window as? RoomsPressPanel)?.needsKeys("stop", true) }
        }
        .onDisappear {
            actions.keyAskDone()
            (window.window as? RoomsPressPanel)?.needsKeys("stop", false)
        }
    }

    /// The count down while the take will not look like the room: a small picture of it (day 22).
    private func willBeRecorded(_ seconds: Int, _ actions: RoomActions) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            picture
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Brand.stageDark)
                .overlay { RoomCountdownMark(seconds: seconds) }
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            HStack(spacing: RoomsSpace.x3) {
                words(RoomCountdown.willWords, nil)
                QuietButton("Cancel", spoken: "Cancel the count down", action: actions.cancelCountdown)
            }
        }
        .padding(RoomsSpace.x4)
        .frame(width: 320)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 16, y: 10)
        .accessibilityElement(children: .contain)
    }

    /// The short form of a display\u{2019}s question. Its layouts are in the room\u{2019}s window, which this opens.
    private func displayAsk(_ ask: DisplayAsk, _ actions: RoomActions) -> some View {
        let full = self.actions
        let role: RoomScreenRole = ask.role.map { .mine($0) } ?? .audience
        let title = ask.last.map { _ in RoomDisplaysRules.again(role, in: (model.room.setup ?? RoomSetup()).myScreens) }
        return VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            HStack(alignment: .top, spacing: RoomsSpace.x2) {
                if let title {
                    words(title, ask.name)
                } else {
                    words("\(ask.name) \(RoomDisplaysRules.pluggedIn)", RoomDisplaysRules.question(ask))
                }
                TitleButton(icon: RoomsSymbol.close, spoken: RoomDisplaysRules.askLater) {
                    full.audience.pickDisplay(nil)
                    actions.audience.displayLater()
                }
            }
            HStack(spacing: RoomsSpace.x3) {
                if let title {
                    RoomPromptButtons(prompt: RoomAskFirst.displayAgain(ask.name, title), size: .small) {
                        full.audience.pickDisplay($0 == 1 ? ask.id : nil)
                        switch $0 {
                        case 0: actions.audience.give(ask.id, role)
                        case 1: full.unfold()
                        default: actions.audience.displayNotNow(ask.id)
                        }
                    }
                } else {
                    MainButton(RoomDisplaysRules.choose, size: .small) {
                        full.audience.pickDisplay(ask.id)
                        full.unfold()
                    }
                }
            }
        }
    }

    private func view(_ card: RoomBarCard, _ actions: RoomActions) -> some View {
        let full = self.actions
        return HStack(spacing: RoomsSpace.x3) {
            switch card {
            case .doors(let several):   // MARK: At the door (controls)
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    DoorList(knocks: several, letIn: actions.letIn, notNow: actions.notNow, letAll: actions.letAllIn,
                             fromNowOn: actions.fromNowOn(model))
                    RoomDoorOthers(knocks: model.knocks, actions: actions)
                }
            case .door(let knock) where knock.helper != nil:
                if let helper = knock.helper { HelperAskRow(knock: knock, helper: helper, actions: actions) }
            case .door(let knock):
                // Muted words are too faint on honey.
                words(knock.name, knock.detail, detailInk: Brand.ink2)
                MainButton("Let in", size: .small) { actions.letIn(knock.id) }
                QuietButton("Not now", spoken: "Not now, \(knock.name)") { actions.notNow(knock.id) }
            case .problem(let text, let button, let second):
                words(text, nil)
                if let button {
                    let lost = model.recordingInfo?.sounds.contains { $0.missing && $0.text == text } == true
                    MainButton(button, size: .small,
                               action: lost ? { putAway = text } : button == "OK" ? actions.dismissProblem : actions.fixProblem)
                }
                if let second { QuietButton(second, size: .small, action: actions.dismissProblem) }
            case .helper(let note, let more):
                words(note.line, RoomHelperNotes.more(more))
                MainButton(RoomHelperNotes.okButton, size: .small) { full.helperNoteOK(note.id) }
            case .saved(let take):
                words(take.title, take.line)
                if !take.failed {
                    MainButton("Watch", size: .small) { full.unfold(); actions.watchSaved() }
                } else if take.problem != .missing {
                    MainButton("Show in Finder", size: .small) { actions.showInFinder(take.id) }
                }
                QuietButton("Done", spoken: "Done, saved", action: actions.dismissSaved)
            case .screen(let ask):
                // Words above the buttons: a display's name can be long, and three answers leave it no room beside.
                displayAsk(ask, actions)
            case .shareAsk: EmptyView()   // its own card: `shareCard`
            case .newScreen:
                words("New display", nil)
                MainButton("Choose", size: .small, action: actions.audience.openCard)
            case .questions:
                words(card.questionWords, nil)
                MainButton("Show", size: .small) { seeQuestions(); actions.chooseTab(.questions) }
                QuietButton("Not now", spoken: "Not now, questions", action: seeQuestions)
            // MARK: Slide show (controls)
            case .slideShow:
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    words(RoomSlideShowWords.opened, nil)
                    HStack(spacing: RoomsSpace.x3) {
                        RoomPromptButtons(prompt: RoomAskFirst.slideShow, size: .small) {
                            if $0 == 0 { actions.showSlideShow() } else { actions.keepWindow() }
                        }
                    }
                }
            case .laptop(let name):
                words(RoomLaptopShows.question(name), nil)
                RoomPromptButtons(prompt: RoomAskFirst.laptop(name), size: .small,
                                  spoken: { $0.kind == .wayOut ? "Not now, \(name)" : nil }) {
                    if $0 == 0 { actions.showLaptop() } else { actions.laptopNotNow() }
                }
            case .cable(let name):
                // Words above the buttons: beside them they have no room.
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    words(RoomLaptopWords.questionWords(name), nil)
                    HStack(spacing: RoomsSpace.x3) {
                        RoomPromptButtons(prompt: RoomAskFirst.cable(name), size: .small,
                                          spoken: { $0.kind == .wayOut ? "Not now, \(name)" : nil }) {
                            if $0 == 0 { actions.audience.cableYes() } else { actions.audience.cableNotNow() }
                        }
                    }
                }
            case .callEnding(let ending):
                words(ending.text, nil)
                RoomCallEndingPress(ending: ending, actions: actions)
                QuietButton(RoomCallWarning.ok, size: .small, action: actions.closeCallEnding)
            case .callOnAgain:
                words(RoomCallWords.onAgain, nil)
                MainButton(model.linkCopied ? RoomCallWords.copied : RoomCallWords.copyLink, size: .small, action: actions.copyLink)
                QuietButton(RoomCallWarning.ok, size: .small, action: actions.closeCallOnAgain)
            case .message(let toast):
                words(toast.text, nil)
                QuietButton(toast.button, spoken: toast.button, action: actions.toastButton)
                if let second = toast.second { QuietButton(second, spoken: second, action: actions.toastSecondButton) }
            }
        }
        .padding(RoomsSpace.x4)
        .frame(width: Self.width(of: card))
        .background(card.isDoor ? Brand.honey : Brand.surface,
                    in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        // One shadow for the card, none for the buttons on it.
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 16, y: 10)
        .accessibilityElement(children: .contain)
    }

    /// The room\u{2019}s opening question, the same card as over the picture. Its window list is in the room.
    private func shareCard(_ ask: RoomShareCard, _ actions: RoomActions) -> some View {
        RoomShareAskCard(card: ask, escapes: model.cardTakesEscape) { choice in
            if choice == .chooseWindow { self.actions.unfold() }
            actions.shareAsk(choice)
        }
    }

    /// The screen question has three answers in a row, which need more.
    private static func width(of card: RoomBarCard) -> CGFloat {
        if case .screen = card { return 440 }
        return 420
    }

    private func words(_ title: String, _ detail: String?, detailInk: Color = Brand.muted) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.rooms(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).font(.rooms(.small)).foregroundStyle(detailInk) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
