//
//  RoomOverlayArt.swift
//  Greenroom Rooms
//
//  The join card and the question over the audience screen, in the Rooms look: white cards, Mona Sans, deep green
//  ink. `CardsFrame` (the everyday room screen\u{2019}s motion, `CardsTimeline`) says where each is and how far along;
//  this paints it. One function a card, at rest and in motion alike, so what the motion ends on is what stays.
//  One per canvas width, used from one queue.
//

import AppKit
import CoreImage
import Foundation

final class RoomOverlayArt {
    /// The cards are laid out on this: the page, or its middle 16 by 9 where the page is wider.
    let canvas: CGSize

    static func canvas(for page: CGSize) -> CGSize {
        CGSize(width: min(page.width, (page.height * 16 / 9).rounded()), height: page.height)
    }

    init(canvas: CGSize) { self.canvas = canvas }

    private var W: CGFloat { canvas.width }

    private static let ink = NSColor(srgbRed: 14 / 255, green: 36 / 255, blue: 22 / 255, alpha: 1)
    private static let faint = NSColor(srgbRed: 90 / 255, green: 106 / 255, blue: 94 / 255, alpha: 1)
    private static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// The back of a QR tile before it flips.
    private static let pale = CGColor(srgbRed: 228 / 255, green: 233 / 255, blue: 229 / 255, alpha: 1)

