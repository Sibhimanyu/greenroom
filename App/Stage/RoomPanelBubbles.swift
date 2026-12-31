//
//  RoomPanelBubbles.swift
//  Greenroom Rooms
//
//  The audience screen\u{2019}s chat (`RoomPanelArt`): each message a piece of its own, a bubble or a picture, whole.
//  CoreText and CoreGraphics only, no shared state.
//

import CoreGraphics
import CoreText
import Foundation

extension RoomPanelArt {
    /// The audience screen\u{2019}s messages as pieces, one a message, where they move (`RoomChatFlow`): bubbles as the
    /// app\u{2019}s chat has them. The recording\u{2019}s card above is another drawing.
    struct ChatPieces {
        var items: [RoomChatFlow.Item] = []
        /// By id; a person\u{2019}s circle by its own (`Item.face`). Each is the area\u{2019}s width.
        var images: [String: CGImage] = [:]
        /// Where they rest, in the card\u{2019}s pixels from its lower left.
        var area = CGRect.zero
    }

    /// Of the card\u{2019}s height, at most, for one picture.
    static var pictureShare: CGFloat { 0.45 }

    /// An own layout\u{2019}s card.
    static func chatPieces(_ lines: [RoomPanelLine], size: CGSize) -> ChatPieces? {
        guard let card = Card(size) else { return nil }
        let text = min(max((card.width * 0.035).rounded(), chatFloor), chatCeiling)
        var out = bubbles(lines, area: card.inner.size, text: text, name: text, quote: max((text * 0.85).rounded(), 20))
        out?.area = card.inner
        return out
    }

    /// `area`: where they rest; `text`, `name`, `quote`: sizes in its pixels. Messages are whole, the oldest leaving
    /// first. A newest one longer than the card has smaller words, down to `chatFloor`, and only then is cut. With
    /// `grow` the words are up to that much larger where all of them still fit.
    static func bubbles(_ lines: [RoomPanelLine], area: CGSize, text: CGFloat, name: CGFloat, quote: CGFloat,
                        grow: CGFloat = 1) -> ChatPieces? {
        let said = lines.filter { !tidy($0.text).isEmpty }
        let area = CGSize(width: area.width.rounded(.down), height: area.height.rounded(.down))
        guard !said.isEmpty, area.width >= 40, area.height >= 30, area.width <= 4096, area.height <= 4096 else { return nil }
        func set(_ size: CGFloat) -> (pieces: ChatPieces, cut: Bool) {
            bubbleRows(said, area: area, text: size, name: name, quote: min(quote, size))
        }
        var made = set(text)
        var size = text
        while (made.cut || made.pieces.items.isEmpty) && size > chatFloor {
            size = max(size - 2, chatFloor)
            made = set(size)
        }
        size = (text * grow).rounded()
        while size > text && !made.cut && made.pieces.items.count == said.count {
            let big = set(size)
            if !big.cut && big.pieces.items.count == said.count { return big.pieces }
            size -= 2
        }
        return made.pieces.items.isEmpty ? nil : made.pieces
    }

