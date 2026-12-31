//
//  RoomSendCard.swift
//  Greenroom Rooms
//
//  Send: one recording, people who watch it in a browser signed in with their email, the link, and a copy. Draws
//  `RoomSend`, calls `RoomActions`.
//

import SwiftUI

/// Over the whole window, the page dimmed behind it. Escape closes.
struct RoomSendCard: View {
    let send: RoomSend
    /// A question is up over this card: Escape is its own.
    var questionUp = false
    let actions: RoomActions

    @State private var typed = ""

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
        .background {
            if !questionUp {
                Button("", action: actions.closeSend).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
        // The address stays until its person is listed, so a mistake can be put right.
        // Only what was typed: a press on a team row leaves it.
        .onChange(of: send.people.map(\.email)) { old, new in
            let added = Set(new).subtracting(old)
            if added.contains(where: { typed.localizedCaseInsensitiveContains($0) }) { typed = "" }
        }
    }

    private static let fade: CGFloat = 32

    /// An address is in the field: Send is the one main button.
    private var addressTyped: Bool { !typed.trimmingCharacters(in: .whitespaces).isEmpty }

    /// As tall as its lines. A long list of people scrolls under the email field, which stays where it is; in a
    /// window too short even for that, everything above the buttons scrolls.
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    lines(people: false)
                    // The gap is outside the scroll, so a row passing under never touches the field.
                    if listsPeople { PeopleUnder(fade: Self.fade) { listed }.padding(.top, RoomsSpace.x3) }
                }
                // One scroll only. The fade says there is more below; the space under the last line keeps it clear.
                ScrollView { lines(people: true).padding(.bottom, Self.fade) }
                    .overlay(alignment: .bottom) { Self.faded }
            }
            news
            buttons
                .padding(.horizontal, RoomsSpace.x8)
                .padding(.top, RoomsSpace.x5)
                .padding(.bottom, RoomsSpace.x8)
        }
        .frame(width: 470, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .padding(.vertical, RoomsSpace.x4)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private static var faded: some View {
        LinearGradient(colors: [Brand.surface.opacity(0), Brand.surface], startPoint: .top, endPoint: .bottom)
            .frame(height: fade)
            .allowsHitTesting(false)
    }

    private var listsPeople: Bool {
        switch send.stage {
        case .ready, .blocked: return !send.people.isEmpty || send.anyone?.on == true || !send.teamToSend.isEmpty
        case .signedOut, .notSetUp, .connect: return false
        }
    }

    /// The people, on their own under the lines that stay.
    private var listed: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) { people }
            .padding(.horizontal, RoomsSpace.x8)
            .frame(width: 470, alignment: .leading)
    }

    private func lines(people listing: Bool) -> some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text("Send \(send.name)").roomsHeading(.page).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            middle(people: listing)
        }
        .padding(.horizontal, RoomsSpace.x8)
        .padding(.top, RoomsSpace.x8)
        .frame(width: 470, alignment: .leading)
    }

    /// What just happened stays above the buttons, never scrolled out of sight.
    @ViewBuilder private var news: some View {
        if send.progress != nil || send.problem != nil {
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                if let progress = send.progress { line(progress) }
                if let problem = send.problem { line(problem, color: Brand.red) }
                if send.offersRetry { MainButton("Try again", action: actions.sendRetry) }
            }
            .padding(.horizontal, RoomsSpace.x8)
            .padding(.top, RoomsSpace.x3)
        }
    }

    private func line(_ words: String, color: Color = Brand.ink2) -> some View {
        Text(words).font(.rooms(.body)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func middle(people listing: Bool) -> some View {
        switch send.stage {
        case .signedOut:
            line("Sign in to Greenroom to send a link.")
        case .notSetUp:
            line("Links are not set up on the Greenroom service yet. You can still save a copy.")
        case .connect(let waiting):
            line(waiting ? "Finish connecting in your browser."
                 : send.connectLine ?? "Connect your cloud first. People watch the recording from there.")
        case .blocked(let why):
            line(why)
            if listing { people }
        case .ready:
            line(send.intro)
            if send.youtubeGone {
                line(RoomGoneRules.youtubeWords, color: Brand.amber)
                RoomsLinkButton(RoomGoneRules.again, action: actions.sendYouTubeAgain)
            }
            if let note = send.note { line(note) }
            // The one main button until it is done: the link still plays what was there.
            if send.offersEdit {
                let words = send.onlyReactions ? "Send the video" : "Send your edit"
                if addressTyped {
                    QuietButton(words, action: actions.sendEdit)
                } else {
                    MainButton(words, action: actions.sendEdit)
                }
            }
            if let anyone = send.anyone { choices(anyone) }
            HStack(spacing: RoomsSpace.x2) {
                RoomsPeopleField(placeholder: "Email address", text: $typed, exclude: send.people.map(\.email), first: send.team, ready: true) { actions.sendAdd(typed) }
                MainButton("Send") { actions.sendAdd(typed) }.shown(addressTyped)
            }
            if listing { people }
        }
    }

    private func choices(_ anyone: RoomSend.Anyone) -> some View {
        VStack(spacing: 0) {
            choice("Anyone with the link", "No sign-in. They see the recording, its name and length.", chosen: anyone.on,
                   waiting: anyone.working) { actions.sendAnyone(true) }
            choice("Only people you choose", "Add them by email", chosen: !anyone.on,
                   waiting: anyone.working) { actions.sendAnyone(false) }
        }
        .padding(6)
        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
    }

    private func choice(_ title: String, _ detail: String, chosen: Bool, waiting: Bool,
                        action: @escaping () -> Void) -> some View {
        Button { if !chosen { action() } } label: {
            HStack(spacing: RoomsSpace.x3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink)
                    Text(detail).font(.rooms(.small)).foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if chosen { RoomsIcon(RoomsSymbol.check, small: true) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .unavailable(because: waiting ? "Just a moment." : nil)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var people: some View {
        if !send.teamToSend.isEmpty { RoomSendTeamList(team: send.teamToSend, send: actions.sendAdd) }
        if !send.people.isEmpty || send.anyone?.on == true {
            rows
            // Only while there is a link to turn off.
            if send.link != nil || send.anyone?.on == true {
                RoomsLinkButton("Turn off the link for everyone", action: actions.sendTurnOff)
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(send.people) { person in
                HStack(spacing: RoomsSpace.x2) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.email).font(.rooms(.body)).lineLimit(1).truncationMode(.middle)
                        Text(person.state).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if person.canRemove {
                        TitleButton(icon: RoomsSymbol.close, spoken: "Remove \(person.email)") { actions.sendRemove(person.email) }
                    }
                }
                .frame(minHeight: 40)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: RoomsSpace.x2) {
            switch send.stage {
            case .signedOut: MainButton("Sign in", action: actions.sendSignIn)
            case .connect(let waiting):
                if waiting {
                    Text("Waiting for the browser.").font(.rooms(.small)).foregroundStyle(Brand.muted)
                } else {
                    MainButton("Connect", action: actions.sendConnect)
                }
            case .ready:
                if send.link != nil {
                    let words = send.linkCopied ? "Link copied" : "Copy link"
                    if addressTyped || send.offersEdit || send.offersRetry {
                        QuietButton(words, action: actions.sendCopyLink)
                    } else {
                        MainButton(words, action: actions.sendCopyLink)
                    }
                }
            case .blocked:
                if send.offersUploadAgain { MainButton(RoomGoneRules.again, action: actions.sendUploadAgain) }
                if send.offersEdit { MainButton("Send your edit", action: actions.sendEdit) }
            case .notSetUp: EmptyView()
            }
            QuietButton(send.savingCopy ? "Stop saving the copy" : "Save a copy", action: actions.sendSaveFile)
            QuietButton("Close", action: actions.closeSend)
        }
    }
}

/// Scrolls only once it is longer than the card has room for, and fades at the foot while it does.
private struct PeopleUnder<Inside: View>: View {
    let fade: CGFloat
    @ViewBuilder let inside: Inside
    @State private var held: CGFloat = 0
    @State private var seen: CGFloat = 0

    private var more: Bool { held > seen + 0.5 }

    var body: some View {
        // Never less than two people, or the whole card scrolls instead.
        RoomsFitsHeight(yields: true, atLeast: 96) {
            ScrollView {
                inside
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { held = $0 }
                    .padding(.bottom, more ? fade : 0)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { seen = $0 }
        .overlay(alignment: .bottom) {
            if more {
                LinearGradient(colors: [Brand.surface.opacity(0), Brand.surface], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
                    .allowsHitTesting(false)
            }
        }
    }
}