    private static func text(_ words: String, size: CGFloat, weight: CGFloat, colour: NSColor,
                             align: NSTextAlignment = .center, line: CGFloat? = nil) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byWordWrapping
        if let line { style.minimumLineHeight = line; style.maximumLineHeight = line }
        return NSAttributedString(string: words, attributes: [.font: PictureKit.roomFont(size, weight: weight),
                                                              .foregroundColor: colour, .paragraphStyle: style])
    }

    /// One line in the middle of `rect`, made smaller until it fits.
    private static func line(_ words: String, size: CGFloat, weight: CGFloat, colour: NSColor, in rect: CGRect) {
        var shown = text(words, size: size, weight: weight, colour: colour)
        let wide = shown.size().width
        if wide > rect.width { shown = text(words, size: size * rect.width / wide, weight: weight, colour: colour) }
        let high = shown.size().height
        shown.draw(with: CGRect(x: rect.minX, y: rect.midY - high / 2, width: rect.width, height: high),
                   options: [.usesLineFragmentOrigin])
    }

    private static func context(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: max(1, Int(size.width.rounded(.up))), height: max(1, Int(size.height.rounded(.up))),
                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawing(in context: CGContext, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func shell(_ rect: CGRect, radius: CGFloat, _ context: CGContext) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -0.006 * W), blur: 0.022 * W,
                          color: CGColor(srgbRed: 8 / 255, green: 24 / 255, blue: 14 / 255, alpha: 0.32))
        context.setFillColor(Self.white)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        context.restoreGState()
    }

    /// `rect` of the canvas drawn into pixels of its own, as a picture placed where it was.
    private func picture(_ rect: CGRect, _ draw: (CGContext) -> Void) -> CIImage? {
        let area = rect.intersection(CGRect(origin: .zero, size: canvas)).integral
        guard area.width >= 1, area.height >= 1, let context = Self.context(area.size) else { return nil }
        context.translateBy(x: -area.minX, y: -area.minY)
        Self.drawing(in: context) { draw(context) }
        guard let made = context.makeImage() else { return nil }
        return CIImage(cgImage: made).transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
    }

    private var spread: CGFloat { 0.035 * W }

    // MARK: The join card

    /// What is made once for a code: its picture, its grid for the flipping tiles, the digits\u{2019} cell.
    private struct CodeParts {
        let join: StageCards.Join
        let png: CGImage?
        let grid: CardMotionRules.QRGrid?
        let digits: [Character]
        let font: NSFont
        let cell: CGFloat
    }

    private var codeParts: CodeParts?
    private var qr = CardMotionRules.QRFrame(n: 0)

    private func parts(_ join: StageCards.Join) -> CodeParts {
        if let held = codeParts, held.join == join { return held }
        let png = join.qrPNG.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        let digits = join.code.filter { $0 != " " }.map { $0 }
        var size = 0.044 * W
        func widest(_ size: CGFloat) -> (NSFont, CGFloat) {
            let font = PictureKit.roomFont(size, weight: 700)
            let cell = "0123456789".map { NSAttributedString(string: String($0), attributes: [.font: font]).size().width }.max() ?? size * 0.6
            return (font, cell + 0.08 * size)
        }
        var (font, cell) = widest(size)
        let most = joinWidth - 2 * joinPad
        if cell * CGFloat(digits.count) > most, !digits.isEmpty {
            size *= most / (cell * CGFloat(digits.count))
            (font, cell) = widest(size)
        }
        let made = CodeParts(join: join, png: png, grid: png.flatMap(Self.grid), digits: digits, font: font, cell: cell)
        codeParts = made
        return made
    }

    private static func grid(_ image: CGImage) -> CardMotionRules.QRGrid? {
        let side = image.width
        guard side == image.height, let context = Self.context(CGSize(width: side, height: side)),
              let data = context.data else { return nil }
        context.setFillColor(white)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let row = context.bytesPerRow
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side { pixels.withUnsafeMutableBytes { _ = memcpy($0.baseAddress! + y * side * 4, data + y * row, side * 4) } }
        return CardMotionRules.readQR(width: side, height: side, rgba: pixels)
    }

    private var joinWidth: CGFloat { StageCardLayout.joinWidth * W }
    private var joinPad: CGFloat { StageCardLayout.joinPad * W }

    /// The card at the everyday room screen\u{2019}s place and size for `paint`, in the canvas.
    func join(_ paint: JoinPaint) -> CIImage? {
        let rect = CardMotionRules.joinRect(w: paint.w, size: canvas)
        let parts = parts(paint.card)
        let scale = CardEase.clamp01(Double(paint.alpha))
        let dy = CGFloat(paint.dy) * W / CGFloat(CardMotion.referenceWidth)
        return picture(rect.insetBy(dx: -spread, dy: -spread - abs(dy))) { context in
            context.setAlpha(CGFloat(scale))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context.endTransparencyLayer() }
            // The card\u{2019}s own coordinates, at the lone size, origin at its lower left.
            context.translateBy(x: rect.minX, y: rect.minY - dy)
            let k = rect.width / joinWidth
            context.scaleBy(x: k, y: k)
            drawJoin(paint, parts, context)
        }
    }

    private func drawJoin(_ paint: JoinPaint, _ parts: CodeParts, _ context: CGContext) {
        let width = joinWidth, high = StageCardLayout.joinHeight(width: W), pad = joinPad, gap = 0.008 * W
        shell(CGRect(x: 0, y: 0, width: width, height: high), radius: 0.016 * W, context)
        let inner = width - 2 * pad
        var top = high - pad
        let header = CGRect(x: pad, y: top - 0.028 * W, width: inner, height: 0.028 * W)
        top -= header.height + gap
        // The code\u{2019}s picture brings its own quiet zone, so it is as wide as the card.
        let square = CGRect(x: 0, y: top - inner / 2 - width / 2, width: width, height: width)
        top -= inner + gap
        let address = CGRect(x: pad / 2, y: top - 0.022 * W, width: width - pad, height: 0.022 * W)
        top -= address.height + gap
        let code = CGRect(x: pad, y: top - 0.046 * W, width: inner, height: 0.046 * W)

        if let time = paint.entranceMs, let flaps = paint.plan?.qr, let grid = parts.grid {
            tiles(grid, in: square, at: time, flaps, seed: paint.seed, context)
        } else if let png = parts.png {
            context.saveGState()
            context.interpolationQuality = .none
            context.draw(png, in: square)
            context.restoreGState()
        }
        Self.line("Ask a question", size: 0.025 * W, weight: 700, colour: Self.ink, in: header)
        if paint.addressAlpha > 0.001 {
            context.saveGState()
            context.setAlpha(CGFloat(paint.addressAlpha))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            Self.line(paint.card.address, size: 0.0165 * W, weight: 500, colour: Self.faint, in: address)
            context.endTransparencyLayer()
            context.restoreGState()
        }
        digits(parts, in: code, paint, context)
    }

    /// The flip board: every module of the code a tile.
    private func tiles(_ grid: CardMotionRules.QRGrid, in square: CGRect, at time: Double, _ flaps: FlapTiming,
                       seed: UInt32, _ context: CGContext) {
        let n = grid.n
        if qr.n != n { qr = CardMotionRules.QRFrame(n: n) }
        CardMotionRules.qrFrame(dark: grid.dark, n: n, seed: seed, t: time, timing: flaps, into: &qr)
        let c = square.width / CGFloat(grid.pixelsWide), side = CGFloat(grid.module) * c
        let x0 = square.minX + CGFloat(grid.x0) * c, top = square.maxY - CGFloat(grid.y0) * c
        context.saveGState()
        defer { context.restoreGState() }
        for y in 0..<n {
            for x in 0..<n {
                let i = y * n + x, a = qr.a[i]
                if a <= 0.002 { continue }
                let sx = CGFloat(qr.sx[i]), sy = CGFloat(qr.sy[i])
                context.setAlpha(CGFloat(a))
                context.setFillColor(qr.face[i] != 0 ? (qr.on[i] != 0 ? Self.black : Self.white) : Self.pale)
                let settled = sx == 1 && sy == 1
                context.setShouldAntialias(!settled)
                // A settled module shares its edges with its neighbours: no seams.
                let tile = settled
                    ? CGRect(x: x0 + CGFloat(x) * side, y: top - CGFloat(y + 1) * side, width: side + 0.5, height: side + 0.5)
                    : CGRect(x: x0 + (CGFloat(x) + 0.5) * side - sx * side / 2, y: top - (CGFloat(y) + 0.5) * side - sy * side / 2,
                             width: sx * side, height: sy * side)
                context.fill(tile)
                if qr.shade[i] > 0.01 {
                    context.setAlpha(CGFloat(qr.shade[i] * a))
                    context.setFillColor(Self.black)
                    context.fill(tile)
                }
            }
        }
    }

    /// The code, each digit a split-flap while it arrives.
    private func digits(_ parts: CodeParts, in rect: CGRect, _ paint: JoinPaint, _ context: CGContext) {
        let shown: [CardMotionRules.DigitFrame]
        if let time = paint.entranceMs, let timing = paint.plan?.digits {
            shown = CardMotionRules.digitFrame(parts.join.code, seed: paint.seed, t: time, timing: timing)
        } else {
            shown = parts.digits.map { .init(ch: $0, a: 1, sy: 1) }
        }
        let from = rect.midX - parts.cell * CGFloat(shown.count) / 2
        for (k, digit) in shown.enumerated() where digit.a > 0.001 {
            let words = NSAttributedString(string: String(digit.ch), attributes: [.font: parts.font, .foregroundColor: Self.ink])
            let size = words.size()
            let x = from + CGFloat(k) * parts.cell + parts.cell / 2
            context.saveGState()
            context.setAlpha(CGFloat(digit.a))
            context.translateBy(x: x, y: rect.midY)
            context.scaleBy(x: 1, y: CGFloat(digit.sy))
            words.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
            context.restoreGState()
        }
    }

    // MARK: The question

    private var questionWidth: CGFloat { StageCardLayout.questionWidth * W }
    private var questionPad: CGFloat { 0.022 * W }
    private var questionInner: CGFloat { questionWidth - 2 * questionPad }
    private var askLine: CGFloat { 0.020 * W }
    private var askGap: CGFloat { 0.006 * W }
    private var textLine: CGFloat { (0.026 * W * 1.28).rounded() }

    private struct Words {
        let question: StageCards.Question
        /// All its lines in one picture, stacked from the top.
        let image: CGImage?
        let lines: Int
    }

    private var words: [Words] = []

    private func asked(_ q: StageCards.Question) -> NSAttributedString {
        Self.text(q.text, size: 0.026 * W, weight: 600, colour: Self.ink, align: .left, line: textLine)
    }

    func lineCount(_ q: StageCards.Question) -> Int {
        let most = StageCardLayout.questionMaxLines
        let fit = asked(q).boundingRect(with: CGSize(width: questionInner, height: textLine * CGFloat(most)),
                                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return max(1, min(most, Int((fit.height / textLine).rounded())))
    }

    private func made(_ q: StageCards.Question) -> Words {
        if let held = words.first(where: { $0.question == q }) { return held }
        let lines = lineCount(q)
        let size = CGSize(width: questionInner.rounded(.up), height: textLine * CGFloat(lines))
        let context = Self.context(size)
        if let context {
            Self.drawing(in: context) {
                asked(q).draw(with: CGRect(origin: .zero, size: size), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
        }
        let out = Words(question: q, image: context?.makeImage(), lines: lines)
        if words.count > 3 { words.removeFirst() }
        words.append(out)
        return out
    }

    func questionHeight(_ q: StageCards.Question) -> CGFloat {
        2 * questionPad + (q.noAskerLine ? 0 : askLine + askGap) + textLine * CGFloat(made(q).lines)
    }

    func question(_ paint: QuestionPaint) -> CIImage? {
        let whole = questionHeight(paint.card)
        let from = paint.heightFrom.map(questionHeight) ?? whole
        let high = from + (whole - from) * CGFloat(paint.heightProgress)
        let rect = CardMotionRules.questionRect(w: paint.w, size: canvas, height: high)
        let k = W / CGFloat(CardMotion.referenceWidth), dy = CGFloat(paint.dy) * k
        return picture(rect.insetBy(dx: -spread, dy: -spread - abs(dy))) { context in
            context.setAlpha(CGFloat(paint.alpha))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context.endTransparencyLayer() }
            // The hop: down by `dy`, squashed about the card\u{2019}s top edge.
            context.translateBy(x: rect.minX, y: rect.maxY - dy)
            context.scaleBy(x: 1, y: CGFloat(paint.sy))
            context.translateBy(x: 0, y: -high)
            let card = CGRect(x: 0, y: 0, width: rect.width, height: high)
            let radius = 0.014 * W
            shell(card, radius: radius, context)
            context.addPath(CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            var top = high - questionPad
            if !paint.card.noAskerLine {
                let ask = paint.card.name.isEmpty ? "Someone asks" : "\(paint.card.name) asks"
                let asker = Self.text(ask, size: 0.0145 * W, weight: 500, colour: Self.faint, align: .left)
                asker.draw(with: CGRect(x: questionPad, y: top - askLine, width: questionInner, height: askLine),
                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                top -= askLine + askGap
            }
            for layer in paint.texts { lines(layer, top: top, k: k, context) }
        }
    }

    private func lines(_ layer: QuestionPaint.TextLayer, top: CGFloat, k: CGFloat, _ context: CGContext) {
        let q = made(layer.card)
        guard let image = q.image, layer.alpha > 0.001 else { return }
        let block = CGFloat(layer.dy) * k
        let high = textLine * CGFloat(q.lines)
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(CGFloat(layer.alpha))
        for i in 0..<q.lines {
            let reveal = i < layer.lines.count ? layer.lines[i] : nil
            if let reveal, reveal.edge <= 0 { continue }
            let shift = block + CGFloat(reveal?.rise ?? 0) * k
            let band = CGRect(x: questionPad, y: top - CGFloat(i + 1) * textLine - shift, width: questionInner.rounded(.up), height: textLine)
            context.saveGState()
            context.clip(to: band)
            // Unveiled left to right behind a soft edge.
            if let reveal, reveal.edge < 1 + CardMotion.feather - 1e-9, let mask = Self.wipe(reveal.edge) {
                context.clip(to: band, mask: mask)
            }
            context.draw(image, in: CGRect(x: questionPad, y: top - high - shift, width: questionInner.rounded(.up), height: high))
            context.restoreGState()
        }
    }

    /// A strip as a line: white where it is seen, fading to black over `CardMotion.feather` at `edge`.
    private static func wipe(_ edge: Double) -> CGImage? {
        let wide = 256
        guard let context = CGContext(data: nil, width: wide, height: 1, bitsPerComponent: 8, bytesPerRow: wide,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        let out = data.bindMemory(to: UInt8.self, capacity: wide)
        for x in 0..<wide {
            out[x] = UInt8((CardEase.clamp01((edge - Double(x) / Double(wide - 1)) / CardMotion.feather) * 255).rounded())
        }
        return context.makeImage()
    }
}
