//
//  RoomAudienceLayout.swift
//  Greenroom Rooms
//
//  Where things go on the audience screen's page, and how many words fit. No views, so the test
//  target compiles it as it is.
//

import AppKit

/// Where things are on the page, from its top left. The page has the display's own shape; its shorter side is
/// always 1080, so words are the same size on every display.
enum AudienceScreenLayout {
    static let unit: CGFloat = 1080
    static let margin: CGFloat = 40
    static let gap: CGFloat = 32
    /// The narrowest column that reads from the back of a room, and the lowest strip.
    static let side: CGFloat = (unit * 0.4).rounded()
    static let strip: CGFloat = (unit * 0.22).rounded()
    static let codeBeside = CGSize(width: 270, height: 320)
    static let codeUnder = CGSize(width: 600, height: 190)
    /// The code at the foot of a column, or at the end of a strip.
    static let codeFoot: CGFloat = 200
    static let codeEnd: CGFloat = 270

    static func page(for display: CGSize) -> CGSize {
        guard display.width > 0, display.height > 0 else { return CGSize(width: 1920, height: 1080) }
        let shape = display.width / display.height
        func even(_ x: CGFloat) -> CGFloat { (x / 2).rounded() * 2 }
        return shape >= 1 ? CGSize(width: even(unit * shape), height: unit) : CGSize(width: unit, height: even(unit / shape))
    }

    struct Places: Equatable {
        var screen: CGRect
        var questions: CGRect? = nil
        var chat: CGRect? = nil
        var code: CGRect? = nil
    }

    /// The largest place of this shape on the whole page, with no margin.
    static func whole(_ page: CGSize, aspect: CGFloat) -> CGRect { fit(CGRect(origin: .zero, size: page), aspect) }

