//
//  RoomSettingsView.swift
//  Greenroom Rooms
//
//  A room is its setup: what is chosen here or in the room is what it starts from next time. A panel with a page for
//  each row that has more. What applies to every room is in Settings.
//

import SwiftUI

struct RoomSettingsView: View {
    let page: RoomSetupPage
    let actions: RoomActions
    /// A page asked for from outside: taken once (`actions.setup.tookAsk`), so the next press works too.
    let asked: RoomSetupPart?
    let onClose: () -> Void

    /// Counted up each time Background is asked for: the page scrolls there.
    @State private var toBackground = 0
    /// The page\u{2019}s height and the room it has: Displays says when there is more below.
    @State private var wanted: CGFloat = 0
    @State private var given: CGFloat = 0
    @State var part: RoomSetupPart
    @State private var renaming = false
    @State private var name = ""
    @State var pictureNote: String?
    /// The own layout being renamed under the tiles.
    @State var renamingLayout: String?
    @FocusState private var typing: Bool
    @Environment(\.openRoomBuilder) private var openRoomBuilder

    init(page: RoomSetupPage, actions: RoomActions, part: RoomSetupPart = .main,
         asked: RoomSetupPart? = nil, onClose: @escaping () -> Void) {
        self.page = page
        self.actions = actions
        self.onClose = onClose
        self.asked = asked
        _part = State(initialValue: asked ?? part)
    }

    var setup: RoomSetup { page.setup }

