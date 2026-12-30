//
//  RoomPanelArt.swift
//  Greenroom Rooms
//
//  The list of who is here, the chat and the put-up question as a part of a recording carries them: a white card that the part's shape clips,
//  drawn once into a CGImage when the lines, the question or the size change. CoreText and CoreGraphics only, no
//  shared state, so any thread may call it. Sizes are in picture pixels (a picture 1920 wide).
//

import CoreGraphics
import CoreText
import Foundation

struct RoomPanelLine: Equatable {
    var id: String; var name: String; var text: String; var tint: RoomTint
    /// The round picture before the name: on the audience screen\u{2019}s card alone, never a recording\u{2019}s.
    var circle: RoomPanelCircle? = nil
    /// Said by the host: a green bubble on the audience screen.
    var mine = false
    /// When it was said.
    var at: Date? = nil
    /// What it answers ("Maya: Can you see them?"), already only what may be shown; and that person\u{2019}s colour.
    var quote: String? = nil
    var quoteTint: RoomTint = .oat
}
/// A person\u{2019}s circle: their picture, else these letters on their colour.
struct RoomPanelCircle: Equatable {
    var initials: String
    var picture: CGImage? = nil
    static func == (a: Self, b: Self) -> Bool { a.initials == b.initials && a.picture === b.picture }
}
struct RoomPanelQuestion: Equatable { var name: String; var text: String }

/// The proportions of a chat bubble, in the app\u{2019}s points at its `body` size: the app\u{2019}s chat (`Chat/`) draws
/// with them as they are, the audience screen\u{2019}s scaled to its words.
enum RoomBubble {
    static let body: CGFloat = 15.5
    static let corner: CGFloat = 18, across: CGFloat = 15, down: CGFloat = 10
    /// Round a quote and the words under it.
    static let quoteOut: CGFloat = 8
    static let quoteCorner: CGFloat = 10, quoteBar: CGFloat = 3
    static let quoteLeading: CGFloat = 12, quoteTrailing: CGFloat = 8, quoteDown: CGFloat = 6
    /// A bubble with a quote is no narrower.
    static let narrowest: CGFloat = 160
    static let face: CGFloat = 32, beside: CGFloat = 8
    /// One person\u{2019}s bubbles, and one person and the next.
    static let within: CGFloat = 4, between: CGFloat = 16
    static let emoji: CGFloat = 34
    /// Of the width there is (the audience screen).
    static let widest: CGFloat = 0.85
}

enum RoomPanelArt {
    /// The smallest words drawn, in picture pixels.
    static let smallest: CGFloat = 28
    private static let biggestChat: CGFloat = 36, biggestQuestion: CGFloat = 96
    private static let lineRatio: CGFloat = 1.3

    /// The newest message at the foot, whole messages only: the oldest that does not fit is left out. A newest
    /// message too long for the card on its own is cut with an ellipsis. Nil with nothing to show.
    static func chat(_ lines: [RoomPanelLine], size: CGSize) -> CGImage? {
        guard let card = Card(size) else { return nil }
        let rows = chatRows(lines, card)
        for row in rows { row.draw(card, card.inner.minY + row.foot) }
        return rows.isEmpty ? nil : card.image
    }

    /// The audience screen\u{2019}s messages as pieces, one a message, where they move (`RoomChatFlow`): bubbles as the
    /// app\u{2019}s chat has them. The recording\u{2019}s card above is another drawing.
    struct ChatPieces {
        var items: [RoomChatFlow.Item] = []
        /// By id; a person\u{2019}s circle by its own (`Item.face`). Each is the area\u{2019}s width.
        var images: [String: CGImage] = [:]
        /// Where they rest, in the card\u{2019}s pixels from its lower left.
        var area = CGRect.zero
    }

