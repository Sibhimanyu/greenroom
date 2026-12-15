//
//  StageCardDrawing.swift
//  Greenroom
//
//  S9.6: the recording shows what the room sees. For slides the Mac draws itself (the PDF path) the question card and
//  the join card are drawn here, onto the picture of the screen slot. ONE drawing function; the proportions are
//  `StageCardLayout`, the same ones `present.css` uses on the presenter's page. On the streamed-link path the cards are
//  already in the stream (the page draws them), so nothing here runs there.
//
import AppKit
import CoreImage
import Foundation

enum StageCardDrawing {

    /// `base` with the cards over it. `base` itself when there is nothing to show.
    static func compose(_ base: CIImage, cards: StageCards) -> CIImage {
        guard !cards.isEmpty else { return base }
        let extent = base.extent
        let size = CGSize(width: extent.width.rounded(), height: extent.height.rounded())
        guard size.width >= 16, size.height >= 16, let layer = overlay(cards, size: size) else { return base }
        return layer.transformed(by: CGAffineTransform(translationX: extent.origin.x, y: extent.origin.y)).composited(over: base)
    }

    // MARK: The transparent layer (cached: it only changes with the cards or the size)

    private struct Key: Equatable { var cards: StageCards; var size: CGSize }
    private static let lock = NSLock()
    private static var cached: (key: Key, image: CIImage)?

    private static func overlay(_ cards: StageCards, size: CGSize) -> CIImage? {
        let key = Key(cards: cards, size: size)
        lock.lock(); let hit = cached; lock.unlock()
        if let hit, hit.key == key { return hit.image }
        guard let cg = draw(cards, size: size) else { return nil }
        let image = CIImage(cgImage: cg)
        lock.lock(); cached = (key, image); lock.unlock()
        return image
    }

    /// The cards on a clear picture `size` pixels big (bottom-left origin).
    static func draw(_ cards: StageCards, size: CGSize) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        if let join = cards.join { drawJoin(join, size: size) }
        if let q = cards.question { drawQuestion(q, size: size) }
        return ctx.makeImage()
    }

    // MARK: Look (the same values as present.css)

    private static let cardFill = NSColor(srgbRed: 11 / 255, green: 15 / 255, blue: 12 / 255, alpha: 0.9)
    private static let cardEdge = NSColor(white: 1, alpha: 0.18)
    private static let textColor = NSColor(srgbRed: 245 / 255, green: 247 / 255, blue: 245 / 255, alpha: 1)
    private static let mutedColor = NSColor(srgbRed: 169 / 255, green: 179 / 255, blue: 170 / 255, alpha: 1)

    private static func card(_ rect: CGRect, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        cardFill.setFill(); path.fill()
        cardEdge.setStroke(); path.lineWidth = max(1, rect.width * 0.0007); path.stroke()
    }

    private static func style(_ size: CGFloat, align: NSTextAlignment, wrap: NSLineBreakMode) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align; p.lineBreakMode = wrap
        p.minimumLineHeight = size * StageCardLayout.lineHeight; p.maximumLineHeight = size * StageCardLayout.lineHeight
        return p
    }

    private static func attrs(_ font: NSFont, _ color: NSColor, _ p: NSParagraphStyle, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: p, .kern: kern]
    }

    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]

    private static func drawQuestion(_ q: StageCards.Question, size: CGSize) {
        let W = size.width
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let padX = L.questionPadX * W, gap = L.joinGap * W
        let innerW = L.questionWidth * W - 2 * padX
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), textColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        let maxH = fontSize * L.lineHeight * CGFloat(L.questionMaxLines)
        let text = q.text as NSString
        let textH = min(ceil(text.boundingRect(with: CGSize(width: innerW, height: maxH), options: options, attributes: textAttrs).height), maxH)
        let hasName = !q.name.isEmpty
        let nameH = hasName ? nameSize * L.lineHeight : 0
        let content = textH + (hasName ? gap + nameH : 0)
        let rect = L.questionRect(in: size, contentHeight: content)
        card(rect, radius: L.cornerRadius * W)
        let x = rect.minX + padX
        var top = rect.maxY - L.questionPadY * W
        text.draw(with: CGRect(x: x, y: top - textH, width: innerW, height: textH), options: options, attributes: textAttrs)
        top -= textH + gap
        if hasName {
            let nameAttrs = attrs(.systemFont(ofSize: nameSize, weight: .medium), mutedColor, style(nameSize, align: .left, wrap: .byTruncatingTail))
            (q.name as NSString).draw(with: CGRect(x: x, y: top - nameH, width: innerW, height: nameH), options: options, attributes: nameAttrs)
        }
    }

    private static func drawJoin(_ j: StageCards.Join, size: CGSize) {
        let W = size.width
        let L = StageCardLayout.self
        let rect = L.joinRect(in: size)
        card(rect, radius: L.cornerRadius * W)
        let pad = L.joinPad * W, gap = L.joinGap * W
        let innerW = rect.width - 2 * pad
        let x = rect.minX + pad
        var top = rect.maxY - pad

        let labelSize = L.joinLabelFont * W
        let labelH = labelSize * L.lineHeight
        ("Ask a question" as NSString).draw(
            with: CGRect(x: x, y: top - labelH, width: innerW, height: labelH), options: options,
            attributes: attrs(.systemFont(ofSize: labelSize, weight: .semibold), textColor, style(labelSize, align: .center, wrap: .byTruncatingTail)))
        top -= labelH + gap

        let qrRect = CGRect(x: x, y: top - innerW, width: innerW, height: innerW)
        if let data = j.qrPNG, let image = NSImage(data: data) {
            let clip = NSBezierPath(roundedRect: qrRect, xRadius: innerW * 0.04, yRadius: innerW * 0.04)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            image.draw(in: qrRect, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        top -= innerW + gap

        let addrSize = L.joinAddressFont * W
        let addrH = addrSize * L.lineHeight * L.joinAddressLines
        (j.address as NSString).draw(
            with: CGRect(x: x, y: top - addrH, width: innerW, height: addrH), options: options,
            attributes: attrs(.systemFont(ofSize: addrSize, weight: .regular), mutedColor, style(addrSize, align: .center, wrap: .byTruncatingTail)))
        top -= addrH + gap

        let codeSize = L.joinCodeFont * W
        let codeH = codeSize * L.lineHeight
        (j.code as NSString).draw(
            with: CGRect(x: x, y: top - codeH, width: innerW, height: codeH), options: options,
            attributes: attrs(.monospacedSystemFont(ofSize: codeSize, weight: .bold), textColor,
                              style(codeSize, align: .center, wrap: .byClipping), kern: codeSize * 0.08))
    }
}