    /// `cut`: the newest, alone, did not fit whole.
    private static func bubbleRows(_ said: [RoomPanelLine], area: CGSize, text: CGFloat, name: CGFloat,
                                   quote: CGFloat) -> (pieces: ChatPieces, cut: Bool) {
        var out = ChatPieces()
        out.area = CGRect(origin: .zero, size: area)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return (out, false) }
        let k = text / RoomBubble.body
        func scaled(_ v: CGFloat) -> CGFloat { (v * k).rounded() }
        let lineHeight = ceil(text * lineRatio)
        // Very narrow: the bubble takes the width and less round its words, so they are not broken.
        let tight = area.width < 10 * text
        let padX = tight ? scaled(RoomBubble.across / 2) : scaled(RoomBubble.across)
        let padY = max(min(scaled(RoomBubble.down), ((area.height - lineHeight) / 2).rounded(.down)), 0)
        let side = min(scaled(RoomBubble.face), lineHeight + 2 * padY)
        // A narrow part: the circle goes first, then the name.
        let faces = said.contains { $0.circle != nil } && area.width - side - scaled(RoomBubble.beside) - 2 * padX >= 6 * text
        let gutter = faces ? side + scaled(RoomBubble.beside) : 0
        // A narrow card gives a bubble all there is beside the circle.
        let share = area.width >= 16 * text ? (area.width * RoomBubble.widest).rounded(.down) : area.width
        let widest = min(share, area.width - gutter)
        let named = area.width >= 5 * text
        let within = scaled(RoomBubble.within)
        // Whose run each is, over all of them, so the circle keeps its name when the oldest leaves.
        var runs: [String] = []
        for (index, line) in said.enumerated() {
            let goesOn = index > 0 && RoomChatFlow.continues(line.name, line.at, after: (said[index - 1].name, said[index - 1].at))
            runs.append(goesOn ? runs[index - 1] : line.id)
        }
        func piece(_ height: CGFloat) -> CGContext? {
            CGContext(data: nil, width: Int(area.width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        var foot: CGFloat = 0, gap: CGFloat = 0, cut = false
        var circled: Set<String> = []
        for (index, message) in said.enumerated().reversed() {
            // `gap` is the newer one\u{2019}s, between the two.
            let free = area.height - foot - gap
            var goesOn = index > 0 && runs[index - 1] == runs[index]
            func body(_ free: CGFloat) -> Body? {
                Body(message, width: widest, area: area.height, text: text, quote: quote, free: free, k: k, padX: padX,
                     padY: padY, newest: out.items.isEmpty)
            }
            var made = body(free)
            // The oldest in view says who it is, whoever came before it.
            if goesOn, free - (made?.height ?? 0) - within < lineHeight + 2 * padY { goesOn = false }
            var label = named && !goesOn ? RoomChatRules.firstName(tidy(message.name).replacingOccurrences(of: "\n", with: " ")) : ""
            var labelHeight = label.isEmpty ? 0 : ceil(name * lineRatio) + within
            if !label.isEmpty {
                made = body(free - labelHeight)
                // The newest alone keeps its words where there is no room for the name over them.
                if made == nil, out.items.isEmpty {
                    (label, labelHeight) = ("", 0)
                    made = body(free)
                }
            }
            // Older ones are left out whole. Only the newest, alone, is cut.
            guard var made, !made.cut || out.items.isEmpty else { break }
            made.x = gutter
            let height = labelHeight + made.height
            guard height <= free, let context = piece(height) else { break }
            let card = Card(context, width: area.width, inner: CGRect(x: 0, y: 0, width: area.width, height: height))
            if !label.isEmpty {
                card.draw(one(label, size: name, weight: 600, colour: ink, width: area.width - gutter, rightward: false),
                          top: height, lineHeight: ceil(name * lineRatio), rightward: false, from: gutter)
            }
            made.draw(card)
            out.images[message.id] = context.makeImage()
            var face: String?
            if faces, let circle = message.circle, !circled.contains(runs[index]), let context = piece(side) {
                circled.insert(runs[index])
                face = "face:" + runs[index]
                Card(context, width: area.width, inner: .zero)
                    .draw(circle, fill: light(message.tint), at: CGRect(x: 0, y: 0, width: side, height: side))
                out.images["face:" + runs[index]] = context.makeImage()
            }
            foot += gap + height
            gap = goesOn ? within : scaled(RoomBubble.between)
            out.items.insert(.init(id: message.id, height: height, gap: gap, face: face), at: 0)
            if made.cut { cut = true; break }
        }
        return (out, cut)
    }

    /// What a message is under its name: a bubble, or its picture with the words sent with it in a bubble under it.
    private struct Body {
        private var image: CGImage?
        private var shown = CGSize.zero
        private var corner: CGFloat = 0
        private var bubble: Bubble?
        private var under: CGFloat = 0
        var x: CGFloat = 0 { didSet { bubble?.x = x } }
        var height: CGFloat { under + shown.height }
        var cut: Bool { bubble?.cut ?? false }

        init?(_ message: RoomPanelLine, width: CGFloat, area: CGFloat, text: CGFloat, quote: CGFloat, free: CGFloat, k: CGFloat,
              padX: CGFloat, padY: CGFloat, newest: Bool) {
            func words(_ message: RoomPanelLine, _ free: CGFloat) -> Bubble? {
                Bubble(message, width: width, text: text, quote: quote, free: free, k: k, padX: padX, padY: padY)
            }
            if let picture = message.picture, picture.image.width > 0, picture.image.height > 0 {
                var said = message
                said.text = picture.words
                let caption = !RoomPanelArt.tidy(picture.words).isEmpty || said.quote != nil
                let within = (RoomBubble.within * k).rounded()
                let size = CGSize(width: picture.image.width, height: picture.image.height)
                var most = (area * RoomPanelArt.pictureShare).rounded(.down)
                // Only the newest is made smaller for want of room, so its words have a line under it.
                if newest { most = min(most, free - (caption ? within + ceil(text * RoomPanelArt.lineRatio) + 2 * padY : 0)) }
                let scale = min(width / size.width, most / size.height, 2)
                let fitted = CGSize(width: (size.width * scale).rounded(.down), height: (size.height * scale).rounded(.down))
                if fitted.width >= 8, fitted.height >= 8 {
                    let made = caption ? words(said, free - fitted.height - within) : nil
                    // An older one that does not fit leaves whole: never smaller, never back to words.
                    if !newest && (fitted.height > free || caption && made?.cut != false) { return nil }
                    if !caption || made != nil {
                        image = picture.image
                        shown = fitted
                        corner = (RoomBubble.corner * k).rounded()
                        bubble = made
                        under = made.map { $0.height + within } ?? 0
                        return
                    }
                }
                // No room for the picture: the words that stand for it.
            }
            guard let made = words(message, free) else { return nil }
            bubble = made
            under = made.height
        }

        func draw(_ card: Card) {
            bubble?.draw(card)
            guard let image else { return }
            let rect = CGRect(x: x, y: under, width: shown.width, height: shown.height)
            let radius = min(corner, rect.height / 2, rect.width / 2)
            card.context.saveGState()
            card.context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            card.context.clip()
            card.context.interpolationQuality = .high
            card.context.draw(image, in: rect)
            card.context.restoreGState()
        }
    }

    /// One message\u{2019}s bubble: the quote and the words, or emoji alone without one.
    private struct Bubble {
        private(set) var height: CGFloat = 0
        /// Words were left out, for want of room.
        private(set) var cut = false
        var x: CGFloat = 0
        private var width: CGFloat = 0
        private var lines: [CTLine] = []
        private var block: Quote?
        private let lineHeight: CGFloat, padX: CGFloat, padY: CGFloat, corner: CGFloat, out: CGFloat
        private let rightward: Bool, bare: Bool, mine: Bool

        /// Nil where not one line fits in `free`.
        init?(_ message: RoomPanelLine, width widest: CGFloat, text: CGFloat, quote: CGFloat, free: CGFloat,
              k: CGFloat, padX: CGFloat, padY: CGFloat) {
            let words = RoomPanelArt.tidy(message.text)
            let emoji = message.quote == nil && RoomChatRules.isEmojiOnly(words)
            let size = emoji ? (text * RoomBubble.emoji / RoomBubble.body).rounded() : text
            bare = emoji
            mine = message.mine && !emoji
            rightward = RoomPanelArt.isRightToLeft(words)
            lineHeight = ceil(size * RoomPanelArt.lineRatio)
            self.padX = emoji ? 0 : padX
            out = (RoomBubble.quoteOut * k).rounded()
            corner = (RoomBubble.corner * k).rounded()
            block = Quote(message, width: widest - 2 * out, size: quote, k: k)
            // The newest keeps its words over its quote where there is no room for both.
            if let has = block, free < has.height + 3 * out + lineHeight { block = nil }
            self.padY = emoji ? 0 : block == nil ? padY : out
            // Under a picture a reply may be its quote alone.
            let alone = words.isEmpty && block != nil
            let fixed = (block.map { out + $0.height } ?? 0) + (alone ? out : 2 * self.padY)
            let fit = Int(max((free - fixed) / lineHeight, 0).rounded(.down))
            guard fit > 0 || alone && free >= fixed, widest > 2 * self.padX else { return nil }
            let colour = mine ? RoomPanelArt.white : RoomPanelArt.ink
            let room = widest - 2 * self.padX
            var set = RoomPanelArt.wrap(words, size: size, weight: 450, colour: colour, width: room, most: fit,
                                        rightward: rightward)
            guard !set.lines.isEmpty || alone else { return nil }
            if set.cut {
                cut = true
                set.lines[set.lines.count - 1] = RoomPanelArt.shortened(set.lines.last!, words: words, size: size, weight: 450,
                                                                       colour: colour, width: room, rightward: rightward,
                                                                       wholeWords: true)
            }
            lines = set.lines
            block?.colour(mine: mine)
            let longest = lines.map { RoomPanelArt.wide($0) }.max() ?? 0
            var wanted = longest + 2 * self.padX
            if let block { wanted = max(wanted, block.wanted + 2 * out, (RoomBubble.narrowest * k).rounded()) }
            width = min(ceil(wanted), widest)
            height = fixed + CGFloat(lines.count) * lineHeight
        }

        func draw(_ card: Card) {
            let rect = CGRect(x: x, y: 0, width: width, height: height)
            if !bare {
                let radius = min(corner, height / 2, width / 2)
                card.context.setFillColor(mine ? RoomPanelArt.act : RoomPanelArt.white)
                card.context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                card.context.fillPath()
            }
            var top = height - padY
            if let block {
                let inside = CGRect(x: rect.minX + out, y: height - out - block.height, width: width - 2 * out, height: block.height)
                block.draw(card, in: inside)
                top = inside.minY - padY
            }
            for line in lines {
                card.draw(line, top: top, lineHeight: lineHeight, rightward: rightward,
                          from: rightward ? rect.maxX - padX - RoomPanelArt.wide(line) : rect.minX + padX)
                top -= lineHeight
            }
        }
    }

    /// The quoted message inside a bubble: a bar in that person\u{2019}s colour, the name and up to two lines.
    private struct Quote {
        private(set) var height: CGFloat = 0
        private(set) var wanted: CGFloat = 0
        private let name: String?, words: String, size: CGFloat, width: CGFloat, tint: RoomTint
        private let lineHeight: CGFloat, leading: CGFloat, down: CGFloat, corner: CGFloat, bar: CGFloat
        private var lines: [(line: CTLine, rightward: Bool)] = []
        private var mine = false

        init?(_ message: RoomPanelLine, width: CGFloat, size: CGFloat, k: CGFloat) {
            guard let quote = message.quote else { return nil }
            let quoted = RoomChatQuoted(quote)
            (name, words, tint) = (quoted.name, RoomPanelArt.tidy(quoted.words), message.quoteTint)
            self.size = size
            lineHeight = ceil(size * RoomPanelArt.lineRatio)
            leading = (RoomBubble.quoteLeading * k).rounded()
            down = (RoomBubble.quoteDown * k).rounded()
            corner = (RoomBubble.quoteCorner * k).rounded()
            bar = max((RoomBubble.quoteBar * k).rounded(), 2)
            self.width = width - leading - (RoomBubble.quoteTrailing * k).rounded()
            guard self.width >= size else { return nil }
            colour(mine: false)
            guard !lines.isEmpty else { return nil }
            height = CGFloat(lines.count) * lineHeight + 2 * down
            wanted = (lines.map { RoomPanelArt.wide($0.line) }.max() ?? 0) + leading + (RoomBubble.quoteTrailing * k).rounded()
        }

        mutating func colour(mine: Bool) {
            self.mine = mine
            let colour = mine ? RoomPanelArt.white : RoomPanelArt.ink
            let rightward = RoomPanelArt.isRightToLeft(words)
            var set = RoomPanelArt.wrap(words, size: size, weight: 450, colour: colour, width: width, most: 2, rightward: rightward)
            guard !set.lines.isEmpty else { lines = []; return }
            if set.cut {
                set.lines[set.lines.count - 1] = RoomPanelArt.shortened(set.lines.last!, words: words, size: size, weight: 450,
                                                                       colour: colour, width: width, rightward: rightward)
            }
            lines = set.lines.map { ($0, rightward) }
            if let name {
                lines.insert((RoomPanelArt.one(name, size: size, weight: 700, colour: colour, width: width, rightward: false), false),
                             at: 0)
            }
        }

        func draw(_ card: Card, in block: CGRect) {
            let radius = min(corner, block.height / 2)
            card.context.saveGState()
            card.context.addPath(CGPath(roundedRect: block, cornerWidth: radius, cornerHeight: radius, transform: nil))
            card.context.clip()
            card.context.setFillColor(mine ? RoomPanelArt.white.copy(alpha: 0.14)! : RoomPanelArt.hex(0xF5F2EC))
            card.context.fill(block)
            card.context.setFillColor(mine ? RoomPanelArt.light(tint) : RoomPanelArt.dark(tint))
            card.context.fill(CGRect(x: block.minX, y: block.minY, width: bar, height: block.height))
            card.context.restoreGState()
            var y = block.maxY - down
            for (line, rightward) in lines {
                card.draw(line, top: y, lineHeight: lineHeight, rightward: rightward,
                          from: rightward ? block.maxX - leading - RoomPanelArt.wide(line) : block.minX + leading)
                y -= lineHeight
            }
        }
    }
}
