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

    /// The finished layer for some cards at one slide size: one small picture per card (the card's own region, not a
    /// full-frame bitmap), already positioned in the slide's coordinates. Built OFF the compositor's lock.
    struct Layer {
        var cards: StageCards
        var size: CGSize
        var image: CIImage
    }

    /// The slide size cards are drawn at, or nil when it is too small to draw on.
    static func drawSize(of base: CIImage) -> CGSize? {
        let e = base.extent
        let size = CGSize(width: e.width.rounded(), height: e.height.rounded())
        return size.width >= 16 && size.height >= 16 ? size : nil
    }

    /// Slow (text and QR drawing): call from a background queue, once per change of cards or slide size.
    static func makeLayer(_ cards: StageCards, size: CGSize) -> Layer? {
        var image: CIImage?
        func add(_ rect: CGRect, _ draw: () -> Void) {
            guard let piece = region(rect, in: size, draw: draw) else { return }
            image = image.map { piece.composited(over: $0) } ?? piece
        }
        if let join = cards.join { add(StageCardLayout.joinRect(in: size)) { drawJoin(join, size: size) } }
        if let q = cards.question { add(questionRect(q, size: size)) { drawQuestion(q, size: size) } }
        return image.map { Layer(cards: cards, size: size, image: $0) }
    }

    /// `base` with a finished layer over it (cheap and lazy: fine under a lock). A layer made for another size is
    /// scaled to fit; every measure is a fraction of the width, so the look is the same.
    static func compose(_ base: CIImage, layer: Layer) -> CIImage {
        let e = base.extent
        let k = e.width / layer.size.width
        let t = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: e.origin.x, y: e.origin.y))
        return layer.image.transformed(by: t).cropped(to: e).composited(over: base)
    }

    /// Draws into a bitmap as big as `rect` only, with the context moved so the draw calls keep using slide coordinates.
    private static func region(_ rect: CGRect, in size: CGSize, draw: () -> Void) -> CIImage? {
        let r = rect.insetBy(dx: -2, dy: -2).intersection(CGRect(origin: .zero, size: size)).integral
        guard r.width >= 1, r.height >= 1,
              let ctx = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: -r.minX, y: -r.minY)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        draw()
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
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

    private struct QuestionMetrics { var rect: CGRect; var textH: CGFloat; var nameH: CGFloat; var hasName: Bool }

    private static func questionMetrics(_ q: StageCards.Question, size: CGSize) -> QuestionMetrics {
        let W = size.width
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let padX = L.questionPadX * W, gap = L.joinGap * W
        let innerW = L.questionWidth * W - 2 * padX
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), textColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        let maxH = fontSize * L.lineHeight * CGFloat(L.questionMaxLines)
        let textH = min(ceil((q.text as NSString).boundingRect(with: CGSize(width: innerW, height: maxH), options: options, attributes: textAttrs).height), maxH)
        let hasName = !q.name.isEmpty
        let nameH = hasName ? nameSize * L.lineHeight : 0
        let content = textH + (hasName ? gap + nameH : 0)
        return QuestionMetrics(rect: L.questionRect(in: size, contentHeight: content), textH: textH, nameH: nameH, hasName: hasName)
    }

    private static func questionRect(_ q: StageCards.Question, size: CGSize) -> CGRect { questionMetrics(q, size: size).rect }

    private static func drawQuestion(_ q: StageCards.Question, size: CGSize) {
        let W = size.width
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let padX = L.questionPadX * W, gap = L.joinGap * W
        let innerW = L.questionWidth * W - 2 * padX
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), textColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        let m = questionMetrics(q, size: size)
        card(m.rect, radius: L.cornerRadius * W)
        let x = m.rect.minX + padX
        var top = m.rect.maxY - L.questionPadY * W
        (q.text as NSString).draw(with: CGRect(x: x, y: top - m.textH, width: innerW, height: m.textH), options: options, attributes: textAttrs)
        top -= m.textH + gap
        if m.hasName {
            let nameAttrs = attrs(.systemFont(ofSize: nameSize, weight: .medium), mutedColor, style(nameSize, align: .left, wrap: .byTruncatingTail))
            (q.name as NSString).draw(with: CGRect(x: x, y: top - m.nameH, width: innerW, height: m.nameH), options: options, attributes: nameAttrs)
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

    // MARK: The status card (S13.5)

    /// DESIGN.md: the meeting window's sheet `#1A1A1A` (MeetingTheme.window), white text, secondary text the cards' muted tone.
    private static let statusFill = NSColor(srgbRed: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255, alpha: 1)

    /// The full-slot picture shown in place of the last frame after Stop or a lost presenter: the screen slot's size,
    /// dark neutral, the title and the small line centred. nil only if a bitmap cannot be made.
    static func statusCard(_ kind: PresentationRules.StatusCard, size: CGSize = PresentationRules.statusCardSize) -> CIImage? {
        let full = CGRect(origin: .zero, size: size)
        guard let image = region(full, in: size, draw: { drawStatusCard(kind, size: size) }) else { return nil }
        return image.cropped(to: full)
    }

    private static func drawStatusCard(_ kind: PresentationRules.StatusCard, size: CGSize) {
        let R = PresentationRules.self
        statusFill.setFill()
        NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
        let W = size.width
        let titleSize = R.statusCardTitleFont * W, lineSize = R.statusCardLineFont * W, gap = R.statusCardGap * W
        let titleH = titleSize * R.statusCardLineHeight, lineH = lineSize * R.statusCardLineHeight
        func para(_ s: CGFloat) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.alignment = .center; p.lineBreakMode = .byTruncatingTail
            p.minimumLineHeight = s * R.statusCardLineHeight; p.maximumLineHeight = s * R.statusCardLineHeight
            return p
        }
        let block = titleH + gap + lineH
        let top = size.height / 2 + block / 2
        (kind.title as NSString).draw(
            with: CGRect(x: W * 0.05, y: top - titleH, width: W * 0.9, height: titleH), options: options,
            attributes: attrs(.systemFont(ofSize: titleSize, weight: .semibold), textColor, para(titleSize)))
        (R.statusCardLine as NSString).draw(
            with: CGRect(x: W * 0.05, y: top - titleH - gap - lineH, width: W * 0.9, height: lineH), options: options,
            attributes: attrs(.systemFont(ofSize: lineSize, weight: .regular), mutedColor, para(lineSize)))
    }
}
