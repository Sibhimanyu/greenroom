//
//  RoomPlaceholderArt.swift
//  Greenroom Rooms
//
//  The cards of an audience layout\u{2019}s empty parts: one drawing for a layout of the room\u{2019}s own (`ShotDrawing`) and for a
//  ready-made set of parts (`AudienceScreenView`), in picture pixels (the page\u{2019}s shorter side is 1080). Square
//  corners: the place clips them. In a small part the logo goes first, then the room\u{2019}s name, then the figure; words
//  are never under `RoomPanelArt.smallest` and never cut. Nothing is kept here; both callers hold what they draw.
//

import AppKit
import CoreGraphics
import Foundation

enum RoomPlaceholderArt {
    private static func colour(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    private static let ink = colour(0x0E2416), soft = colour(0x4D5C52), deep = colour(0x00401C)
    private static let sand = colour(0xE9E5D9), honey = colour(0xEBC183), lime = colour(0x78C000)

    /// `bare`: your camera cut out, so the figure stands on the layout\u{2019}s ground with no card. `dark`: that ground is.
    static func image(_ kind: RoomPlaceholder, room: String, size: CGSize, bare: Bool = false, dark: Bool = false,
                      onSand: Bool = false) -> CGImage? {
        let w = min(size.width.rounded(), 4096), h = min(size.height.rounded(), 4096)
        guard w >= 1, h >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let card = CGRect(x: 0, y: 0, width: w, height: h)
        if bare {
            let side = min(w, h)
            figure(CGRect(x: (w - side) / 2, y: 0, width: side, height: side), dark ? sand : deep, context)
            return context.makeImage()
        }
        // The chat\u{2019}s is its card\u{2019}s own ground.
        let ground = kind == .speaker ? honey : kind == .question ? .white : kind == .chat && !onSand ? colour(0xF5F2EC) : sand
        context.setFillColor(ground.cgColor)
        context.fill(card)
        let pad = min(max(min(w, h) * 0.07, 10), 36)
        var area = card.insetBy(dx: pad, dy: pad)
        if kind == .chat {
            // Its own title, top left, where the card has room for it over the rest.
            let title = text("Chat", 36, 650, ink, centred: false)
            let high = height(title, area.width)
            if area.height >= high + 120, area.width >= title.size().width {
                title.draw(with: CGRect(x: area.minX, y: area.maxY - high, width: area.width, height: high),
                           options: [.usesLineFragmentOrigin])
                area.size.height -= high + 12
            }
        }
        stack(kind, room: room, in: area, context)
        return context.makeImage()
    }

    /// Where a layout\u{2019}s picture is not on this Mac: a quiet grey box with a small photo mark.
    static func missingPicture(size: CGSize) -> CGImage? {
        let w = min(size.width.rounded(), 4096), h = min(size.height.rounded(), 4096)
        guard w >= 1, h >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.setFillColor(colour(0xE4E7EC).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let side = min(min(w, h) * 0.4, 120)
        let look = NSImage.SymbolConfiguration(pointSize: side, weight: .regular)
            .applying(.init(paletteColors: [colour(0x667085)]))
        if let mark = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.withSymbolConfiguration(look),
           mark.size.width > 0 {
            let fit = side / mark.size.width
            let at = CGSize(width: side, height: mark.size.height * fit)
            mark.draw(in: CGRect(x: (w - at.width) / 2, y: (h - at.height) / 2, width: at.width, height: at.height))
        }
        return context.makeImage()
    }

    // MARK: What is in the middle

    private struct Piece {
        var size: CGSize
        var gap: CGFloat
        var draw: (CGRect) -> Void
    }

    private static func stack(_ kind: RoomPlaceholder, room: String, in area: CGRect, _ context: CGContext) {
        guard area.width > 0, area.height > 0 else { return }
        var words: Piece?
        if let said = kind.words {
            let wanted = min(max(area.width * 0.03, RoomPanelArt.smallest), 34)
            // The smallest size before giving the words up: a word is never broken and nothing is cut.
            for size in [wanted.rounded(), RoomPanelArt.smallest] where words == nil {
                let line = text(said, size, 450, kind == .speaker ? ink : soft)
                let high = height(line, area.width)
                guard widestWord(said, size, 450) <= area.width, high <= area.height else { continue }
                words = Piece(size: CGSize(width: area.width, height: high), gap: 18) {
                    line.draw(with: $0, options: [.usesLineFragmentOrigin])
                }
            }
        }
        var icon: Piece?
        let side = min(area.width * 0.45, area.height * 0.5, kind == .speaker ? 170 : 96)
        if side >= 36 {
            let draw: ((CGRect) -> Void)?
            switch kind {
            case .speaker: draw = { figure($0, deep, context) }
            case .people: draw = { people($0, context) }
            case .chat: draw = { bubble($0, context) }
            case .screen, .question, .blank: draw = nil
            }
            icon = draw.map { Piece(size: CGSize(width: side, height: side), gap: 18, draw: $0) }
        }
        var name: Piece?
        if kind == .screen, !room.isEmpty { name = title(room, in: area) }
        var logo: Piece?
        if kind == .screen || kind == .blank {
            // Alone it is the whole card, so it is never dropped there.
            let high = kind == .blank ? min(max(min(area.width, area.height) * 0.3, 8), 96) : 52
            if kind == .blank || area.height >= 200 {
                logo = Piece(size: CGSize(width: high * 0.965, height: high), gap: 36) { mark($0, context) }
            }
        }
        var pieces = [logo, name, icon, words].compactMap { $0 }
        func total() -> CGFloat { pieces.reduce(0) { $0 + $1.size.height } + pieces.dropLast().reduce(0) { $0 + $1.gap } }
        // Logo, then name, then figure: the words stay.
        while pieces.count > 1, total() > area.height { pieces.removeFirst() }
        var top = area.midY + total() / 2
        for piece in pieces {
            piece.draw(CGRect(x: area.midX - piece.size.width / 2, y: top - piece.size.height,
                              width: piece.size.width, height: piece.size.height))
            top -= piece.size.height + piece.gap
        }
    }

    /// The room\u{2019}s name, large: a long one shrinks, then takes two lines. Nil where not even that fits.
    private static func title(_ room: String, in area: CGRect) -> Piece? {
        let largest = min(92, max(area.width * 0.07, 36)).rounded()
        let oneLine = min(largest, 56)
        var size = largest
        while size > oneLine, text(room, size, 600, ink).size().width > area.width { size -= 4 }
        if text(room, size, 600, ink).size().width > area.width {
            size = oneLine
            while size > 30, widestWord(room, size, 600) > area.width
                    || height(text(room, size, 600, ink), area.width) > size * 2.6 { size -= 2 }
        }
        let line = text(room, size, 600, ink)
        let high = height(line, area.width)
        guard widestWord(room, size, 600) <= area.width, high <= size * 2.6, high <= area.height else { return nil }
        return Piece(size: CGSize(width: area.width, height: high), gap: 22) {
            line.draw(with: $0, options: [.usesLineFragmentOrigin])
        }
    }

    // MARK: Words

    private static func text(_ said: String, _ size: CGFloat, _ weight: CGFloat, _ colour: NSColor,
                             centred: Bool = true) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = centred ? .center : .left
        return NSAttributedString(string: said, attributes: [.font: PictureKit.roomFont(size, weight: weight),
                                                             .foregroundColor: colour, .paragraphStyle: style])
    }

    private static func height(_ line: NSAttributedString, _ width: CGFloat) -> CGFloat {
        ceil(line.boundingRect(with: CGSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin]).height)
    }

