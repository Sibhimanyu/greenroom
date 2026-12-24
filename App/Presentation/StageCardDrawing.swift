//
//  StageCardDrawing.swift
//  Greenroom
//
//  S9.6: the recording shows what the room sees. For slides the Mac draws itself (the PDF path) the question card and
//  the join card are drawn here, onto the picture of the screen slot. ONE drawing function per card; the proportions are
//  `StageCardLayout` and `CardMotionRules` (the same numbers `present.css` / `rules.js` use on the presenter's page). On the
//  streamed-link path the cards are already in the stream (the page draws them), so nothing here runs there.
//
//  A card at REST is a finished picture (`Piece`, one per card and layout), composited with a cheap CoreImage transform. A card
//  in MOTION is painted per frame by `StageCardPainter` from the pre-drawn `QuestionParts` / `JoinParts` made here, so the text
//  and the QR are drawn once, not per frame. Both end on the same pictures: a recording after the motion is unchanged.
//
import AppKit
import CoreImage
import Foundation

enum StageCardDrawing {

    // MARK: What a layer holds

    /// One finished card at rest: its own small picture (the card's region with its shadow) already positioned in the slide's
    /// coordinates. `w` is the layout it was drawn for (0 a lone card, 1 side by side).
    struct Piece {
        var item: StageCardItem
        var w: Double
        var image: CIImage
    }

    /// A card the layer must hold: its parts (for the motion) and, when `rest`, its finished picture in layout `w`.
    struct Want: Equatable {
        var item: StageCardItem
        var w: Double
        var rest: Bool
    }

    /// The finished pictures and the parts for the cards up (or on their way in or out) at one slide size. Built OFF the compositor's lock.
    struct Layer {
        var size: CGSize
        var pieces: [Piece]
        var questions: [QuestionParts]
        var joins: [JoinParts]

        func piece(for item: StageCardItem, w: Double) -> Piece? { pieces.first { $0.item == item && abs($0.w - w) < 1e-6 } }
        func questionParts(_ q: StageCards.Question) -> QuestionParts? { questions.first { $0.question == q } }
        func joinParts(_ j: StageCards.Join) -> JoinParts? { joins.first { $0.join == j } }
        func holds(_ want: Want) -> Bool {
            switch want.item {
            case .question(let q): return questionParts(q) != nil && (!want.rest || piece(for: want.item, w: want.w) != nil)
            case .join(let j): return joinParts(j) != nil && (!want.rest || piece(for: want.item, w: want.w) != nil)
            }
        }
    }

    /// The cards over the picture for one instant: black at `scrim`, then these pictures back to front, positioned in the layer's coordinates.
    struct Overlay {
        var scrim: Double
        var images: [CIImage]
        /// How the slide sits while it makes room for the question card at the top (`QuestionPlacement`); full size when no card.
        var slide: QuestionPlacement.Pose = .full
    }

    /// The slide's pose for one instant: the band follows the question card's real height, including while a switch moves it.
    static func slidePose(_ frame: CardsFrame, layer: Layer) -> QuestionPlacement.Pose {
        guard frame.room > 0.001, let card = frame.roomCard, let parts = layer.questionParts(card) else { return .full }
        var h = Double(parts.m.height)
        if let paint = frame.questions.last(where: { $0.card == card }), let from = paint.heightFrom, let f = layer.questionParts(from) {
            h = Double(f.m.height) + (h - Double(f.m.height)) * paint.heightProgress
        }
        return QuestionPlacement.slide(cardHeight: h, pictureHeight: Double(layer.size.height), presence: frame.room)
    }

    /// The slide size cards are drawn at, or nil when it is too small to draw on.
    static func drawSize(of base: CIImage) -> CGSize? {
        let e = base.extent
        let size = CGSize(width: e.width.rounded(), height: e.height.rounded())
        return size.width >= 16 && size.height >= 16 ? size : nil
    }

    /// How many lines the question shows on a picture `width` wide (at most six): what the motion reveals one by one.
    static func lineCount(_ q: StageCards.Question, width: CGFloat) -> Int { questionMetrics(q, W: width).lines }

