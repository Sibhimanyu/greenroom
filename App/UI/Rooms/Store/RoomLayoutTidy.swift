//
//  RoomLayoutTidy.swift
//  Greenroom Rooms
//
//  "Tidy up" in the layout editor (plans/rooms/briefs/day-28-layout-tidy.md): the rough arrangement read as which part
//  is left of, above, bigger than or a corner of which; a fixed set of clean arrangements of the same parts (grid, big
//  with a column, big with a strip, inset, words in a side column) with the gap and margin the ready-made layouts use;
//  the one nearest the rough one first, then the other good ones. Rules only: the same parts give the same answers.
//  Worked in the pixels of the canvas's page. Pure: the tests compile this file as it is.
//

import CoreGraphics
import Foundation

/// The presses that follow each other: the rough arrangement they started from, its answers, and the one shown.
struct RoomTidyRound: Equatable {
    var rough: [RoomLayoutPart]
    var answers: [[RoomLayoutPart]]
}

enum RoomLayoutTidy {
    static let most = 8

    // MARK: The press

    /// What a press on `parts` gives: the next answer of the round they belong to, else the first answer of a new
    /// round. Parts that are the rough arrangement or an answer (a press, or Undo) stay in the round. Nil: nothing
    /// else to show.
    static func press(_ parts: [RoomLayoutPart], round: RoomTidyRound?, shapes: RoomSourceShapes,
                      canvasShape: CGFloat, mine: Bool = false) -> (parts: [RoomLayoutPart], round: RoomTidyRound)? {
        var round = round
        var from: Int?
        if let had = round {
            if let at = had.answers.firstIndex(where: { same($0, parts) }) { from = at + 1 }
            else if same(had.rough, parts) { from = 0 }
            else { round = nil }
        }
        let made = round ?? RoomTidyRound(rough: parts, answers: answers(parts, shapes: shapes, canvasShape: canvasShape, mine: mine))
        guard !made.answers.isEmpty else { return nil }
        let start = from ?? 0
        // The first that is not what is there now: tidy already goes straight to another.
        for step in 0..<made.answers.count {
            let next = made.answers[(start + step) % made.answers.count]
            if !same(next, parts) { return (next, made) }
        }
        return nil
    }

    /// The same places for the same parts, within half a percent.
    static func same(_ a: [RoomLayoutPart], _ b: [RoomLayoutPart]) -> Bool {
        guard a.count == b.count else { return false }
        return a.allSatisfy { part in
            b.contains { $0.id == part.id && $0.shape == part.shape && $0.whole == part.whole
                && $0.rect.isClose(to: part.rect, tolerance: 0.005) }
        }
    }

    /// Whether the button has anything to do: two parts or more, or one that is not filling well.
    static func offers(_ parts: [RoomLayoutPart], shapes: RoomSourceShapes, canvasShape: CGFloat, mine: Bool = false) -> Bool {
        let known = parts.filter { $0.known != nil }
        guard let only = known.first else { return false }
        if known.count > 1 { return true }
        let page = RoomStageLook.page(shape: Double(canvasShape))
        let item = Item(only, shapes: shapes, mine: mine)
        let best = item.fit(CGRect(origin: .zero, size: page))
        let now = RoomStageLook.pixels(only.rect, on: page)
        return now.width * now.height < best.width * best.height * 0.85
    }

    // MARK: The answers

