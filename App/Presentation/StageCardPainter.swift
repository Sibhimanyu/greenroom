//
//  StageCardPainter.swift
//  Greenroom
//
//  The cards of the room screen IN MOTION, one frame at a time (the Mac's copy of overlay.js). `CardsTimeline` says what is on
//  the picture at an instant (`CardsFrame`); this paints it from the pre-drawn `QuestionParts` / `JoinParts` (the text, the header,
//  the QR's own picture and the address are drawn once, by `StageCardDrawing`) into two reused bitmaps, one per card, and hands
//  them back as CIImages. Per frame it only fills rectangles and blits pictures: no text layout, no allocation beyond the
//  frame's own picture.
//
//  One painter per picture size, used from ONE queue (the motion clock's). Not thread-safe by design.
//
import AppKit
import CoreImage
import Foundation

final class StageCardPainter {
    typealias Rules = CardMotionRules

    let size: CGSize
    private let questionRegion: CGRect
    private let joinRegion: CGRect
    private let questionContext: CGContext?
    private let joinContext: CGContext?
    /// One text line while it is being unveiled behind its feathered mask.
    private var scratch: CGContext?
    private var scratchSize = CGSize.zero
    private let fade: CGGradient
    private var qr = Rules.QRFrame(n: 0)
    private var digitStrings: [Character: NSAttributedString] = [:]

