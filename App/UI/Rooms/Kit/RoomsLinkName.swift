//
//  RoomsLinkName.swift
//  Greenroom Rooms
//
//  "Room link": the room's own simple link, chosen and copied. In Room settings and on Add people, Participants.
//  Draws what it is given; removing is asked first.
//

import SwiftUI

/// The part's facts and presses, from whoever owns them.
struct RoomNames {
    var page: (UUID) -> RoomNamePage? = { _ in nil }
    var appeared: (UUID) -> Void = { _ in }
    var typed: (UUID, String) -> Void = { _, _ in }
    var create: (UUID) -> Void = { _ in }
    var change: (UUID) -> Void = { _ in }
    var leave: (UUID) -> Void = { _ in }
    var remove: (UUID, String) -> Void = { _, _ in }
    var copy: (UUID, String) -> Void = { _, _ in }
    var signIn: () -> Void = {}
}

extension EnvironmentValues {
    @Entry var roomNames: RoomNames? = nil
}

/// Nothing where nobody answers for it (the sample app).
struct RoomLinkNamePart: View {
    let room: UUID
    @Environment(\.roomNames) private var names

    var body: some View {
        if let names {
            Group {
                if let page = names.page(room) { RoomLinkNameCard(room: room, page: page, names: names) }
            }
            .onAppear { names.appeared(room) }
        }
    }
}

struct RoomLinkNameCard: View {
    let room: UUID
    let page: RoomNamePage
    var names = RoomNames()
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            Text(RoomLinkName.heading).font(.rooms(.body, .semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(RoomsSpace.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch page.show {
        case .signedOut:
            words(RoomLinkName.signIn)
            QuietButton("Sign in", size: .small, action: names.signIn).environment(\.roomsOnCard, false)
        case .choosing(let draft, let answer):
            choosing(draft, answer)
            olderNames
        case .made(let url):
            made(url)
            olderNames
        }
    }

    @ViewBuilder private var olderNames: some View {
        if !page.older.isEmpty {
            words(RoomLinkName.older)
            ForEach(page.older, id: \.self) { name in
                HStack(spacing: RoomsSpace.x2) {
                    Text(page.base + name).font(.rooms(.small)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    RoomsLinkButton(RoomLinkName.remove) { names.remove(room, name) }
                }
            }
        }
    }

    @ViewBuilder private func made(_ url: String) -> some View {
        Text(RoomLinkName.shown(url)).font(.rooms(.body)).textSelection(.enabled)
            .lineLimit(2).truncationMode(.middle)
        HStack(spacing: RoomsSpace.x3) {
            QuietButton(page.copied ? RoomLinkName.copied : RoomLinkName.copy, size: .small, spoken: "Copy the room link") {
                names.copy(room, url)
            }
            .environment(\.roomsOnCard, false)
            RoomsLinkButton(RoomLinkName.change) { names.change(room) }
            Spacer(minLength: 0)
            RoomsLinkButton(RoomLinkName.remove) { names.remove(room, String(url.split(separator: "/").last?.split(separator: "#").last ?? "")) }
        }
    }

    @ViewBuilder private func choosing(_ draft: String, _ answer: RoomNamePage.Answer) -> some View {
        words(page.changing ? RoomLinkName.changeLine : RoomLinkName.line)
        VStack(alignment: .leading, spacing: RoomsSpace.x1) {
            if let lead = RoomLinkName.lead(page.base) {
                Text(lead).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
            }
            TextField("name", text: $text)
                .textFieldStyle(.plain)
                .font(.rooms(.body, .semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous))
                .accessibilityLabel("The name in the link")
                .onSubmit { names.create(room) }
                .onAppear { text = draft }
                .onChange(of: text) { _, now in
                    let made = RoomLinkName.typed(now)
                    if made != now { text = made }
                    if made != draft { names.typed(room, made) }
                }
                .onChange(of: draft) { _, now in if now != text { text = now } }
        }
        switch answer {
        case .nothing: EmptyView()
        case .checking: words(RoomLinkName.checking)
        case .free(let moves): words(moves ? RoomLinkName.moves : RoomLinkName.free, Brand.liveText)
        case .not(let why, let offers):
            words(offers.isEmpty ? why : "\(why). \(RoomLinkName.tryThese)", Brand.amber)
            ForEach(offers, id: \.self) { offer in
                QuietButton(offer, size: .small, spoken: "Use \(offer)") { names.typed(room, offer) }
                    .environment(\.roomsOnCard, false)
            }
        }
        HStack(spacing: RoomsSpace.x3) {
            if page.offersCreate {
                MainButton(RoomLinkName.create, size: .small) { names.create(room) }
            }
            if page.busy { ProgressView().controlSize(.small) }
            if page.changing { RoomsLinkButton(RoomLinkName.keep) { names.leave(room) } }
        }
    }

    private func words(_ text: String, _ colour: Color = Brand.muted) -> some View {
        Text(text).font(.rooms(.small)).foregroundStyle(colour).fixedSize(horizontal: false, vertical: true)
    }
}