    /// Slow (text and QR drawing): call from a background queue, once per change of cards or slide size. Parts and pieces of
    /// `reusing` (same size) that are still wanted are kept, not drawn again.
    static func makeLayer(_ wants: [Want], size: CGSize, reusing: Layer? = nil) -> Layer {
        let old = reusing?.size == size ? reusing : nil
        var layer = Layer(size: size, pieces: [], questions: [], joins: [])
        for want in wants {
            switch want.item {
            case .question(let q):
                if layer.questionParts(q) == nil { layer.questions.append(old?.questionParts(q) ?? QuestionParts(q, W: size.width)) }
            case .join(let j):
                if layer.joinParts(j) == nil { layer.joins.append(old?.joinParts(j) ?? JoinParts(j, W: size.width)) }
            }
            guard want.rest, layer.piece(for: want.item, w: want.w) == nil else { continue }
            if let kept = old?.piece(for: want.item, w: want.w) { layer.pieces.append(kept); continue }
            switch want.item {
            case .join(let j):
                guard let parts = layer.joinParts(j) else { continue }
                let rect = CardMotionRules.joinRect(w: want.w, size: size)
                let k = rect.width / parts.g.width
                if let image = region(cardRegion(rect, width: size.width), in: size, draw: {
                    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
                    ctx.translateBy(x: rect.minX, y: rect.minY); ctx.scaleBy(x: k, y: k)
                    drawJoinLocal(j, g: parts.g, what: .all, png: parts.png)
                }) { layer.pieces.append(Piece(item: want.item, w: want.w, image: image)) }
            case .question(let q):
                guard let parts = layer.questionParts(q) else { continue }
                let rect = CardMotionRules.questionRect(w: want.w, size: size, height: parts.m.height)
                if let image = region(cardRegion(rect, width: size.width), in: size, draw: {
                    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
                    ctx.translateBy(x: rect.minX, y: rect.minY)
                    drawQuestionLocal(q, m: parts.m, W: size.width)
                }) { layer.pieces.append(Piece(item: want.item, w: want.w, image: image)) }
            }
        }
        return layer
    }

    /// The cards at rest, from their finished pictures. A card whose picture is not ready yet is simply not drawn (it arrives a moment later).
    static func restOverlay(_ frame: CardsFrame, layer: Layer) -> Overlay {
        var images: [CIImage] = []
        for j in frame.joins { if let p = layer.piece(for: .join(j.card), w: j.w) { images.append(p.image) } }
        for q in frame.questions { if let p = layer.piece(for: .question(q.card), w: q.w) { images.append(p.image) } }
        return Overlay(scrim: frame.scrim, images: images, slide: slidePose(frame, layer: layer))
    }