    private static func fit(_ area: CGRect, _ aspect: CGFloat) -> CGRect {
        let width = min(area.width, area.height * aspect)
        let height = width / aspect
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    /// The shared screen, whole, then chat and questions in what it leaves: at its side, else under it, else it
    /// gives up just enough for the narrowest column. The code is in the same leftover, never over the share.
    /// `aspect` is the shared screen's width over its height.
    static func places(page: CGSize, questions: Bool, chat: Bool, code: Bool, aspect: CGFloat) -> Places {
        let area = CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin)
        var screen = fit(area, aspect)
        guard questions || chat else {
            guard code else { return Places(screen: screen) }
            // Alone with its code: on whichever side keeps the share larger, the two in the middle.
            let right = fit(CGRect(x: area.minX, y: area.minY, width: area.width - codeBeside.width - gap, height: area.height), aspect)
            let above = fit(CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - codeUnder.height - gap), aspect)
            if right.width >= above.width {
                let share = CGRect(x: (page.width - right.width - gap - codeBeside.width) / 2, y: right.minY,
                                   width: right.width, height: right.height)
                return Places(screen: share, code: CGRect(x: share.maxX + gap, y: share.maxY - codeBeside.height,
                                                          width: codeBeside.width, height: codeBeside.height))
            }
            let share = CGRect(x: above.minX, y: (page.height - above.height - gap - codeUnder.height) / 2,
                               width: above.width, height: above.height)
            return Places(screen: share, code: CGRect(x: (page.width - codeUnder.width) / 2, y: share.maxY + gap,
                                                      width: codeUnder.width, height: codeUnder.height))
        }
        var out: Places
        if area.width - screen.width - gap < side && area.height - screen.height - gap >= strip {
            screen.origin.y = area.minY
            var rest = CGRect(x: area.minX, y: screen.maxY + gap, width: area.width, height: area.maxY - screen.maxY - gap)
            out = Places(screen: screen)
            if code {
                let end = CGRect(x: rest.maxX - codeEnd, y: rest.minY, width: codeEnd, height: rest.height)
                out.code = end
                rest.size.width -= codeEnd + gap
            }
            if questions && chat {
                let half = (rest.width - gap) / 2
                out.questions = CGRect(x: rest.minX, y: rest.minY, width: half, height: rest.height)
                out.chat = CGRect(x: rest.minX + half + gap, y: rest.minY, width: half, height: rest.height)
            } else if questions { out.questions = rest } else { out.chat = rest }
            return out
        }
        if area.width - screen.width - gap < side {
            screen = fit(CGRect(x: area.minX, y: area.minY, width: area.width - side - gap, height: area.height), aspect)
        }
        screen.origin = CGPoint(x: area.minX, y: area.minY)
        // A share narrower than its room is centred in what the column leaves.
        let width = max(area.width - screen.width - gap, side)
        // Very wide: a column is never wider than the page is high; what is over is shared around the share.
        let most = (questions && chat ? 2 * unit + gap : unit)
        var rest = CGRect(x: area.maxX - min(width, most), y: area.minY, width: min(width, most), height: area.height)
        screen.origin.x = area.minX + max(0, rest.minX - gap - area.minX - screen.width) / 2
        screen.origin.y = area.minY
        out = Places(screen: screen)
        if code {
            if area.maxY - screen.maxY - gap >= codeUnder.height && screen.width >= codeUnder.width {
                out.code = CGRect(x: screen.midX - codeUnder.width / 2, y: screen.maxY + gap,
                                  width: codeUnder.width, height: codeUnder.height)
            } else {
                out.code = CGRect(x: rest.minX, y: rest.maxY - codeFoot, width: rest.width, height: codeFoot)
                rest.size.height -= codeFoot + gap
            }
        }
        // Beside a column the share is in the middle of the height, with its code under it when it has that.
        let below = out.code.map { $0.minX < rest.minX ? gap + $0.height : 0 } ?? 0
        let down = (area.height - screen.height - below) / 2
        out.screen.origin.y += down
        if below > 0 { out.code?.origin.y += down }
        if questions && chat {
            if rest.width >= side * 2 + gap {
                let half = (rest.width - gap) / 2
                out.questions = CGRect(x: rest.minX, y: rest.minY, width: half, height: rest.height)
                out.chat = CGRect(x: rest.minX + half + gap, y: rest.minY, width: half, height: rest.height)
            } else {
                let half = (rest.height - gap) / 2
                out.questions = CGRect(x: rest.minX, y: rest.minY, width: rest.width, height: half)
                out.chat = CGRect(x: rest.minX, y: rest.minY + half + gap, width: rest.width, height: half)
            }
        } else if questions { out.questions = rest } else { out.chat = rest }
        return out
    }

    static func tiles(_ count: Int, in page: CGSize) -> [CGRect] {
        grid(count, in: CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin))
    }

    /// A tile is never narrower than 4 by 3 nor wider than 16 by 9.
    static func tile(_ most: CGSize) -> CGSize {
        CGSize(width: max(min(most.width, most.height * 16 / 9), 0), height: max(min(most.height, most.width * 3 / 4), 0))
    }

    /// This many faces in `area`, as large as they can all be, the rows in the middle and a short last one centred.
    static func grid(_ count: Int, in area: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        func size(_ columns: Int) -> CGSize {
            let rows = CGFloat((count + columns - 1) / columns)
            return tile(CGSize(width: (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns),
                               height: (area.height - gap * (rows - 1)) / rows))
        }
        func covered(_ columns: Int) -> CGFloat { size(columns).width * size(columns).height }
        var columns = 1
        for more in 1...count where covered(more) > covered(columns) + 1 { columns = more }
        let cell = size(columns)
        let rows = (count + columns - 1) / columns
        let top = area.midY - (cell.height * CGFloat(rows) + gap * CGFloat(rows - 1)) / 2
        return (0..<count).map { index in
            let row = index / columns, inRow = min(columns, count - row * columns)
            let left = area.midX - (cell.width * CGFloat(inRow) + gap * CGFloat(inRow - 1)) / 2
            return CGRect(x: left + CGFloat(index % columns) * (cell.width + gap),
                          y: top + CGFloat(row) * (cell.height + gap), width: cell.width, height: cell.height)
        }
    }

    // MARK: Several things at once

    /// Where each chosen thing is.
    struct Arrangement: Equatable {
        /// The share, or the recording\u{2019}s picture.
        var screen: CGRect?
        var people: [CGRect] = []
        var questions: CGRect?
        var chat: CGRect?
        /// The small code.
        var code: CGRect?
        /// Alone, and so with a page of its own: chat, questions or the code.
        var page: RoomAudiencePart?
    }

    /// Faces in the column beside a share: up to three, or one when there are words under them.
    static func faces(_ parts: Set<RoomAudiencePart>) -> Int {
        parts.isDisjoint(with: [.chat, .questions]) ? 3 : 1
    }

    /// The lowest a panel of words may be and still hold a row.
    static let lowest: CGFloat = strip

    /// The one place that says where things go. A picture (the share, else the room\u{2019}s picture, else the recording,
    /// else the people) is the
    /// main part, and the rest go in one column beside it or, where the page is tall, under it. `people` is how many
    /// there are to show.
    static func arrange(page: CGSize, parts: Set<RoomAudiencePart>, people: Int, aspect: CGFloat) -> Arrangement {
        var out = Arrangement()
        let area = CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin)
        let questions = parts.contains(.questions), chat = parts.contains(.chat), code = parts.contains(.code)
        let words = questions || chat
        let faces = parts.contains(.people) ? people : 0

        if !parts.isDisjoint(with: [.room, .sharedScreen, .recording, .picture]) {
            // The recording or the room alone is the whole page.
            if !parts.isDisjoint(with: [.room, .recording]), !words, !code {
                out.screen = whole(page, aspect: aspect)
                return out
            }
            let few = min(faces, AudienceScreenLayout.faces(parts))
            let made = places(page: page, questions: questions || (few > 0 && !chat), chat: chat, code: code, aspect: aspect)
            out.screen = made.screen
            out.code = made.code
            guard few > 0 else {
                out.questions = made.questions
                out.chat = made.chat
                return out
            }
            // What the words would have had, faces take the start of.
            let rest = [made.questions, made.chat].compactMap { $0 }.reduce(CGRect.null) { $0.union($1) }
            let across = rest.width > rest.height * 1.5
            var left = rest
            if words {
                let one = across ? tile(CGSize(width: rest.width * 0.32, height: rest.height))
                                 : tile(CGSize(width: rest.width, height: rest.width * 9 / 16))
                let panels = CGFloat((questions ? 1 : 0) + (chat ? 1 : 0))
                let room = across ? rest.height : (rest.height - one.height - gap * panels) / panels
                // No room for a row beside the face: the face goes, not the words.
                if room >= lowest {
                    out.people = [CGRect(x: rest.minX + (across ? 0 : (rest.width - one.width) / 2), y: rest.minY,
                                         width: one.width, height: one.height)]
                    if across { left.origin.x += one.width + gap; left.size.width -= one.width + gap }
                    else { left.origin.y += one.height + gap; left.size.height -= one.height + gap }
                }
                if questions && chat {
                    let sideways = across || left.width >= side * 2 + gap
                    let half = sideways ? CGSize(width: (left.width - gap) / 2, height: left.height)
                                        : CGSize(width: left.width, height: (left.height - gap) / 2)
                    out.questions = CGRect(origin: left.origin, size: half)
                    out.chat = CGRect(x: sideways ? left.maxX - half.width : left.minX,
                                      y: sideways ? left.minY : left.maxY - half.height, width: half.width, height: half.height)
                } else if questions { out.questions = left } else { out.chat = left }
            } else {
                let n = CGFloat(few)
                let cell = across
                    ? tile(CGSize(width: (rest.width - gap * (n - 1)) / n, height: rest.height))
                    : tile(CGSize(width: rest.width, height: (rest.height - gap * (n - 1)) / n))
                let length = (across ? cell.width : cell.height) * n + gap * (n - 1)
                out.people = (0..<few).map { index in
                    let at = CGFloat(index) * ((across ? cell.width : cell.height) + gap)
                    return across
                        ? CGRect(x: rest.midX - length / 2 + at, y: rest.minY, width: cell.width, height: cell.height)
                        : CGRect(x: rest.midX - cell.width / 2, y: rest.midY - length / 2 + at,
                                 width: cell.width, height: cell.height)
                }
            }
            return out
        }

        if faces > 0 {
            guard words else {
                var grid = area
                if code {
                    grid.size.width -= codeBeside.width + gap
                    out.code = CGRect(x: grid.maxX + gap, y: area.maxY - codeBeside.height,
                                      width: codeBeside.width, height: codeBeside.height)
                }
                out.people = AudienceScreenLayout.grid(faces, in: grid)
                return out
            }
            // The words at the right or, where that leaves the faces smaller, under them.
            func arrangement(under: Bool) -> Arrangement {
                var made = Arrangement()
                var grid = area, column = area
                if under {
                    column.size.height = max((area.height * 0.36).rounded(), lowest)
                    column.origin.y = area.maxY - column.height
                    grid.size.height -= column.height + gap
                } else {
                    column.size.width = side
                    column.origin.x = area.maxX - side
                    grid.size.width -= side + gap
                }
                made.people = AudienceScreenLayout.grid(faces, in: grid)
                if code {
                    if under {
                        made.code = CGRect(x: column.maxX - codeEnd, y: column.minY, width: codeEnd, height: column.height)
                        column.size.width -= codeEnd + gap
                    } else {
                        made.code = CGRect(x: column.minX, y: column.maxY - codeFoot, width: column.width, height: codeFoot)
                        column.size.height -= codeFoot + gap
                    }
                }
                if questions && chat {
                    let half = under ? CGSize(width: (column.width - gap) / 2, height: column.height)
                                     : CGSize(width: column.width, height: (column.height - gap) / 2)
                    made.questions = CGRect(origin: column.origin, size: half)
                    made.chat = CGRect(x: column.maxX - half.width, y: column.maxY - half.height,
                                       width: half.width, height: half.height)
                } else if questions { made.questions = column } else { made.chat = column }
                return made
            }
            let beside = arrangement(under: false), under = arrangement(under: true)
            let size = { (a: Arrangement) in a.people.first.map { $0.width * $0.height } ?? 0 }
            return size(under) > size(beside) * 1.1 ? under : beside
        }

        // Words and the code alone.
        if parts.count == 1, let one = parts.first, [.chat, .questions, .code].contains(one) {
            out.page = one
            return out
        }
        guard words else {
            if code { out.page = .code }
            return out
        }
        var column = area
        if code {
            column.size.width -= codeBeside.width + gap
            out.code = CGRect(x: column.maxX + gap, y: area.maxY - codeBeside.height,
                              width: codeBeside.width, height: codeBeside.height)
        }
        if questions && chat {
            let sideways = page.width >= page.height
            let half = sideways ? CGSize(width: (column.width - gap) / 2, height: column.height)
                                : CGSize(width: column.width, height: (column.height - gap) / 2)
            out.questions = CGRect(origin: column.origin, size: half)
            out.chat = CGRect(x: column.maxX - half.width, y: column.maxY - half.height, width: half.width, height: half.height)
        } else if questions { out.questions = column } else { out.chat = column }
        return out
    }
}

