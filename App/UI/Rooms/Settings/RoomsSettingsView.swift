//
//  RoomsSettingsView.swift
//  Greenroom Rooms
//
//  The one Settings page (plans/rooms/look/settings.png): you see and hear yourself on the left, three cards on
//  the right. No tabs and no Save: each press applies at once. What belongs to one room is in that room's card.
//

import SwiftUI

struct RoomsSettingsView: View {
    enum Picker: String, Equatable { case camera, mic, speaker, background, countdown }
    enum Dialog: Equatable { case shortcuts, about, signOut, help }

    let values: RoomsSettingsValues
    let actions: RoomsSettingsActions
    @ObservedObject var meter: RoomsSettingsMeter
    var picture: () -> AnyView

    @State private var dialog: Dialog?
    /// The card opens with "Put the usual keys back?" up (renders).
    private let asksReset: Bool
    /// A list to open as the page appears (the room's Background row asks for it).
    private let opens: Picker?
    @State private var places: [Picker: CGRect] = [:]

    init(values: RoomsSettingsValues, actions: RoomsSettingsActions, meter: RoomsSettingsMeter,
         picker: Picker? = nil, dialog: Dialog? = nil, asksReset: Bool = false, picture: @escaping () -> AnyView) {
        self.values = values
        self.actions = actions
        self.meter = meter
        self.picture = picture
        opens = picker
        self.asksReset = asksReset
        _dialog = State(initialValue: dialog)
    }

