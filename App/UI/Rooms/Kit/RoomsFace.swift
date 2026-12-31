//
//  RoomsFace.swift
//  Greenroom Rooms
//
//  A person's circle, the same everywhere: their picture when there is one, else our initials on their colour.
//  A picture that arrives later fades in over the initials and moves nothing.
//

import SwiftUI

struct RoomsFace: View {
    let face: RoomFace?
    let name: String
    let fill: Color
    var size: CGFloat = 32
    var font: Font = .rooms(.small, .bold)

    var body: some View {
        ZStack {
            fill
            RoomsInitials(letters: FaceTile.initials(name), font: font, size: size)
            RoomsFacePicture(face: face, size: size)
        }
        .foregroundStyle(Brand.ink)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The picture alone, over whatever stands for the person without one; nothing until there is one.
struct RoomsFacePicture: View {
    let face: RoomFace?
    let size: CGFloat
    @ObservedObject private var shelf = RoomFaceShelf.shared

    var body: some View {
        let picture = shelf.image(face)
        ZStack {
            if let picture {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high)
                    .frame(width: size, height: size).clipShape(Circle())
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeIn(duration: 0.2), value: picture != nil)
        .allowsHitTesting(false)
    }
}
