//
//  RoomShareAskCard.swift
//  Greenroom Rooms
//
//  "Share your screen?" over the room\u{2019}s picture, as the room opens. It blocks nothing: the toolbar and the door
//  stay reachable. No key presses its filled button from elsewhere (Return in a text field must never share);
//  Escape is Not now only while nothing else open would take it.
//

import SwiftUI

/// The app sets a real still of what would be shared, where macOS allows one without asking. Nil draws none.
enum RoomShareStills {
    @MainActor static var live: ((RoomShareCard.Subject) -> AnyView)?
}

struct RoomShareAskCard: View {
    static let width: CGFloat = 380

    let card: RoomShareCard
    /// `RoomModel.cardTakesEscape`.
    var escapes = false
    let press: (RoomShareChoice) -> Void
    @ObservedObject private var menus = RoomsMenus.shared

    var body: some View {
        // One column: the picture and the buttons are as wide as the card, so both sides are even.
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(card.title).font(.rooms(.heading, weight: 640))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !card.what.isEmpty { subject }
            if let note = card.note {
                Text(note).font(.rooms(.small)).foregroundStyle(Brand.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if card.owes {
                Text(RoomShareAsk.notStarted).font(.rooms(.small, .medium)).foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if card.waiting { ProgressView().controlSize(.small).accessibilityHidden(true) }
            // Side by side as far as the words fit; else one under another.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RoomsSpace.x2) { choices }
                VStack(spacing: RoomsSpace.x2) { choices }
            }
            .padding(.top, RoomsSpace.x1)
        }
        .padding(RoomsSpace.x6)
        .frame(maxWidth: Self.width, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .foregroundStyle(Brand.ink)
        // One shadow for the card, not one under each thing on it.
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 24, y: 14)
        .environment(\.roomsOnCard, false)
        .background {
            if escapes && menus.open == nil {
                Button("") { press(.notNow) }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.title)
    }

    private var subject: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            if let what = card.subject, let still = RoomShareStills.live {
                still(what)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.quiet))
                    .accessibilityHidden(true)
            }
            HStack(spacing: RoomsSpace.x2) {
                RoomsIcon(RoomsSymbol.screen, small: true).foregroundStyle(Brand.ink2)
                Text(card.what).font(.rooms(.body, .medium)).lineLimit(2).truncationMode(.middle)
            }
        }
    }

    private var choices: some View {
        let answers = (card.main.map { [$0] } ?? []) + card.others
        return RoomPromptButtons(prompt: card.prompt, fillsWidth: true) { press(answers[$0]) }
    }
}
