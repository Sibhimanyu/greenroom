//
//  RoomPictureDraw.swift
//  Greenroom Rooms
//
//  One picture with a layout of its own (`RoomPictureLayout`): its parts placed as the audience screen places an
//  own layout (`RoomAudienceView`), with its own glides, at the program\u{2019}s own size. The render queue\u{2019}s own;
//  nothing is made while One picture shows the recording\u{2019}s picture.
//

import CoreGraphics
import Foundation

struct RoomPictureDraw {
    private var view = RoomAudienceView()

    /// The places now. Nil: the recording\u{2019}s picture is what is sent (that was chosen, there is no room\u{2019}s choice
    /// to place from, or the layout waits for a screen).
    mutating func step(_ choice: RoomOnePictureChoice, _ live: RoomAuto.Inputs?, _ sources: DirectorSources,
                       now: TimeInterval) -> (picture: RoomShowing, shot: ResolvedShot)? {
        guard var layout = choice.layout, let live else {
            view = RoomAudienceView()
            return nil
        }
        // The camera is off: the screen still goes, without you.
        if !sources.ownerCameraOn { layout = RoomPictureLayout.withoutMe(layout) }
        return view.step(layout, live, sources, on: DirectorRules.programSize, background: ShotStandard.background, now: now)
    }
}

/// Your own view while participants get One picture: that very picture as one large tile, in place of the shared
/// screen and of your own camera, everybody else beside it as beside a shared screen. The window\u{2019}s alone: nothing
/// that is recorded, sent or shown to others has it, so it is never in a picture of itself.
enum RoomPictureTile {
    private static let screenBox = "room-screen"

    /// `mine`: your view\u{2019}s picture now, for its order. `inIt`: whose tiles the sent picture already is, besides yours.
    static func showing(_ mine: RoomShowing, others: [UInt32], inIt: Set<UInt32>) -> RoomShowing {
        let rest = others.filter { !inIt.contains($0) }
        var side = mine.side.filter(rest.contains)
        side += rest.filter { !side.contains($0) }.prefix(max(0, RoomAuto.sideSlots - side.count))
        return RoomShowing(kind: .screen, side: side, more: rest.count - side.count)
    }

    /// The screen\u{2019}s place becomes the tile: 16 by 9, whole, and drawn from the picture handed in as `.share`.
    static func shot(_ placed: ResolvedShot) -> ResolvedShot {
        var out = placed
        guard let at = out.boxes.firstIndex(where: { $0.id == screenBox }) else { return out }
        let box = out.boxes[at]
        let width = min(box.rect.width, box.rect.height * 16 / 9).rounded(), height = (width * 9 / 16).rounded()
        let rect = CGRect(x: (box.rect.midX - width / 2).rounded(), y: (box.rect.midY - height / 2).rounded(),
                          width: width, height: height)
        out.boxes[at] = ResolvedBox(id: box.id, role: box.role, sources: [.share], rect: rect,
                                    radius: RoomStageLook.radius(of: rect), border: false, fit: .fit, nameChip: false)
        return out
    }

    /// Where the tile is, in shares of the picture, origin top-left.
    static func place(in shot: ResolvedShot) -> CGRect? {
        guard let rect = shot.boxes.first(where: { $0.id == screenBox })?.rect else { return nil }
        let size = DirectorRules.programSize
        return CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                      width: rect.width / size.width, height: rect.height / size.height)
    }

    /// Where your screen is inside the tile, for the whiteboard and the card drawn over it; the whole tile when the
    /// sent picture has no place of its own for it.
    static func screen(of sent: ResolvedShot?, in tile: CGRect) -> CGRect {
        guard let inside = sent.flatMap(RoomScreenBox.place) else { return tile }
        return CGRect(x: tile.minX + inside.minX * tile.width, y: tile.minY + inside.minY * tile.height,
                      width: inside.width * tile.width, height: inside.height * tile.height)
    }
}
