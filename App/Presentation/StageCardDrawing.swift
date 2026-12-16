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

    /// One finished card: its own small picture (the card's region with its shadow), already positioned in the slide's
    /// coordinates, and the height of the card itself (what the motion's drop is a fraction of).
    struct Piece {
        var item: StageCardItem
        var image: CIImage
        var height: CGFloat
    }

    /// The finished pictures for the cards up (or on their way in or out) at one slide size. Built OFF the compositor's lock.
    struct Layer {
        var size: CGSize
        var pieces: [Piece]
        func piece(for item: StageCardItem) -> Piece? { pieces.first { $0.item == item } }
    }

    /// The slide size cards are drawn at, or nil when it is too small to draw on.
    static func drawSize(of base: CIImage) -> CGSize? {
        let e = base.extent
        let size = CGSize(width: e.width.rounded(), height: e.height.rounded())
        return size.width >= 16 && size.height >= 16 ? size : nil
    }

    /// Slow (text and QR drawing): call from a background queue, once per change of cards or slide size. Pieces of
    /// `reusing` (same size) that are still wanted are kept, not drawn again.
    static func makeLayer(_ items: [StageCardItem], size: CGSize, reusing: Layer? = nil) -> Layer {
        let old = reusing?.size == size ? reusing : nil
        var pieces: [Piece] = []
        for item in items where !pieces.contains(where: { $0.item == item }) {
            if let kept = old?.piece(for: item) { pieces.append(kept); continue }
            switch item {
            case .join(let j):
                let rect = StageCardLayout.joinRect(in: size)
                if let image = region(cardRegion(rect, width: size.width), in: size, draw: { drawJoin(j, size: size) }) {
                    pieces.append(Piece(item: item, image: image, height: rect.height))
                }
            case .question(let q):
                let m = questionMetrics(q, size: size)
                if let image = region(cardRegion(m.rect, width: size.width), in: size, draw: { drawQuestion(q, size: size) }) {
                    pieces.append(Piece(item: item, image: image, height: m.rect.height))
                }
            }
        }
        return Layer(size: size, pieces: pieces)
    }

    /// `base` with the cards over it as the motion says (cheap and lazy: fine under a lock). Back to front: the scrim,
    /// the join cards, the question cards (a question stays above the join card). A layer made for another size is
    /// scaled to fit; every measure is a fraction of the width, so the look is the same. This ONE function draws every
    /// frame of the motion, for the Projector and the recording alike.
    static func compose(_ base: CIImage, layer: Layer, sprites: [CardSprite<StageCardItem>]) -> CIImage {
        let e = base.extent
        let k = e.width / layer.size.width
        let t = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: e.origin.x, y: e.origin.y))
        func isJoin(_ s: CardSprite<StageCardItem>) -> Bool { if case .join = s.card { return true }; return false }
        func placed(_ s: CardSprite<StageCardItem>) -> CIImage? {
            guard let piece = layer.piece(for: s.card), s.alpha > 0.001 else { return nil }
            var image = piece.image
            if s.alpha < 0.999 {
                image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: s.alpha)])
            }
            if s.drop != 0 { image = image.transformed(by: CGAffineTransform(translationX: 0, y: -s.drop * piece.height)) }
            return image
        }
        var out = base
        let joins = sprites.filter(isJoin)
        let scrim = StageCardLayout.scrim(cardAlphas: sprites.map { CGFloat($0.alpha) })
        if scrim > 0.001 {
            let colour = CIColor(red: 0, green: 0, blue: 0, alpha: scrim)
            out = CIImage(color: colour).cropped(to: e).composited(over: out)
        }
        for s in joins + sprites.filter({ !isJoin($0) }) {
            guard let image = placed(s) else { continue }
            out = image.transformed(by: t).cropped(to: e).composited(over: out)
        }
        return out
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

    /// DESIGN.md: light, warm cards. `--accent-lime` #78C000 is a FILL only (never text); ink is `--ink` #101828 and
    /// the secondary text #475467. The status card below keeps its own dark colours.
    private static let limeFill = NSColor(srgbRed: 0x78 / 255, green: 0xC0 / 255, blue: 0x00 / 255, alpha: 1)
    private static let inkColor = NSColor(srgbRed: 0x10 / 255, green: 0x18 / 255, blue: 0x28 / 255, alpha: 1)
    private static let secondaryColor = NSColor(srgbRed: 0x47 / 255, green: 0x54 / 255, blue: 0x67 / 255, alpha: 1)
    private static let cardWhite = NSColor.white

    private static let textColor = NSColor(srgbRed: 245 / 255, green: 247 / 255, blue: 245 / 255, alpha: 1)
    private static let mutedColor = NSColor(srgbRed: 169 / 255, green: 179 / 255, blue: 170 / 255, alpha: 1)

    /// White rounded card with the soft shadow.
    private static func card(_ rect: CGRect, radius: CGFloat, width W: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let L = StageCardLayout.self
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -L.shadowOffset * W), blur: L.shadowBlur * W,
                      color: NSColor.black.withAlphaComponent(L.shadowAlpha).cgColor)
        cardWhite.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        ctx.restoreGState()
    }

    /// The area a card's picture needs: its rect plus room for the shadow.
    private static func cardRegion(_ rect: CGRect, width W: CGFloat) -> CGRect {
        let L = StageCardLayout.self
        let e = L.shadowBlur * W + L.shadowOffset * W
        return rect.insetBy(dx: -e, dy: -e)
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

    /// One line of text, `x` set by `align` inside `rect` and centred vertically on the rect. Returns the text's width.
    @discardableResult
    private static func line(_ text: String, font: NSFont, color: NSColor, kern: CGFloat = 0, in rect: CGRect,
                             align: NSTextAlignment = .left) -> CGFloat {
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        let str = NSAttributedString(string: text, attributes: a)
        let size = str.size()
        // A trailing kern adds space after the last glyph; ignore it so centring is true.
        let w = max(0, size.width - kern)
        let x: CGFloat
        switch align {
        case .center: x = rect.midX - w / 2
        case .right: x = rect.maxX - w
        default: x = rect.minX
        }
        str.draw(at: CGPoint(x: x, y: rect.midY - size.height / 2))
        return w
    }

    // The Greenroom mark: the two paths of `server/short-link/site/mark.svg` (965 x 1000, y down), copied.
    private static let markGPath = "M0.000,240.000 C0.000,107.452 107.452,0.000 240.000,0.000 L585.000,0.000 C623.660,0.000 655.000,31.340 655.000,70.000 L655.000,165.000 C655.000,203.660 623.660,235.000 585.000,235.000 L275.000,235.000 C252.909,235.000 235.000,252.909 235.000,275.000 L235.000,725.000 C235.000,747.091 252.909,765.000 275.000,765.000 L690.000,765.000 C712.091,765.000 730.000,747.091 730.000,725.000 L730.000,598.419 C730.000,585.614 718.134,576.107 705.637,578.901 L552.270,613.182 C514.541,621.616 477.119,597.867 468.686,560.138 L468.686,560.138 C460.252,522.409 484.001,484.987 521.730,476.554 L726.768,430.722 C728.916,430.242 731.111,430.000 733.312,430.000 L910.000,430.000 C940.376,430.000 965.000,454.624 965.000,485.000 L965.000,860.000 C965.000,937.320 902.320,1000.000 825.000,1000.000 L240.000,1000.000 C107.452,1000.000 0.000,892.548 0.000,760.000 Z"
    private static let markHeadPath = "M730.000,230.000 C730.000,188.579 763.579,155.000 805.000,155.000 L890.000,155.000 C931.421,155.000 965.000,188.579 965.000,230.000 L965.000,315.000 C965.000,356.421 931.421,390.000 890.000,390.000 L805.000,390.000 C763.579,390.000 730.000,356.421 730.000,315.000 Z"
    private static let markAspect: CGFloat = 965.0 / 1000.0

    /// The mark, `height` tall with its left edge at `x` and its middle on `midY`. Returns its width.
    @discardableResult
    private static func drawMark(x: CGFloat, midY: CGFloat, height: CGFloat) -> CGFloat {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return 0 }
        let k = height / 1000
        ctx.saveGState()
        ctx.translateBy(x: x, y: midY + height / 2)
        ctx.scaleBy(x: k, y: -k)
        ctx.addPath(markPath(markGPath)); ctx.setFillColor(inkColor.cgColor); ctx.fillPath()
        ctx.addPath(markPath(markHeadPath)); ctx.setFillColor(limeFill.cgColor); ctx.fillPath()
        ctx.restoreGState()
        return height * markAspect
    }

    /// Absolute M, L, C, Z only: all the mark uses.
    private static func markPath(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var spaced = d.replacingOccurrences(of: ",", with: " ")
        for c in ["M", "L", "C", "Z"] { spaced = spaced.replacingOccurrences(of: c, with: " \(c) ") }
        let t = spaced.split(separator: " ").map(String.init)
        var i = 0
        func num() -> CGFloat { defer { i += 1 }; return CGFloat(Double(t[i]) ?? 0) }
        func pt() -> CGPoint { let x = num(); return CGPoint(x: x, y: num()) }
        while i < t.count {
            let cmd = t[i]; i += 1
            switch cmd {
            case "M": path.move(to: pt())
            case "L": path.addLine(to: pt())
            case "C": let c1 = pt(), c2 = pt(); path.addCurve(to: pt(), control1: c1, control2: c2)
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }

    private struct QuestionMetrics { var rect: CGRect; var textH: CGFloat; var nameH: CGFloat; var hasName: Bool }

    private static func questionTextWidth(_ W: CGFloat) -> CGFloat {
        let L = StageCardLayout.self
        return L.questionWidth * W - L.questionBar * W - 2 * L.questionPadX * W
    }

    private static func questionMetrics(_ q: StageCards.Question, size: CGSize) -> QuestionMetrics {
        let W = size.width
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), inkColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        let maxH = fontSize * L.lineHeight * CGFloat(L.questionMaxLines)
        let textH = min(ceil((q.text as NSString).boundingRect(with: CGSize(width: questionTextWidth(W), height: maxH), options: options, attributes: textAttrs).height), maxH)
        let hasName = !q.name.isEmpty
        let nameH = hasName ? nameSize * L.lineHeight : 0
        let content = textH + (hasName ? L.questionNameGap * W + nameH : 0)
        return QuestionMetrics(rect: L.questionRect(in: size, contentHeight: content), textH: textH, nameH: nameH, hasName: hasName)
    }

    private static func questionRect(_ q: StageCards.Question, size: CGSize) -> CGRect {
        cardRegion(questionMetrics(q, size: size).rect, width: size.width)
    }

    private static func drawQuestion(_ q: StageCards.Question, size: CGSize) {
        let W = size.width
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let m = questionMetrics(q, size: size)
        let radius = L.cornerRadius * W
        card(m.rect, radius: radius, width: W)

        // The lime bar down the left edge, inside the rounded corner.
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            NSBezierPath(roundedRect: m.rect, xRadius: radius, yRadius: radius).addClip()
            limeFill.setFill()
            CGRect(x: m.rect.minX, y: m.rect.minY, width: L.questionBar * W, height: m.rect.height).fill()
            ctx.restoreGState()
        }

        let x = m.rect.minX + L.questionBar * W + L.questionPadX * W
        var top = m.rect.maxY - L.questionPadY * W

        // Top row: the mark, then the lime "Question" pill.
        let headH = L.questionHeader * W
        let midY = top - headH / 2
        let markW = drawMark(x: x, midY: midY, height: L.questionMark * W)
        let pillFont = NSFont.systemFont(ofSize: L.pillFont * W, weight: .bold)
        let kern = L.pillFont * W * 0.08
        let label = "QUESTION"
        let labelW = NSAttributedString(string: label, attributes: [.font: pillFont, .kern: kern]).size().width - kern
        let pill = CGRect(x: x + markW + L.pillGap * W, y: top - headH, width: labelW + 2 * L.pillPadX * W, height: headH)
        limeFill.setFill()
        NSBezierPath(roundedRect: pill, xRadius: headH / 2, yRadius: headH / 2).fill()
        line(label, font: pillFont, color: inkColor, kern: kern, in: pill, align: .center)
        top -= headH + L.questionHeaderGap * W

        let innerW = questionTextWidth(W)
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), inkColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        (q.text as NSString).draw(with: CGRect(x: x, y: top - m.textH, width: innerW, height: m.textH), options: options, attributes: textAttrs)
        top -= m.textH + L.questionNameGap * W
        if m.hasName {
            let nameAttrs = attrs(.systemFont(ofSize: nameSize, weight: .medium), secondaryColor, style(nameSize, align: .left, wrap: .byTruncatingTail))
            ("\u{2014} " + q.name as NSString).draw(with: CGRect(x: x, y: top - m.nameH, width: innerW, height: m.nameH), options: options, attributes: nameAttrs)
        }
    }

    private static func drawJoin(_ j: StageCards.Join, size: CGSize) {
        let W = size.width
        let L = StageCardLayout.self
        let rect = L.joinRect(in: size)
        card(rect, radius: L.joinCornerRadius * W, width: W)
        let pad = L.joinPad * W, gap = L.joinGap * W
        let innerW = rect.width - 2 * pad
        let x = rect.minX + pad
        var top = rect.maxY - pad

        let headH = L.joinHeader * W
        // The PNG carries its own white quiet zone, so it is drawn out to the card's edge (the card is white too): the
        // code itself spans the inner width.
        // (drawn before the header, which sits over the white margin the picture bleeds into)
        top -= headH + gap
        let qrRect = CGRect(x: x, y: top - innerW, width: innerW, height: innerW).insetBy(dx: -pad, dy: -pad)
        if let data = j.qrPNG, let image = NSImage(data: data) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            image.draw(in: qrRect, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        top += headH + gap   // back to the top of the header
        // Header: the mark and "Ask a question" on one line, the pair centred.
        let labelFont = NSFont.systemFont(ofSize: L.joinLabelFont * W, weight: .bold)
        let labelW = NSAttributedString(string: "Ask a question", attributes: [.font: labelFont]).size().width
        let markW = L.joinMark * W * markAspect
        let startX = rect.midX - (markW + gap + labelW) / 2
        drawMark(x: startX, midY: top - headH / 2, height: L.joinMark * W)
        line("Ask a question", font: labelFont, color: inkColor,
             in: CGRect(x: startX + markW + gap, y: top - headH, width: labelW, height: headH))
        top -= headH + gap

        top -= innerW + gap

        let addrSize = L.joinAddressFont * W
        let addrH = addrSize * L.lineHeight
        line(j.address, font: .systemFont(ofSize: addrSize, weight: .regular), color: secondaryColor,
             in: CGRect(x: x, y: top - addrH, width: innerW, height: addrH), align: .center)
        top -= addrH + gap

        let codeSize = L.joinCodeFont * W
        let codeH = codeSize * L.joinCodeLineHeight
        line(j.code, font: .monospacedSystemFont(ofSize: codeSize, weight: .bold), color: inkColor, kern: codeSize * 0.08,
             in: CGRect(x: x, y: top - codeH, width: innerW, height: codeH), align: .center)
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

    /// The slot's card while no presenter has shared yet (`PresentationRules.slotShowsNoPresenterCard`): the status card's
    /// look, with its own words.
    static func noPresenterCard(size: CGSize = PresentationRules.statusCardSize) -> CIImage? {
        let full = CGRect(origin: .zero, size: size)
        guard let image = region(full, in: size, draw: {
            drawStatusCard(title: PresentationRules.noPresenterTitle, line: PresentationRules.noPresenterLine, size: size)
        }) else { return nil }
        return image.cropped(to: full)
    }

    private static func drawStatusCard(_ kind: PresentationRules.StatusCard, size: CGSize) {
        drawStatusCard(title: kind.title, line: PresentationRules.statusCardLine, size: size)
    }

    private static func drawStatusCard(title: String, line: String, size: CGSize) {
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
        (title as NSString).draw(
            with: CGRect(x: W * 0.05, y: top - titleH, width: W * 0.9, height: titleH), options: options,
            attributes: attrs(.systemFont(ofSize: titleSize, weight: .semibold), textColor, para(titleSize)))
        (line as NSString).draw(
            with: CGRect(x: W * 0.05, y: top - titleH - gap - lineH, width: W * 0.9, height: lineH), options: options,
            attributes: attrs(.systemFont(ofSize: lineSize, weight: .regular), mutedColor, para(lineSize)))
    }
}
