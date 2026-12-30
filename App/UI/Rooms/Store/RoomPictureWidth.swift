//
//  RoomPictureWidth.swift
//  Greenroom Rooms
//
//  How wide the room's live picture is made, from how large it is drawn: made smaller than it is drawn, a shared
//  screen's words look soft.
//

import Foundation

enum RoomPictureWidth {
    /// In steps, so resizing the window does not change it at every point. The program itself is 1920 wide.
    static let steps: [CGFloat] = [960, 1280, 1600, 1920]

    /// The pixels across a 16:9 picture fitted into `size`.
    static func drawn(in size: CGSize, scale: CGFloat) -> CGFloat {
        min(size.width, size.height * 16 / 9) * max(scale, 1)
    }

    /// The first step that is not smaller than it is drawn.
    static func made(drawn pixels: CGFloat) -> CGFloat {
        steps.first { $0 >= pixels } ?? steps[steps.count - 1]
    }
}
