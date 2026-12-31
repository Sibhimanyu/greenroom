//
//  RoomSecondDisplayLayout.swift
//  Greenroom Rooms
//
//  My second display, arranged by kind (plans/rooms/UI-RULES.md, 10): the Gallery grows, panels (Recording,
//  Questions, Chat) are tall columns (`RoomPartShape`). Also what the Recording panel does with the space it is given, and
//  where people's tiles go. Pure: the same size and pieces give the same answer.
//

import CoreGraphics

/// The Recording panel's page in the space between its header and its switch.
struct RecordingFit: Equatable {
    /// The layouts beside the picture, in one row under it, or in two or three columns under it.
    enum Form: Equatable { case side, row, tall }

    var form: Form = .tall
    var picture: CGSize = .zero
    /// The width of one layout drawing; its height is 9/16 of it.
    var drawing: CGFloat = 0
    var columns = 1
    var scrolls = false
    /// How tall the page is with the drawings at their first size.
    var height: CGFloat = 0

    static let smallestDrawing: CGFloat = 120
    static let gap: CGFloat = 8
    static let sideGap: CGFloat = 16
    /// The name under a drawing and the cell's own margins.
    static let cellExtra: CGFloat = 28
    static let cellMargin: CGFloat = 8
    /// Around the picture: the room for the red edge's label, the line saying why, and the space between.
    static let above: CGFloat = 44
    static let spacing: CGFloat = 12

    static func rows(_ count: Int, _ columns: Int) -> Int { (count + columns - 1) / columns }

    /// The size of `count` cells in `columns`.
    static func block(_ count: Int, columns: Int, drawing: CGFloat) -> CGSize {
        let rows = CGFloat(rows(count, columns))
        return CGSize(width: CGFloat(columns) * (drawing + cellMargin) + CGFloat(columns - 1) * gap,
                      height: rows * (drawing * 9 / 16 + cellExtra) + (rows - 1) * gap)
    }

    /// The widest drawing that lets `rows` cells stand in `height`, and `columns` in `width`.
    private static func widest(_ width: CGFloat, _ columns: Int, _ height: CGFloat, _ rows: Int) -> CGFloat {
        min((width - CGFloat(columns - 1) * gap) / CGFloat(columns) - cellMargin,
            ((height - CGFloat(rows - 1) * gap) / CGFloat(rows) - cellExtra) * 16 / 9)
    }

    private var area: CGFloat { picture.width * picture.height }