    /// An own layout\u{2019}s card.
    static func chatPieces(_ lines: [RoomPanelLine], size: CGSize) -> ChatPieces? {
        guard let card = Card(size) else { return nil }
        let text = min(max((card.width * 0.035).rounded(), smallest), biggestChat)
        var out = bubbles(lines, area: card.inner.size, text: text, name: text,
                          quote: max((text * 0.85).rounded(), 24), most: .max)
        out?.area = card.inner
        return out
    }

    /// `area`: where they rest; `text`, `name`, `quote`: sizes in its pixels; `most`: a message\u{2019}s lines. With `grow`
    /// the words are up to that much larger where all of them still fit and no more of them are cut.
    static func bubbles(_ lines: [RoomPanelLine], area: CGSize, text: CGFloat, name: CGFloat, quote: CGFloat,
                        most: Int, grow: CGFloat = 1) -> ChatPieces? {
        let said = lines.filter { !tidy($0.text).isEmpty }
        let area = CGSize(width: area.width.rounded(.down), height: area.height.rounded(.down))
        guard !said.isEmpty, area.width >= 40, area.height >= 30, area.width <= 4096, area.height <= 4096 else { return nil }
        func set(_ size: CGFloat) -> (pieces: ChatPieces, cut: Int) {
            bubbleRows(said, area: area, text: size, name: name, quote: quote, most: most)
        }
        var made = set(text)
        var size = (text * grow).rounded()
        while size > text {
            let big = set(size)
            if big.pieces.items.count == made.pieces.items.count && made.pieces.items.count == said.count && big.cut <= made.cut {
                made = big
                break
            }
            size -= 2
        }
        return made.pieces.items.isEmpty ? nil : made.pieces
    }