    private static let pale = CGColor(srgbRed: 227 / 255, green: 231 / 255, blue: 236 / 255, alpha: 1)   // the back of a tile (neutral grey)
    private static let ink = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)                              // a QR is black on white in every theme
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    init(size: CGSize) {
        self.size = size
        let W = size.width, H = size.height, L = StageCardLayout.self
        let k = W / CGFloat(CardMotion.referenceWidth)
        let e = L.shadowBlur * W + L.shadowOffset * W
        let bounds = CGRect(origin: .zero, size: size)
        // The most a question can cover: both layouts' x, the tallest card (six lines and a name), the hop's room above and below.
        let tall = L.questionHeader * W + L.questionHeaderGap * W + CGFloat(L.questionMaxLines) * L.questionFont * W * L.lineHeight
            + L.questionNameGap * W + L.questionNameFont * W * L.lineHeight + 2 * L.questionPadY * W
        let qLeft = CGFloat(CardMotion.questionBothX / 100) * W, qRight = CGFloat((CardMotion.questionLoneX + CardMotion.questionW) / 100) * W
        let qTop = H - CGFloat(CardMotion.questionTop / 100) * H
        questionRegion = CGRect(x: qLeft - e, y: qTop - tall - 12 * k - e, width: qRight - qLeft + 2 * e, height: tall + 12 * k + e + 26 * k + e)
            .intersection(bounds).integral
        let a = Rules.joinRect(w: 0, size: size), b = Rules.joinRect(w: 1, size: size)
        joinRegion = a.union(b).insetBy(dx: -(e + 14 * k), dy: -(e + 14 * k)).intersection(bounds).integral
        func make(_ r: CGRect) -> CGContext? {
            guard let ctx = StageCardDrawing.makeContext(width: max(1, Int(r.width)), height: max(1, Int(r.height))) else { return nil }
            ctx.translateBy(x: -r.minX, y: -r.minY)
            return ctx
        }
        questionContext = make(questionRegion)
        joinContext = make(joinRegion)
        fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
    }

    /// The cards of `frame` as pictures over the layer's coordinates. A card whose parts are not ready is left out for now.
    func overlay(for frame: CardsFrame, layer: StageCardDrawing.Layer) -> StageCardDrawing.Overlay {
        var images: [CIImage] = []
        if !frame.joins.isEmpty, let ctx = joinContext, joinRegion.width >= 1 {
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            ctx.clear(joinRegion)
            for p in frame.joins { if let parts = layer.joinParts(p.card) { paintJoin(p, parts, ctx) } }
            NSGraphicsContext.current = previous
            if let image = Self.picture(ctx, joinRegion) { images.append(image) }
        }
        if !frame.questions.isEmpty, let ctx = questionContext, questionRegion.width >= 1 {
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            ctx.clear(questionRegion)
            for p in frame.questions { if let parts = layer.questionParts(p.card) { paintQuestion(p, parts, layer, ctx) } }
            NSGraphicsContext.current = previous
            if let image = Self.picture(ctx, questionRegion) { images.append(image) }
        }
        return StageCardDrawing.Overlay(scrim: frame.scrim, images: images, slide: StageCardDrawing.slidePose(frame, layer: layer))
    }

    private static func picture(_ ctx: CGContext, _ region: CGRect) -> CIImage? {
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: region.minX, y: region.minY))
    }

    // MARK: The question card

    private func paintQuestion(_ p: QuestionPaint, _ parts: StageCardDrawing.QuestionParts, _ layer: StageCardDrawing.Layer, _ ctx: CGContext) {
        let W = size.width, L = StageCardLayout.self, k = W / CGFloat(CardMotion.referenceWidth)
        let m = parts.m
        let fromHeight = p.heightFrom.flatMap { layer.questionParts($0)?.m.height } ?? m.height
        let height = fromHeight + (m.height - fromHeight) * CGFloat(p.heightProgress)
        let rect = Rules.questionRect(w: p.w, size: size, height: height)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(CGFloat(p.alpha))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { ctx.endTransparencyLayer() }
        // The hop: down by dy, squashed about the card's TOP edge. Then the card's own coordinates, origin at its lower left.
        ctx.translateBy(x: 0, y: rect.maxY - CGFloat(p.dy) * k)
        ctx.scaleBy(x: 1, y: CGFloat(p.sy))
        ctx.translateBy(x: rect.minX, y: -height)
        let local = CGRect(x: 0, y: 0, width: rect.width, height: height)
        StageCardDrawing.card(local, radius: L.cornerRadius * W, width: W)

        ctx.saveGState()
        NSBezierPath(roundedRect: local, xRadius: L.cornerRadius * W, yRadius: L.cornerRadius * W).addClip()   // the card hides what overflows it
        let barH = height * CGFloat(p.barScale)
        ctx.setFillColor(StageCardDrawing.limeFill.cgColor)
        ctx.fill(CGRect(x: 0, y: p.barFromTop ? height - barH : 0, width: L.questionBar * W, height: barH))
        // Everything below hangs from the card's top edge (the height may still be moving).
        let shift = height - m.height
        if let h = parts.header {
            ctx.draw(h.image, in: CGRect(x: h.origin.x, y: h.origin.y + shift, width: CGFloat(h.image.width), height: CGFloat(h.image.height)))
        }
        for layer0 in p.texts { paintText(layer0, layer, top: height - L.questionPadY * W, ctx, k) }
        ctx.restoreGState()
    }

    /// One block of words (the lines, then the name) hanging from `top - header`.
    private func paintText(_ t: QuestionPaint.TextLayer, _ layer: StageCardDrawing.Layer, top: CGFloat, _ ctx: CGContext, _ k: CGFloat) {
        guard let parts = layer.questionParts(t.card), t.alpha > 0.001 else { return }
        let W = size.width, L = StageCardLayout.self, m = parts.m
        let textTop = top - m.headH - L.questionHeaderGap * W
        let block = CGFloat(t.dy) * k
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(CGFloat(t.alpha))
        ctx.interpolationQuality = .high
        if let image = parts.text, m.lines > 0 {
            for i in 0..<m.lines {
                let reveal = i < t.lines.count ? t.lines[i] : nil
                if let r = reveal, r.edge <= 0 { continue }
                let shift = block + CGFloat(reveal?.rise ?? 0) * k
                let band = CGRect(x: m.x, y: textTop - CGFloat(i + 1) * m.lineH - shift, width: m.innerW, height: m.lineH)
                let imageRect = CGRect(x: m.x, y: textTop - m.textH - shift, width: m.innerW, height: m.textH)
                if let r = reveal, r.edge < 1 + CardMotion.feather - 1e-9 {
                    paintMaskedLine(image, parts, i, edge: r.edge, band: band, ctx)
                } else {
                    ctx.saveGState()
                    ctx.clip(to: band)
                    ctx.draw(image, in: imageRect)
                    ctx.restoreGState()
                }
            }
        }
        if let name = parts.name, t.nameAlpha > 0.001 {
            ctx.setAlpha(CGFloat(t.alpha * t.nameAlpha))
            let y = textTop - m.textH - L.questionNameGap * W - m.nameH - block
            ctx.draw(name, in: CGRect(x: m.x, y: y, width: m.innerW, height: m.nameH))
        }
    }

    /// Line `i` unveiled left to right behind a soft edge (rules.js `lineReveal`): a pixel at x line widths has opacity clamp((edge - x) / feather).
    private func paintMaskedLine(_ image: CGImage, _ parts: StageCardDrawing.QuestionParts, _ i: Int, edge: Double, band: CGRect, _ ctx: CGContext) {
        let m = parts.m
        let w = Int(ceil(m.innerW)), h = Int(ceil(m.lineH))
        if scratch == nil || Int(scratchSize.width) != w || Int(scratchSize.height) != h {
            scratch = StageCardDrawing.makeContext(width: w, height: h)
            scratchSize = CGSize(width: w, height: h)
        }
        guard let s = scratch else { return }
        s.clear(CGRect(x: 0, y: 0, width: w, height: h))
        s.setBlendMode(.normal)
        // line i of the text picture, brought to the scratch's origin
        s.draw(image, in: CGRect(x: 0, y: -(m.textH - CGFloat(i + 1) * m.lineH), width: m.innerW, height: m.textH))
        s.setBlendMode(.destinationIn)
        let f = CardMotion.feather
        let x0 = CGFloat(edge - f) * m.innerW, x1 = CGFloat(edge) * m.innerW
        s.drawLinearGradient(fade, start: CGPoint(x: x0, y: 0), end: CGPoint(x: max(x1, x0 + 0.001), y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        s.setBlendMode(.normal)
        guard let line = s.makeImage() else { return }
        ctx.draw(line, in: CGRect(x: band.minX, y: band.minY, width: CGFloat(w), height: CGFloat(h)))
    }

    // MARK: The join card

    private func paintJoin(_ p: JoinPaint, _ parts: StageCardDrawing.JoinParts, _ ctx: CGContext) {
        let W = size.width, k = W / CGFloat(CardMotion.referenceWidth), g = parts.g
        let rect = Rules.joinRect(w: p.w, size: size)
        let s = rect.width / g.width
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(CGFloat(p.alpha))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { ctx.endTransparencyLayer() }
        ctx.translateBy(x: 0, y: -CGFloat(p.dy) * k)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: s, y: s)
        if let b = parts.base {
            ctx.draw(b.image, in: CGRect(x: b.origin.x, y: b.origin.y, width: CGFloat(b.image.width), height: CGFloat(b.image.height)))
        }

        let playing = p.entranceMs != nil && p.plan != nil
        // the code
        if playing, let t = p.entranceMs, let plan = p.plan, let T = plan.qr, let grid = parts.grid {
            paintTiles(grid, parts, t, T, seed: p.seed, ctx)
        } else if let png = parts.png {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.draw(png, in: g.qrRect)
            ctx.restoreGState()
        }
        // the address
        if let a = parts.address, p.addressAlpha > 0.001 {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(p.addressAlpha))
            ctx.draw(a.image, in: CGRect(x: a.origin.x, y: a.origin.y, width: CGFloat(a.image.width), height: CGFloat(a.image.height)))
            ctx.restoreGState()
        }
        // the digits
        if playing, let t = p.entranceMs, let D = p.plan?.digits {
            paintDigits(parts, t, D, seed: p.seed, ctx)
        } else {
            StageCardDrawing.drawJoinLocal(parts.join, g: g, what: .code)
        }
    }

    /// The flip board: every module a tile, the frame a pure function of time, seed and the true code.
    private func paintTiles(_ grid: CardMotionRules.QRGrid, _ parts: StageCardDrawing.JoinParts, _ t: Double, _ T: FlapTiming, seed: UInt32, _ ctx: CGContext) {
        let n = grid.n
        if qr.n != n { qr = Rules.QRFrame(n: n) }
        Rules.qrFrame(dark: grid.dark, n: n, seed: seed, t: t, timing: T, into: &qr)
        let g = parts.g, c = g.qrRect.width / CGFloat(grid.pixelsWide), mm = CGFloat(grid.module) * c
        let x0 = g.qrRect.minX + CGFloat(grid.x0) * c, top0 = g.qrRect.maxY - CGFloat(grid.y0) * c
        func ex(_ i: Int) -> CGFloat { (x0 + CGFloat(i) * mm).rounded() }
        func ey(_ i: Int) -> CGFloat { (top0 - CGFloat(i) * mm).rounded() }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        for y in 0..<n { for x in 0..<n {
            let i = y * n + x, a = qr.a[i]
            if a <= 0.002 { continue }
            let sx = qr.sx[i], sy = qr.sy[i]
            ctx.setAlpha(CGFloat(a))
            ctx.setFillColor(qr.face[i] != 0 ? (qr.on[i] != 0 ? Self.ink : Self.white) : Self.pale)
            let r: CGRect
            if sx == 1 && sy == 1 {
                // a settled module is snapped, and neighbours share their edges exactly: no seams
                ctx.setShouldAntialias(false)
                r = CGRect(x: ex(x), y: ey(y + 1), width: ex(x + 1) - ex(x), height: ey(y) - ey(y + 1))
            } else {
                ctx.setShouldAntialias(true)
                let w = CGFloat(sx) * mm, h = CGFloat(sy) * mm
                r = CGRect(x: x0 + (CGFloat(x) + 0.5) * mm - w / 2, y: top0 - (CGFloat(y) + 0.5) * mm - h / 2, width: w, height: h)
            }
            ctx.fill(r)
            if qr.shade[i] > 0.01 {
                ctx.setAlpha(CGFloat(qr.shade[i] * a))
                ctx.setFillColor(Self.ink)
                ctx.fill(r)
            }
        } }
    }

    /// The code's digits, each a split-flap (rules.js `digitFrame`): scaled about its own middle, rolling through seeded digits.
    private func paintDigits(_ parts: StageCardDrawing.JoinParts, _ t: Double, _ D: DigitTiming, seed: UInt32, _ ctx: CGContext) {
        let g = parts.g
        let frames = Rules.digitFrame(parts.join.code, seed: seed, t: t, timing: D)
        let cy = g.codeRect.midY
        for (k, d) in frames.enumerated() where d.a > 0.001 {
            let str: NSAttributedString
            if let cached = digitStrings[d.ch] { str = cached } else {
                str = NSAttributedString(string: String(d.ch), attributes: parts.digitAttrs); digitStrings[d.ch] = str
            }
            let x = parts.digitX0 + CGFloat(k) * parts.digitAdvance
            let cx = x + parts.digitAdvance / 2
            ctx.saveGState()
            ctx.setAlpha(CGFloat(d.a))
            ctx.translateBy(x: cx, y: cy)
            ctx.scaleBy(x: 1, y: CGFloat(d.sy))
            ctx.translateBy(x: -cx, y: -cy)
            str.draw(at: CGPoint(x: x, y: cy - str.size().height / 2))
            ctx.restoreGState()
        }
    }
}