    /// Up to `most` different arrangements of `parts`, the one meant first. A part this build does not know stays.
    static func answers(_ parts: [RoomLayoutPart], shapes: RoomSourceShapes, canvasShape: CGFloat,
                        mine: Bool = false) -> [[RoomLayoutPart]] {
        let items = parts.filter { $0.known != nil }.map { Item($0, shapes: shapes, mine: mine) }
        guard !items.isEmpty else { return [] }
        let page = RoomStageLook.page(shape: Double(canvasShape))
        let rough = items.map { RoomStageLook.pixels($0.part.rect, on: page) }
        let meant = Reading(rough, page: page)
        // With a panel of yours in it, panels are columns and the person\u{2019}s order is kept.
        if items.count > 1 && items.contains(where: \.isTall) {
            let found = tall(items, rough: rough, page: page)
            if !found.isEmpty { return found.map { placed($0, parts, page: page) } }
        }
        let maker = Maker(items: items, rough: rough, page: page)
        let fit = maker.candidates().filter { maker.fits($0) && maker.keepsTheScreenReadable($0) }
        // On a tall page a screen with something beside it is too small to read; unless little else is left.
        let readable = fit.filter(maker.spreadsTheScreen)
        var found = readable.count < 3 ? fit : readable
        // Too many parts for their smallest sizes: a grid, as large as it goes.
        if found.isEmpty { found = maker.grids(maker.inner, order: maker.reading) }
        let scored = found.enumerated().map { index, made -> (made: Candidate, near: Double, good: Double, at: Int) in
            // In steps, so a hair's difference in the rough places changes nothing.
            let near = (meant.nearness(to: Reading(made.rects, page: page)) * 50).rounded() / 50
            return (made, near, maker.quality(made), index)
        }
        guard let first = scored.max(by: { ($0.near, $0.good, -$0.at) < ($1.near, $1.good, -$1.at) }) else { return [] }
        let rest = scored.sorted { ($0.near * 3 + $0.good, -$0.at) > ($1.near * 3 + $1.good, -$1.at) }
        var chosen = [first.made]
        for other in rest where chosen.count < most {
            if !chosen.contains(where: { $0.kind == other.made.kind || looksLike($0, other.made, page: page) }) {
                chosen.append(other.made)
            }
        }
        return chosen.map { candidate in
            let out = placed(candidate.rects, parts, page: page)
            // A corner inset lies over the big part.
            let over = Set(candidate.insets.map { items[$0].part.id })
            return out.filter { !over.contains($0.id) } + out.filter { over.contains($0.id) }
        }
    }

    /// `rects` for the parts this build knows, in their order.
    private static func placed(_ rects: [CGRect], _ parts: [RoomLayoutPart], page: CGSize) -> [RoomLayoutPart] {
        var at = 0
        var out = parts
        for index in out.indices where out[index].known != nil {
            out[index].rect = unit(rects[at], page: page)
            at += 1
        }
        return out
    }

    private static func unit(_ rect: CGRect, page: CGSize) -> UnitRect {
        UnitRect(x: rect.minX / page.width, y: rect.minY / page.height, w: rect.width / page.width, h: rect.height / page.height)
    }

    private static func looksLike(_ a: Candidate, _ b: Candidate, page: CGSize) -> Bool {
        zip(a.rects, b.rects).allSatisfy { x, y in
            abs(x.minX - y.minX) < page.width * 0.03 && abs(x.maxX - y.maxX) < page.width * 0.03
                && abs(x.minY - y.minY) < page.height * 0.03 && abs(x.maxY - y.maxY) < page.height * 0.03
        }
    }

    // MARK: The families

    private struct Candidate {
        /// One of a kind is offered: its family, which part is big and on which side.
        var kind: String
        var rects: [CGRect]
        var insets: [Int] = []
    }

    private struct Maker {
        let items: [Item]
        let rough: [CGRect]
        let page: CGSize

        private var margin: CGFloat { RoomStageLook.margin }
        private var gap: CGFloat { RoomStageLook.gap }
        var inner: CGRect { CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin) }
        private var all: [Int] { Array(items.indices) }

        /// Row by row, left to right, as the rough places read.
        var reading: [Int] { lines(all, along: \.midY, then: \.midX, apart: page.height * 0.18) }
        /// Down a column, of these parts alone.
        private func downward(_ of: [Int]) -> [Int] { lines(of, along: \.midY, then: \.midX, apart: page.height * 0.18) }
        /// Along a strip.
        private func across(_ of: [Int]) -> [Int] { lines(of, along: \.midX, then: \.midY, apart: page.width * 0.18) }

        private func lines(_ of: [Int], along first: KeyPath<CGRect, CGFloat>, then second: KeyPath<CGRect, CGFloat>,
                           apart: CGFloat) -> [Int] {
            let sorted = of.sorted { (rough[$0][keyPath: first], $0) < (rough[$1][keyPath: first], $1) }
            var out: [Int] = [], line: [Int] = []
            func flush() {
                out += line.sorted { (rough[$0][keyPath: second], $0) < (rough[$1][keyPath: second], $1) }
                line = []
            }
            for index in sorted {
                if let last = line.last, rough[index][keyPath: first] - rough[last][keyPath: first] > apart { flush() }
                line.append(index)
            }
            flush()
            return out
        }

