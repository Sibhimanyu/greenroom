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

        func maxRows(for region: CGRect?) -> Int {
            OverlayRules.maxRows(boxHeight: (region?.height ?? DirectorRules.programSize.height - 2 * OverlayRules.Metrics.margin))
        }
        /// R44: the column of comment rows, newest at the bottom (a top corner mirrors it: newest at the top), each row
        /// at its fractional slot between the heights of the rows around it, faded by `opacity`.
        func column(_ rows: [OverlayRules.Row], corner: Corner, region: CGRect?, over base: CIImage) -> CIImage {
            guard !rows.isEmpty else { return base }
            let gap = OverlayRules.Metrics.rowGap * scale
            let fromBottom = corner == .bottomLeft || corner == .bottomRight
            let items: [(row: OverlayRules.Row, image: CIImage)] = rows.reversed().map { row in
                let key = "row|\(row.id)|\(row.count)|\(scale)"
                used.insert(key)
                return (row, cachedOverlay(key) { Self.drawRow(row, scale: scale) })
            }
            var pos: [CGFloat] = [0]
            for item in items { pos.append(pos[pos.count - 1] + item.image.extent.height + gap) }
            var result = base
            for item in items {
                let s = CGFloat(item.row.slot)
                let offset: CGFloat
                if s < 0 {
                    offset = s * (item.image.extent.height + gap)
                } else {
                    let lo = min(Int(s.rounded(.down)), items.count - 1)
                    offset = pos[lo] + (pos[lo + 1] - pos[lo]) * (s - CGFloat(lo))
                }
                result = place(item.image, corner: corner, in: region, y: fromBottom ? offset : -offset, opacity: item.row.opacity).composited(over: result)
            }
            return result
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
            let joined = OverlayRules.reactionsJoinComments(chat: .liveComments, designHasReactionsBox: regions.reactions != nil)
            let rows = OverlayRules.feed(messages: frame.messages, reactions: joined && settings.reactionsOn ? frame.reactions : [],
                                         now: frame.now, maxRows: maxRows(for: regions.chat))
            out = column(rows, corner: settings.chatCorner, region: regions.chat, over: out)
        }

        // R44.3, R44.4: reactions in a column of their own, for the Chat window and for a design with a Reactions box.
        // The rows age and fade exactly like comments.
        if settings.reactionsOn, !OverlayRules.reactionsJoinComments(chat: settings.chatStyle, designHasReactionsBox: regions.reactions != nil) {
            let rows = OverlayRules.feed(messages: [], reactions: frame.reactions, now: frame.now, maxRows: maxRows(for: regions.reactions))
            out = column(rows, corner: OverlayRules.reactionCorner(chat: settings.chatStyle, chatCorner: settings.chatCorner),
                         region: regions.reactions, over: out)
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

    /// R44.1, R44.3: one row of the comment column: a round avatar to the left (the sender's initials on a colour
    /// from their name, or the reaction's emoji), then a soft translucent bubble with the name in bold and the
    /// words below, two lines at most. The bubble hugs its text up to a maximum width.
    private static func drawRow(_ row: OverlayRules.Row, scale: CGFloat) -> CIImage {
        let m = OverlayRules.Metrics.self
        let avatar = m.avatarSize * scale, avatarGap = m.avatarGap * scale
        let padX = 28 * scale, padY = 15 * scale
        let nameFont = font(m.nameSize, .bold, scale: scale), textFont = font(m.textSize, .regular, scale: scale)
        let name = NSAttributedString(string: row.sender, attributes: [.font: nameFont, .foregroundColor: NSColor.white])
        let words = row.text ?? (row.count > 1 ? "reacted \u{00D7}\(row.count)" : "reacted")
        let body = NSAttributedString(string: words, attributes: [.font: textFont, .foregroundColor: NSColor.white])
        let maxInner = m.rowBubbleMaxWidth * scale - 2 * padX
        let nameW = ceil(name.size().width) + 2
        let oneLine = ceil(body.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin]).width) + 2
        let inner = min(maxInner, max(nameW, oneLine))
        let nameH = ceil(nameFont.boundingRectForFont.height)
        let lineH = ceil(textFont.boundingRectForFont.height)
        let bodyFull = body.boundingRect(with: CGSize(width: inner, height: 10_000), options: [.usesLineFragmentOrigin]).height
        let bodyH = ceil(min(bodyFull, lineH * 2))
        let bubbleH = nameH + bodyH + 2 * padY
        let bubbleW = inner + 2 * padX
        let total = max(avatar, bubbleH)
        let width = avatar + avatarGap + bubbleW
        return bitmap(width: width, height: total) { _ in
            // Avatar.
            let circle = NSRect(x: 0, y: (total - avatar) / 2, width: avatar, height: avatar)
            if let glyph = row.glyph {
                NSColor.black.withAlphaComponent(m.rowBubbleAlpha).setFill()
                NSBezierPath(ovalIn: circle).fill()
                let g = NSAttributedString(string: glyph, attributes: [.font: NSFont.systemFont(ofSize: avatar * 0.62)])
                let gs = g.size()
                g.draw(at: NSPoint(x: circle.midX - gs.width / 2, y: circle.midY - gs.height / 2))
            } else {
                let c = OverlayRules.avatarPalette[OverlayRules.avatarColourIndex(row.sender)]
                NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1).setFill()
                NSBezierPath(ovalIn: circle).fill()
                let t = NSAttributedString(string: OverlayRules.initials(row.sender), attributes: [
                    .font: font(m.textSize * 1.1, .semibold, scale: scale), .foregroundColor: NSColor.white])
                let ts = t.size()
                t.draw(at: NSPoint(x: circle.midX - ts.width / 2, y: circle.midY - ts.height / 2))
            }
            // Bubble.
            let box = NSRect(x: avatar + avatarGap, y: (total - bubbleH) / 2, width: bubbleW, height: bubbleH)
            NSColor.black.withAlphaComponent(m.rowBubbleAlpha).setFill()
            let r = min(m.rowBubbleRadius * scale, bubbleH / 2)
            NSBezierPath(roundedRect: box, xRadius: r, yRadius: r).fill()
            name.draw(with: NSRect(x: box.minX + padX, y: box.maxY - padY - nameH, width: inner, height: nameH),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            body.draw(with: NSRect(x: box.minX + padX, y: box.minY + padY, width: inner, height: bodyH),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}
