//
//  OverlayDrawing.swift
//  Greenroom
//
//  How the chat and reactions overlay (docs/specs/studio-recording.md, R21) is drawn over a picture:
//  the one drawing the recording (through `ShotDrawing.applyOverlays`), the shot previews and Home's
//  Recording preview (R25.6) all use. An instance holds a cache of each message's rasterized text, so it
//  belongs to ONE serial queue (or the main thread).
//

import AppKit
import CoreImage
import Foundation

/// R33: where a shot design's Chat and Reactions boxes sit, in the program's 1920x1080 space (top-left origin);
/// nil for a side means the settings' corner of the whole picture.
struct OverlayRegions: Equatable {
    var chat: CGRect?
    var reactions: CGRect?
}

final class OverlayDrawing {
    /// R21: each message's, reaction's and the window's text, rasterized once (never per frame) and
    /// kept while it can still show.
    private var overlayImages: [String: CIImage] = [:]

    // MARK: Overlays (R21)

    /// The chat and reactions over `base`, after the shot (and its cross-fade) is drawn, so the program, the
    /// meeting (when it takes the program) and the preview tiles all carry them (R21.4, R21.5). `scale` is
    /// the picture's size against 1920x1080. The text is rasterized once per message and size and cached
    /// here (`overlayImages`); a frame only moves and fades those pictures.
    func apply(to base: CIImage, _ frame: OverlayFrame?, scale: CGFloat = 1, regions: OverlayRegions = OverlayRegions()) -> CIImage {
        guard let frame, !frame.settings.isOff else { return base }
        let size = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let margin = OverlayRules.Metrics.margin * scale
        let settings = frame.settings
        var out = base
        var used = Set<String>()

        // R33: a shot design's Chat or Reactions box is the area the element sits in (corner of that box, a small
        // margin, clipped to it); otherwise the whole picture.
        func area(_ rect: CGRect?) -> (bounds: CGRect, margin: CGFloat, clipped: Bool) {
            guard let rect else { return (CGRect(origin: .zero, size: size), margin, false) }
            let r = CGRect(x: rect.minX * scale, y: size.height - rect.maxY * scale, width: rect.width * scale, height: rect.height * scale)
            return (r, 12 * scale, true)
        }
        func place(_ image: CIImage, corner: Corner, in region: CGRect? = nil, x: CGFloat = 0, y: CGFloat = 0, opacity: Double = 1) -> CIImage {
            let a = area(region)
            let e = image.extent
            let left = corner == .topLeft || corner == .bottomLeft
            let bottom = corner == .bottomLeft || corner == .bottomRight
            let ox = left ? a.bounds.minX + a.margin + x : a.bounds.maxX - a.margin - e.width - x
            let oy = bottom ? a.bounds.minY + a.margin + y : a.bounds.maxY - a.margin - e.height + y
            var moved = image.transformed(by: CGAffineTransform(translationX: ox - e.minX, y: oy - e.minY))
            if opacity < 1 {
                moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, opacity)))])
            }
            return a.clipped ? moved.cropped(to: a.bounds) : moved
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
                out = place(image, corner: settings.chatCorner, in: regions.chat).composited(over: out)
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
                let moved = place(item.image, corner: settings.chatCorner, in: regions.chat, y: stackY - item.bubble.offsetY * scale,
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
                out = place(image, corner: corner, in: regions.reactions, x: f.inset * scale, y: f.rise * scale, opacity: f.opacity).composited(over: out)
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
