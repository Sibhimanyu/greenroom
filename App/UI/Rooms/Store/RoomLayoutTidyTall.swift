//
//  RoomLayoutTidyTall.swift
//  Greenroom Rooms
//
//  "Tidy up" on a screen of yours with a panel on it (`RoomPartShape`): every panel a full-height column, or two of
//  them in one column when there are more than two; what is not a panel takes the rest; the rough order from left to
//  right stays. On an upright screen, the top one stays on top and the rest stand under it. Pure.
//

import CoreGraphics
import Foundation

extension RoomLayoutTidy {
    /// Different arrangements, the nearest to `rough` first; the rects in the items\u{2019} order. None fit: empty.
    static func tall(_ items: [Item], rough: [CGRect], page: CGSize) -> [[CGRect]] {
        let made = page.height > page.width ? upright(items, rough: rough, page: page) : across(items, rough: rough, page: page)
        let meant = Reading(rough, page: page)
        let scored = made.enumerated().map { n, rects in
            (rects: rects, near: (meant.nearness(to: Reading(rects, page: page)) * 50).rounded() / 50, at: n)
        }.sorted { ($0.near, -$0.at) > ($1.near, -$1.at) }
        var out: [[CGRect]] = []
        for one in scored where out.count < most {
            let close = out.contains { had in
                zip(had, one.rects).allSatisfy { a, b in
                    abs(a.minX - b.minX) < page.width * 0.03 && abs(a.maxX - b.maxX) < page.width * 0.03
                        && abs(a.minY - b.minY) < page.height * 0.03 && abs(a.maxY - b.maxY) < page.height * 0.03
                }
            }
            if !close { out.append(one.rects) }
        }
        return out
    }

    /// `crowded`: too many parts for every panel\u{2019}s own least, so all ask only the small one.
    private static func least(_ item: Item, _ page: CGSize, crowded: Bool = false) -> CGFloat {
        // A share of the 16:9 part of the screen: a very wide one asks no more of a panel.
        min(page.width, page.height * 16 / 9) * CGFloat(crowded ? 0.2 : RoomPartShape.share(item.role, upright: page.height > page.width).least)
    }

    private static func across(_ items: [Item], rough: [CGRect], page: CGSize) -> [[CGRect]] {
        let margin = RoomStageLook.margin, gap = RoomStageLook.gap
        let area = CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin)
        let order = items.indices.sorted { (rough[$0].midX, rough[$0].midY) < (rough[$1].midX, rough[$1].midY) }
        let talls = order.filter { items[$0].isTall }, others = order.filter { !items[$0].isTall }

        /// The panels as columns of one, or of two neighbours when there are more than two.
        func splits(_ rest: [Int]) -> [[[Int]]] {
            guard let first = rest.first else { return [[]] }
            var out = splits(Array(rest.dropFirst())).map { [[first]] + $0 }
            // Two in one column are neighbours, with nothing between them: that would move it past them.
            if talls.count > 2 && rest.count > 1, let a = order.firstIndex(of: rest[0]), let b = order.firstIndex(of: rest[1]),
               abs(a - b) == 1 {
                let pair = Array(rest.prefix(2)).sorted { (rough[$0].midY, $0) < (rough[$1].midY, $1) }
                out += splits(Array(rest.dropFirst(2))).map { [pair] + $0 }
            }
            return out
        }
        var plans = splits(talls)
        // The recording keeps its whole height where it can.
        let whole = plans.filter { plan in plan.allSatisfy { $0.count == 1 || $0.allSatisfy { items[$0].role != .screen } } }
        if !whole.isEmpty { plans = whole }
        let all = splits(talls)

        func middle(_ group: [Int]) -> CGFloat { group.reduce(0) { $0 + rough[$1].midX } / CGFloat(group.count) }
        func tallest(_ group: [Int]) -> CGFloat { (area.height - gap * CGFloat(group.count - 1)) / CGFloat(group.count) }
        func best(_ group: [Int]) -> CGFloat {
            page.width * CGFloat(group.map { RoomPartShape.share(items[$0].role, upright: false).best }.max() ?? 0.24)
        }

