//
//  RoomLaptopPictureDraw.swift
//  Greenroom Rooms
//
//  The audience screen\u{2019}s own picture as a laptop is sent it: drawn by the same code as this Mac\u{2019}s
//  (`RoomAudienceFeed.compose`, `ShotDrawing`), with the laptop\u{2019}s own screen left out so its place shows the page\u{2019}s
//  ground, and the mark under it (`RoomLaptopMark`). Also reads from either kind of audience page what
//  `RoomLaptopPictureRules` chooses by.
//

import CoreGraphics
import CoreImage
import Foundation

enum RoomLaptopPictureDraw {
    // MARK: A page of chosen parts (`LiveAudiencePicture`)

    /// `onlyScreen`: nothing but the shared screen is chosen. `yours`: the shared screen is this laptop\u{2019}s.
    static func facts(_ content: RoomAudienceFeed.Content, onlyScreen: Bool, yours: Bool) -> RoomLaptopFacts {
        var f = RoomLaptopFacts()
        f.page = content.size
        f.others = !onlyScreen
        for (index, slot) in content.slots.enumerated() {
            switch slot.source {
            case .screen:
                f.screens.append(.init(yours: yours, pixels: top(slot.rect, content.size),
                                       radius: slot.square ? 0 : RoomAudienceFeed.corner, faded: slot.alpha < 1))
                // A live picture drawn after the screen lies over it.
                f.over += content.slots.dropFirst(index + 1).map { top($0.rect, content.size) }
            case .recording: f.yoursInside = yours
            default: break
            }
        }
        return f
    }

    /// The page without the shared screen: its place shows the placeholder a chosen layout has there, else what the
    /// page has there.
    static func withoutScreen(_ content: RoomAudienceFeed.Content, me: CameraPicture? = nil) -> CIImage {
        var bare = content
        bare.slots = bare.slots.compactMap { slot in
            guard case .screen = slot.source else { return slot }
            guard let held = content.screenStandIn else { return nil }
            var out = slot
            out.source = .picture(held)
            return out
        }
        return RoomAudienceFeed.compose(bare, screen: nil, me: me)
    }

    // MARK: A layout of the room\u{2019}s own (`RoomAudienceView`)

    /// `yours`: the shared screen is this laptop\u{2019}s. With no screen its part is a placeholder, a box like any other.
    static func facts(_ shot: ResolvedShot, on page: CGSize, yours: Bool) -> RoomLaptopFacts {
        var f = RoomLaptopFacts()
        f.page = page
        let whole = CGRect(origin: .zero, size: page)
        for (index, box) in shot.boxes.enumerated() {
            guard isScreen(box) else { f.others = true; continue }
            f.screens.append(.init(yours: yours, pixels: box.rect, radius: radius(box), fit: box.fit == .fit,
                                   odd: box.layerShape == .circle || box.layerShape == .cutout, faded: box.opacity < 1))
            f.over += shot.boxes.dropFirst(index + 1).map(\.rect)
            // A screen with ground round it is a design of its own.
            if !box.rect.insetBy(dx: -1, dy: -1).contains(whole) { f.others = true }
        }
        return f
    }

    /// The same shot with the screen left out, for `ShotDrawing`: its placeholder is in its place, to lie under the
    /// laptop\u{2019}s own screen; with none, the ground.
    static func withoutScreen(_ shot: ResolvedShot) -> ResolvedShot {
        var out = shot
        out.boxes = shot.boxes.compactMap { box in
            guard isScreen(box) else { return box }
            guard let held = box.standIn else { return nil }
            var under = ResolvedBox(id: box.id + "-hold", role: box.role, sources: [], rect: box.rect, radius: box.radius,
                                    border: false, fit: .fill, nameChip: false, layerShape: box.layerShape)
            under.picture = held
            return under
        }
        return out
    }

    private static func isScreen(_ box: ResolvedBox) -> Bool {
        box.sources.first.map(RoomStageLook.isScreen) == true
    }

    private static func radius(_ box: ResolvedBox) -> CGFloat {
        CGFloat(box.radius) * min(box.rect.width, box.rect.height) / 2
    }

    /// Bottom-left pixels to top-left ones.
    private static func top(_ r: CGRect, _ page: CGSize) -> CGRect {
        CGRect(x: r.minX, y: page.height - r.maxY, width: r.width, height: r.height)
    }

    // MARK: The mark under it

    /// The size sent for a page drawn at `height` lines.
    static func sent(_ page: CGSize, height: Int) -> CGSize {
        let k = CGFloat(height) / min(page.width, page.height)
        func even(_ v: CGFloat) -> CGFloat { (v / 2).rounded() * 2 }
        return CGSize(width: even(page.width * k), height: even(page.height * k) + CGFloat(RoomLaptopMark.lines))
    }

    /// `picture` scaled to `size` less the mark\u{2019}s lines, with the mark under it.
    static func marked(_ picture: CIImage, mark: RoomLaptopMark, size: CGSize) -> CIImage {
        let lines = CGFloat(RoomLaptopMark.lines)
        // Video has no alpha: a part-covered edge (where two things meet) would arrive as a dark hairline, so what
        // shows through it is filled from the pixel beside it.
        var filled = picture
        for (x, y) in [(0.0, 1.0), (0, -1), (1, 0), (-1, 0)] {
            filled = filled.composited(over: picture.transformed(by: CGAffineTransform(translationX: x, y: y)))
        }
        var out = filled.cropped(to: picture.extent)
            .transformed(by: CGAffineTransform(translationX: -picture.extent.minX, y: -picture.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / picture.extent.width,
                                               y: (size.height - lines) / picture.extent.height))
            .transformed(by: CGAffineTransform(translationX: 0, y: lines))
        out = out.composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: size.width, height: lines)))
        let cell = size.width / CGFloat(RoomLaptopMark.cells)
        for (index, white) in mark.bits.enumerated() where white {
            let rect = CGRect(x: CGFloat(index) * cell, y: 0, width: cell, height: lines)
            out = CIImage(color: .white).cropped(to: rect).composited(over: out)
        }
        return out.cropped(to: CGRect(origin: .zero, size: size))
    }
}