    /// `base` with the cards over it (cheap and lazy: fine under a lock). A layer made for another size is scaled to fit; every
    /// measure is a fraction of the width, so the look is the same. This ONE function puts every frame, at rest and in motion,
    /// on the Projector and the recording alike.
    static func compose(_ base: CIImage, layerSize: CGSize, overlay: Overlay) -> CIImage {
        let e = base.extent
        let k = e.width / layerSize.width
        let t = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: e.origin.x, y: e.origin.y))
        var out = base
        if overlay.slide != .full {
            // The slide eases down and scales into the space below the card's band, centred, over the plain backdrop.
            let r = QuestionPlacement.slideRect(overlay.slide, size: CGSize(width: e.width, height: e.height))
            let s = CGFloat(overlay.slide.scale)
            let place = CGAffineTransform(translationX: -e.minX, y: -e.minY).scaledBy(x: s, y: s)
                .concatenating(CGAffineTransform(translationX: e.minX + r.minX, y: e.minY + r.minY))
            let black = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue)).cropped(to: e)
            out = base.transformed(by: place).cropped(to: e).composited(over: black)
        }
        if overlay.scrim > 0.001 {
            out = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: overlay.scrim)).cropped(to: e).composited(over: out)
        }
        for image in overlay.images { out = image.transformed(by: t).cropped(to: e).composited(over: out) }
        return out
    }

    // MARK: Bitmaps

    /// Draws into a bitmap as big as `rect` only, with the context moved so the draw calls keep using slide coordinates.
    private static func region(_ rect: CGRect, in size: CGSize, draw: () -> Void) -> CIImage? {
        let r = rect.insetBy(dx: -2, dy: -2).intersection(CGRect(origin: .zero, size: size)).integral
        guard r.width >= 1, r.height >= 1,
              let ctx = makeContext(width: Int(r.width), height: Int(r.height)) else { return nil }
        ctx.translateBy(x: -r.minX, y: -r.minY)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        draw()
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
    }

    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// A transparent bitmap covering `rect` (local coordinates, possibly negative), drawn with the draw calls in those coordinates.
    /// Returns the image and where its lower left corner sits in `rect`'s coordinates.
    static func bitmap(_ rect: CGRect, draw: () -> Void) -> (image: CGImage, origin: CGPoint)? {
        let r = rect.integral
        guard r.width >= 1, r.height >= 1, let ctx = makeContext(width: Int(r.width), height: Int(r.height)) else { return nil }
        ctx.translateBy(x: -r.minX, y: -r.minY)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        draw()
        guard let image = ctx.makeImage() else { return nil }
        return (image, r.origin)
    }

    // MARK: Look (the same values as present.css)

    /// DESIGN.md: light, warm cards. `--accent-lime` #78C000 is a FILL only (never text); ink is `--ink` #101828 and
    /// the secondary text #475467. The status card below keeps its own dark colours.
    static let limeFill = NSColor(srgbRed: 0x78 / 255, green: 0xC0 / 255, blue: 0x00 / 255, alpha: 1)
    static let inkColor = NSColor(srgbRed: 0x10 / 255, green: 0x18 / 255, blue: 0x28 / 255, alpha: 1)
    static let secondaryColor = NSColor(srgbRed: 0x47 / 255, green: 0x54 / 255, blue: 0x67 / 255, alpha: 1)
    static let cardWhite = NSColor.white

    private static let textColor = NSColor(srgbRed: 245 / 255, green: 247 / 255, blue: 245 / 255, alpha: 1)
    private static let mutedColor = NSColor(srgbRed: 169 / 255, green: 179 / 255, blue: 170 / 255, alpha: 1)

    /// White rounded card with the soft shadow.
    static func card(_ rect: CGRect, radius: CGFloat, width W: CGFloat) {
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
    static func cardRegion(_ rect: CGRect, width W: CGFloat) -> CGRect {
        let L = StageCardLayout.self
        let e = L.shadowBlur * W + L.shadowOffset * W
        return rect.insetBy(dx: -e, dy: -e)
    }

    static func style(_ size: CGFloat, align: NSTextAlignment, wrap: NSLineBreakMode) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align; p.lineBreakMode = wrap
        p.minimumLineHeight = size * StageCardLayout.lineHeight; p.maximumLineHeight = size * StageCardLayout.lineHeight
        return p
    }

    static func attrs(_ font: NSFont, _ color: NSColor, _ p: NSParagraphStyle, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: p, .kern: kern]
    }

    static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]

    /// One line of text, `x` set by `align` inside `rect` and centred vertically on the rect. Returns the text's width.
    @discardableResult
    static func line(_ text: String, font: NSFont, color: NSColor, kern: CGFloat = 0, in rect: CGRect,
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
    static let markAspect: CGFloat = 965.0 / 1000.0

    /// The mark, `height` tall with its left edge at `x` and its middle on `midY`. Returns its width.
    @discardableResult
    static func drawMark(x: CGFloat, midY: CGFloat, height: CGFloat) -> CGFloat {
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

    // MARK: The question card

    /// What the question needs, for a picture `W` wide: all in the card's own (local) coordinates, origin at its lower left.
    struct QuestionMetrics {
        var width: CGFloat
        var height: CGFloat
        var textH: CGFloat
        var nameH: CGFloat
        var hasName: Bool
        var lineH: CGFloat
        var lines: Int
        var innerW: CGFloat
        var x: CGFloat
        var headH: CGFloat
    }

    static func questionTextWidth(_ W: CGFloat) -> CGFloat {
        let L = StageCardLayout.self
        return L.questionWidth * W - L.questionBar * W - 2 * L.questionPadX * W
    }

    static func questionMetrics(_ q: StageCards.Question, W: CGFloat) -> QuestionMetrics {
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), inkColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        let lineH = fontSize * L.lineHeight
        let maxH = lineH * CGFloat(L.questionMaxLines)
        let textH = q.text.isEmpty ? 0 : min(ceil((q.text as NSString).boundingRect(with: CGSize(width: questionTextWidth(W), height: maxH), options: options, attributes: textAttrs).height), maxH)
        let hasName = !q.name.isEmpty
        let nameH = hasName ? nameSize * L.lineHeight : 0
        let content = textH + (hasName ? L.questionNameGap * W + nameH : 0)
        let height = L.questionHeader * W + L.questionHeaderGap * W + content + 2 * L.questionPadY * W
        return QuestionMetrics(width: L.questionWidth * W, height: height, textH: textH, nameH: nameH, hasName: hasName, lineH: lineH,
                               lines: textH > 0 ? min(L.questionMaxLines, max(1, Int((textH / lineH).rounded()))) : 0,
                               innerW: questionTextWidth(W), x: L.questionBar * W + L.questionPadX * W, headH: L.questionHeader * W)
    }

    static func drawQuestionLocal(_ q: StageCards.Question, m: QuestionMetrics, W: CGFloat) {
        let L = StageCardLayout.self
        let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
        let rect = CGRect(x: 0, y: 0, width: m.width, height: m.height)
        let radius = L.cornerRadius * W
        card(rect, radius: radius, width: W)

        // The lime bar down the left edge, inside the rounded corner.
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            limeFill.setFill()
            CGRect(x: 0, y: 0, width: L.questionBar * W, height: m.height).fill()
            ctx.restoreGState()
        }

        let x = m.x
        var top = rect.maxY - L.questionPadY * W
        drawQuestionHeader(x: x, top: top, W: W)
        top -= m.headH + L.questionHeaderGap * W

        let textAttrs = attrs(.systemFont(ofSize: fontSize, weight: .semibold), inkColor, style(fontSize, align: .left, wrap: .byWordWrapping))
        (q.text as NSString).draw(with: CGRect(x: x, y: top - m.textH, width: m.innerW, height: m.textH), options: options, attributes: textAttrs)
        top -= m.textH + L.questionNameGap * W
        if m.hasName {
            let nameAttrs = attrs(.systemFont(ofSize: nameSize, weight: .medium), secondaryColor, style(nameSize, align: .left, wrap: .byTruncatingTail))
            ("\u{2014} " + q.name as NSString).draw(with: CGRect(x: x, y: top - m.nameH, width: m.innerW, height: m.nameH), options: options, attributes: nameAttrs)
        }
    }

    /// The width of the header row (mark and pill), the same sums `drawQuestionHeader` makes.
    static func questionHeaderWidth(W: CGFloat) -> CGFloat {
        let L = StageCardLayout.self
        let kern = L.pillFont * W * 0.08
        let pillFont = NSFont.systemFont(ofSize: L.pillFont * W, weight: .bold)
        let labelW = NSAttributedString(string: "QUESTION", attributes: [.font: pillFont, .kern: kern]).size().width - kern
        return L.questionMark * W * markAspect + L.pillGap * W + labelW + 2 * L.pillPadX * W
    }

    /// The top row: the mark, then the lime "Question" pill. `top` is the row's top edge, `x` its left. Returns the row's width.
    @discardableResult
    static func drawQuestionHeader(x: CGFloat, top: CGFloat, W: CGFloat) -> CGFloat {
        let L = StageCardLayout.self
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
        return pill.maxX - x
    }

    /// The question's pre-drawn pieces for the motion (text, name and header each as one transparent picture), at one picture width.
    final class QuestionParts {
        let question: StageCards.Question
        let m: QuestionMetrics
        /// The header row (mark and pill) and where its lower left sits inside the card.
        let header: (image: CGImage, origin: CGPoint)?
        /// All the text lines as one picture (innerW wide, textH tall, the lines stacked from the top), and the name line.
        let text: CGImage?
        let name: CGImage?

        init(_ q: StageCards.Question, W: CGFloat) {
            question = q
            let m = StageCardDrawing.questionMetrics(q, W: W)
            self.m = m
            let L = StageCardLayout.self
            let top = m.height - L.questionPadY * W
            header = StageCardDrawing.bitmap(CGRect(x: m.x, y: top - m.headH, width: StageCardDrawing.questionHeaderWidth(W: W) + 2, height: m.headH)) {
                StageCardDrawing.drawQuestionHeader(x: m.x, top: top, W: W)
            }
            let fontSize = L.questionFont * W, nameSize = L.questionNameFont * W
            text = m.textH > 0 ? StageCardDrawing.bitmap(CGRect(x: 0, y: 0, width: m.innerW, height: m.textH)) {
                let a = StageCardDrawing.attrs(.systemFont(ofSize: fontSize, weight: .semibold), StageCardDrawing.inkColor,
                                               StageCardDrawing.style(fontSize, align: .left, wrap: .byWordWrapping))
                (q.text as NSString).draw(with: CGRect(x: 0, y: 0, width: m.innerW, height: m.textH), options: StageCardDrawing.options, attributes: a)
            }?.image : nil
            name = m.hasName ? StageCardDrawing.bitmap(CGRect(x: 0, y: 0, width: m.innerW, height: m.nameH)) {
                let a = StageCardDrawing.attrs(.systemFont(ofSize: nameSize, weight: .medium), StageCardDrawing.secondaryColor,
                                               StageCardDrawing.style(nameSize, align: .left, wrap: .byTruncatingTail))
                ("\u{2014} " + q.name as NSString).draw(with: CGRect(x: 0, y: 0, width: m.innerW, height: m.nameH), options: StageCardDrawing.options, attributes: a)
            }?.image : nil
        }
    }

    // MARK: The join card

    struct JoinGeometry {
        var width: CGFloat
        var height: CGFloat
        var pad: CGFloat
        var gap: CGFloat
        var innerW: CGFloat
        var x: CGFloat
        var headH: CGFloat
        /// The picture's square: the code's PNG bleeds to the card's edge, the code itself spans the inner width.
        var qrRect: CGRect
        var addrRect: CGRect
        var codeRect: CGRect
        var codeSize: CGFloat
        var radius: CGFloat
    }

    struct JoinWhat: OptionSet {
        let rawValue: Int
        static let shell = JoinWhat(rawValue: 1), qr = JoinWhat(rawValue: 2), address = JoinWhat(rawValue: 4), code = JoinWhat(rawValue: 8)
        static let all: JoinWhat = [.shell, .qr, .address, .code]
    }

    /// The join card's layout at the lone size, in its own coordinates (origin lower left).
    static func joinGeometry(W: CGFloat) -> JoinGeometry {
        let L = StageCardLayout.self
        let w = L.joinWidth * W, h = L.joinHeight(width: W)
        let pad = L.joinPad * W, gap = L.joinGap * W, innerW = w - 2 * pad, headH = L.joinHeader * W
        var top = h - pad
        top -= headH + gap
        let qrRect = CGRect(x: pad, y: top - innerW, width: innerW, height: innerW).insetBy(dx: -pad, dy: -pad)
        top -= innerW + gap
        let addrH = L.joinAddressFont * W * L.lineHeight
        let addrRect = CGRect(x: pad, y: top - addrH, width: innerW, height: addrH)
        top -= addrH + gap
        let codeSize = L.joinCodeFont * W, codeH = codeSize * L.joinCodeLineHeight
        let codeRect = CGRect(x: pad, y: top - codeH, width: innerW, height: codeH)
        return JoinGeometry(width: w, height: h, pad: pad, gap: gap, innerW: innerW, x: pad, headH: headH, qrRect: qrRect, addrRect: addrRect,
                            codeRect: codeRect, codeSize: codeSize, radius: L.joinCornerRadius * W)
    }

    static func decodeQR(_ data: Data?) -> CGImage? {
        guard let data, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func drawJoinLocal(_ j: StageCards.Join, g: JoinGeometry, what: JoinWhat, png: CGImage? = nil) {
        let W = g.width / StageCardLayout.joinWidth
        let L = StageCardLayout.self
        let rect = CGRect(x: 0, y: 0, width: g.width, height: g.height)
        if what.contains(.shell) { card(rect, radius: g.radius, width: W) }
        if what.contains(.qr), let image = png ?? decodeQR(j.qrPNG) {
            // The PNG carries its own white quiet zone, so it is drawn out to the card's edge (the card is white too).
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            ctx.saveGState(); ctx.interpolationQuality = .none
            ctx.draw(image, in: g.qrRect)
            ctx.restoreGState()
        }
        if what.contains(.shell) {
            // Header: the mark and "Ask a question" on one line, the pair centred.
            let top = rect.maxY - g.pad
            let labelFont = NSFont.systemFont(ofSize: L.joinLabelFont * W, weight: .bold)
            let labelW = NSAttributedString(string: "Ask a question", attributes: [.font: labelFont]).size().width
            let markW = L.joinMark * W * markAspect
            let startX = rect.midX - (markW + g.gap + labelW) / 2
            drawMark(x: startX, midY: top - g.headH / 2, height: L.joinMark * W)
            line("Ask a question", font: labelFont, color: inkColor, in: CGRect(x: startX + markW + g.gap, y: top - g.headH, width: labelW, height: g.headH))
        }
        if what.contains(.address) {
            // A long address is set smaller, never past the card's edges (S9.8).
            // Measured again after each step: small letters are spaced wider, so one step can fall short.
            var font = NSFont.systemFont(ofSize: L.joinAddressFont * W, weight: .regular)
            for _ in 0..<5 {
                let scale = L.fit(needs: NSAttributedString(string: j.address, attributes: [.font: font]).size().width, room: g.addrRect.width)
                if scale == 1 { break }
                font = NSFont.systemFont(ofSize: font.pointSize * scale, weight: .regular)
            }
            line(j.address, font: font, color: secondaryColor, in: g.addrRect, align: .center)
        }
        if what.contains(.code) {
            line(j.code, font: .monospacedSystemFont(ofSize: g.codeSize, weight: .bold), color: inkColor, kern: g.codeSize * 0.08, in: g.codeRect, align: .center)
        }
    }

    /// The join card's pre-drawn pieces for the motion: the card with its header (no code, address or digits), the QR's own
    /// picture and its module grid, the address, and what the painter needs to draw the digits one by one.
    final class JoinParts {
        let join: StageCards.Join
        let g: JoinGeometry
        let base: (image: CGImage, origin: CGPoint)?
        let png: CGImage?
        let grid: CardMotionRules.QRGrid?
        let address: (image: CGImage, origin: CGPoint)?
        let digitAttrs: [NSAttributedString.Key: Any]
        /// The left edge of the first digit and each digit's advance (the code is monospaced).
        let digitX0: CGFloat
        let digitAdvance: CGFloat

        init(_ j: StageCards.Join, W: CGFloat) {
            join = j
            g = StageCardDrawing.joinGeometry(W: W)
            let geometry = StageCardDrawing.joinGeometry(W: W)
            let decoded = StageCardDrawing.decodeQR(j.qrPNG)
            png = decoded
            grid = decoded.flatMap { StageCardDrawing.readGrid($0) }
            base = StageCardDrawing.bitmap(StageCardDrawing.cardRegion(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), width: W)) {
                StageCardDrawing.drawJoinLocal(j, g: geometry, what: .shell)
            }
            address = StageCardDrawing.bitmap(geometry.addrRect) { StageCardDrawing.drawJoinLocal(j, g: geometry, what: .address) }
            let font = NSFont.monospacedSystemFont(ofSize: geometry.codeSize, weight: .bold), kern = geometry.codeSize * 0.08
            digitAttrs = [.font: font, .foregroundColor: StageCardDrawing.inkColor, .kern: kern]
            let one = NSAttributedString(string: "0", attributes: digitAttrs).size().width
            digitAdvance = one
            let total = NSAttributedString(string: j.code, attributes: digitAttrs).size().width - kern
            digitX0 = geometry.codeRect.midX - total / 2
        }
    }

    /// The code's modules read back from its picture (the page does the same with `readGrid`).
    static func readGrid(_ image: CGImage) -> CardMotionRules.QRGrid? {
        let w = image.width, h = image.height
        guard w == h, w > 0, let ctx = makeContext(width: w, height: h) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        // The bitmap is y up; the grid is read top row first.
        let bytesPerRow = ctx.bytesPerRow
        let raw = data.assumingMemoryBound(to: UInt8.self)
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let src = (h - 1 - y) * bytesPerRow
            for x in 0..<(w * 4) { rgba[y * w * 4 + x] = raw[src + x] }
        }
        return CardMotionRules.readQR(width: w, height: h, rgba: rgba)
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
        drawStatusCard(title: kind.title, line: kind.line, size: size)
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