    private static func widestWord(_ said: String, _ size: CGFloat, _ weight: CGFloat) -> CGFloat {
        said.split(separator: " ").map { text(String($0), size, weight, ink).size().width }.max() ?? 0
    }

    // MARK: Figures, each in a square from its lower left

    private static func figure(_ r: CGRect, _ colour: NSColor, _ context: CGContext) {
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: r.width / 24, y: -r.height / 24)
        context.setFillColor(colour.cgColor)
        context.fillEllipse(in: CGRect(x: 7.8, y: 3.8, width: 8.4, height: 8.4))
        context.move(to: CGPoint(x: 3.5, y: 21))
        context.addCurve(to: CGPoint(x: 12, y: 13.6), control1: CGPoint(x: 4.1, y: 16), control2: CGPoint(x: 7.5, y: 13.6))
        context.addCurve(to: CGPoint(x: 20.5, y: 21), control1: CGPoint(x: 16.5, y: 13.6), control2: CGPoint(x: 19.9, y: 16))
        context.closePath()
        context.fillPath()
    }

    private static func people(_ r: CGRect, _ context: CGContext) {
        let small = r.width * 0.68
        for x in [r.minX - r.width * 0.06, r.maxX - small + r.width * 0.06] {
            figure(CGRect(x: x, y: r.minY + r.height * 0.14, width: small, height: small), colour(0x00401C, 0.45), context)
        }
        figure(r.insetBy(dx: r.width * 0.1, dy: r.height * 0.1).offsetBy(dx: 0, dy: -r.height * 0.08), deep, context)
    }

    private static func bubble(_ r: CGRect, _ context: CGContext) {
        context.saveGState(); defer { context.restoreGState() }
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: r.width / 24, y: -r.height / 24)
        context.setStrokeColor(deep.cgColor)
        context.setLineWidth(1.6)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 4, y: 6.5))
        context.addArc(tangent1End: CGPoint(x: 4, y: 4), tangent2End: CGPoint(x: 6.5, y: 4), radius: 2.5)
        context.addArc(tangent1End: CGPoint(x: 20, y: 4), tangent2End: CGPoint(x: 20, y: 6.5), radius: 2.5)
        context.addArc(tangent1End: CGPoint(x: 20, y: 16), tangent2End: CGPoint(x: 17.5, y: 16), radius: 2.5)
        context.addLine(to: CGPoint(x: 11, y: 16))
        context.addLine(to: CGPoint(x: 6.5, y: 20))
        context.addLine(to: CGPoint(x: 6.5, y: 16))
        context.addArc(tangent1End: CGPoint(x: 4, y: 16), tangent2End: CGPoint(x: 4, y: 13.5), radius: 2.5)
        context.closePath()
        context.strokePath()
    }

    /// The Greenroom logo, as `RoomsMark` draws it.
    private static func mark(_ r: CGRect, _ context: CGContext) {
        context.saveGState(); defer { context.restoreGState() }
        let k = r.width / 965
        context.translateBy(x: r.minX, y: r.maxY)
        context.scaleBy(x: k, y: -k)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func curve(_ to: CGPoint, _ a: CGPoint, _ b: CGPoint) { context.addCurve(to: to, control1: a, control2: b) }
        context.move(to: p(0, 240))
        curve(p(240, 0), p(0, 107), p(107, 0))
        context.addLine(to: p(585, 0))
        curve(p(655, 70), p(624, 0), p(655, 31))
        context.addLine(to: p(655, 165))
        curve(p(585, 235), p(655, 204), p(624, 235))
        context.addLine(to: p(275, 235))
        curve(p(235, 275), p(253, 235), p(235, 253))
        context.addLine(to: p(235, 725))
        curve(p(275, 765), p(235, 747), p(253, 765))
        context.addLine(to: p(690, 765))
        curve(p(730, 725), p(712, 765), p(730, 747))
        context.addLine(to: p(730, 598))
        curve(p(706, 579), p(730, 586), p(718, 576))
        context.addLine(to: p(552, 613))
        curve(p(469, 560), p(515, 622), p(477, 598))
        curve(p(522, 477), p(460, 522), p(484, 485))
        context.addLine(to: p(727, 431))
        context.addLine(to: p(910, 430))
        curve(p(965, 485), p(940, 430), p(965, 455))
        context.addLine(to: p(965, 860))
        curve(p(825, 1000), p(965, 937), p(902, 1000))
        context.addLine(to: p(240, 1000))
        curve(p(0, 760), p(107, 1000), p(0, 893))
        context.closePath()
        context.setFillColor(deep.cgColor)
        context.fillPath()
        context.addPath(CGPath(roundedRect: CGRect(x: 730, y: 155, width: 235, height: 235), cornerWidth: 75, cornerHeight: 75,
                               transform: nil))
        context.setFillColor(lime.cgColor)
        context.fillPath()
    }
}
