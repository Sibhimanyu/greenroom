//
//  ShotDrawing.swift
//  Greenroom
//
//  How a shot is drawn from the people frames, the share, the owner's layers and the Stage
//  (docs/specs/studio-recording.md, R12, R13, R20): the one drawing the program (full size, its own
//  queue) and the shot previews (1/6 size, their own queue) both use. An instance holds caches (name
//  cards, converted people frames, overlay text), so it belongs to ONE serial queue. The chat and
//  reactions overlay (R21) is drawn after the shot by `applyOverlays`.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ShotDrawing {
    /// What there is to draw from, all by reference.
    struct Inputs {
        var stage: CVPixelBuffer?
        var sources: DirectorSources
        var people: [UInt32: PeopleFrame] = [:]
        var share: PeopleFrame?
        var layers: StageLayerFrame?
        var names: [UInt32: String] = [:]
        var ownerName = "You"
        /// R21: the chat and reactions to draw on top at this moment; nil when nothing shows.
        var overlay: OverlayFrame?
    }

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var cards: [String: CIImage] = [:]
    private var convertedCache: [UInt32: (time: CMTime, image: CIImage)] = [:]
    /// R21: each message's, reaction's and the window's text, rasterized once (never per frame) and
    /// kept while it can still show.
    private var overlayImages: [String: CIImage] = [:]

    /// The picture of `shot` from `inputs`, `scale` times the program's size (1 for the program, 1/6 for a
    /// 320x180 preview): cells, picture fits and name cards are all made at that size.
    func picture(for shot: Shot, _ snap: Inputs, scale: CGFloat = 1) -> CIImage {
        let outputSize = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        var out = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        let isShareShot: Bool = { if case .shareAndCamera = shot { return true } else { return false } }()
        for (index, cell) in DirectorRules.layout(for: shot, sources: snap.sources).enumerated() {
            // The layout is top-left origin, Core Image bottom-left.
            let rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                              width: cell.rect.width * scale, height: cell.rect.height * scale)
            // R13.2: no picture shows the name card, never black.
            let drawn: CIImage
            if let source = image(of: cell.source, snap) {
                drawn = Self.fit(source, in: rect)
            } else {
                drawn = card(name: name(of: cell.source, snap), size: rect.size)
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            }
            // R32.3: the corner camera is a rounded, thinly framed picture, so it reads apart from the share.
            if isShareShot, index > 0 {
                out = Self.framed(drawn, in: rect, scale: scale).composited(over: out)
            } else {
                out = drawn.composited(over: out)
            }
        }
        return out.cropped(to: canvas)
    }

    private func image(of source: ProgramSource, _ snap: Inputs) -> CIImage? {
        switch source {
        case .stage: return snap.stage.map { CIImage(cvPixelBuffer: $0) }
        case .person(let id): return snap.people[id].flatMap(converted)
        case .share: return snap.share.flatMap(converted)
        case .ownerCamera: return snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        case .ownerScreen: return snap.layers?.screen
        }
    }

    /// A people frame as a drawable picture. Core Image cannot read planar I420, so it is converted
    /// once per arriving frame (cached by who and when), not once per program tick.
    private func converted(_ frame: PeopleFrame) -> CIImage? {
        let key = frame.isShare ? UInt32.max : frame.userID
        if let hit = convertedCache[key], hit.time == frame.hostTime { return hit.image }
        guard let bgra = I420Conversion.bgra(from: frame.pixelBuffer) else { return nil }
        let image = CIImage(cvPixelBuffer: bgra)
        if convertedCache.count > 24 { convertedCache.removeAll() }
        convertedCache[key] = (frame.hostTime, image)
        return image
    }

    private func name(of source: ProgramSource, _ snap: Inputs) -> String {
        switch source {
        case .person(let id): return snap.names[id] ?? "Participant"
        case .share: return "No share"
        case .ownerCamera: return snap.ownerName
        case .ownerScreen: return "No screen"
        case .stage: return ""
        }
    }

    /// `image` clipped to a rounded rectangle at `rect` with a thin light border (R32.3), sized for `scale`.
    private static func framed(_ image: CIImage, in rect: CGRect, scale: CGFloat) -> CIImage {
        let radius = max(2, 14 * scale)
        let line = max(1, 3 * scale)
        let width = max(Int(rect.width.rounded(.up)), 1), height = max(Int(rect.height.rounded(.up)), 1)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func layer(draw: (CGContext, CGRect) -> Void) -> CIImage? {
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(cg, CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        }
        let mask = layer { cg, box in
            cg.setFillColor(CGColor(gray: 1, alpha: 1))
            cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
        }
        let border = layer { cg, box in
            cg.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); cg.setLineWidth(line)
            cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                              transform: nil)); cg.strokePath()
        }
        guard let mask, let border else { return image }
        let clipped = image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        return border.composited(over: clipped)
    }

    /// Aspect-fit `image` inside `rect`, centred, clipped to it.
    private static func fit(_ image: CIImage, in rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let scale = min(rect.width / e.width, rect.height / e.height)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    // MARK: Name cards (R13.2)

    /// A dark plate with the name, from the DESIGN.md neutrals only (`--ink`, white, the
    /// plate lightened by white at low alpha), like `AudioOnlyCard`. Cached per name and size.
    private func card(name: String, size: CGSize) -> CIImage {
        let key = "\(name)|\(Int(size.width))x\(Int(size.height))"
        if let hit = cards[key] { return hit }
        let image = Self.drawCard(name: name, size: size)
        if cards.count > 24 { cards.removeAll() }
        cards[key] = image
        return image
    }

    private static func drawCard(name: String, size: CGSize) -> CIImage {
        let width = max(Int(size.width), 1), height = max(Int(size.height), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        }
        let graphics = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(srgbRed: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.white.withAlphaComponent(0.08).setFill()
        let inset = min(size.width, size.height) * 0.04
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                     xRadius: inset, yRadius: inset).fill()

        let fontSize = max(14, min(size.height * 0.09, size.width * 0.08))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let box = NSRect(x: inset * 2, y: (size.height - fontSize * 1.4) / 2, width: size.width - inset * 4, height: fontSize * 1.4)
        text.draw(in: box)
        guard let made = cg.makeImage() else { return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)) }
        return CIImage(cgImage: made)
    }

    // MARK: Overlays (R21)

    /// The chat and reactions over `base`, after the shot (and its cross-fade) is drawn, so the program, the
    /// meeting (when it takes the program) and the preview tiles all carry them (R21.4, R21.5). `scale` is
    /// the picture's size against 1920x1080. The text is rasterized once per message and size and cached
    /// here (`overlayImages`); a frame only moves and fades those pictures.
    func applyOverlays(to base: CIImage, _ frame: OverlayFrame?, scale: CGFloat = 1) -> CIImage {
        guard let frame, !frame.settings.isOff else { return base }
        let size = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let margin = OverlayRules.Metrics.margin * scale
        let settings = frame.settings
        var out = base
        var used = Set<String>()

        func place(_ image: CIImage, corner: Corner, x: CGFloat = 0, y: CGFloat = 0, opacity: Double = 1) -> CIImage {
            let e = image.extent
            let left = corner == .topLeft || corner == .bottomLeft
            let bottom = corner == .bottomLeft || corner == .bottomRight
            let ox = left ? margin + x : size.width - margin - e.width - x
            let oy = bottom ? margin + y : size.height - margin - e.height + y
            var moved = image.transformed(by: CGAffineTransform(translationX: ox - e.minX, y: oy - e.minY))
            if opacity < 1 {
                moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, opacity)))])
            }
            return moved
        }

        switch settings.chatStyle {
        case .off:
            break
        case .window:
            let lines = OverlayRules.windowList(frame.messages, now: frame.now)
            if !lines.isEmpty {
                let key = "w|" + lines.map(\.id).joined(separator: ",") + "|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) { Self.drawWindow(lines, scale: scale) }
                out = place(image, corner: settings.chatCorner).composited(over: out)
            }
        case .liveComments:
            let live = OverlayRules.bubbles(frame.messages, now: frame.now)
            let byID = Dictionary(frame.messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let gap = OverlayRules.Metrics.bubbleGap * scale
            let bottomEdge = settings.chatCorner == .bottomLeft || settings.chatCorner == .bottomRight
            let items: [(bubble: OverlayRules.Bubble, image: CIImage)] = live.compactMap { b in
                guard let m = byID[b.id] else { return nil }
                let key = "b|\(b.id)|\(scale)"
                used.insert(key)
                return (b, cachedOverlay(key) { Self.drawBubble(m, scale: scale) })
            }
            // Newest at the bottom of the stack; older ones above it. A top corner stacks down from the top.
            let total = items.reduce(CGFloat(0)) { $0 + $1.image.extent.height + gap } - (items.isEmpty ? 0 : gap)
            var cursor: CGFloat = 0   // from the stack's bottom edge, going up
            for item in items.reversed() {
                let h = item.image.extent.height
                let stackY = bottomEdge ? cursor : h - total + cursor
                let moved = place(item.image, corner: settings.chatCorner, y: stackY - item.bubble.offsetY * scale,
                                  opacity: item.bubble.opacity)
                out = moved.composited(over: out)
                cursor += h + gap
            }
        }

        if settings.reactionsOn {
            let corner = OverlayRules.reactionCorner(chat: settings.chatStyle, chatCorner: settings.chatCorner)
            let byID = Dictionary(frame.reactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for f in OverlayRules.floaters(frame.reactions, now: frame.now) {
                guard let r = byID[f.id] else { continue }
                let key = "r|\(f.id)|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) { Self.drawReaction(r, scale: scale) }
                out = place(image, corner: corner, x: f.inset * scale, y: f.rise * scale, opacity: f.opacity).composited(over: out)
            }
        }

        if overlayImages.count > used.count + 8 { overlayImages = overlayImages.filter { used.contains($0.key) } }
        return out.cropped(to: CGRect(origin: .zero, size: size))
    }

    private func cachedOverlay(_ key: String, _ make: () -> CIImage) -> CIImage {
        if let hit = overlayImages[key] { return hit }
        let image = make()
        overlayImages[key] = image
        return image
    }

    // The overlay pictures: system font, white text on a dark translucent plate with a hairline (the
    // glass look of DESIGN.md's floating surfaces, drawn flat because Liquid Glass cannot be rasterized
    // into a frame). No brand green anywhere: it fails as text (R21.7).

    private static func font(_ size: CGFloat, _ weight: NSFont.Weight, scale: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size * scale, weight: weight)
    }

    private static func line(name: String, text: String, scale: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let out = NSMutableAttributedString(string: name + "  ", attributes: [
            .font: font(OverlayRules.Metrics.nameSize, .semibold, scale: scale), .foregroundColor: NSColor.white, .paragraphStyle: paragraph])
        out.append(NSAttributedString(string: text, attributes: [
            .font: font(OverlayRules.Metrics.textSize, .regular, scale: scale), .foregroundColor: NSColor.white, .paragraphStyle: paragraph]))
        return out
    }

    private static let maxLines: CGFloat = 4

    /// The height `text` needs at `width`, at most four lines.
    private static func height(of text: NSAttributedString, width: CGFloat, scale: CGFloat) -> CGFloat {
        let lineHeight = font(OverlayRules.Metrics.textSize, .regular, scale: scale).boundingRectForFont.height
        let full = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin]).height
        return ceil(min(full, lineHeight * maxLines))
    }

    private static func bitmap(width: CGFloat, height: CGFloat, _ body: (CGContext) -> Void) -> CIImage {
        let w = max(Int(ceil(width)), 1), h = max(Int(ceil(height)), 1)
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let graphics = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        body(cg)
        NSGraphicsContext.restoreGraphicsState()
        guard let made = cg.makeImage() else { return CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: w, height: h)) }
        return CIImage(cgImage: made)
    }

    private static func plate(in rect: NSRect, scale: CGFloat) {
        let r = OverlayRules.Metrics.plateRadius * scale
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        NSColor.black.withAlphaComponent(OverlayRules.Metrics.plateAlpha).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        path.lineWidth = max(1, scale * 1.5)
        path.stroke()
    }

    /// R21.1: the chat window, its lines oldest first, the newest at the bottom.
    private static func drawWindow(_ lines: [OverlayMessage], scale: CGFloat) -> CIImage {
        let pad = OverlayRules.Metrics.padding * scale, gap = OverlayRules.Metrics.lineGap * scale
        let width = OverlayRules.Metrics.windowWidth * scale
        let inner = width - 2 * pad
        let blocks = lines.map { line(name: $0.sender, text: $0.text, scale: scale) }
        let heights = blocks.map { height(of: $0, width: inner, scale: scale) }
        let total = heights.reduce(0, +) + gap * CGFloat(max(blocks.count - 1, 0)) + 2 * pad
        return bitmap(width: width, height: total) { _ in
            plate(in: NSRect(x: 0, y: 0, width: width, height: total), scale: scale)
            var top = total - pad
            for (block, h) in zip(blocks, heights) {
                block.draw(with: NSRect(x: pad, y: top - h, width: inner, height: h),
                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                top -= h + gap
            }
        }
    }

    /// R21.1: one live comment, sized to its words.
    private static func drawBubble(_ m: OverlayMessage, scale: CGFloat) -> CIImage {
        let padX = OverlayRules.Metrics.padding * scale * 1.1, padY = OverlayRules.Metrics.padding * scale * 0.7
        let text = line(name: m.sender, text: m.text, scale: scale)
        let maxInner = OverlayRules.Metrics.bubbleMaxWidth * scale - 2 * padX
        let natural = ceil(text.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin]).width) + 2
        let inner = min(maxInner, natural)
        let h = height(of: text, width: inner, scale: scale)
        let width = inner + 2 * padX, total = h + 2 * padY
        return bitmap(width: width, height: total) { _ in
            plate(in: NSRect(x: 0, y: 0, width: width, height: total), scale: scale)
            text.draw(with: NSRect(x: padX, y: padY, width: inner, height: h),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    /// R21.3: a reaction's glyph with the sender's name under it.
    private static func drawReaction(_ r: OverlayReaction, scale: CGFloat) -> CIImage {
        let pad = OverlayRules.Metrics.padding * scale * 0.7
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.lineBreakMode = .byTruncatingTail
        let glyph = NSAttributedString(string: r.glyph, attributes: [
            .font: font(OverlayRules.Metrics.glyphSize, .regular, scale: scale), .paragraphStyle: centred])
        let name = NSAttributedString(string: r.sender, attributes: [
            .font: font(OverlayRules.Metrics.reactionNameSize, .semibold, scale: scale),
            .foregroundColor: NSColor.white, .paragraphStyle: centred])
        let glyphSize = glyph.size(), nameSize = name.size()
        let maxName = 300 * scale
        let inner = max(glyphSize.width, min(nameSize.width, maxName)) + 2
        let glyphH = ceil(glyphSize.height), nameH = ceil(nameSize.height)
        let width = inner + 2 * pad, total = glyphH + nameH + 2 * pad
        return bitmap(width: width, height: total) { _ in
            plate(in: NSRect(x: 0, y: 0, width: width, height: total), scale: scale)
            name.draw(in: NSRect(x: pad, y: pad, width: inner, height: nameH))
            glyph.draw(in: NSRect(x: pad, y: pad + nameH, width: inner, height: glyphH))
        }
    }
}