    /// One camera is no question; the picture shows it.
    private var asksCamera: Bool { values.cameras.count > 1 }
    /// One microphone still has its row, for the level. "Same as the Mac" alone is none.
    private var showsMic: Bool { values.micBlocked || values.mics.count > 1 }
    /// Two microphones beside "Same as the Mac" make it a question.
    private var asksMic: Bool { values.mics.count > 2 }
    /// With no camera there is no picture for a background to be behind.
    private var showsBackgrounds: Bool { !values.cameras.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            bar
            GeometryReader { space in
                let side = min(464, max(372, space.size.width - 92 - 420))
                HStack(alignment: .top, spacing: 28) {
                    // Twelve backgrounds in two rows where there is room for them.
                    look(columns: space.size.width - side - 92 >= 560 ? 6 : 4, short: space.size.height < 600)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    ScrollView {
                        VStack(spacing: RoomsSpace.x4) {
                            you
                            guests
                            recordings
                            RoomsPhonesCard()
                            feet
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: side)
                }
                .padding(.horizontal, RoomsLayout.pageEdge)
                .padding(.top, 10)
                .padding(.bottom, RoomsLayout.pageEdge)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear(perform: openAsked)
        .roomsBehind(dialog != nil)
        .overlay { dialogs }
        .background {
            // Escape with nothing open goes back.
            if dialog == nil {
                Button("Back", action: actions.back).keyboardShortcut(.cancelAction)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }

    // MARK: The bar

    private var bar: some View {
        RoomsTitleBar {
            RoomsBackButton(title: "Settings", action: actions.back)
        } center: {
            EmptyView()
        } trailing: {
            EmptyView()
        }
    }

    // MARK: You see and hear yourself

    /// The picture, whole, and the card of rows under it: never one over the other.
    private func look(columns: Int, short: Bool) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            seen
            if showsMic || asksCamera || showsBackgrounds { ask(columns: columns, short: short) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var seen: some View {
        switch values.picture {
        case .camera, .room:
            // In its own shape, as large as fits.
            Brand.stageDark
                .overlay { picture() }
                .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
                .aspectRatio(values.pictureShape, contentMode: .fit)
        case .needsAccess:
            message("Let Greenroom see you", "macOS asks once.", "Continue", actions.askAccess)
        case .blocked:
            message("macOS is blocking your camera", "Turn on \(AppIdentity.appName) there and your picture appears here.",
                    "Open Camera settings", actions.openCameraSettings)
        case .nothing(let why):
            message(why, "", nil, {})
        }
    }

    /// The room's own sand placeholder, with what is wrong and the one thing to do.
    private func message(_ title: String, _ text: String, _ button: String?, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            RoomsIcon(RoomsSymbol.camera)
            Text(title).font(.rooms(.large, .semibold)).accessibilityAddTraits(.isHeader)
            if !text.isEmpty {
                Text(text).foregroundStyle(Brand.ink2).frame(maxWidth: 320).fixedSize(horizontal: false, vertical: true)
            }
            if let button { MainButton(button, action: action) }
        }
        .multilineTextAlignment(.center)
        .padding(RoomsSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.quietDeep)
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
    }

    private func ask(columns: Int, short: Bool) -> some View {
        VStack(spacing: 0) {
            if asksCamera {
                RoomsPickRow(question: "Camera", answer: values.cameraName, height: Self.askRowHeight) { rows(.camera) }
                    .modifier(RoomsRowHover())
                    .background(place(.camera))
            }
            if showsMic { micRow }
            if !values.speakers.isEmpty { speakerRow }
            if showsBackgrounds {
                let grid = RoomsTileGrid(tiles: backgrounds, columns: columns)
                // Three rows in a short window would leave the picture no room: two, and the rest scroll.
                if short && columns < 6 && values.backgrounds.count > 8 {
                    ScrollView { grid }.scrollIndicators(.visible).frame(height: Self.shortGridHeight)
                        .padding(.top, RoomsSpace.x1)
                } else {
                    grid.padding(.top, RoomsSpace.x1)
                }
            }
        }
        .padding(RoomsSpace.x2)
        // The sand of the cards beside it: under the picture, white on the page would be no card at all.
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .roomsOnCard()
    }

    private var backgrounds: [RoomsTile] {
        values.backgrounds.map { choice in
            RoomsTile(id: choice.id, title: choice.name, chosen: choice.isChosen,
                      drawing: AnyView(RoomsBackgroundDrawing(id: choice.id))) { actions.chooseBackground(choice.id) }
        }
    }

    private var micRow: some View {
        let blocked = values.micBlocked
        let answer = blocked ? "Blocked by macOS" : values.micName
        let label = HStack(spacing: RoomsSpace.x2) {
            Text("Microphone").font(.rooms(.body, .semibold)).layoutPriority(1)
            Spacer(minLength: RoomsSpace.x2)
            if !blocked { RoomsMicLevel(meter: meter) }
            Text(answer).font(.rooms(.body)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
            if blocked || asksMic {
                Image(systemName: "chevron.right").font(.rooms(.small, .semibold)).imageScale(.small)
                    .foregroundStyle(Brand.muted).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Self.askRowHeight)
        .contentShape(Rectangle())
        return Group {
            if blocked {
                Button(action: actions.openMicSettings) { label }.buttonStyle(.plain).modifier(RoomsRowHover())
            } else if asksMic {
                RoomsMenuButton(name: "Microphone", rows: { rows(.mic) }) { label }.modifier(RoomsRowHover())
            } else {
                label
            }
        }
        .background(place(.mic))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone, \(answer)")
        .accessibilityAddTraits(blocked || asksMic ? .isButton : .isStaticText)
    }

    private var speakerRow: some View {
        RoomsMenuButton(name: "Speaker", rows: { rows(.speaker) }) {
            HStack(spacing: RoomsSpace.x2) {
                Text("Speaker").font(.rooms(.body, .semibold)).layoutPriority(1)
                Spacer(minLength: RoomsSpace.x2)
                Text(values.speakerName).font(.rooms(.body)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.right").font(.rooms(.small, .semibold)).imageScale(.small)
                    .foregroundStyle(Brand.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(height: Self.askRowHeight)
            .contentShape(Rectangle())
        }
        .modifier(RoomsRowHover())
        .background(place(.speaker))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speaker, \(values.speakerName)")
        .accessibilityAddTraits(.isButton)
    }

    private static let askRowHeight: CGFloat = 44
    /// Two rows of background tiles and the top of the third, which says there is more.
    private static let shortGridHeight: CGFloat = 204

    // MARK: You

    @ViewBuilder private var you: some View {
        sand {
            switch values.account {
            case let .signedIn(name, email):
                person(name: name, title: name, line: "Signed in") {
                    if values.signOutBlocked == nil {
                        QuietButton("Sign out") { dialog = .signOut }
                    }
                }
                .accessibilityHint(email)
            case .signedOut(let problem):
                person(name: nil, title: "Not signed in", line: problem ?? "Sign in to keep your connections with you.") {
                    QuietButton("Sign in", action: actions.signIn)
                }
            case .signingIn(let code):
                VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                    Text("Finish signing in in your browser").font(.rooms(.heading, .semibold))
                    if !code.isEmpty { Text("The page shows the code \(code).").foregroundStyle(Brand.muted) }
                    HStack(spacing: RoomsSpace.x2) {
                        QuietButton("Open the page again", size: .small, action: actions.openSignInPage)
                        QuietButton("Cancel", size: .small, action: actions.cancelSignIn)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func person<Trailing: View>(name: String?, title: String, line: String,
                                        @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: RoomsSpace.x4) {
            ZStack {
                Circle().fill(Brand.line)
                if let name, !name.isEmpty {
                    RoomsInitials(letters: FaceTile.initials(name), font: .rooms(.input, .bold), size: 60)
                } else {
                    RoomsIcon(RoomsSymbol.person)
                }
            }
            .frame(width: 60, height: 60)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rooms(.large, .semibold)).lineLimit(1).truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                Text(line).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
    }

    // MARK: Guests and recordings

    private var guests: some View {
        sand {
            VStack(alignment: .leading, spacing: RoomsSpace.x1) {
                heading("Participants")
                line("Join from anywhere",
                     values.guestsConnected ? "Your Zoom account is connected. You let each person in."
                        : values.guestsRanOut ? RoomGuestLink.accountRanOut
                                            : (values.signedOut ? "Sign in to Greenroom first, then connect your Zoom account."
                                               : "Connect your Zoom account once, in your browser.")) {
                    // Signed out, the press signs you in: it says so.
                    QuietButton(values.signedOut ? "Sign in" : values.guestsConnected ? "Change" : "Connect your Zoom account",
                                spoken: values.signedOut ? "Sign in"
                                    : values.guestsConnected ? "Change the connected Zoom account" : "Connect your Zoom account",
                                action: actions.connectGuests)
                }
            }
        }
    }

    private var recordings: some View {
        sand {
            VStack(alignment: .leading, spacing: 0) {
                heading("Recordings").padding(.bottom, RoomsSpace.x1)
                line(values.folderTitle, values.folderProblem ?? values.spaceLine) {
                    HStack(spacing: RoomsSpace.x2) {
                        if values.recording == nil {
                            QuietButton("Change", spoken: "Save recordings in another folder", action: actions.changeFolder)
                        }
                        QuietButton("Show", spoken: "Show the recordings in Finder", action: actions.showFolder)
                    }
                }
                if let copies = values.copiesToCloud {
                    divider
                    SwitchRow(title: "Also copy to the cloud", detail: "Every recording, not only the ones you send",
                              isOn: copies, action: actions.toggleCloudCopy)
                        .frame(minHeight: 56)
                }
                divider
                VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                    Text("Count down before recording").font(.rooms(.body, .medium))
                    RoomsSegments(items: values.countdownChoices.map { choice in
                        .init(title: RoomSetupRules.countdownSegment(Int(choice.id) ?? 0), isChosen: choice.isChosen) {
                            pick(.countdown, choice.id)
                        }
                    }, fills: true)
                    // Its own fill is this card\u{2019}s sand: a white edge shows where it is.
                    .padding(3)
                    .background(Brand.surface, in: Capsule())
                }
                .padding(.vertical, RoomsSpace.x2)
            }
        }
    }

    /// The column is as narrow as 372: there the last one goes under the others, or it would push the cards wider.
    private var feet: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RoomsSpace.x5) {
                pages
                Spacer(minLength: 0)
                again
            }
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                HStack(spacing: RoomsSpace.x5) { pages }
                again
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, RoomsSpace.x2)
    }

    @ViewBuilder private var pages: some View {
        RoomsLinkButton("Keyboard shortcuts") { dialog = .shortcuts }
        RoomsLinkButton("Help") { dialog = .help }
        RoomsLinkButton("About") { dialog = .about }
    }

    @ViewBuilder private var again: some View {
        if values.picture != .room {
            RoomsLinkButton("Run setup again", action: actions.runSetup)
        }
    }

    private func sand<Inside: View>(@ViewBuilder _ inside: () -> Inside) -> some View {
        inside()
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .roomsOnCard()
    }

    private func heading(_ title: String) -> some View {
        Text(title).roomsHeading(.large).accessibilityAddTraits(.isHeader)
    }

    private func line<Trailing: View>(_ title: String, _ detail: String?, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.rooms(.body, .medium))
                if let detail, !detail.isEmpty {
                    Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 6)
        .frame(minHeight: 56)
    }

    private var divider: some View {
        Rectangle().fill(Brand.line).frame(height: 1).accessibilityHidden(true)
    }

    // MARK: Choices

    private func choices(_ kind: Picker) -> [RoomsSettingsChoice] {
        switch kind {
        case .camera: return values.cameras
        case .mic: return values.mics
        case .speaker: return values.speakers
        case .background: return values.backgrounds
        case .countdown: return values.countdownChoices
        }
    }

    private func rows(_ kind: Picker) -> [RoomsMenuRow] {
        choices(kind).map { choice in
            RoomsMenuRow(title: choice.name, isChosen: choice.isChosen) { pick(kind, choice.id) }
        }
    }

    private func pick(_ kind: Picker, _ id: String) {
        switch kind {
        case .camera: actions.chooseCamera(id)
        case .mic: actions.chooseMic(id)
        case .speaker: actions.chooseSpeaker(id)
        case .background: actions.chooseBackground(id)
        case .countdown: actions.setCountdown(Int(id) ?? 0)
        }
    }

    /// Where a row is, so a list asked for from outside can hang from it.
    private func place(_ kind: Picker) -> some View {
        GeometryReader { space in
            Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, frame in places[kind] = frame }
        }
    }

    private func openAsked() {
        guard let opens else { return }
        // Once the page has its places.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let frame = places[opens] else { return }
            RoomsMenus.shared.show(name: opens.rawValue.capitalized, rows: rows(opens), from: frame)
        }
    }

    // MARK: Dialogs

    @ViewBuilder private var dialogs: some View {
        switch dialog {
        case .shortcuts:
            RoomsShortcutsCard(page: values.keys, actions: actions, asking: asksReset) {
                actions.stopShortcut()
                dialog = nil
            }
        case .help:
            RoomsDialog(close("Help", RoomsHelpWords.lines.joined(separator: "\n\n"))) { _ in dialog = nil }
        case .about:
            RoomsDialog(close(AppIdentity.appName, values.version)) { _ in dialog = nil }
        case .signOut:
            RoomsDialog(RoomAskFirst.signOut.prompt) { button in
                dialog = nil
                if button == 0 { actions.signOut() }
            }
        case nil:
            EmptyView()
        }
    }

    /// Nothing to answer: one press puts it away.
    private func close(_ title: String, _ text: String = "") -> RoomPrompt {
        RoomPrompt(title: title, text: text, presses: [RoomPress("Close", .main)])
    }
}