    static func fit(count: Int, in size: CGSize, keeping: Form? = nil) -> RecordingFit {
        let w = max(size.width, 0), h = max(size.height, 0)
        func wide(_ width: CGFloat) -> CGSize { CGSize(width: width.rounded(.down), height: (width.rounded(.down) * 9 / 16)) }
        guard count > 0 else {
            let picture = wide(max(min(w, (h - above) * 16 / 9), min(w, 240)))
            return RecordingFit(form: .tall, picture: picture, height: picture.height + above)
        }
        var found: [(fit: RecordingFit, used: CGFloat)] = []
        /// `used` is the part of the space the picture and the drawings reach across and down.
        func add(_ form: Form, _ picture: CGSize, _ drawing: CGFloat, _ columns: Int, _ height: CGFloat) {
            let cells = block(count, columns: columns, drawing: drawing)
            let used = form == .side
                ? (picture.width + sideGap + cells.width) * max(picture.height + above, cells.height)
                : max(picture.width, cells.width) * (picture.height + above + spacing + cells.height)
            found.append((RecordingFit(form: form, picture: picture, drawing: drawing.rounded(.down), columns: columns,
                                       height: height), used))
        }
        // Beside the picture.
        let beside = count <= 3 ? 1 : 2, besideRows = rows(count, beside)
        for first in [min(max(w * 0.14, smallestDrawing), 400), smallestDrawing] {
            let d = min(first, ((h - CGFloat(besideRows - 1) * gap) / CGFloat(besideRows) - cellExtra) * 16 / 9)
            guard d >= smallestDrawing else { continue }
            let cells = block(count, columns: beside, drawing: d)
            let picture = wide(min(w - cells.width - sideGap, (h - above) * 16 / 9))
            guard picture.width >= 320 else { continue }
            // Room left over goes to the drawings, never past the picture's own height.
            let grown = max(d, min(widest(w - picture.width - sideGap, beside, max(picture.height, cells.height), besideRows), d * 1.5))
            add(.side, picture, grown, beside, max(picture.height + above, cells.height))
            break
        }
        // Under it: all in a row, or in two or three columns.
        for columns in Set([count, min(2, count), min(3, count)]).sorted(by: >) {
            let lines = rows(count, columns), below = above + spacing
            for first in [min(max(w * 0.12, smallestDrawing), 360), smallestDrawing] {
                let d = min(first, (w - CGFloat(columns - 1) * gap) / CGFloat(columns) - cellMargin)
                guard d >= smallestDrawing else { continue }
                let cells = block(count, columns: columns, drawing: d)
                let picture = wide(min(w, (h - below - cells.height) * 16 / 9))
                guard picture.width >= min(240, w) - 1 else { continue }
                let grown = count == 1 ? d : max(d, min(widest(w, columns, h - below - picture.height, lines), 520))
                add(columns == count && lines == 1 ? .row : .tall, picture, grown, columns, picture.height + below + cells.height)
                break
            }
        }
        guard let largest = found.map(\.fit.area).max() else {
            // Too low for everything: the picture whole, the drawings readable, and it scrolls.
            let columns = w >= 2 * (smallestDrawing + cellMargin) + gap ? 2 : 1
            let d = max(smallestDrawing, min((w - CGFloat(columns - 1) * gap) / CGFloat(columns) - cellMargin, 150))
            let picture = wide(w)
            return RecordingFit(form: .tall, picture: picture, drawing: d.rounded(.down), columns: columns, scrolls: true,
                                height: picture.height + above + spacing + block(count, columns: columns, drawing: d).height)
        }
        // The largest picture; among those nearly as large, the one that leaves least empty.
        let best = found.filter { $0.fit.area >= largest * 0.9 }.max { $0.used < $1.used }!.fit
        // While a window is resized the present form stays until another is clearly better.
        if let keeping, keeping != best.form,
           let kept = found.first(where: { $0.fit.form == keeping })?.fit, kept.area * 1.1 >= best.area { return kept }
        return best
    }
}

/// Where the pieces of my second display go.
enum SecondDisplayLayout {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 16
    /// Under the pieces: the button that changes what is here.
    static let strip: CGFloat = 48
    static let words = (narrowest: CGFloat(340), widest: CGFloat(460), alone: CGFloat(720))
    /// The smallest a piece is ever given.
    static let smallest: [SecondPiece: CGSize] = [
        .everyone: CGSize(width: 340, height: 190), .speaker: CGSize(width: 340, height: 190), .recording: CGSize(width: 340, height: 330),
        .questions: CGSize(width: 340, height: 220), .list: CGSize(width: 340, height: 130), .chat: CGSize(width: 340, height: 270),
    ]
    /// The Recording card around its page: sides; header; and the "Same as my view / Separate" switch under it.
    static let recordingSides: CGFloat = 32, recordingHeader: CGFloat = 80, recordingSwitch: CGFloat = 50
    /// Another card around its page: sides, and top to bottom with its heading.
    static let cardSides: CGFloat = 24, cardChrome: CGFloat = 76

    struct Result: Equatable {
        var places: [SecondPiece: CGRect] = [:]
        /// Pictures on top and words under them: a portrait or narrow display.
        var stacked = false
    }

    /// Under this a page of the screen is drawn smaller rather than laid out tighter.
    static let page = CGSize(width: 640, height: 440)
    /// A layout of your own keeps its shares, so it is drawn smaller sooner.
    static let ownPage = CGSize(width: 900, height: 560)

