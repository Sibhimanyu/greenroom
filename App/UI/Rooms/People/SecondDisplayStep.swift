//
//  SecondDisplayStep.swift
//  Greenroom Rooms
//
//  "What do you want on it?" on the second display, its card, and the number and name put on a display
//  that is asked about or waits.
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

/// On a display that is asked about or waits: its number, and its name under it, readable from across a room.
struct ScreenNumber: View {
    static let side: CGFloat = 320
    static let gap: CGFloat = 24
    static let nameHeight: CGFloat = 112
    static let height = side + gap + nameHeight
    /// The widest the name's plate may be on a display this wide.
    static func width(on display: CGFloat) -> CGFloat { max(side, (display * 0.8).rounded(.down)) }

    let number: Int
    let name: String
    let width: CGFloat
    /// The one the card asks about now.
    var asked = false

    var body: some View {
        VStack(spacing: Self.gap) {
            RoomsDisplayMark(number: number, side: Self.side, honey: asked)
            Text(name)
                .font(Font(RoomsFont.named(64, weight: 600) as CTFont)).foregroundStyle(Brand.onAct)
                .lineLimit(1).minimumScaleFactor(0.4).truncationMode(.middle)
                .padding(.horizontal, RoomsSpace.x5)
                .frame(height: Self.nameHeight)
                .background(Brand.island.opacity(0.85), in: RoundedRectangle(cornerRadius: RoomsCorner.roomSmall))
        }
        .frame(width: width, height: Self.height)
    }
}