        var out: [[CGRect]] = []
        func tryOut(_ plans: [[[Int]]], _ scale: CGFloat, crowded: Bool = false) {
            for plan in plans {
                var groups = plan
                if !others.isEmpty { groups.append(others) }
                groups.sort { (middle($0), $0[0]) < (middle($1), $1[0]) }
                var widths: [CGFloat?] = groups.map { group in
                    guard items[group[0]].isTall else { return nil }
                    let floor = group.map { least(items[$0], page, crowded: crowded) }.max() ?? 0
                    return min(tallest(group), max(floor, best(group) * scale)).rounded(.down)
                }
                if others.isEmpty {
                    // Panels alone: the width shared as is best, evenly, or with the first one\u{2019}s wider.
                    let weights = groups.map { group -> CGFloat in
                        scale == 1 ? best(group) : scale == 0.8 ? 1 : group.contains { items[$0].role == .screen }
                            ? (scale == 1.25 ? 2 : 0.8) : 1
                    }
                    let room = area.width - gap * CGFloat(groups.count - 1), total = weights.reduce(0, +)
                    let narrow: CGFloat = scale == 1.5 ? 0.75 : 1
                    widths = groups.indices.map { (min(tallest(groups[$0]), room * weights[$0] / total) * narrow).rounded(.down) }
                }
                let places = RoomPartShape.columns(groups.map { items[$0[0]].isTall ? $0 : [-1] }, widths: widths, in: area,
                                                   gapX: gap, gapY: gap)
                var rects = items.indices.map { places[$0] ?? .zero }
                guard let free = places[-1] else {
                    if fits(rects, items, page, crowded: crowded) { out.append(rects) }
                    continue
                }
                // What is left, for the rest: side by side in as many columns as there are ways.
                for count in 1...others.count {
                    let rows = (others.count + count - 1) / count
                    let w = (free.width - gap * CGFloat(count - 1)) / CGFloat(count)
                    let h = (free.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
                    for (n, index) in others.enumerated() {
                        rects[index] = items[index].fit(CGRect(x: free.minX + CGFloat(n % count) * (w + gap),
                                                               y: free.minY + CGFloat(n / count) * (h + gap), width: w, height: h))
                    }
                    if fits(rects, items, page, crowded: crowded) { out.append(rects) }
                }
            }
        }
        for scale in [1, 0.8, 1.25, 1.5] as [CGFloat] { tryOut(plans, scale) }
        // Too many for that: narrower, and then the recording shares a column too.
        for crowded in [false, true] where out.isEmpty {
            tryOut(plans, 0.7, crowded: crowded)
            if out.isEmpty { for scale in [1, 0.8, 0.7] as [CGFloat] { tryOut(all, scale, crowded: crowded) } }
        }
        return out
    }

    private static func upright(_ items: [Item], rough: [CGRect], page: CGSize) -> [[CGRect]] {
        let margin = RoomStageLook.margin, gap = RoomStageLook.gap
        let area = CGRect(origin: .zero, size: page).insetBy(dx: margin, dy: margin)
        let order = items.indices.sorted { (rough[$0].midY, rough[$0].midX) < (rough[$1].midY, rough[$1].midX) }
        let top = order[0]
        let under = order.dropFirst().sorted { (rough[$0].midX, rough[$0].midY) < (rough[$1].midX, rough[$1].midY) }
        var out: [[CGRect]] = []
        for share in (items[top].isTall ? [0.55, 0.6, 0.65] : [0.4, 0.35, 0.3]) as [CGFloat] {
            for count in [2, 1] where count <= under.count {
                let h = (area.height * share).rounded(.up)
                var rects = items.map { _ in CGRect.zero }
                rects[top] = items[top].fit(CGRect(x: area.minX, y: area.minY, width: area.width, height: h))
                let each = (under.count + count - 1) / count
                let columns = stride(from: 0, to: under.count, by: each).map { start in
                    under[start..<min(start + each, under.count)].sorted { (rough[$0].midY, $0) < (rough[$1].midY, $1) }
                }
                let below = CGRect(x: area.minX, y: area.minY + h + gap, width: area.width, height: area.height - h - gap)
                let places = RoomPartShape.columns(columns, widths: columns.map { _ in nil }, in: below, gapX: gap, gapY: gap)
                for (index, slot) in places {
                    let wide = items[index].isTall ? min(slot.width, slot.height) : slot.width
                    rects[index] = items[index].fit(CGRect(x: slot.midX - wide / 2, y: slot.minY, width: wide, height: slot.height))
                }
                if fits(rects, items, page) { out.append(rects) }
            }
        }
        return out
    }

    /// All on the page, apart, large enough, and no panel wider than high.
    private static func fits(_ rects: [CGRect], _ items: [Item], _ page: CGSize, crowded: Bool = false) -> Bool {
        let whole = CGRect(origin: .zero, size: page).insetBy(dx: -1, dy: -1)
        for (index, rect) in rects.enumerated() {
            let item = items[index]
            if !whole.contains(rect) { return false }
            if item.isTall {
                if rect.width > rect.height + 1 || rect.width < min(least(item, page, crowded: crowded), rect.height) - 1 || rect.height < 260 { return false }
            } else if rect.width < item.least.width - 1 || rect.height < item.least.height - 1 { return false }
            for other in rects.dropFirst(index + 1) {
                let shared = rect.intersection(other)
                if !shared.isNull && shared.width > 1 && shared.height > 1 { return false }
            }
        }
        return true
    }
}
