//
//  RoomSettingsDisplays.swift
//  Greenroom Rooms
//
//  Room settings' Displays, in two parts: Screens (each of the room's screens, with its layout, its name and Remove;
//  no display need be plugged in) and Displays (the ones this room knows, and which screen each is).
//

import SwiftUI

extension RoomSettingsView {
    var displays: some View { RoomSettingsDisplayList(page: page, actions: actions) }
}

struct RoomSettingsDisplayList: View {
    let page: RoomSetupPage
    let actions: RoomActions
    @State private var changing: String?
    @State private var renaming: String?
    @State private var pictureNote: String?
    /// The one card that is open; all are closed as the page comes up.
    @State private var opened: RoomScreenRole?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roomsScrollTop) private var scrollTop
    private let given: [DisplayKnown]?
    /// The open room\u{2019}s Displays draws the displays itself, with what is plugged in now.
    private let screensOnly: Bool
    /// The recording\u{2019}s layout, drawn where the audience sees what is recorded.
    private let recorded: [RoomRecordingViewRules.Tile]?

    /// The open room\u{2019}s: the windows of your screens (`RoomAudience.mineWindows`).
    private let windows: [String: Bool]
    /// The open room\u{2019}s: its audience screen, for what is got ready for it.
    private let audience: RoomAudience?

    /// `known`: the pictures hand in their own; else the room\u{2019}s.
    init(page: RoomSetupPage, actions: RoomActions, known: [DisplayKnown]? = nil, changing: String? = nil,
         renaming: String? = nil, opened: RoomScreenRole? = nil, screensOnly: Bool = false,
         recorded: [RoomRecordingViewRules.Tile]? = nil, windows: [String: Bool] = [:], audience: RoomAudience? = nil) {
        self.audience = audience
        self.windows = windows
        self.page = page
        self.actions = actions
        given = known
        self.screensOnly = screensOnly
        self.recorded = recorded
        _changing = State(initialValue: changing)
        _renaming = State(initialValue: renaming)
        _opened = State(initialValue: opened)
    }

    private var setup: RoomSetup { page.setup }
    private var known: [DisplayKnown] {
        given ?? page.displays
            ?? RoomDisplaysRules.onePicture(setup.displaysKnown, layout: setup.audience.layout.word)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            if let display = known.first(where: { $0.id == changing }) {
                change(display)
            } else {
                heading(RoomDisplaysRules.screensHeading)
                let every = [RoomScreenRole.audience] + setup.myScreens.map { .mine($0.id) }
                ForEach(every, id: \.self) { screen($0) }
                // In Room settings once for the page; in the room\u{2019}s Displays on each card.
                if !screensOnly, let reset = actions.layoutReset(setup, kept: true) {
                    RoomsLinkButton(RoomLayoutReset.title, action: reset).frame(maxWidth: .infinity)
                }
                if RoomScreenRoles.nextID(setup.myScreens) != nil {
                    QuietButton(RoomDisplaysRules.addScreen, size: .small) { actions.audience.editScreen(.add) }
                }
                if !screensOnly {
                    heading(RoomDisplaysRules.displaysHeading)
                    list
                }
            }
        }
        // One that is open from the start (the pictures) is brought up as a press would.
        .onAppear { if let opened { DispatchQueue.main.async { scrollTop?(opened) } } }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            .padding(.horizontal, RoomsSpace.x1).accessibilityAddTraits(.isHeader)
    }

    // MARK: Screens

    /// Closed: one short row. Open: under it a sentence, the layouts and their foot.
    private func screen(_ role: RoomScreenRole) -> some View {
        let option = RoomDisplayOptions.screen(role, setup)
        let title = option.title
        let isOpen = opened == role
        return VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            // Closed it is one short row.
            row(role, option, isOpen: isOpen).padding(.vertical, isOpen ? 0 : -RoomsSpace.x1)
            if case .mine(let id) = role, windows[id] == false {
                HStack(spacing: RoomsSpace.x2) {
                    words(RoomDisplaysRules.closed, small: true)
                    Spacer(minLength: 0)
                    QuietButton(RoomDisplaysRules.openWindow, size: .small,
                                spoken: "\(RoomDisplaysRules.openWindow), \(title)") { actions.audience.mineWindow(id, .open) }
                }
            }
            if isOpen {
                words(role == .audience ? RoomDisplaysRules.audienceShort : RoomDisplaysRules.privateShort, small: true)
                layouts(role)
            }
        }
        .modifier(RoomDisplayPlate(name: title))
        .id(role)
    }

    private func row(_ role: RoomScreenRole, _ option: RoomDisplayOption, isOpen: Bool) -> some View {
        let title = option.title
        let layout = RoomDisplaysRules.layoutName(option.show, own: setup.ownLayouts)
        var window: Bool?
        if case .mine(let id) = role { window = windows[id] }
        // A closed room does not know what is plugged in.
        let place = RoomDisplaysRules.whereShown(role, known: known, knowsPlugged: given != nil || page.displays != nil,
                                                 window: window)
        return HStack(spacing: RoomsSpace.x2) {
            if case .mine(let id) = role, renaming == id {
                RoomScreenNameField(name: title, save: { actions.audience.editScreen(.rename(id, $0)) },
                                    done: { renaming = nil })
            } else {
                Button { toggle(role) } label: {
                    HStack(spacing: RoomsSpace.x3) {
                        RoomShowDrawing(show: option.show, own: setup.ownLayouts, recorded: recorded,
                                        picture: RoomPictureRules.forScreen(setup, page.pictures)).frame(width: 88)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).font(.rooms(.body, .semibold)).truncationMode(.middle)
                            Text(layout).font(.rooms(.small))
                            if let place { Text(place).font(.rooms(.small)).foregroundStyle(Brand.muted) }
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([title, layout, place].compactMap { $0 }.joined(separator: ", "))
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            }
            if case .mine(let id) = role, renaming != id { more(id, title) }
            Button { toggle(role) } label: {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .frame(width: 24, height: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The row says it all, and takes the press.
            .accessibilityHidden(true)
        }
    }

    private func toggle(_ role: RoomScreenRole) {
        let motion = reduceMotion ? nil : RoomsMotion.animation(reduceMotion: false)
        let next = opened == role ? nil : role
        pictureNote = nil
        withAnimation(motion) { opened = next }
        // Once it is laid out, so its top is where it will stay.
        if let next { DispatchQueue.main.async { withAnimation(motion) { scrollTop?(next) } } }
    }

    /// The screen\u{2019}s layouts, right there.
    @ViewBuilder private func layouts(_ role: RoomScreenRole) -> some View {
        switch role {
        case .audience:
            let next = audience?.next ?? RoomAudienceNextShown()
            RoomAudienceLayoutChoices(page: page, actions: actions, openRoom: screensOnly,
                                      resets: screensOnly, next: next, facts: audience?.facts,
                                      pageShape: audience?.pageShape ?? 16.0 / 9)
            RoomPictureShelf(pictures: page.pictures, chosen: RoomPictureRules.forScreen(setup, page.pictures),
                             place: next.live ? .audienceNext : .audience, ready: next.ready?.picture, note: $pictureNote,
                             actions: next.live ? actions.stagingPictures : actions)
            reactions
        case .mine(let id):
            if let screen = setup.myScreens.first(where: { $0.id == id }) {
                let here = known.first { $0.given == role && $0.isHere }
                RoomMineLayoutChoices(screen: screen, page: page, actions: actions, openRoom: screensOnly,
                                      shape: here.flatMap { RoomDisplayShape.of($0.id) } ?? 16.0 / 9,
                                      resets: screensOnly)
            }
        case .nothing:
            EmptyView()
        }
    }

    /// Reactions on the audience screen: the open room\u{2019}s now, else kept for the room.
    private var reactions: some View {
        let on = setup.audienceReactions
        return RoomReactionsRow(isOn: on, shown: setup.shownReactions, detail: RoomSetupRules.reactionsOnScreen,
                                toggle: { (screensOnly ? actions.setAudienceReactions : actions.setup.audienceReactions)(!on) },
                                open: screensOnly ? actions.openReactions : nil, choose: actions.setup.shownReactions)
    }

    private func more(_ id: String, _ title: String) -> some View {
        RoomsMenuButton(name: "More for \(title)", rows: {
            var rows: [RoomsMenuRow] = []
            if windows[id] == true {
                rows.append(RoomsMenuRow(title: RoomDisplaysRules.showWindow, action: { actions.audience.mineWindow(id, .show) }))
                rows.append(RoomsMenuRow(title: RoomDisplaysRules.closeWindow, action: { actions.audience.mineWindow(id, .close) }))
            }
            rows.append(RoomsMenuRow(title: RoomDisplaysRules.rename, action: { renaming = id }))
            if setup.myScreens.count > 1 {
                rows.append(RoomsMenuRow(title: RoomDisplaysRules.remove, destructive: true, action: { remove(id, title) }))
            }
            return rows
        }) {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel("More for \(title)")
    }

    /// Later, so the menu that was pressed has gone.
    private func remove(_ id: String, _ title: String) {
        let on = RoomDisplaysRules.shownOn(.mine(id), known: known)
        DispatchQueue.main.async {
            if RoomAskFirst.removeScreen(title, shown: on).prompt.run() == 0 { actions.audience.editScreen(.remove(id)) }
        }
    }

    // MARK: Displays

    @ViewBuilder private var list: some View {
        let lists = RoomDisplaysRules.lists(known, plugged: [], asking: nil)
        if lists.here.isEmpty && lists.away.isEmpty {
            words(RoomDisplaysRules.empty)
        }
        ForEach(lists.here) { card in
            // Its layout is edited on its screen\u{2019}s card above: here only which screen it is.
            RoomDisplayRow(card: card, screens: setup.myScreens, saysAway: false,
                           change: { changing = card.displayID })
        }
        ForEach(lists.away) { card in
            // A closed room does not know what is plugged in, so it says nothing of it.
            RoomDisplayRow(card: card, screens: setup.myScreens, saysAway: page.displays != nil,
                           change: { changing = card.displayID },
                           forget: {
                               guard let id = card.displayID else { return }
                               RoomDisplayForget.ask(card.name) { actions.audience.forgetDisplay(id) }
                           })
        }
    }

    @ViewBuilder private func change(_ display: DisplayKnown) -> some View {
        RoomsLinkButton("Back to \(RoomDisplaysRules.title)") { changing = nil }
        Text(display.name).font(.rooms(.body, weight: 640)).lineLimit(1).truncationMode(.middle)
            .accessibilityAddTraits(.isHeader)
        RoomDisplayTiles(setup: setup, current: display.given, columns: 4,
                         picture: RoomPictureRules.forScreen(setup, page.pictures)) { role in
            actions.audience.give(display.id, role)
            changing = nil
        }
    }

    private func words(_ text: String, small: Bool = false) -> some View {
        Text(text).font(.rooms(small ? .small : .body)).foregroundStyle(Brand.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A screen\u{2019}s name, typed in its place. Empty gives it back the name of its place.
private struct RoomScreenNameField: View {
    let name: String
    let save: (String) -> Void
    let done: () -> Void
    @State private var typed = ""
    @State private var finished = false
    @FocusState private var typing: Bool

    var body: some View {
        TextField("Screen name", text: $typed)
            .textFieldStyle(.plain)
            .font(.rooms(.body, .semibold))
            .focused($typing)
            .onSubmit { finish(keep: true) }
            .onExitCommand { finish(keep: false) }
            .onChange(of: typing) { _, on in if !on { finish(keep: true) } }
            .accessibilityLabel("Screen name")
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
            .onAppear { (typed, typing) = (name, true) }
    }

    private func finish(keep: Bool) {
        guard !finished else { return }
        finished = true
        if keep && typed != name { save(typed) }
        done()
    }
}
