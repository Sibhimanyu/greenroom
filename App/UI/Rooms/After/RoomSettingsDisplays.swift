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
    private let given: [DisplayKnown]?
    /// The open room\u{2019}s Displays draws the displays itself, with what is plugged in now.
    private let screensOnly: Bool
    /// The recording\u{2019}s layout, drawn where the audience sees what is recorded.
    private let recorded: [RoomRecordingViewRules.Tile]?

    /// The open room\u{2019}s: the windows of your screens (`RoomAudience.mineWindows`).
    private let windows: [String: Bool]

    /// `known`: the pictures hand in their own; else the room\u{2019}s.
    init(page: RoomSetupPage, actions: RoomActions, known: [DisplayKnown]? = nil, changing: String? = nil,
         renaming: String? = nil, screensOnly: Bool = false,
         recorded: [RoomRecordingViewRules.Tile]? = nil, windows: [String: Bool] = [:]) {
        self.windows = windows
        self.page = page
        self.actions = actions
        given = known
        self.screensOnly = screensOnly
        self.recorded = recorded
        _changing = State(initialValue: changing)
        _renaming = State(initialValue: renaming)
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
                if RoomScreenRoles.nextID(setup.myScreens) != nil {
                    QuietButton(RoomDisplaysRules.addScreen, size: .small) { actions.audience.editScreen(.add) }
                }
                if !screensOnly {
                    heading(RoomDisplaysRules.displaysHeading)
                    list
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
            .padding(.horizontal, RoomsSpace.x1).accessibilityAddTraits(.isHeader)
    }

    // MARK: Screens

    private func screen(_ role: RoomScreenRole) -> some View {
        let option = RoomDisplayOptions.screen(role, setup)
        let title = option.title
        return VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            HStack(spacing: RoomsSpace.x2) {
                if case .mine(let id) = role, renaming == id {
                    RoomScreenNameField(name: title, save: { actions.audience.editScreen(.rename(id, $0)) },
                                        done: { renaming = nil })
                } else {
                    Text(title).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if case .mine(let id) = role { more(id, title) }
                }
            }
            if case .mine(let id) = role, windows[id] == false {
                HStack(spacing: RoomsSpace.x2) {
                    words(RoomDisplaysRules.closed, small: true)
                    Spacer(minLength: 0)
                    QuietButton(RoomDisplaysRules.openWindow, size: .small,
                                spoken: "\(RoomDisplaysRules.openWindow), \(title)") { actions.audience.mineWindow(id, .open) }
                }
            }
            // The words beside the drawing where there is room, under it where there is not.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: RoomsSpace.x3) {
                    drawing(option)
                    about(role, option).frame(minWidth: 160, idealWidth: 160, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                    drawing(option)
                    about(role, option)
                }
            }
        }
        .modifier(RoomDisplayPlate(name: title))
    }

    private func drawing(_ option: RoomDisplayOption) -> some View {
        RoomShowDrawing(show: option.show, own: setup.ownLayouts, recorded: recorded).frame(width: 200)
    }

    private func about(_ role: RoomScreenRole, _ option: RoomDisplayOption) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            if let line = RoomDisplaysRules.useLine(option.show) { words(line, small: true) }
            if let on = RoomDisplaysRules.shownOn(role, known: known) { words(on, small: true) }
            let here = known.first { $0.given == role && $0.isHere }
            if let edit = editPress(role, display: nil, shape: here.flatMap { RoomDisplayShape.of($0.id) }) {
                QuietButton(RoomDisplaysRules.editLayout, size: .small,
                            spoken: "\(RoomDisplaysRules.editLayout), \(option.title)", action: edit)
            }
        }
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
        RoomDisplayTiles(setup: setup, current: display.given, columns: 4) { role in
            actions.audience.give(display.id, role)
            changing = nil
        }
    }

    /// With the room closed too: a new layout is kept, and nothing is put on a screen.
    private func editPress(_ role: RoomScreenRole, display: String?, shape: CGFloat?) -> (() -> Void)? {
        let facts = RoomDisplaysRules.EditFacts(room: page.room.id, setup: setup, fromSettings: !screensOnly,
                                                secondCamera: page.secondCamera.chosen != nil, pictures: page.pictures)
        guard let request = RoomDisplaysRules.request(role, display: display, shape: shape, facts) else { return nil }
        return { actions.editLayout(request) }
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