    /// How much smaller the screen is drawn in a window of this size, so that nothing on it is cut: 1, or less. It is
    /// then laid out for `size` divided by this.
    static func fit(_ pieces: [SecondPiece], in size: CGSize, people: Int = 4, own: Bool = false) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let least = own ? ownPage : page
        var scale = min(1, size.width / least.width, size.height / least.height)
        guard !own else { return scale }
        while scale > 0.3 {
            let laid = arrange(pieces, in: CGSize(width: size.width / scale, height: size.height / scale), people: people)
            if laid.places.allSatisfy({ piece, place in
                var need = smallest[piece] ?? .zero
                // The list\u{2019}s first person and its foot need more than the arrangement\u{2019}s least.
                if piece == .list { need.height = 190 }
                return place.width >= need.width - 1 && place.height >= need.height - 1
            }) { break }
            scale -= 0.02
        }
        return scale
    }

    /// `people` is how many are in Everyone. `wasStacked` is the arrangement on the screen now, kept until the other is clearly better.
    static func arrange(_ pieces: [SecondPiece], in size: CGSize, people: Int = 4, wasStacked: Bool? = nil) -> Result {
        // The speaker takes Everyone\u{2019}s place; with both, the gallery has it and marks who is talking.
        if pieces.contains(.speaker) {
            let gallery = pieces.contains(.everyone)
            var out = arrange(pieces.filter { $0 != .speaker && $0 != .everyone } + [.everyone], in: size, people: people,
                              wasStacked: wasStacked)
            if !gallery { out.places[.speaker] = out.places.removeValue(forKey: .everyone) }
            return out
        }
        let area = CGRect(x: margin, y: margin, width: max(size.width - margin * 2, 0),
                          height: max(size.height - margin - strip, 0))
        let pictures = pieces.filter { $0 == .everyone }
        let text = [SecondPiece.questions, .list, .chat].filter(pieces.contains)
        let side = min(max(size.width * 0.22, words.narrowest), words.widest).rounded()
        let shape = size.height > 0 ? size.width / size.height : 1
        var stacked = shape < (wasStacked == true ? 1.2 : wasStacked == false ? 1.0 : 1.1)
        if pieces.contains(.recording) {
            // Alone it has all of the screen, and uses its own wide form.
            if pieces.count == 1 { return Result(places: [.recording: area]) }
            return recording(beside: pictures + text, in: area, screen: size.width, side: side, stacked: stacked)
        }
        if !pictures.isEmpty, !text.isEmpty, area.width - side - gap < 560 { stacked = true }
        var out = Result(stacked: stacked)

        /// Equal columns, centred, each no wider than is read comfortably.
        func columns(_ these: [SecondPiece], in rect: CGRect, most: CGFloat) {
            let n = CGFloat(these.count)
            let width = min(most, ((rect.width - gap * (n - 1)) / n).rounded(.down))
            var x = rect.minX + ((rect.width - width * n - gap * (n - 1)) / 2).rounded(.down)
            for piece in these {
                out.places[piece] = CGRect(x: x, y: rect.minY, width: width, height: rect.height)
                x += width + gap
            }
        }
        /// Three of words on a narrow screen: two beside each other, the chat under them.
        let tworows = text.count == 3 && (area.width - gap * 2) / 3 < words.narrowest
        func wordRows(_ rect: CGRect, most: CGFloat) {
            guard tworows else { return columns(text, in: rect, most: most) }
            let top = ((rect.height - gap) * 0.45).rounded()
            columns(Array(text.prefix(2)), in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: top), most: most)
            columns([text[2]], in: CGRect(x: rect.minX, y: rect.minY + top + gap, width: rect.width,
                                          height: rect.height - top - gap), most: most)
        }
        /// The gallery, or nothing.
        func arrangePictures(_ rect: CGRect) {
            if let one = pictures.first { out.places[one] = rect }
        }

        if pictures.isEmpty {
            if !text.isEmpty { wordRows(area, most: words.alone) }
        } else if text.isEmpty {
            arrangePictures(area)
        } else if stacked {
            var under = min(max(area.height * 0.32, 300), 700).rounded()
            if tworows { under = max(under, 510) }
            // People alone on top cannot use a tall place (their tiles are no taller than 4 by 3): the words get it.
            if pictures == [.everyone] {
                let room = CGSize(width: area.width - cardSides, height: area.height - under - gap - cardChrome)
                let places = tiles(people, in: room).places
                if let top = places.first?.minY, let bottom = places.last?.maxY {
                    under = max(under, (area.height - gap - cardChrome - (bottom - top)).rounded(.down))
                }
            }
            arrangePictures(CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - under - gap))
            wordRows(CGRect(x: area.minX, y: area.maxY - under, width: area.width, height: under), most: area.width)
        } else {
            arrangePictures(CGRect(x: area.minX, y: area.minY, width: area.width - side - gap, height: area.height))
            let x = area.maxX - side
            if text.count == 3 {
                // Questions and the chat keep what they need; the names have the rest.
                let free = area.height - gap * 2
                let asked = max(smallest[.questions]!.height, (free * 0.3).rounded(.down))
                let chat = max(smallest[.chat]!.height, (free * 0.42).rounded(.down))
                var y = area.minY
                for (piece, height) in zip(text, [asked, free - asked - chat, chat]) {
                    out.places[piece] = CGRect(x: x, y: y, width: side, height: height)
                    y += height + gap
                }
            } else if text.count == 2 {
                let top = ((area.height - gap) * 0.4).rounded()
                out.places[text[0]] = CGRect(x: x, y: area.minY, width: side, height: top)
                out.places[text[1]] = CGRect(x: x, y: area.minY + top + gap, width: side, height: area.height - top - gap)
            } else {
                out.places[text[0]] = CGRect(x: x, y: area.minY, width: side, height: area.height)
            }
        }
        return out
    }

    /// Recording is a tall column at a side, about a third of a 16:9 screen; the gallery takes the rest, and the other
    /// panels are tall columns too, two at most (three share). On an upright or narrow screen it is on top.
    private static func recording(beside rest: [SecondPiece], in area: CGRect, screen: CGFloat, side: CGFloat,
                                  stacked: Bool) -> Result {
        let gallery = rest.contains(.everyone)
        let text = rest.filter { $0 != .everyone }
        // The chat, said last, keeps a column of its own.
        let plans: [[[SecondPiece]]] = text.isEmpty ? [[]] : text.count == 1 ? [[text]]
            : [text.count == 2 ? text.map { [$0] } : [Array(text.dropLast()), Array(text.suffix(1))], [text]]
        let least = RoomPartShape.leastPoints
        let third = min(max(least, (screen * CGFloat(RoomPartShape.share(.screen, upright: false).best)).rounded()), area.height)

        func column(_ pieces: [SecondPiece], _ x: CGFloat, _ width: CGFloat, _ y: CGFloat, _ height: CGFloat,
                    into out: inout [SecondPiece: CGRect]) {
            let needed = pieces.reduce(0) { $0 + smallest[$1]!.height }
            let spare = ((height - gap * CGFloat(pieces.count - 1) - needed) / CGFloat(pieces.count)).rounded(.down)
            var top = y
            for (n, piece) in pieces.enumerated() {
                let tall = n == pieces.count - 1 ? y + height - top : smallest[piece]!.height + spare
                out[piece] = CGRect(x: x, y: top, width: width, height: tall)
                top += tall + gap
            }
        }

        if !stacked {
            // The recording its third first, fewer columns beside it; only then narrower.
            for (need, plan) in [third, least].flatMap({ need in plans.map { (need, $0) } }) {
                let n = CGFloat(plan.count)
                var out: [SecondPiece: CGRect] = [:]
                if gallery {
                    let room = area.width - n * side - (n + 1) * gap - least
                    guard room >= need else { continue }
                    let rec = min(third, room.rounded(.down))
                    let wide = area.width - rec - n * side - (n + 1) * gap
                    out[.recording] = CGRect(x: area.minX, y: area.minY, width: rec, height: area.height)
                    out[.everyone] = CGRect(x: area.minX + rec + gap, y: area.minY, width: wide, height: area.height)
                    var x = area.minX + rec + wide + gap * 2
                    for pieces in plan {
                        column(pieces, x, side, area.minY, area.height, into: &out)
                        x += side + gap
                    }
                } else {
                    let w = min(words.alone, ((area.width - gap * n) / (n + 1)).rounded(.down))
                    let rec = min(area.height, area.width - gap * n - w * n).rounded(.down)
                    guard w >= least, rec >= least else { continue }
                    var x = area.minX + ((area.width - rec - (w + gap) * n) / 2).rounded(.down)
                    out[.recording] = CGRect(x: x, y: area.minY, width: rec, height: area.height)
                    x += rec + gap
                    for pieces in plan {
                        column(pieces, x, w, area.minY, area.height, into: &out)
                        x += w + gap
                    }
                }
                return Result(places: out)
            }
        }

        let fit = max(1, Int((area.width + gap) / (least + gap)))
        let half = rest.count / 2
        let beside = fit == 1 || rest.count == 1 ? [rest] : [Array(rest.dropLast(half)), Array(rest.suffix(half))]
        let below = beside.map { $0.reduce(-gap) { $0 + smallest[$1]!.height + gap } }.max() ?? 0
        // Over half of the height, and no wider than high where there is room for that.
        let wanted = max(area.height * 0.55, min(area.width, area.height * 0.65))
        let top = max(min(wanted, area.height - gap - below), smallest[.recording]!.height).rounded(.up)
        var out: [SecondPiece: CGRect] = [.recording: CGRect(x: area.minX, y: area.minY, width: area.width, height: top)]
        let width = (area.width - gap * CGFloat(beside.count - 1)) / CGFloat(beside.count)
        for (n, pieces) in beside.enumerated() {
            column(pieces, area.minX + CGFloat(n) * (width + gap), width, area.minY + top + gap, area.height - top - gap,
                   into: &out)
        }
        return Result(places: out, stacked: true)
    }

    /// A name and a face are still made out at this width.
    static let smallestTile: CGFloat = 110

    /// People's tiles in `size`: each from 4 by 3 to 16 by 9 (cropped to fill), as large as they can all be, the
    /// block in the middle and a short last row centred. Too many to be made out: rows that are scrolled.
    static func tiles(_ count: Int, in size: CGSize, gap: CGFloat = 10) -> (places: [CGRect], height: CGFloat) {
        guard count > 0, size.width > 0, size.height > 0 else { return ([], 0) }
        var best = (columns: 1, tile: CGSize.zero)
        for columns in 1...count {
            let rows = CGFloat((count + columns - 1) / columns)
            var tile = CGSize(width: (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns),
                              height: (size.height - gap * (rows - 1)) / rows)
            guard tile.width > 0, tile.height > 0 else { continue }
            tile.width = min(tile.width, tile.height * 16 / 9)
            tile.height = min(tile.height, tile.width * 3 / 4)
            if tile.width * tile.height > best.tile.width * best.tile.height + 1 { best = (columns, tile) }
        }
        var (columns, tile) = best
        if tile.width < min(smallestTile, size.width) {
            columns = max(1, Int((size.width + gap) / (150 + gap)))
            let width = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            tile = CGSize(width: width, height: width * 9 / 16)
        }
        let rows = (count + columns - 1) / columns
        let height = tile.height * CGFloat(rows) + gap * CGFloat(rows - 1)
        let top = max((size.height - height) / 2, 0)
        let places = (0..<count).map { index in
            let row = index / columns, inRow = min(columns, count - row * columns)
            let left = (size.width - tile.width * CGFloat(inRow) - gap * CGFloat(inRow - 1)) / 2
            return CGRect(x: left + CGFloat(index % columns) * (tile.width + gap),
                          y: top + CGFloat(row) * (tile.height + gap), width: tile.width, height: tile.height)
        }
        return (places, max(height, size.height))
    }
}