    private static func bubbleRows(_ said: [RoomPanelLine], area: CGSize, text: CGFloat, name: CGFloat, quote: CGFloat,
                                   most: Int) -> (pieces: ChatPieces, cut: Int) {
        var out = ChatPieces()
        out.area = CGRect(origin: .zero, size: area)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return (out, 0) }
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
        let widest = tight ? area.width - gutter : min((area.width * RoomBubble.widest).rounded(.down), area.width - gutter)
        let named = area.width >= 5 * text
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
        var foot: CGFloat = 0, gap: CGFloat = 0, cuts = 0
        var circled: Set<String> = []
        for (index, message) in said.enumerated().reversed() {
            // `gap` is the newer one\u{2019}s, between the two.
            let free = area.height - foot - gap
            var goesOn = index > 0 && runs[index - 1] == runs[index]
            var bubble = Bubble(message, width: widest, text: text, quote: quote, most: most, free: free, k: k,
                                padX: padX, padY: padY)
            // The oldest in view says who it is, whoever came before it.
            if goesOn, free - (bubble?.height ?? 0) - scaled(RoomBubble.within) < lineHeight + 2 * padY { goesOn = false }
            var label = named && !goesOn ? RoomChatRules.firstName(tidy(message.name).replacingOccurrences(of: "\n", with: " ")) : ""
            var labelHeight = label.isEmpty ? 0 : ceil(name * lineRatio) + scaled(RoomBubble.within)
            if !label.isEmpty {
                bubble = Bubble(message, width: widest, text: text, quote: quote, most: most, free: free - labelHeight, k: k,
                                padX: padX, padY: padY)
                // The newest alone keeps its words where there is no room for the name over them.
                if bubble == nil, out.items.isEmpty {
                    (label, labelHeight) = ("", 0)
                    bubble = Bubble(message, width: widest, text: text, quote: quote, most: most, free: free, k: k,
                                    padX: padX, padY: padY)
                }
            }
            // Older ones are left out whole. Only the newest, alone, is cut for want of room.
            guard var made = bubble, !made.short || out.items.isEmpty else { break }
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
            gap = scaled(goesOn ? RoomBubble.within : RoomBubble.between)
            out.items.insert(.init(id: message.id, height: height, gap: gap, face: face), at: 0)
            if made.cut { cuts += 1 }
            if made.short { break }
        }
        return (out, cuts)
    }

    /// One message\u{2019}s bubble: the quote and the words, or emoji alone without one.
    private struct Bubble {
        private(set) var height: CGFloat = 0
        /// Words were left out, and `short`: for want of room, not by the limit of lines.
        private(set) var cut = false, short = false
        var x: CGFloat = 0
        private var width: CGFloat = 0
        private var lines: [CTLine] = []
        private var block: Quote?
        private let lineHeight: CGFloat, padX: CGFloat, padY: CGFloat, corner: CGFloat, out: CGFloat
        private let rightward: Bool, bare: Bool, mine: Bool

        /// Nil where not one line fits in `free`.
        init?(_ message: RoomPanelLine, width widest: CGFloat, text: CGFloat, quote: CGFloat, most: Int, free: CGFloat,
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
            let fixed = (block.map { out + $0.height } ?? 0) + 2 * self.padY
            let fit = Int(max((free - fixed) / lineHeight, 0).rounded(.down))
            guard fit > 0, widest > 2 * self.padX else { return nil }
            let colour = mine ? RoomPanelArt.white : RoomPanelArt.ink
            let room = widest - 2 * self.padX
            var set = RoomPanelArt.wrap(words, size: size, weight: 450, colour: colour, width: room, most: min(fit, most),
                                        rightward: rightward)
            guard !set.lines.isEmpty else { return nil }
            if set.cut {
                cut = true
                short = fit < most
                set.lines[set.lines.count - 1] = RoomPanelArt.shortened(set.lines.last!, words: words, size: size, weight: 450,
                                                                       colour: colour, width: room, rightward: rightward)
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

    private static func wide(_ line: CTLine) -> CGFloat {
        ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
    }

    private struct ChatRow {
        /// Above the card\u{2019}s inner foot.
        var foot: CGFloat
        var height: CGFloat
        var draw: (Card, _ foot: CGFloat) -> Void
    }

    /// Newest first.
    private static func chatRows(_ lines: [RoomPanelLine], _ card: Card) -> [ChatRow] {
        let text = min(max((card.width * 0.035).rounded(), smallest), biggestChat)
        let lineHeight = ceil(text * lineRatio), gap = (text * 0.6).rounded()
        let said = lines.filter { !tidy($0.text).isEmpty }
        var foot: CGFloat = 0
        var out: [ChatRow] = []
        for message in said.reversed() {
            let words = tidy(message.text)
            let name = tidy(message.name).replacingOccurrences(of: "\n", with: " ")
            let rightward = isRightToLeft(words)
            let between = out.isEmpty ? 0 : gap
            let free = card.inner.height - foot - between
            var block = QuoteBlock(message, card: card, size: text)
            let nameHeight = name.isEmpty ? 0 : lineHeight
            // The newest alone keeps its words over its quote where there is no room for both.
            if out.isEmpty, free - nameHeight - (block?.height ?? 0) < lineHeight { block = nil }
            let quoted = block
            let most = max(Int((free - nameHeight - (quoted?.height ?? 0)) / lineHeight), 0)
            var set = wrap(words, size: text, weight: 450, colour: ink, width: card.inner.width, most: most, rightward: rightward)
            if set.cut {
                // Older ones are left out whole. Only the newest, alone, is cut.
                guard out.isEmpty, most > 0 else { break }
                set.lines[set.lines.count - 1] = shortened(set.lines.last!, words: words, size: text, weight: 450,
                                                           colour: ink, width: card.inner.width, rightward: rightward)
            }
            let height = nameHeight + (quoted?.height ?? 0) + CGFloat(set.lines.count) * lineHeight
            foot += between
            // The circle takes the line\u{2019}s own height, on the side the line runs from.
            let taken = message.circle == nil ? 0 : lineHeight + (text * 0.35).rounded()
            let label = name.isEmpty ? nil : one(name, size: text, weight: 700, colour: dark(message.tint),
                                                 width: card.inner.width - taken, rightward: rightward)
            let body = set.lines
            out.append(ChatRow(foot: foot, height: height) { card, at in
                var top = at + height
                if let label {
                    if let circle = message.circle {
                        card.draw(circle, fill: light(message.tint), at: CGRect(x: rightward ? card.inner.maxX - lineHeight : card.inner.minX,
                                                                                y: top - lineHeight, width: lineHeight, height: lineHeight))
                    }
                    let from: CGFloat? = message.circle == nil ? nil : rightward
                        ? card.inner.width - taken - CGFloat(CTLineGetTypographicBounds(label, nil, nil, nil)) : taken
                    card.draw(label, top: top, lineHeight: lineHeight, rightward: rightward, from: from)
                    top -= lineHeight
                }
                if let quoted {
                    quoted.draw(card, top: top)
                    top -= quoted.height
                }
                for line in body {
                    card.draw(line, top: top, lineHeight: lineHeight, rightward: rightward)
                    top -= lineHeight
                }
            })
            foot += height
            if set.cut { break }
        }
        return out
    }

    /// The count, then a row each in the order given: the name, their role, and "Talking" or "Muted". As many whole
    /// rows as fit; the rest are counted in the last one. Nil with nobody.
    static func list(_ people: [RoomPanelPerson], size: CGSize) -> CGImage? {
        guard !people.isEmpty, let card = Card(size) else { return nil }
        let text = min(max((card.width * 0.035).rounded(), smallest), biggestChat)
        let lineHeight = ceil(text * lineRatio), rowHeight = lineHeight + (text * 0.35).rounded()
        let width = card.inner.width
        var top = card.inner.maxY
        let count = one(RoomPanelPerson.count(people.count), size: text, weight: 700, colour: faint, width: width, rightward: false)
        card.draw(count, top: top, lineHeight: lineHeight, rightward: false)
        top -= rowHeight
        let rows = max(Int((top - card.inner.minY + rowHeight - lineHeight) / rowHeight), 0)
        let named = people.count <= rows ? people.count : max(rows - 1, 0)
        func wide(_ line: CTLine) -> CGFloat { ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))) }
        let gap = (text * 0.5).rounded()
        for person in people.prefix(named) {
            let name = tidy(person.name).replacingOccurrences(of: "\n", with: " ")
            var right = width
            let state = person.talking ? "Talking" : person.hasSound && person.muted ? "Muted" : nil
            if let state {
                let mark = one(state, size: smallest, weight: person.talking ? 700 : 500,
                               colour: person.talking ? talkingGreen : faint, width: width, rightward: false)
                right -= wide(mark)
                card.draw(mark, top: top, lineHeight: lineHeight, rightward: false, from: right)
                right -= gap
            }
            let role = person.role.map { one($0, size: smallest, weight: 500, colour: faint, width: width, rightward: false) }
            // The name comes first: a role that would leave no room for it is left out.
            let taken = role.map { wide($0) + gap } ?? 0
            let whole = one(name, size: text, weight: person.talking ? 700 : 450, colour: ink, width: width, rightward: false)
            let withRole = right - taken >= min(wide(whole), width * 0.4)
            let label = one(name, size: text, weight: person.talking ? 700 : 450, colour: ink,
                            width: withRole ? right - taken : right, rightward: false)
            card.draw(label, top: top, lineHeight: lineHeight, rightward: false, from: 0)
            if let role, withRole {
                card.draw(role, top: top, lineHeight: lineHeight, rightward: false, from: wide(label) + gap)
            }
            top -= rowHeight
        }
        if named < people.count, rows > 0 {
            let more = one("+\(people.count - named) more", size: text, weight: 600, colour: faint, width: width, rightward: false)
            card.draw(more, top: top, lineHeight: lineHeight, rightward: false)
        }
        return card.image
    }

    /// Who asks, small, and the question as large as fits. Nil with no words.
    static func question(_ question: RoomPanelQuestion, size: CGSize) -> CGImage? {
        let words = tidy(question.text)
        guard !words.isEmpty, let card = Card(size) else { return nil }
        let name = tidy(question.name).replacingOccurrences(of: "\n", with: " ")
        let rightward = isRightToLeft(words)
        let nameHeight = name.isEmpty ? 0 : ceil(smallest * lineRatio)
        let gap: CGFloat = name.isEmpty ? 0 : 12
        let space = card.inner.height - nameHeight - gap

        func set(_ s: CGFloat) -> Wrapped {
            wrap(words, size: s, weight: 600, colour: ink, width: card.inner.width,
                 most: max(Int(space / ceil(s * lineRatio)), 0), rightward: rightward)
        }
        // The largest size at which all of it fits without a word broken in two; found by halving.
        var low = smallest, high = biggestQuestion
        var best: (size: CGFloat, set: Wrapped)?
        while low <= high {
            let middle = ((low + high) / 2).rounded(.down)
            let tried = set(middle)
            if !tried.cut && !tried.broke { best = (middle, tried); low = middle + 1 } else { high = middle - 1 }
        }
        var chosen = best ?? (smallest, set(smallest))
        if chosen.set.lines.isEmpty { return nil }
        if chosen.set.cut {
            chosen.set.lines[chosen.set.lines.count - 1] = shortened(chosen.set.lines.last!, words: words, size: chosen.size, weight: 600,
                                                                     colour: ink, width: card.inner.width, rightward: rightward)
        }
        let lineHeight = ceil(chosen.size * lineRatio)
        let height = nameHeight + gap + CGFloat(chosen.set.lines.count) * lineHeight
        var top = card.inner.midY + (height / 2).rounded()
        if !name.isEmpty {
            let label = one(name, size: smallest, weight: 500, colour: faint, width: card.inner.width, rightward: rightward)
            card.draw(label, top: top, lineHeight: nameHeight, rightward: rightward)
            top -= nameHeight + gap
        }
        for line in chosen.set.lines {
            card.draw(line, top: top, lineHeight: lineHeight, rightward: rightward)
            top -= lineHeight
        }
        return card.image
    }

    /// The quoted message over a reply\u{2019}s words: a sand block, a bar in that person\u{2019}s colour, the name
    /// and up to two lines. Whole or not at all.
    private struct QuoteBlock {
        let height: CGFloat
        private let lines: [(line: CTLine, rightward: Bool)]
        private let lineHeight: CGFloat, pad: CGFloat, bar: CGColor

        init?(_ message: RoomPanelLine, card: Card, size: CGFloat) {
            guard let quote = message.quote else { return nil }
            let quoted = RoomChatQuoted(quote)
            let small = max((size * 0.85).rounded(), 24)
            pad = (small * 0.35).rounded()
            lineHeight = ceil(small * lineRatio)
            bar = dark(message.quoteTint)
            let width = card.inner.width - 3 * pad - 6
            let words = tidy(quoted.words)
            let rightward = isRightToLeft(words)
            var set = wrap(words, size: small, weight: 450, colour: ink, width: width, most: 2, rightward: rightward)
            guard !set.lines.isEmpty else { return nil }
            if set.cut {
                set.lines[set.lines.count - 1] = shortened(set.lines.last!, words: words, size: small, weight: 450,
                                                           colour: ink, width: width, rightward: rightward)
            }
            var made = set.lines.map { ($0, rightward) }
            if let name = quoted.name {
                made.insert((one(name, size: small, weight: 700, colour: ink, width: width, rightward: false), false), at: 0)
            }
            lines = made
            height = CGFloat(made.count) * lineHeight + 3 * pad
        }

        func draw(_ card: Card, top: CGFloat) {
            let block = CGRect(x: card.inner.minX, y: top - height + pad, width: card.inner.width, height: height - pad)
            card.context.saveGState()
            card.context.addPath(CGPath(roundedRect: block, cornerWidth: 10, cornerHeight: 10, transform: nil))
            card.context.clip()
            card.context.setFillColor(hex(0xF5F2EC))
            card.context.fill(block)
            card.context.setFillColor(bar)
            card.context.fill(CGRect(x: block.minX, y: block.minY, width: 6, height: block.height))
            card.context.restoreGState()
            var y = top - pad
            for (line, rightward) in lines {
                card.draw(line, top: y, lineHeight: lineHeight, rightward: rightward, from: rightward ? nil : 6 + pad)
                y -= lineHeight
            }
        }
    }

    // MARK: The card

    private struct Card {
        let context: CGContext
        let width: CGFloat
        /// Where words may go: clear of a rounded part's corners.
        let inner: CGRect

        /// Nil for a size too small to hold a line of words, or no size at all.
        init?(_ size: CGSize) {
            guard size.width.isFinite, size.height.isFinite else { return nil }
            let w = min(size.width.rounded(), 4096), h = min(size.height.rounded(), 4096)
            guard w >= 160, h >= 90, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            cg.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context = cg
            width = w
            let pad = min(max((min(w, h) * 0.07).rounded(), 16), 40)
            inner = CGRect(x: pad, y: pad, width: w - 2 * pad, height: h - 2 * pad)
        }

        /// A piece of a card: no ground of its own.
        init(_ context: CGContext, width: CGFloat, inner: CGRect) {
            self.context = context
            self.width = width
            self.inner = inner
        }

        var image: CGImage? { context.makeImage() }

        func draw(_ circle: RoomPanelCircle, fill: CGColor, at rect: CGRect) {
            context.saveGState()
            defer { context.restoreGState() }
            context.addEllipse(in: rect)
            context.clip()
            if let picture = circle.picture {
                context.interpolationQuality = .high
                context.draw(picture, in: rect)
                return
            }
            context.setFillColor(fill)
            context.fill(rect)
            let letters = RoomPanelArt.one(circle.initials, size: (rect.height * 0.4).rounded(), weight: 700,
                                           colour: RoomPanelArt.ink, width: rect.width, rightward: false)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let wide = CGFloat(CTLineGetTypographicBounds(letters, &ascent, &descent, nil))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: rect.midX - wide / 2, y: rect.midY - (ascent - descent) / 2)
            CTLineDraw(letters, context)
        }

        /// `from`: points from the words' left edge, in place of the side the line runs from.
        func draw(_ line: CTLine, top: CGFloat, lineHeight: CGFloat, rightward: Bool, from: CGFloat? = nil) {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let wide = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
                - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            // A right-to-left line's trailing space is at its left.
            let lead = rightward ? CGFloat(CTLineGetTrailingWhitespaceWidth(line)) : 0
            let x = from.map { inner.minX + $0 } ?? (rightward ? inner.maxX - wide - lead : inner.minX)
            // The line's ink in the middle of its slot, whichever font the letters came from.
            let baseline = top - ((lineHeight - ascent - descent) / 2) - ascent
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: baseline.rounded())
            CTLineDraw(line, context)
        }
    }

    // MARK: Words

    private struct Wrapped {
        var lines: [CTLine] = []
        /// Words were left over.
        var cut = false
        /// A word was broken across two lines.
        var broke = false
    }

    private static func attributed(_ text: String, size: CGFloat, weight: CGFloat, colour: CGColor, rightward: Bool) -> NSAttributedString {
        var direction: CTWritingDirection = rightward ? .rightToLeft : .leftToRight
        let style = withUnsafeBytes(of: &direction) { bytes -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size,
                                                  value: bytes.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): PictureKit.roomFont(size, weight: weight) as CTFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ])
    }

    /// At most `most` lines, broken between words, and inside a word (a long link) only where one is wider than a line.
    private static func wrap(_ text: String, size: CGFloat, weight: CGFloat, colour: CGColor, width: CGFloat, most: Int,
                             rightward: Bool) -> Wrapped {
        let string = attributed(text, size: size, weight: weight, colour: colour, rightward: rightward)
        let setter = CTTypesetterCreateWithAttributedString(string)
        let units = text as NSString
        var out = Wrapped()
        var start = 0
        while start < units.length {
            guard out.lines.count < most else { out.cut = true; break }
            let count = max(CTTypesetterSuggestLineBreak(setter, start, Double(width)), 1)
            out.lines.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
            start += count
            if start < units.length, !isSpace(units.character(at: start - 1)), !isSpace(units.character(at: start)) { out.broke = true }
        }
        return out
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x0A || unit == 0x09 || unit == 0x2D
    }

    /// One line, cut with an ellipsis where it is too wide.
    private static func one(_ text: String, size: CGFloat, weight: CGFloat, colour: CGColor, width: CGFloat, rightward: Bool) -> CTLine {
        let line = CTLineCreateWithAttributedString(attributed(text, size: size, weight: weight, colour: colour, rightward: rightward))
        let dots = CTLineCreateWithAttributedString(attributed("\u{2026}", size: size, weight: weight, colour: colour, rightward: rightward))
        return CTLineCreateTruncatedLine(line, Double(width), .end, dots) ?? line
    }

    /// The last line that fits, saying there is more.
    private static func shortened(_ line: CTLine, words: String, size: CGFloat, weight: CGFloat, colour: CGColor, width: CGFloat,
                                  rightward: Bool) -> CTLine {
        let range = CTLineGetStringRange(line)
        var kept = (words as NSString).substring(with: NSRange(location: range.location, length: range.length))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            let made = CTLineCreateWithAttributedString(attributed(kept + "\u{2026}", size: size, weight: weight, colour: colour,
                                                                   rightward: rightward))
            if kept.isEmpty || CGFloat(CTLineGetTypographicBounds(made, nil, nil, nil)) <= width { return made }
            kept.removeLast()   // a whole character, so an emoji is never halved
        }
    }

    /// No space at the ends and no run of empty lines; far more than any card could hold is not looked at.
    private static func tidy(_ text: String) -> String {
        var out = String(text.prefix(4000)).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        while out.contains("\n\n") { out = out.replacingOccurrences(of: "\n\n", with: "\n") }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The way its first letter runs (Hebrew, Arabic and their neighbours run leftward).
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            let v = scalar.value
            return (0x0590...0x08FF).contains(v) || (0xFB1D...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v)
                || (0x10800...0x10FFF).contains(v) || (0x1E800...0x1EFFF).contains(v)
        }
        return false
    }

    // MARK: Colours (the rooms' tokens; `Brand` is SwiftUI's)

    private static func hex(_ value: Int) -> CGColor {
        CGColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static let ink = hex(0x0E2416)     // --ink
    private static let faint = hex(0x5A6A5E)   // --muted
    private static let talkingGreen = hex(0x2F6118)   // --live-text
    private static let act = hex(0x00401C), white = hex(0xFFFFFF)

    /// The audience screen\u{2019}s chat card: the sand, or a shade darker on a sand page so that it is seen.
    static func chatGround(onSand: Bool) -> CGColor { hex(onSand ? 0xE9E5D9 : 0xF5F2EC) }

    /// Each person\u{2019}s colour itself, as `Brand` has it, for their circle.
    static func light(_ tint: RoomTint) -> CGColor {
        switch tint {
        case .sage: return hex(0xCFDAAE)
        case .honey: return hex(0xEBC183)
        case .terracotta: return hex(0xE9A98B)
        case .oat: return hex(0xDCC9A7)
        case .wheat: return hex(0xF1DBAB)
        }
    }

    /// Each person's tint, dark enough to read as words on white.
    static func dark(_ tint: RoomTint) -> CGColor {
        switch tint {
        case .sage: return hex(0x2F6118)        // --live-text
        case .honey: return hex(0x8A5300)
        case .terracotta: return hex(0x9C3D1B)
        case .oat: return hex(0x6B5430)
        case .wheat: return hex(0x76600C)
        }
    }
}
