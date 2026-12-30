//
//  RoomsFilledPicture.swift
//  Greenroom Rooms
//
//  A picture that fills its place and is cut to it. `clipShape` and `clipped` hide what is cut off but leave it
//  pressable, so it lay over the buttons beside it (an upright camera over a window's header). This one takes no
//  press at all: whoever wants one puts it on the frame, with `contentShape`. Every filled picture is one of these.
//

import SwiftUI

struct RoomsFilledPicture: View {
    private let image: Image
    private var alignment = Alignment.center
    private var mirrored = false
    private var cut: (pixels: CGSize, fromTop: CGFloat)? = nil

    /// Keeps the part at `alignment` in view.
    init(_ image: Image, alignment: Alignment = .center, mirrored: Bool = false) {
        self.image = image
        self.alignment = alignment
        self.mirrored = mirrored
    }

    /// Its middle kept from side to side, and of what is too tall the share `fromTop` cut from the top: 0 keeps the
    /// top, 0.5 the middle.
    init(_ picture: CGImage, fromTop: CGFloat, mirrored: Bool = false) {
        image = Image(decorative: picture, scale: 1)
        self.mirrored = mirrored
        cut = (CGSize(width: picture.width, height: picture.height), fromTop)
    }

    var body: some View {
        Color.clear
            .overlay(alignment: alignment) {
                if let cut {
                    GeometryReader { space in
                        let scale = max(space.size.width / cut.pixels.width, space.size.height / cut.pixels.height)
                        let size = CGSize(width: cut.pixels.width * scale, height: cut.pixels.height * scale)
                        image.resizable()
                            .frame(width: size.width, height: size.height)
                            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                            .offset(x: (space.size.width - size.width) / 2,
                                    y: (space.size.height - size.height) * cut.fromTop)
                    }
                } else {
                    image.resizable().scaledToFill()
                        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
                }
            }
            .clipped()
            .allowsHitTesting(false)
    }
}