        func candidates() -> [Candidate] {
            var out: [Candidate] = []
            if items.count == 1 {
                out.append(.init(kind: "whole", rects: [items[0].fit(CGRect(origin: .zero, size: page))]))
                out.append(.init(kind: "framed", rects: [items[0].fit(inner)]))
                return out
            }
            out += grids(inner, order: reading)
            if items.count == 2 { out += grids(inner, order: reading.reversed(), named: "swapped") }
            for main in all {
                out += columns(main, of: all, in: inner)
                out += strips(main, of: all, in: inner)
                out += corners(main)
            }
            out += wordsBeside()
            return out
        }

        private func empty() -> [CGRect] { Array(repeating: .zero, count: items.count) }

        /// Every number of columns: rows of one height, each row in the middle.
        func grids(_ area: CGRect, order: [Int], named: String = "grid") -> [Candidate] {
            (1...max(order.count, 1)).compactMap { count in
                grid(order, columns: count, in: area).map { placed in
                    var rects = empty()
                    for (index, rect) in placed { rects[index] = rect }
                    return Candidate(kind: "\(named)\(count)", rects: rects)
                }
            }
        }

        private func grid(_ order: [Int], columns: Int, in area: CGRect) -> [(Int, CGRect)]? {
            guard !order.isEmpty else { return [] }
            let rows = stride(from: 0, to: order.count, by: columns).map { Array(order[$0..<min($0 + columns, order.count)]) }
            func total(_ row: [Int]) -> Double { row.reduce(0) { $0 + items[$1].aspect } }
            var tall = (area.height - gap * CGFloat(rows.count - 1)) / CGFloat(rows.count)
            for row in rows { tall = min(tall, (area.width - gap * CGFloat(row.count - 1)) / total(row)) }
            guard tall > 0 else { return nil }
            // One row may be taller than its pictures: words beside them use the whole height.
            var top = area.midY - (tall * CGFloat(rows.count) + gap * CGFloat(rows.count - 1)) / 2
            var out: [(Int, CGRect)] = []
            for row in rows {
                var widths = row.map { tall * items[$0].aspect }
                var spare = area.width - gap * CGFloat(row.count - 1) - widths.reduce(0, +)
                let elastic = row.indices.filter { items[row[$0]].range != nil }
                for (done, at) in elastic.enumerated() where spare > 1 {
                    let item = items[row[at]]
                    let more = max(min(spare / CGFloat(elastic.count - done), tall * item.range!.upperBound - widths[at]), 0)
                    widths[at] += more
                    spare -= more
                }
                var left = area.midX - (widths.reduce(0, +) + gap * CGFloat(row.count - 1)) / 2
                for (index, width) in zip(row, widths) {
                    out.append((index, items[index].fit(CGRect(x: left, y: top, width: width, height: tall))))
                    left += width + gap
                }
                top += tall + gap
            }
            return out
        }

        /// The parts of a column, `wide`, in the height `room`: pictures their own height, words share what is left.
        private func stacked(_ order: [Int], wide: CGFloat, room: CGFloat) -> [(Int, CGSize)] {
            let space = room - gap * CGFloat(order.count - 1)
            var sizes = order.map { index -> CGSize in
                let item = items[index]
                return item.range == nil ? CGSize(width: wide, height: wide / item.aspect) : .zero
            }
            let elastic = order.indices.filter { items[order[$0]].range != nil }
            var left = space - sizes.reduce(0) { $0 + $1.height }
            for (done, at) in elastic.enumerated() {
                let item = items[order[at]]
                let share = left / CGFloat(elastic.count - done)
                let tall = max(min(share, wide / item.range!.lowerBound), min(wide / item.range!.upperBound, item.least.height))
                sizes[at] = CGSize(width: wide, height: tall)
                left -= tall
            }
            let used = sizes.reduce(0) { $0 + $1.height }
            if used > space, used > 0 {
                let by = max(space, 0) / used
                sizes = sizes.map { CGSize(width: $0.width * by, height: $0.height * by) }
            }
            return Array(zip(order, sizes))
        }

        /// The big one, and the others in a column on one side.
        private func columns(_ main: Int, of group: [Int], in area: CGRect) -> [Candidate] {
            let others = downward(group.filter { $0 != main })
            guard !others.isEmpty else { return [] }
            var out: [Candidate] = []
            for width in [RoomStageLook.columnWidth, 480, 700] where width < area.width * 0.55 {
                let column = stacked(others, wide: width, room: area.height)
                let big = items[main].fit(CGRect(x: area.minX, y: area.minY, width: area.width - gap - width, height: area.height))
                let tall = column.reduce(-gap) { $0 + $1.1.height + gap }
                let start = area.midX - (big.width + gap + width) / 2
                for right in [true, false] {
                    for align in Align.allCases {
                        var rects = empty()
                        rects[main] = big.offsetBy(dx: (right ? start : start + width + gap) - big.minX, dy: 0)
                        var top = align.start(tall, beside: big, in: area)
                        let x = right ? start + big.width + gap : start
                        for (index, size) in column {
                            rects[index] = CGRect(x: x + (width - size.width) / 2, y: top, width: size.width, height: size.height)
                            top += size.height + gap
                        }
                        out.append(.init(kind: "column \(main) \(right)", rects: rects))
                    }
                }
            }
            return out
        }

