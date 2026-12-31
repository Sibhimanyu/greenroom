//
//  SecondDisplayStep.swift
//  Greenroom Rooms
//
//  "What do you want on it?" on the second display, its card, and the big number put on displays that look alike.
//  The question of which screen a display is comes on the island (`RoomIslandRules.display`).
//

import SwiftUI

struct SecondCard<Content: View>: View {
    var padding = RoomsSpace.x5
    var width: CGFloat = 400
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) { content }
            .padding(padding)
            .frame(width: width)
            // The shadow is the card's alone: on the whole stack every button would cast one.
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Brand.surface)
                .shadow(color: Brand.shadow, radius: 24, y: 8))
    }
}

/// "What do you want on it?": one of My display\u{2019}s ready-made layouts, or nothing yet.
struct SecondDisplayStep: View {
    let ticked: [SecondPiece]
    let questions: Bool
    let back: () -> Void
    let show: ([SecondPiece]) -> Void

    var body: some View {
        SecondCard {
            Button(action: back) {
                HStack(spacing: 4) {
                    RoomsIcon("chevron.left", small: true)
                    Text("Back").font(.rooms(.small))
                }
                .foregroundStyle(Brand.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text("What do you want on it?").roomsHeading(.heading).fixedSize(horizontal: false, vertical: true)
            RoomMinePresets(pieces: ticked, questions: questions, pick: show)
            QuietButton("Leave it empty", fillsWidth: true) { show([]) }
        }
        .roomsAsks()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What is on your display")
    }
}

struct ScreenNumber: View {
    static let side: CGFloat = 320
    let number: Int
    /// The one the card asks about now.
    var asked = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: 200, weight: .bold)).foregroundStyle(asked ? Brand.ink : .white)
            .frame(width: Self.side, height: Self.side)
            .background(asked ? Brand.honey : Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 48))
    }
}
