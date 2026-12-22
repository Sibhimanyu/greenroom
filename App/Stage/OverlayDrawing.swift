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

final class OverlayDrawing {
    /// R21: each message's, reaction's and the window's text, rasterized once (never per frame) and
    /// kept while it can still show.
    private var overlayImages: [String: CIImage] = [:]
    /// R52: a floating reaction grows to this much of its base size, so it is drawn once at that and only shrunk.
    private static let reactionDrawGrowth: CGFloat = 1.25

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
        /// R44: the column of comment rows, newest at the bottom-left, each row
        /// at its fractional slot between the heights of the rows around it, faded by `opacity`.
        func column(_ rows: [OverlayRules.Row], region: CGRect?, over base: CIImage) -> CIImage {
            guard !rows.isEmpty else { return base }
            let gap = OverlayRules.Metrics.rowGap * scale
            let items: [(row: OverlayRules.Row, image: CIImage)] = rows.reversed().map { row in
                let key = "row|\(row.id)|\(scale)"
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
                result = place(item.image, corner: .bottomLeft, in: region, y: offset, opacity: item.row.opacity).composited(over: result)
            }
            return result
        }

        /// R52: the floating reactions: each emoji in a see-through circle at its lane in the band (right side of the
        /// picture, or the Reactions box), rising from the bottom, popping in, growing a little and fading.
        func floating(_ floaters: [OverlayRules.Floater], region: CGRect?, over base: CIImage) -> CIImage {
            guard !floaters.isEmpty else { return base }
            let m = OverlayRules.Metrics.self
            let a = area(region)
            let full = m.reactionSize * scale * Self.reactionDrawGrowth       // drawn at the largest size, only ever shrunk
            let d = m.reactionSize * scale
            let bandW = min(m.reactionBandWidth * scale, a.bounds.width - 2 * a.margin)
            let bandMinX = a.bounds.maxX - a.margin - bandW
            let travelX = max(0, bandW - d)
            let travelY = max(0, (region == nil ? a.bounds.height * m.reactionRiseFraction : a.bounds.height - 2 * a.margin) - d)
            var result = base
            for f in floaters {
                let key = "rx|\(f.glyph)|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) { Self.drawReaction(f.glyph, size: full) }
                let side = d * CGFloat(f.scale)
                let k = side / full
                let cx = bandMinX + d / 2 + travelX * CGFloat(f.x)
                let cy = a.bounds.minY + a.margin + d / 2 + travelY * CGFloat(f.rise)
                var moved = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
                    .transformed(by: CGAffineTransform(translationX: cx - side / 2, y: cy - side / 2))
                if f.opacity < 1 {
                    moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(f.opacity))])
                }
                if a.clipped { moved = moved.cropped(to: a.bounds) }
                result = moved.composited(over: result)
            }
            return result
        }

        /// R143: the panel's plate and title, then the messages from the newest up until the list is full.
        func chatPanel(_ frame: OverlayFrame, box: CGRect, over base: CIImage) -> CIImage {
            let m = ChatPanelRules.Metrics.self
            let bounds = area(box).bounds
            let messages = frame.messages.filter { $0.arrival <= frame.now }
            let header = ChatPanelRules.showsHeader(boxHeight: box.height)
            let plateKey = "panel|\(box.width)x\(box.height)|\(messages.isEmpty)|\(Self.isFlush(box))|\(scale)"
            used.insert(plateKey)
            let plate = cachedOverlay(plateKey) {
                Self.drawPanel(size: bounds.size, header: header, empty: messages.isEmpty, flush: Self.isFlush(box), scale: scale)
            }
            var result = plate.transformed(by: CGAffineTransform(translationX: bounds.minX, y: bounds.minY)).composited(over: base)
            guard !messages.isEmpty else { return result }
            let pad = m.pad * scale
            let listTop = bounds.maxY - (header ? m.headerHeight * scale + pad / 2 : pad), listBottom = bounds.minY + pad
            let list = CGRect(x: bounds.minX, y: listBottom, width: bounds.width, height: max(0, listTop - listBottom))
            // Older messages slide out under the title's hairline, not at a line of their own.
            let clip = CGRect(x: list.minX, y: list.minY, width: list.width, height: (header ? bounds.maxY - (m.headerHeight + 2) * scale : bounds.maxY - pad / 2) - list.minY)
            guard list.height > 0, bounds.width > 2 * pad else { return result }
            var images: [CIImage] = [], gaps: [CGFloat] = [], entered: [Double] = [], filled: CGFloat = 0
            for i in messages.indices.reversed() where filled <= list.height {
                let continues = ChatPanelRules.continues(i, in: messages)
                let key = "msg|\(messages[i].id)|\(continues)|\(bounds.width)|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) { Self.drawMessage(messages[i], continues: continues, width: bounds.width - 2 * pad, scale: scale) }
                let gap = (continues ? m.sameSenderGap : m.messageGap) * scale
                let e = ChatPanelRules.entered(messages[i], now: frame.now)
                images.insert(image, at: 0); gaps.insert(gap, at: 0); entered.insert(e, at: 0)
                filled += (image.extent.height + gap) * CGFloat(e)
            }
            let tops = ChatPanelRules.tops(heights: images.map(\.extent.height), gaps: gaps, entered: entered, list: list.height)
            for (i, image) in images.enumerated() {
                var moved = image.transformed(by: CGAffineTransform(translationX: bounds.minX + pad, y: listTop - tops[i] - image.extent.height))
                if entered[i] < 1 {
                    moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(entered[i]))])
                }
                result = moved.cropped(to: clip).composited(over: result)
            }
            return result
        }

        // R44.6, R52: the chat is the comment column, bottom-left of the Chat box (or the picture), chats only. Reactions
        // float up the right side of the picture, or inside a design's Reactions box.
        // R143: a Chat box holds the chat panel; live comments are then over the whole picture. (A take from before the panel
        // has a box and no panel: its comments stay in the box, as they were.)
        if settings.chatPanel, let box = regions.chat { out = chatPanel(frame, box: box, over: out) }
        if settings.chatOn {
            let region = settings.chatPanel ? nil : regions.chat
            out = column(OverlayRules.feed(messages: frame.messages, now: frame.now, maxRows: maxRows(for: region)), region: region, over: out)
        }
        if settings.reactionsOn {
            out = floating(OverlayRules.floaters(frame.reactions, now: frame.now), region: regions.reactions, over: out)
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

    /// R44.1: one row of the comment column: a round avatar to the left (the sender's initials on a colour
    /// from their name), then a soft translucent bubble with the name in bold and the
    /// words below, two lines at most. The bubble hugs its text up to a maximum width.
    private static func drawRow(_ row: OverlayRules.Row, scale: CGFloat) -> CIImage {
        let m = OverlayRules.Metrics.self
        let avatar = m.avatarSize * scale, avatarGap = m.avatarGap * scale
        let padX = 28 * scale, padY = 15 * scale
        let nameFont = font(m.nameSize, .bold, scale: scale), textFont = font(m.textSize, .regular, scale: scale)
        let name = NSAttributedString(string: row.sender, attributes: [.font: nameFont, .foregroundColor: NSColor.white])
        let body = NSAttributedString(string: row.text, attributes: [.font: textFont, .foregroundColor: NSColor.white])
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
            let c = OverlayRules.avatarPalette[OverlayRules.avatarColourIndex(row.sender)]
            NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1).setFill()
            NSBezierPath(ovalIn: circle).fill()
            let t = NSAttributedString(string: OverlayRules.initials(row.sender), attributes: [
                .font: font(m.textSize * 1.1, .semibold, scale: scale), .foregroundColor: NSColor.white])
            let ts = t.size()
            t.draw(at: NSPoint(x: circle.midX - ts.width / 2, y: circle.midY - ts.height / 2))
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

    // MARK: The chat panel (R143)

    private static func isFlush(_ box: CGRect) -> Bool {
        let p = DirectorRules.programSize
        return ShotStandard.isFlush(UnitRect(x: box.minX / p.width, y: box.minY / p.height, w: box.width / p.width, h: box.height / p.height))
    }

    /// The plate with the look every box has (PictureLook: its rounding and border, or square at the canvas edge), the
    /// title and a hairline under it.
    private static func drawPanel(size: CGSize, header: Bool, empty: Bool, flush: Bool, scale: CGFloat) -> CIImage {
        let m = ChatPanelRules.Metrics.self
        return bitmap(width: size.width, height: size.height) { _ in
            let rect = NSRect(origin: .zero, size: size)
            let r = PictureLook.cornerRadius(box: size, flush: flush)
            let shape = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
            let ink = PictureLook.backdrop
            func lifted(_ v: Double) -> CGFloat { CGFloat(v) + (1 - CGFloat(v)) * m.lift }
            NSColor(srgbRed: lifted(ink.red), green: lifted(ink.green), blue: lifted(ink.blue), alpha: 1).setFill()
            shape.fill()
            let pad = m.pad * scale, titleSize = OverlayRules.Metrics.nameSize
            var bodyTop = size.height
            if header {
                let h = m.headerHeight * scale
                bodyTop = size.height - h
                let title = NSAttributedString(string: ChatPanelRules.title, attributes: [
                    .font: font(titleSize, .semibold, scale: scale), .foregroundColor: NSColor.white])
                // Past the corner's curve, so the title never touches it.
                title.draw(at: NSPoint(x: max(pad, r * 0.45), y: bodyTop + (h - title.size().height) / 2))
                NSColor.white.withAlphaComponent(0.14).setFill()
                NSRect(x: 0, y: bodyTop, width: size.width, height: max(1, 2 * scale)).fill()
            }
            if empty {
                let text = NSAttributedString(string: ChatPanelRules.emptyText, attributes: [
                    .font: font(OverlayRules.Metrics.textSize, .regular, scale: scale), .foregroundColor: NSColor.white.withAlphaComponent(0.55)])
                let ts = text.size()
                if ts.width < size.width - 2 * pad { text.draw(at: NSPoint(x: (size.width - ts.width) / 2, y: (bodyTop - ts.height) / 2)) }
            }
            if !flush {
                let w = PictureLook.borderWidth(canvasHeight: DirectorRules.programSize.height * scale)
                let line = NSBezierPath(roundedRect: rect.insetBy(dx: w / 2, dy: w / 2), xRadius: max(0, r - w / 2), yRadius: max(0, r - w / 2))
                line.lineWidth = w
                NSColor.white.withAlphaComponent(PictureLook.borderWhite).setStroke()
                line.stroke()
            }
        }
    }

    /// One message: a round avatar, the name, then the words, all of them, over the panel's full width. One that continues
    /// the same person's has the words only.
    private static func drawMessage(_ message: OverlayMessage, continues: Bool, width: CGFloat, scale: CGFloat) -> CIImage {
        let m = ChatPanelRules.Metrics.self
        let avatar = m.avatarSize * scale, textX = avatar + m.avatarGap * scale
        let inner = max(1, width - textX)
        let nameFont = font(OverlayRules.Metrics.nameSize, .semibold, scale: scale)
        let name = NSAttributedString(string: message.sender, attributes: [.font: nameFont, .foregroundColor: NSColor.white.withAlphaComponent(0.65)])
        let body = NSAttributedString(string: message.text, attributes: [
            .font: font(OverlayRules.Metrics.textSize, .regular, scale: scale), .foregroundColor: NSColor.white])
        let nameH = continues ? 0 : ceil(nameFont.boundingRectForFont.height)
        let bodyH = ceil(body.boundingRect(with: CGSize(width: inner, height: 10_000), options: [.usesLineFragmentOrigin]).height)
        let total = continues ? bodyH : max(avatar, nameH + bodyH)
        return bitmap(width: width, height: total) { _ in
            if !continues {
                let circle = NSRect(x: 0, y: total - avatar, width: avatar, height: avatar)
                let c = OverlayRules.avatarPalette[OverlayRules.avatarColourIndex(message.sender)]
                NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1).setFill()
                NSBezierPath(ovalIn: circle).fill()
                let t = NSAttributedString(string: OverlayRules.initials(message.sender), attributes: [
                    .font: font(22, .semibold, scale: scale), .foregroundColor: NSColor.white])
                let ts = t.size()
                t.draw(at: NSPoint(x: circle.midX - ts.width / 2, y: circle.midY - ts.height / 2))
                name.draw(with: NSRect(x: textX, y: total - nameH, width: inner, height: nameH),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            body.draw(with: NSRect(x: textX, y: total - nameH - bodyH, width: inner, height: bodyH), options: [.usesLineFragmentOrigin])
        }
    }

    /// R52.3: one floating reaction: the emoji centred in a soft see-through dark circle (the chat bubbles' black at 60%),
    /// no outline, no name.
    private static func drawReaction(_ glyph: String, size: CGFloat) -> CIImage {
        bitmap(width: size, height: size) { _ in
            NSColor.black.withAlphaComponent(OverlayRules.Metrics.rowBubbleAlpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: size, height: size)).fill()
            let g = NSAttributedString(string: glyph, attributes: [.font: NSFont.systemFont(ofSize: size * 0.58)])
            let gs = g.size()
            g.draw(at: NSPoint(x: size / 2 - gs.width / 2, y: size / 2 - gs.height / 2))
        }
    }
}