        /// The big one, and the others in a row above or below it.
        private func strips(_ main: Int, of group: [Int], in area: CGRect) -> [Candidate] {
            let others = across(group.filter { $0 != main })
            guard !others.isEmpty else { return [] }
            var out: [Candidate] = []
            for height in [202, 315, 480] as [CGFloat] where height < area.height * 0.55 {
                var tall = height
                let room = area.width - gap * CGFloat(others.count - 1)
                let wanted = others.reduce(0) { $0 + items[$1].aspect }
                tall = min(tall, room / wanted)
                guard tall > 0 else { continue }
                let widths = others.map { tall * items[$0].aspect }
                let wide = widths.reduce(0, +) + gap * CGFloat(others.count - 1)
                let big = items[main].fit(CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - gap - tall))
                let start = area.midY - (big.height + gap + tall) / 2
                for below in [true, false] {
                    for align in Align.allCases {
                        var rects = empty()
                        rects[main] = big.offsetBy(dx: 0, dy: (below ? start : start + tall + gap) - big.minY)
                        var left = align.start(wide, under: big, in: area)
                        let y = below ? start + big.height + gap : start
                        for (index, width) in zip(others, widths) {
                            rects[index] = CGRect(x: left, y: y, width: width, height: tall)
                            left += width + gap
                        }
                        out.append(.init(kind: "strip \(main) \(below)", rects: rects))
                    }
                }
            }
            return out
        }

        private enum Align: CaseIterable {
            case middle, first, last
            func start(_ length: CGFloat, beside big: CGRect, in area: CGRect) -> CGFloat {
                guard length < big.height else { return area.midY - length / 2 }
                switch self {
                case .middle: return big.midY - length / 2
                case .first: return big.minY
                case .last: return big.maxY - length
                }
            }
            func start(_ length: CGFloat, under big: CGRect, in area: CGRect) -> CGFloat {
                guard length < big.width else { return area.midX - length / 2 }
                switch self {
                case .middle: return big.midX - length / 2
                case .first: return big.minX
                case .last: return big.maxX - length
                }
            }
        }

        /// The big one, and up to three small pictures in a corner of it.
        private func corners(_ main: Int) -> [Candidate] {
            let others = across(all.filter { $0 != main })
            guard !others.isEmpty, others.count <= 3, others.allSatisfy({ !items[$0].isWords && items[$0].role != .screen
                && items[$0].role != .everyone || items[$0].role == .code }) else { return [] }
            let whole = CGRect(origin: .zero, size: page)
            // A big part over all of the page stays so.
            let full = rough[main].width * rough[main].height > page.width * page.height * 0.75
            let big = items[main].fit(full ? whole : inner)
            let edge = full ? margin : gap
            var out: [Candidate] = []
            for wide in [RoomStageLook.columnWidth, 480] {
                let sizes = others.map { index -> CGSize in
                    let item = items[index]
                    let w = (wide * wide * 9 / 16 * item.aspect).squareRoot()
                    return CGSize(width: w, height: w / item.aspect)
                }
                let row = sizes.reduce(-gap) { $0 + $1.width + gap }
                guard row <= big.width - 2 * edge, sizes.allSatisfy({ $0.height <= big.height * 0.6 }) else { continue }
                for right in [true, false] {
                    for bottom in [true, false] {
                        var rects = empty()
                        rects[main] = big
                        var left = right ? big.maxX - edge - row : big.minX + edge
                        for (index, size) in zip(others, sizes) {
                            rects[index] = CGRect(x: left, y: bottom ? big.maxY - edge - size.height : big.minY + edge,
                                                  width: size.width, height: size.height)
                            left += size.width + gap
                        }
                        out.append(.init(kind: "inset \(main) \(right) \(bottom)", rects: rects, insets: others))
                    }
                }
            }
            return out
        }

        /// The words in a column of their own, the pictures arranged in what is left.
        private func wordsBeside() -> [Candidate] {
            let words = downward(all.filter { items[$0].isWords })
            let rest = all.filter { !items[$0].isWords }
            guard !words.isEmpty, !rest.isEmpty, items.count > 2 else { return [] }
            var out: [Candidate] = []
            for width in [440, 560] as [CGFloat] where width < inner.width * 0.55 {
                let column = stacked(words, wide: width, room: inner.height)
                let tall = column.reduce(-gap) { $0 + $1.1.height + gap }
                for right in [true, false] {
                    let area = CGRect(x: right ? inner.minX : inner.minX + width + gap, y: inner.minY,
                                      width: inner.width - width - gap, height: inner.height)
                    var placed = grids(area, order: reading.filter(rest.contains))
                    if rest.count == 1 {
                        var rects = empty()
                        rects[rest[0]] = items[rest[0]].fit(area)
                        placed = [.init(kind: "one", rects: rects)]
                    }
                    for main in rest where rest.count > 1 {
                        placed += columns(main, of: rest, in: area) + strips(main, of: rest, in: area)
                    }
                    for var made in placed {
                        var top = inner.midY - tall / 2
                        for (index, size) in column {
                            made.rects[index] = CGRect(x: right ? inner.maxX - width : inner.minX, y: top,
                                                       width: size.width, height: size.height)
                            top += size.height + gap
                        }
                        made.kind = "words \(right) \(made.kind)"
                        out.append(made)
                    }
                }
            }
            return out
        }

        // MARK: Which are fit to show, and how good

        /// Every part readable, on the page, and apart but for an inset.
        func fits(_ made: Candidate) -> Bool {
            let whole = CGRect(origin: .zero, size: page).insetBy(dx: -0.5, dy: -0.5)
            for (index, rect) in made.rects.enumerated() {
                let least = items[index].least
                if rect.width < least.width - 0.5 || rect.height < least.height - 0.5 || !whole.contains(rect) { return false }
            }
            for i in made.rects.indices {
                for j in made.rects.indices where j > i && made.insets.contains(i) == made.insets.contains(j) {
                    let shared = made.rects[i].intersection(made.rects[j])
                    if !shared.isNull && shared.width > 0.5 && shared.height > 0.5 { return false }
                }
            }
            return true
        }

        /// No face larger than the shared screen, unless it was so in the rough one.
        func keepsTheScreenReadable(_ made: Candidate) -> Bool {
            guard let screen = items.firstIndex(where: { $0.role == .screen }) else { return true }
            func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }
            return items.indices.allSatisfy { index in
                !items[index].isFace || area(rough[index]) > area(rough[screen])
                    || area(made.rects[screen]) >= area(made.rects[index]) * 0.9
            }
        }

        /// A tall page\u{2019}s shared screen takes most of its width.
        func spreadsTheScreen(_ made: Candidate) -> Bool {
            page.width >= page.height
                || items.indices.allSatisfy { items[$0].role != .screen || made.rects[$0].width >= page.width * 0.7 }
        }

        /// The screen large enough to read, faces large enough, little bare, in balance.
        func quality(_ made: Candidate) -> Double {
            let all = Double(page.width * page.height)
            func area(_ i: Int) -> Double { Double(made.rects[i].width * made.rects[i].height) }
            var screen = 1.0, faces = 0.0, count = 0.0, covered = 0.0, smallest = 1.0, x = 0.0, y = 0.0, weight = 0.0
            for i in items.indices {
                if items[i].role == .screen { screen = min(Double(made.rects[i].width / page.width) / 0.7, 1) }
                if items[i].isFace {
                    faces += min(area(i) / (all * 0.09), 1)
                    count += 1
                }
                if !made.insets.contains(i) { covered += area(i) }
                smallest = min(smallest, area(i) / (all / Double(items.count) * 0.5))
                x += Double(made.rects[i].midX) * area(i)
                y += Double(made.rects[i].midY) * area(i)
                weight += area(i)
            }
            let off = weight > 0 ? abs(x / weight / Double(page.width) - 0.5) + abs(y / weight / Double(page.height) - 0.5) : 0
            let hasScreen = items.contains { $0.role == .screen }
            return (hasScreen ? screen * 1.4 : 0) + (count > 0 ? faces / count * 0.7 : 0) + min(covered / all, 1) * 1.2
                + smallest * 0.5 + max(1 - off * 4, 0) * 0.4
        }
    }
}
