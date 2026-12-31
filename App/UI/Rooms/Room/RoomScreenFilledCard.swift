//
//  RoomScreenFilledCard.swift
//  Greenroom Rooms
//
//  Your own view of the card that stands in the screen's place while this window fills the shared screen: the same
//  card, with why and what to do. The window's own, never part of the picture that is recorded or sent.
//

import SwiftUI

struct RoomScreenFilledCard: View {
    /// The screen's place in the picture, as shares of it, origin top-left.
    let place: CGRect
    let fold: () -> Void

    var body: some View {
        GeometryReader { picture in
            let size = CGSize(width: picture.size.width * place.width, height: picture.size.height * place.height)
            ViewThatFits {
                content(mark: true)
                content(mark: false)
                MainButton(RoomScreenFilled.button, size: .small, action: fold)
            }
            .frame(width: size.width, height: size.height)
            .background(Brand.quiet)
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            .position(x: picture.size.width * place.midX, y: picture.size.height * place.midY)
        }
        .accessibilityElement(children: .contain)
    }

    private func content(mark: Bool) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            if mark { RoomsMark(height: 40).accessibilityHidden(true) }
            Text(RoomScreenFilled.words)
                .font(.rooms(.body, .semibold))
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
            MainButton(RoomScreenFilled.button, size: .small, action: fold)
        }
        .padding(RoomsSpace.x4)
    }
}
