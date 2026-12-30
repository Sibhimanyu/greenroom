//
//  StageScreenCover.swift
//  Greenroom
//
//  A calm card in the captured screen's place, for a screen that has nothing to show (a room in full screen on it,
//  Rooms only). Every picture made from the screen gets it: recording, call, guests, audience screen. It fades in
//  and out as a change of shot does. The held screen picture is never shown under it as if it were live: the card
//  is over the capture as it comes in.
//

import AppKit
import CoreImage

struct StageScreenCover {
    private(set) var on = false
    private var since = -Double.infinity
    private var card: (size: CGSize, image: CIImage)?

    mutating func set(_ on: Bool, at now: TimeInterval) -> Bool {
        guard on != self.on else { return false }
        self.on = on
        since = now
        return true
    }

    /// 0: the screen alone. 1: the card alone.
    func amount(at now: TimeInterval) -> Double {
        let t = min(1, max(0, (now - since) / DirectorRules.fadeSeconds))
        return on ? t : 1 - t
    }

    /// `screen` with the card over it, or nil when there is no card to draw.
    mutating func over(_ screen: CIImage, at now: TimeInterval) -> CIImage? {
        let amount = amount(at: now)
        let extent = screen.extent
        guard amount > 0, !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return nil }
        if card?.size != extent.size {
            card = Self.drawn(extent.size).map { (extent.size, $0) }
        }
        guard var image = card?.image else { return nil }
        image = image.transformed(by: CGAffineTransform(scaleX: extent.width / image.extent.width,
                                                        y: extent.height / image.extent.height))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        if amount >= 1 { return image }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount)])
            .composited(over: screen)
    }

    /// The room's sand with the small Greenroom mark, at no more than the program's width.
    private static func drawn(_ size: CGSize) -> CIImage? {
        let k = min(1, DirectorRules.programSize.width / size.width)
        let width = max(1, Int(size.width * k)), height = max(1, Int(size.height * k))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 0xF5 / 255, green: 0xF2 / 255, blue: 0xEC / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let mark = CGFloat(height) * 0.12
        StageCardDrawing.drawMark(x: (CGFloat(width) - mark * StageCardDrawing.markAspect) / 2, midY: CGFloat(height) / 2,
                                  height: mark)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