/// The words on the audience screen, measured so that only what fits is put up.
struct AudienceText {
    /// The room for rows: the words' size, their width and the height there is.
    struct Box: Equatable {
        var size: CGFloat; var width: CGFloat; var height: CGFloat
        /// The name\u{2019}s size on a row.
        var name: CGFloat = 28
    }
    static let spacing: CGFloat = 20
    static let rowPadding: CGFloat = 18
    static let chatLines = 4
    static let questionLines = 3
    /// How much larger the words get when there are few of them.
    static let growth: CGFloat = 1.6

    /// The face at a size and weight.
    let face: (CGFloat, CGFloat) -> NSFont

    /// The full page: chat, or all questions.
    func full(_ page: CGSize) -> Box {
        Box(size: 44, width: page.width - 220 - 64, height: page.height - 160 - lineHeight(84, 560) - 32)
    }

    /// A panel beside or under the share. Its words are this size however large it is: more rows, not larger ones.
    func panel(_ rect: CGRect) -> Box {
        let chrome = Self.chrome(rect)
        return Box(size: 34, width: rect.width - chrome.padding * 2 - 64,
                   height: rect.height - chrome.padding * 2 - lineHeight(chrome.title, 600) - chrome.gap)
    }

    /// A low strip keeps its words the same size and spends less round them.
    static func chrome(_ rect: CGRect) -> (padding: CGFloat, title: CGFloat, gap: CGFloat) {
        rect.height < 420 ? (20, 34, 12) : (36, 44, 24)
    }

