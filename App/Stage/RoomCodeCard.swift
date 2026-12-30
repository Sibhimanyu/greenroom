//
//  RoomCodeCard.swift
//  Greenroom Rooms
//
//  The small code card of an own layout\u{2019}s "Code to ask" part: a part of the layout, not a card laid over a picture.
//  The join card and the question over a picture are `RoomOverlayArt`\u{2019}s alone.
//

import AppKit
import Foundation

enum RoomCodeCard {
    private static let width: CGFloat = 240, height: CGFloat = 300, corner: CGFloat = 32
    private static let ink = NSColor(srgbRed: 14 / 255, green: 36 / 255, blue: 22 / 255, alpha: 1)
    private static let faint = NSColor(srgbRed: 90 / 255, green: 106 / 255, blue: 94 / 255, alpha: 1)

    /// The card as large as fits `area`, in its middle.
    static func image(_ join: StageCards.Join, in area: CGSize) -> CGImage? {
        let scale = min(area.width / width, area.height / height)
        guard scale > 0, let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8,
                                                 bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: (area.width - width * scale) / 2, y: (area.height - height * scale) / 2)
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height),
                               cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(join)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// The card\u{2019}s contents, from its lower left corner.
    private static func draw(_ join: StageCards.Join) {
        let qr = join.qrPNG.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        let inner = width - 32
        if let qr, let context = NSGraphicsContext.current?.cgContext {
            context.interpolationQuality = .none
            context.draw(qr, in: CGRect(x: (width - 170) / 2, y: height - 190, width: 170, height: 170))
        }
        func words(_ text: String, _ size: CGFloat, _ weight: CGFloat, _ colour: NSColor) -> NSAttributedString {
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            p.minimumLineHeight = size * 1.25
            p.maximumLineHeight = size * 1.25
            return NSAttributedString(string: text, attributes: [.font: PictureKit.roomFont(size, weight: weight),
                                                                 .foregroundColor: colour, .paragraphStyle: p])
        }
        func line(_ text: String, _ size: CGFloat, _ weight: CGFloat, _ colour: NSColor, y: CGFloat) {
            var shown = words(text, size, weight, colour)
            let wide = shown.size().width
            if wide > inner { shown = words(text, (size * inner / wide).rounded(.down), weight, colour) }
            shown.draw(with: CGRect(x: 16, y: y, width: inner, height: size * 1.25), options: [.usesLineFragmentOrigin])
        }
        line(join.address, 20, 450, faint, y: 74)
        line(join.code, 38, 650, ink, y: 22)
    }
}
