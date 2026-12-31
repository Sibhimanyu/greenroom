//
//  OverlayDrawing.swift
//  Greenroom
//
//  How the chat and reactions overlay (docs/specs/studio-recording.md, R21, R143, R149) is drawn over a picture:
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
        guard let frame, !frame.settings.isOff || !frame.rising.isEmpty else { return base }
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
        /// R149.10: the column of R44, only for takes from before R149: comment rows, newest at the bottom-left, each row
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

        /// R149.3, R149.4: the see-through Chat box: the comment rows over the picture, newest at the box's bottom left, the
        /// older ones above until they cross the top edge, where they fade.
        func stream(_ frame: OverlayFrame, box: CGRect, over base: CIImage) -> CIImage {
            let m = OverlayRules.Metrics.self
            let bounds = area(box).bounds
            // Clear of the box's edge, and further in where that edge is the picture's.
            let inset = Self.streamInsets(box, scale: scale)
            let messages = frame.messages
            let width = bounds.width - inset.left - inset.right
            let height = bounds.height - inset.bottom
            guard width > 0, height > 0, !messages.isEmpty else { return base }
            var images: [Int: CIImage] = [:]
            func image(_ i: Int) -> CIImage {
                if let hit = images[i] { return hit }
                let message = messages[i]
                let key = "see|\(message.id)|\(message.picture != nil)|\(box.width)x\(box.height)|\(scale)"
                used.insert(key)
                var made = cachedOverlay(key) { Self.drawStreamRow(message, width: width, boxHeight: box.height, scale: scale) }
                // Taller than the whole box: shrunk to fit, so its name is never cut off.
                let e = made.extent
                if e.height > height {
                    let k = height / e.height
                    made = made.transformed(by: CGAffineTransform(scaleX: k, y: k))
                }
                images[i] = made
                return made
            }
            let layout = ChatStreamRules.place(messages: messages, now: frame.now, ticker: frame.settings.chatTicker,
                                               area: height, gap: m.rowGap * scale) { image($0).extent.height }
            var layer = CIImage.empty()
            for row in layout.rows {
                var moved = image(row.index).transformed(by: CGAffineTransform(translationX: bounds.minX + inset.left,
                                                                              y: bounds.minY + inset.bottom + row.bottom))
                if row.opacity < 1 {
                    moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(row.opacity))])
                }
                layer = moved.composited(over: layer)
            }
            guard !layout.rows.isEmpty else { return base }
            layer = layer.cropped(to: bounds)
            if layout.zone > 0, layout.strength > 0,
               let gradient = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: bounds.maxY - layout.zone), "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                "inputPoint1": CIVector(x: 0, y: bounds.maxY), "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: CGFloat(1 - layout.strength))])?.outputImage {
                layer = layer.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: gradient.cropped(to: bounds)])
            }
            return layer.composited(over: base)
        }

        /// R149.9: reactions rising from places all over the picture.
        func rising(_ risers: [RisingReactionRules.Riser], over base: CIImage) -> CIImage {
            let full = OverlayRules.Metrics.reactionSize * scale * Self.reactionDrawGrowth
            var result = base
            for r in risers {
                let key = "rx|\(r.glyph)|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) { Self.drawReaction(r.glyph, size: full) }
                let side = OverlayRules.Metrics.reactionSize * scale * CGFloat(r.scale)
                var moved = image.transformed(by: CGAffineTransform(scaleX: side / full, y: side / full))
                    .transformed(by: CGAffineTransform(translationX: r.x * scale - side / 2, y: size.height - r.y * scale - side / 2))
                if r.opacity < 1 {
                    moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(r.opacity))])
                }
                result = moved.composited(over: result)
            }
            return result
        }

        /// R52, R149.10: the floating reactions of a take from before R149: each emoji in a see-through circle at its lane in the band (right side of the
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
                let key = "msg|\(messages[i].id)|\(continues)|\(messages[i].picture != nil)|\(bounds.width)x\(list.height)|\(scale)"
                used.insert(key)
                let image = cachedOverlay(key) {
                    Self.drawMessage(messages[i], continues: continues, width: bounds.width - 2 * pad, boxHeight: box.height,
                                     room: list.height, scale: scale)
                }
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

        // R149.2: a Chat box holds the chat, solid or see-through. R149.10: a take from before R149 keeps its comment column
        // (in its box when it had no panel) and its reactions up the right side.
        if let box = regions.chat {
            if settings.chatPanel { out = chatPanel(frame, box: box, over: out) }
            if settings.chatLook == .seeThrough { out = stream(frame, box: box, over: out) }
        }
        if settings.comments {
            let region = settings.chatPanel ? nil : regions.chat
            out = column(OverlayRules.feed(messages: frame.messages, now: frame.now, maxRows: maxRows(for: region)), region: region, over: out)
        }
        if settings.reactionsOn {
            if settings.reactionsRise { out = rising(RisingReactionRules.risers(frame.reactions, now: frame.now), over: out) }
            else { out = floating(OverlayRules.floaters(frame.reactions, now: frame.now), region: regions.reactions, over: out) }
        }

        out = floats(frame.rising, canvas: DirectorRules.programSize, scale: scale, over: out)

        if overlayImages.count > used.count + 8 { overlayImages = overlayImages.filter { used.contains($0.key) } }
        return out.cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: A room's rising reactions (`RoomFloatRules`)

    private var floatImages: [String: CIImage] = [:]

    /// The emoji over `base`, `canvas` its size and `parts` what is in it (y down). Also the audience screen's.
    func floats(_ drawn: [RoomFloatRules.Drawn], canvas: CGSize, scale: CGFloat = 1, over base: CIImage) -> CIImage {
        guard !drawn.isEmpty else { return base }
        var out = base
        for one in drawn {
            // Drawn once at the largest size there is, only ever made smaller.
            let full = canvas.height * CGFloat(RoomFloatRules.size * RoomFloatRules.sizes.upperBound) * scale
            let key = "\(one.emoji)|\(full)"
            let image = floatImages[key] ?? Self.drawEmoji(one.emoji, side: full)
            floatImages[key] = image
            let k = one.size * scale / full
            let side = image.extent.width * k
            var moved = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
                .transformed(by: CGAffineTransform(translationX: one.centre.x * scale - side / 2,
                                                   y: (canvas.height - one.centre.y) * scale - side / 2))
            if one.opacity < 1 {
                moved = moved.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(one.opacity))])
            }
            out = moved.composited(over: out)
        }
        if floatImages.count > 40 { floatImages = [:] }
        return out.cropped(to: base.extent)
    }

    /// The emoji alone, `side` high.
    private static func drawEmoji(_ emoji: String, side: CGFloat) -> CIImage {
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: side * 0.85)])
        let size = text.size()
        let box = ceil(max(size.width, size.height))
        return bitmap(width: box, height: box) { _ in text.draw(at: NSPoint(x: (box - size.width) / 2, y: (box - size.height) / 2)) }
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

    /// R44.1: one row of the old comment column (R149.10): words only, two lines at most.
    private static func drawRow(_ row: OverlayRules.Row, scale: CGFloat) -> CIImage {
        let m = OverlayRules.Metrics.self
        let message = OverlayMessage(id: row.id, sender: row.sender, text: row.text, arrival: 0)
        return bubble(message, avatar: true, maxBubble: m.rowBubbleMaxWidth * scale, boxHeight: 0, scale: scale)
    }

    /// R149.3: one see-through row in a box `width` wide (pixels) and `boxHeight` tall (frame pixels). The bubble is never
    /// wider than the box; a very narrow box has no avatar.
    private static func drawStreamRow(_ message: OverlayMessage, width: CGFloat, boxHeight: CGFloat, scale: CGFloat) -> CIImage {
        let m = OverlayRules.Metrics.self
        let avatar = width >= 360 * scale
        let room = width - (avatar ? (m.avatarSize + m.avatarGap) * scale : 0)
        return bubble(message, avatar: avatar, maxBubble: min(m.rowBubbleMaxWidth * scale, room), boxHeight: boxHeight, scale: scale)
    }

    /// A round avatar to the left (the sender's initials on a colour from their name), then a soft translucent bubble with
    /// the name in bold and below it the words, the file or the picture. The bubble hugs what it holds, up to `maxBubble`.
    private static func bubble(_ message: OverlayMessage, avatar showsAvatar: Bool, maxBubble: CGFloat, boxHeight: CGFloat, scale: CGFloat) -> CIImage {
        let m = OverlayRules.Metrics.self
        let avatar = showsAvatar ? m.avatarSize * scale : 0, avatarGap = showsAvatar ? m.avatarGap * scale : 0
        let padX = min(28 * scale, maxBubble / 8), padY = 15 * scale
        let nameFont = font(m.nameSize, .bold, scale: scale)
        let name = NSAttributedString(string: message.sender, attributes: [.font: nameFont, .foregroundColor: NSColor.white,
                                                                          .paragraphStyle: truncating])
        let maxInner = max(1, maxBubble - 2 * padX)
        let body = content(message, width: maxInner, maxLines: 2, boxHeight: boxHeight, maxPictureHeight: .greatestFiniteMagnitude,
                           seeThrough: true, scale: scale)
        let nameW = ceil(name.size().width) + 2
        let inner = min(maxInner, max(nameW, body.size.width))
        let nameH = ceil(nameFont.boundingRectForFont.height)
        let bubbleH = nameH + body.size.height + 2 * padY
        let bubbleW = inner + 2 * padX
        let total = max(avatar, bubbleH)
        return bitmap(width: avatar + avatarGap + bubbleW, height: total) { _ in
            if showsAvatar {
                // Beside a picture it sits by the name, not half way down.
                let y = message.picture == nil ? (total - avatar) / 2 : total - avatar - 8 * scale
                drawAvatar(message.sender, in: NSRect(x: 0, y: max(0, y), width: avatar, height: avatar),
                           fontSize: m.textSize * 1.1, scale: scale)
            }
            let box = NSRect(x: avatar + avatarGap, y: (total - bubbleH) / 2, width: bubbleW, height: bubbleH)
            NSColor.black.withAlphaComponent(m.rowBubbleAlpha).setFill()
            let r = min(m.rowBubbleRadius * scale, bubbleH / 2)
            NSBezierPath(roundedRect: box, xRadius: r, yRadius: r).fill()
            name.draw(with: NSRect(x: box.minX + padX, y: box.maxY - padY - nameH, width: inner, height: nameH),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            body.draw(NSPoint(x: box.minX + padX, y: box.minY + padY))
        }
    }

    private static var truncating: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }

    private static func drawAvatar(_ sender: String, in circle: NSRect, fontSize: CGFloat, scale: CGFloat) {
        let c = OverlayRules.avatarPalette[OverlayRules.avatarColourIndex(sender)]
        NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let t = NSAttributedString(string: OverlayRules.initials(sender), attributes: [
            .font: font(fontSize, .semibold, scale: scale), .foregroundColor: NSColor.white])
        let ts = t.size()
        t.draw(at: NSPoint(x: circle.midX - ts.width / 2, y: circle.midY - ts.height / 2))
    }

    /// What sits under a name: the words (links underlined), a file's row or its picture (R149.5 to R149.7). `draw` takes
    /// the bottom-left corner.
    private static func content(_ message: OverlayMessage, width: CGFloat, maxLines: Int, boxHeight: CGFloat,
                                maxPictureHeight: CGFloat, seeThrough: Bool, scale: CGFloat) -> (size: CGSize, draw: (NSPoint) -> Void) {
        let m = OverlayRules.Metrics.self
        let textFont = font(m.textSize, .regular, scale: scale)
        let lineH = ceil(textFont.boundingRectForFont.height)
        if let picture = message.picture {
            var fitted = OverlayRules.pictureSize(pixels: picture.pixels, maxWidth: width / scale, boxHeight: boxHeight, seeThrough: seeThrough)
            if fitted.height * scale > maxPictureHeight, fitted.height > 0 {
                let k = max(0, maxPictureHeight) / (fitted.height * scale)
                fitted = CGSize(width: fitted.width * k, height: fitted.height * k)
            }
            let size = CGSize(width: ceil(fitted.width * scale), height: ceil(fitted.height * scale))
            guard size.width >= 1, size.height >= 1 else { return fileRow(message.file ?? "", width: width, scale: scale) }
            let gap = 6 * scale
            return (CGSize(width: size.width, height: size.height + gap), { at in
                guard let context = NSGraphicsContext.current?.cgContext else { return }
                let rect = CGRect(x: at.x, y: at.y, width: size.width, height: size.height)
                let r = min(m.pictureRadius * scale, min(size.width, size.height) / 4)
                context.saveGState()
                context.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
                context.clip()
                context.interpolationQuality = .high
                context.draw(picture.image, in: rect)
                context.restoreGState()
            })
        }
        if let file = message.file { return fileRow(file, width: width, scale: scale) }
        let body = NSMutableAttributedString(string: message.text, attributes: [.font: textFont, .foregroundColor: NSColor.white])
        for range in OverlayRules.linkRanges(in: message.text, links: message.links) {
            body.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(range, in: message.text))
        }
        let limit: CGFloat = maxLines > 0 ? lineH * CGFloat(maxLines) : 10_000
        let oneLine = ceil(body.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin]).width) + 2
        let w = min(width, oneLine)
        let full = body.boundingRect(with: CGSize(width: w, height: 10_000), options: [.usesLineFragmentOrigin]).height
        let size = CGSize(width: w, height: ceil(min(full, limit)))
        return (size, { at in
            body.draw(with: NSRect(x: at.x, y: at.y, width: size.width, height: size.height),
                      options: maxLines > 0 ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin])
        })
    }

    /// R149.6: a document symbol and the name, cut in the middle so the ending shows.
    private static func fileRow(_ file: String, width: CGFloat, scale: CGFloat) -> (size: CGSize, draw: (NSPoint) -> Void) {
        let size = OverlayRules.Metrics.textSize
        let textFont = font(size, .regular, scale: scale)
        let attributes: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: NSColor.white]
        let symbol = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil)?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: size * scale, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        let icon = symbol?.size ?? .zero
        let gap = 10 * scale
        let room = width - icon.width - gap
        let shown = OverlayRules.cutMiddle(file) { ($0 as NSString).size(withAttributes: attributes).width <= room }
        let name = NSAttributedString(string: shown, attributes: attributes)
        let nameW = min(max(0, room), ceil(name.size().width) + 2)
        let height = max(ceil(textFont.boundingRectForFont.height), icon.height)
        return (CGSize(width: icon.width + gap + nameW, height: height), { at in
            symbol?.draw(in: NSRect(x: at.x, y: at.y + (height - icon.height) / 2, width: icon.width, height: icon.height))
            name.draw(with: NSRect(x: at.x + icon.width + gap, y: at.y, width: nameW, height: height), options: [.usesLineFragmentOrigin])
        })
    }

    /// Where the see-through rows keep clear of the box's sides, in Core Image space: the picture's margin where the box
    /// meets the picture's edge, a small one elsewhere.
    private static func streamInsets(_ box: CGRect, scale: CGFloat) -> (left: CGFloat, right: CGFloat, bottom: CGFloat) {
        let p = DirectorRules.programSize
        func inset(_ flush: Bool) -> CGFloat { (flush ? OverlayRules.Metrics.margin : 12) * scale }
        return (inset(box.minX <= 1), inset(box.maxX >= p.width - 1), inset(box.maxY >= p.height - 1))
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

    /// One message of the panel: a round avatar, the name, then the words (all of them), the file or the picture, over the
    /// panel's full width. One that continues the same person's has no avatar or name.
    private static func drawMessage(_ message: OverlayMessage, continues: Bool, width: CGFloat, boxHeight: CGFloat, room: CGFloat,
                                    scale: CGFloat) -> CIImage {
        let m = ChatPanelRules.Metrics.self
        let avatar = m.avatarSize * scale, textX = avatar + m.avatarGap * scale
        let inner = max(1, width - textX)
        let nameFont = font(OverlayRules.Metrics.nameSize, .semibold, scale: scale)
        let name = NSAttributedString(string: message.sender, attributes: [.font: nameFont, .foregroundColor: NSColor.white.withAlphaComponent(0.65),
                                                                          .paragraphStyle: truncating])
        let nameH = continues ? 0 : ceil(nameFont.boundingRectForFont.height)
        // A picture never taller than what the list has under the name.
        let body = content(message, width: inner, maxLines: 0, boxHeight: boxHeight, maxPictureHeight: room - nameH - 8 * scale,
                           seeThrough: false, scale: scale)
        let bodyH = body.size.height
        let total = continues ? bodyH : max(avatar, nameH + bodyH)
        return bitmap(width: width, height: total) { _ in
            if !continues {
                drawAvatar(message.sender, in: NSRect(x: 0, y: total - avatar, width: avatar, height: avatar), fontSize: 22, scale: scale)
                name.draw(with: NSRect(x: textX, y: total - nameH, width: inner, height: nameH),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            body.draw(NSPoint(x: textX, y: total - nameH - bodyH))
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