    /// A chat row has its name above the words, large enough to read, beside its dot.
    func chat(_ box: Box, full: Bool) -> Box {
        var out = box
        out.name = full ? 40 : 30
        return out
    }

    /// The lines one row may have here: `most`, or as many as leave one row room.
    func most(_ most: Int, in box: Box) -> Int {
        let rest = Self.rowPadding * 2 + 8 + lineHeight(box.name, 500)
        return min(most, max(1, Int((box.height - rest) / lineHeight(box.size))))
    }

    func lineHeight(_ size: CGFloat, _ weight: CGFloat = 540) -> CGFloat {
        let font = face(size, weight)
        return ceil(font.ascender - font.descender + font.leading)
    }

    func lines(_ text: String, _ box: Box) -> Int {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: box.width - 8, height: 10_000), options: [.usesLineFragmentOrigin],
            attributes: [.font: face(box.size, 540)])
        return max(1, Int((bounds.height / lineHeight(box.size)).rounded()))
    }

    /// The text, or as many whole words of it as fit in `lines` lines, and an ellipsis.
    func cut(_ text: String, in box: Box, lines most: Int) -> String {
        guard lines(text, box) > most else { return text }
        let words = text.split(whereSeparator: \.isWhitespace)
        var low = 0, high = words.count
        while low < high {
            let middle = (low + high + 1) / 2
            if lines(words.prefix(middle).joined(separator: " ") + "\u{2026}", box) <= most { low = middle }
            else { high = middle - 1 }
        }
        if low > 0 { return words.prefix(low).joined(separator: " ") + "\u{2026}" }
        // One word longer than all the lines: it is cut where it has to be.
        var rest = text
        while rest.count > 1 && lines(rest + "\u{2026}", box) > most { rest.removeLast(max(1, rest.count / 10)) }
        return rest + "\u{2026}"
    }

    /// What a reply answers, in its block over the words: two lines at most, the name\u{2019}s size.
    static let quoteLines = 2
    static let quotePadding: CGFloat = 8

    func quoteWords(_ words: String, _ box: Box) -> String {
        cut(words, in: Box(size: box.name, width: box.width - 36, height: box.height), lines: Self.quoteLines)
    }

    /// The block and the gap under it; 0 for a line that answers nothing.
    func quoteHeight(_ quote: String?, _ box: Box) -> CGFloat {
        guard let quote else { return 0 }
        let quoted = RoomChatQuoted(quote)
        let inner = Box(size: box.name, width: box.width - 36, height: box.height)
        let count = min(lines(quoteWords(quoted.words, box), inner), Self.quoteLines)
        return (quoted.name == nil ? 0 : lineHeight(box.name, 700)) + CGFloat(count) * lineHeight(box.name)
            + Self.quotePadding * 2 + 8
    }

    /// The lines a row may have once its quote has its room.
    func most(_ most: Int, in box: Box, under quote: String?) -> Int {
        var left = box
        left.height -= quoteHeight(quote, box)
        return quote == nil ? most : self.most(most, in: left)
    }

    func rowHeight(_ text: String, _ box: Box, lines most: Int, quote: String? = nil) -> CGFloat {
        let most = self.most(most, in: box, under: quote)
        return CGFloat(min(lines(cut(text, in: box, lines: most), box), most)) * lineHeight(box.size)
            + Self.rowPadding * 2 + 8 + lineHeight(box.name, 500) + quoteHeight(quote, box)
    }

    /// The height of these rows with the gaps between them.
    func height(_ texts: [String], in box: Box, lines most: Int, quotes: [String?] = []) -> CGFloat {
        texts.indices.reduce(CGFloat(max(texts.count - 1, 0)) * Self.spacing) {
            $0 + rowHeight(texts[$1], box, lines: most, quote: $1 < quotes.count ? quotes[$1] : nil)
        }
    }

    /// How many of these, taken in order, fit; at least one.
    func fitting(_ texts: [String], in box: Box, lines most: Int = questionLines, quotes: [String?] = []) -> Int {
        var used: CGFloat = 0, count = 0
        for (index, text) in texts.enumerated() {
            let quote = index < quotes.count ? quotes[index] : nil
            used += rowHeight(text, box, lines: most, quote: quote) + (count > 0 ? Self.spacing : 0)
            if used > box.height { break }
            count += 1
        }
        return max(count, min(1, texts.count))
    }

    /// The box with the largest words, up to `growth` times, at which all of these still fit and none that was
    /// whole is cut.
    func grown(_ texts: [String], in box: Box, lines most: Int, quotes: [String?] = []) -> Box {
        let whole = texts.filter { lines($0, box) <= most }
        var big = box
        big.size = (box.size * Self.growth).rounded()
        while big.size > box.size {
            if height(texts, in: big, lines: most, quotes: quotes) <= big.height && whole.allSatisfy({ lines($0, big) <= most }) { break }
            big.size -= 2
        }
        big.size = max(big.size, box.size)
        return big
    }

    /// The newest chat lines that fit, oldest first.
    func newest(_ lines: [RoomChatLine], in box: Box) -> [RoomChatLine] {
        let last = lines.reversed().prefix(40)
        return Array(lines.suffix(fitting(last.map(\.text), in: box, lines: most(Self.chatLines, in: box),
                                          quotes: last.map(\.quote))))
    }
}