    var body: some View {
        // Escape is below: while a name is typed it only stops that, and on a page it goes back.
        RoomSidePanel(title: part.title, onBack: part.back.map { back in { part = back } }, escapes: false, onClose: onClose) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch part {
                        case .main: main
                        case .displays: displays
                        case .audience: audience
                        case .second: second
                        case .recording: recording
                        case .you: you
                        case .picture: coverPage
                        }
                    }
                    .padding(.bottom, RoomsSpace.x1)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { wanted = $0 }
                    .environment(\.roomsScrollTop) { scroll.scrollTo($0, anchor: .top) }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { given = $0 }
                .modifier(RoomsMoreBelow(more: part == .displays && wanted > given + 1))
                .scrollBounceBehavior(.basedOnSize)
                .task(id: toBackground) {
                    guard toBackground > 0 else { return }
                    // Once the page has its rows.
                    try? await Task.sleep(for: .milliseconds(50))
                    scroll.scrollTo(Self.backgroundMark, anchor: .top)
                }
            }
        }
        .onAppear { actions.setup.lookUpPersonalLink() }
        .onChange(of: asked, initial: true) { _, ask in
            guard let ask else { return }
            part = ask
            if ask == .you { toBackground += 1 }
            // Not during the drawing of the page.
            DispatchQueue.main.async { actions.setup.tookAsk() }
        }
        .background {
            Button("Close") {
                switch RoomSetupRules.escape(renaming: renaming, renamingLayout: renamingLayout != nil,
                                             hasBack: part.back != nil) {
                case .endName: renaming = false
                // The field goes without keeping what was typed, as its own Escape does.
                case .endLayoutName: renamingLayout = nil
                case .back: part = part.back ?? .main
                case .close: onClose()
                }
            }
            .keyboardShortcut(.cancelAction)
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    // MARK: The first page

    @ViewBuilder private var main: some View {
        if let openRoomBuilder {
            QuietButton("Describe changes", size: .small, fillsWidth: true, spoken: "Describe changes to this room", beta: true) { openRoomBuilder(.room(page.room.id)) }
        }
        white {
            nameRow
            divider
            coverRow
            if let line = page.linkLine { linkRow(line) }
            if let personal = page.personal { personalRows(personal) }
            divider
            switchRow(RoomSetupRules.webControl, detail: RoomSetupRules.webControlLine, isOn: page.room.webControl != false,
                      action: actions.setup.webControl)
        }
        RoomLinkNamePart(room: page.room.id)
        heading("When this room opens")
        white {
            // Adding a guest turns it on; only the host turns it off.
            if RoomShownRules.guestsSwitch(on: page.room.remotePeople != .nobody, canWork: page.guestsCanWork) {
                switchRow(RoomSetupRules.guestsSwitch, isOn: page.room.remotePeople != .nobody, action: actions.setup.guests)
                divider
            }
            switchRow(RoomSetupRules.autoAdmitSwitch, detail: RoomSetupRules.autoAdmitLine, isOn: page.room.autoAdmit == true,
                      action: actions.setup.autoAdmit)
            divider
            switchRow(RoomRunsOn.setting, detail: RoomRunsOn.settingLine, isOn: page.room.saysRunsOn == true,
                      action: actions.setup.saysRunsOn)
            divider
            switchRow(RoomSetupRules.questionsSwitch, isOn: page.room.questionsOn, unavailable: page.questionsReason,
                      action: actions.setup.questions)
            divider
            switchRow(RoomSetupRules.recordSwitch, isOn: page.room.recordOnOpen, action: actions.setup.recordOnOpen)
            divider
            switchRow(RoomSetupRules.shareSwitch, detail: RoomKeptShare.line(setup.share), isOn: setup.share?.on == true,
                      action: actions.setup.shareOnOpen)
        }
        white { more(RoomSetupPart.displays.title, RoomDisplaysRules.settingsLine(setup), .displays) }
        heading("Recording")
        white {
            more(RoomSetupPart.recording.title, RoomSetupRules.recordingLine(page), .recording)
            divider
            switchRow(RoomClipRules.keepSwitch, detail: RoomClipRules.keepLine, isOn: page.room.keepsLastFive != false,
                      action: actions.setup.keepsLastFive)
        }
        peopleSeeSection
        if let reset = actions.layoutReset(setup, kept: true) {
            RoomsLinkButton(RoomLayoutReset.title, action: reset).frame(maxWidth: .infinity)
        }
        heading("You")
        white { more(RoomSetupPart.you.title, RoomSetupRules.youLine(page), .you) }
        QuietButton(RoomShareSheet.press, fillsWidth: true, spoken: "Share this room") { actions.shareRoom(page.room.id) }
        QuietButton("Duplicate", fillsWidth: true, spoken: "Duplicate this room", action: actions.setup.duplicate)
        Button(page.room.isPersonal ? RoomPersonal.startOver : "Delete room",
               action: page.room.isPersonal ? actions.setup.startOver : actions.setup.delete)
            .buttonStyle(.plain)
            .font(.rooms(.body, .semibold))
            .foregroundStyle(Brand.red)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
    }

    @ViewBuilder private var nameRow: some View {
        if renaming {
            TextField("Room name", text: $name)
                .textFieldStyle(.plain)
                .font(.rooms(.body, .semibold))
                .focused($typing)
                .onSubmit(save)
                .onChange(of: typing) { _, on in if !on && renaming { save() } }
                .accessibilityLabel("Room name")
                .padding(.horizontal, 14)
                .frame(minHeight: 56)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
        } else {
            Button {
                name = page.room.name
                renaming = true
                typing = true
            } label: {
                HStack(spacing: RoomsSpace.x2) {
                    Text("Name").font(.rooms(.body, .semibold))
                    Spacer(minLength: RoomsSpace.x2)
                    Text(page.room.name).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.control))
            .accessibilityLabel("Name, \(page.room.name). Rename")
        }
    }

    private func save() {
        renaming = false
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty && typed != page.room.name { actions.renameRoom(page.room.id, typed) }
    }

    private func linkRow(_ line: String) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            words(RoomSetupRules.linkRow, line)
            Spacer(minLength: RoomsSpace.x2)
            // With the personal link's row below, the link and its Copy are there.
            if page.canCopyLink && page.personal?.link == nil {
                QuietButton(page.linkCopied ? "Copied" : "Copy", size: .small, spoken: "Copy the room link",
                            action: actions.copyLink)
                    .environment(\.roomsOnCard, false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, RoomsSpace.x2)
        .frame(minHeight: 56)
    }

    /// Under the room link: the switch, then the link as it now is.
    @ViewBuilder private func personalRows(_ row: RoomPersonalRow) -> some View {
        divider
        switchRow(RoomSetupRules.personalSwitch, detail: row.number, isOn: row.isOn, action: actions.setup.personalLink)
        if let link = row.link {
            HStack(spacing: RoomsSpace.x2) {
                Text(link).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: RoomsSpace.x2)
                QuietButton(page.linkCopied ? "Copied" : "Copy", size: .small, spoken: "Copy the room link") {
                    actions.copyGuestLink(page.room.id)
                }
                .environment(\.roomsOnCard, false)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
        }
        if let line = row.line {
            foot(line).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, RoomsSpace.x1)
        }
    }

    // MARK: The screens

    @ViewBuilder private var audience: some View {
        let used = setup.uses?.audience == true
        white {
            switchRow(RoomSetupRules.audienceSwitch, detail: RoomSetupRules.comesOn, offDetail: RoomSetupRules.offLine(setup),
                      isOn: used) {
                actions.setup.use(.audience, !used)
            }
            divider
            switchRow(RoomSetupRules.onLaptop, detail: RoomSetupRules.onLaptopLine, isOn: setup.laptop != nil) {
                actions.setup.laptop(setup.laptop == nil)
            }
        }
        ForEach(RoomSetupRules.leftAlone(setup), id: \.id) { screen in
            white {
                HStack(spacing: RoomsSpace.x2) {
                    Text("Not now on \(screen.name)").font(.rooms(.small)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: RoomsSpace.x2)
                    QuietButton(setup.uses == nil ? "Ask again" : "Use it", size: .small,
                                spoken: "Use \(screen.name) again") { actions.setup.askAbout(screen.id) }
                        .environment(\.roomsOnCard, false)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 56)
            }
        }
        if used {
            audienceDrawing
            audienceLayouts
            shelf(.audience, chosen: RoomPictureRules.forScreen(setup, page.pictures))
            if let line = RoomSetupRules.foot(under: setup.audience.layout) { foot(line) }
            RoomReactionsRow(isOn: setup.audienceReactions, shown: setup.shownReactions,
                             detail: RoomSetupRules.reactionsOnScreen,
                             toggle: { actions.setup.audienceReactions(!setup.audienceReactions) },
                             choose: actions.setup.shownReactions)
            swapRow
        }
    }

    private func shelf(_ place: RoomPicturePlace, chosen: String?) -> some View {
        white {
            RoomPictureShelf(pictures: page.pictures, chosen: chosen, place: place, note: $pictureNote, actions: actions)
                .padding(RoomsSpace.x2).environment(\.roomsOnCard, false)
        }
    }

    @ViewBuilder private var second: some View {
        let used = setup.uses?.second == true
        white {
            switchRow(RoomSetupPart.second.title, detail: RoomSetupRules.comesOn, offDetail: RoomSetupRules.offLine(setup),
                      isOn: used) {
                actions.setup.use(.people, !used)
            }
        }
        if used {
            RoomDisplayDrawing(use: .people, setup: setup)
                .frame(maxHeight: Self.drawingHeight)
            if let screen = setup.myScreens.first {
                RoomLayoutWhy(title: RoomDisplaysRules.layoutName(screen.show, own: setup.ownLayouts),
                              sentence: RoomDisplaysRules.privateUse)
                    .padding(.horizontal, 14)
                RoomMineLayoutChoices(screen: screen, page: page, actions: actions, openRoom: false)
            }
            foot(RoomSetupRules.secondFoot)
            swapRow
        }
    }

    @ViewBuilder private var swapRow: some View {
        if RoomSetupRules.canSwap(setup) {
            white {
                HStack(spacing: RoomsSpace.x2) {
                    Text(RoomSetupRules.swapLine(setup)).font(.rooms(.small))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: RoomsSpace.x2)
                    QuietButton("Swap", size: .small, spoken: "Swap the two screens", action: actions.setup.swap)
                        .environment(\.roomsOnCard, false)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 56)
            }
        }
    }

    // MARK: Recording and you

    @ViewBuilder private var recording: some View {
        white {
            switchRow(RoomRecordingViewRules.menuRow, offDetail: RoomRecordingViewRules.sameSentence,
                      isOn: setup.separateRecording) { actions.setup.separate(!setup.separateRecording) }
        }
        recordingDrawing
        if setup.separateRecording {
            RoomPanelSection(title: RoomRecordingViewRules.layoutsHeading, reset: actions.layoutReset(setup, kept: true))
            RoomLayoutChoices(tiles: layoutTiles, own: setup.ownLayouts, renaming: $renamingLayout,
                              save: actions.setup.own.rename, make: { askLayout(.make(setup.recordingLayout)) })
            if includesMe {
                white {
                    switchRow(RoomRecordingViewRules.includeMe, isOn: setup.alwaysIncludeMe, action: actions.setup.includeMe)
                }
            }
        } else if let reset = actions.layoutReset(setup, kept: true) {
            RoomsLinkButton(RoomLayoutReset.title, action: reset).frame(maxWidth: .infinity)
        }
        RoomReactionsRow(isOn: setup.recordingReactions, shown: setup.shownReactions,
                         detail: RoomSetupRules.reactionsInRecording,
                         toggle: { actions.setup.recordingReactions(!setup.recordingReactions) },
                         choose: actions.setup.shownReactions)
        // Last and on its own: every recording counts down, with a layout of its own or not.
        heading("Count down")
        // On the sand panel the segments\u{2019} own fill would not show: a white card holds them.
        white {
            RoomsSegments(items: RoomSetupRules.countdownSeconds(page.countdown).map { seconds in
                .init(title: RoomSetupRules.countdownSegment(seconds), isChosen: page.countdown == seconds) {
                    actions.setup.countdown(seconds)
                }
            }, fills: true)
            .padding(.horizontal, RoomsSpace.x1)
        }
    }

    /// The picture and its sentence, as the Recording panel has them, with nothing to film yet.
    @ViewBuilder private var recordingDrawing: some View {
        if setup.separateRecording, let chosen = layoutTiles.first(where: \.chosen) {
            chosen.drawing
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: Self.drawingHeight)
                .accessibilityHidden(true)
            RoomLayoutWhy(title: chosen.title).padding(.horizontal, 14)
        }
    }

    private var includesMe: Bool {
        if case .own = setup.recordingLayout { return false }
        return setup.alwaysIncludeMe || setup.recordingLayout != .justMe
    }

    /// The Recording panel\u{2019}s drawings, with the room\u{2019}s own. No "One person": the people are the room\u{2019}s.
    private var layoutTiles: [RoomsTile] {
        var ready = RoomRecordingViewRules.readyCards()
        if setup.uses?.audience == true || setup.recordingLayout == .audience {
            ready.append(.init(mode: .audience, title: RoomAudienceLayouts.sameAsAudience,
                               tiles: RoomAudienceLayouts.tiles(for: setup.audience.layout, own: setup.ownLayouts,
                                                                picture: RoomPictureRules.forScreen(setup, page.pictures))))
        }
        let cards = RoomRecordingViewRules.inOrder(ready, own: RoomAudienceLayouts.forRecording(setup.ownLayouts)
            .map { RoomRecordingViewRules.card($0) })
        return cards.map { card in
            var tile = RoomLayoutTiles.tile(card, chosen: setup.recordingLayout == card.mode) { actions.setup.layout(card.mode) }
            tile.context = {
                RoomLayoutTiles.menu(card, own: setup.ownLayouts, actions: actions.setup.own,
                                     editing: actions.editedLayout(), ask: askLayout, rename: { renamingLayout = $0 })
            }
            return tile
        }
    }

    /// With no room open there is no telling what will be there: a screen and one other stand in.
    private func askLayout(_ ask: RoomLayoutAsk) {
        actions.editLayout(.make(ask, room: page.room.id, own: setup.ownLayouts, screen: true,
                                 others: page.recording?.people.count ?? 1, place: .recording, fromSettings: true,
                                 secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures))
    }

    static let backgroundMark = "background"
    static let pickHeight: CGFloat = 40
    /// Low enough that the tiles under it are on the page at the usual window size.
    static let drawingHeight: CGFloat = 130

    // MARK: Pieces

    func heading(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).foregroundStyle(Brand.muted)
            .padding(.horizontal, 14)
            .padding(.top, RoomsSpace.x1)
            .accessibilityAddTraits(.isHeader)
    }

    private func foot(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).foregroundStyle(Brand.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
    }

    var divider: some View { Rectangle().fill(Brand.quiet).frame(height: 1).padding(.horizontal, 14) }

    private func words(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.rooms(.body, .semibold))
            if let detail {
                Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
    }

    /// `detail` is what the switch does, said only while it is on; `offDetail` what happens now while it is off.
    private func switchRow(_ title: String, detail: String? = nil, offDetail: String? = nil, isOn: Bool,
                           unavailable: String? = nil, action: @escaping () -> Void) -> some View {
        SwitchRow(title: title, detail: unavailable ?? RoomSetupRules.switchLine(isOn: isOn, on: detail, off: offDetail),
                  isOn: isOn, unavailable: unavailable, action: action)
            .padding(.horizontal, 14)
            .padding(.vertical, RoomsSpace.x2)
            .frame(minHeight: 56)
    }

    func more(_ title: String, _ detail: String, _ to: RoomSetupPart) -> some View {
        Button { part = to } label: {
            HStack(spacing: RoomsSpace.x2) {
                words(title, detail)
                Spacer(minLength: RoomsSpace.x2)
                Image(systemName: "chevron.right").font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, RoomsSpace.x2)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.control))
        .accessibilityLabel("\(title): \(detail)")
    }

    func white<Inside: View>(@ViewBuilder _ inside: () -> Inside) -> some View {
        VStack(spacing: 0, content: inside)
            .padding(.vertical, RoomsSpace.x1)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
    }
}
