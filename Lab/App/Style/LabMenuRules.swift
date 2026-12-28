//
//  LabMenuRules.swift
//
//  What a Lab menu is made of (`LabMenuRow`) and everything about it that needs no screen: where the card goes, which
//  row the arrows and a typed letter move to, saying a shared reason once, and what is left when a machine is away.
//  Tested in Lab/Tests/LabMenuRulesTests.swift.
//

import CoreGraphics
import Foundation

struct LabMenuRow: Identifiable {
    /// A slider in the card: `set(value, commit)`; commit is false while it is being dragged.
    struct Level {
        var value: Double?
        var set: (Double, Bool) -> Void
    }

    /// Stable from one reading of the rows to the next, so an open card keeps its place. Two rows never share one.
    var id: String
    var title: String
    var symbol: String? = nil
    /// Shown after the title, small: a key chord.
    var keys: String? = nil
    /// One of several: the chosen one is ticked. A press closes the menu.
    var checked: Bool? = nil
    /// A switch: a press flips it and the menu stays.
    var isOn: Bool? = nil
    var destructive = false
    /// A press that leaves the menu up.
    var isStaying = false
    /// Why it cannot run now, shown under the title. From the function that guards the action.
    var unavailable: String? = nil
    /// Cannot be pressed, and the reason is said elsewhere.
    var off = false
    /// Starts a new group, with a line above.
    var startsGroup = false
    /// Names the group this row starts.
    var heading: String? = nil
    /// A quiet line, not a choice.
    var note = false
    /// Tooltip.
    var help: String? = nil
    /// Stays even where only what works is shown (`LabMenuRules.working`).
    var always = false
    var level: Level? = nil
    /// Its own page, in the same card.
    var page: (() -> [LabMenuRow])? = nil
    var action: () -> Void = {}

    init(_ title: String, id: String? = nil, symbol: String? = nil, unavailable: String? = nil, help: String? = nil,
         action: @escaping () -> Void = {}) {
        self.id = id ?? title
        self.title = title
        self.symbol = symbol
        self.unavailable = unavailable
        self.help = help
        self.action = action
    }

    static func note(_ words: String, id: String? = nil) -> LabMenuRow {
        var row = LabMenuRow(words, id: id ?? "note-" + words)
        row.note = true
        return row
    }

    static func page(_ title: String, symbol: String? = nil, unavailable: String? = nil, rows: @escaping () -> [LabMenuRow]) -> LabMenuRow {
        var row = LabMenuRow(title, symbol: symbol, unavailable: unavailable)
        row.page = rows
        return row
    }

    static func choice(_ title: String, id: String? = nil, chosen: Bool, unavailable: String? = nil,
                       action: @escaping () -> Void) -> LabMenuRow {
        var row = LabMenuRow(title, id: id, unavailable: unavailable, action: action)
        row.checked = chosen
        return row
    }

    static func toggle(_ title: String, id: String? = nil, isOn: Bool, unavailable: String? = nil, help: String? = nil,
                       set: @escaping (Bool) -> Void) -> LabMenuRow {
        var row = LabMenuRow(title, id: id, unavailable: unavailable, help: help) { set(!isOn) }
        row.isOn = isOn
        return row
    }

    static func level(_ title: String, value: Double?, unavailable: String? = nil, set: @escaping (Double, Bool) -> Void) -> LabMenuRow {
        var row = LabMenuRow(title, unavailable: unavailable)
        row.level = Level(value: value, set: set)
        return row
    }

    /// A press can do something.
    var pressable: Bool { !note && !off && unavailable == nil }
    /// The arrows stop here.
    var lights: Bool { pressable }
}

enum LabMenuRules {
    // MARK: Groups

    /// Rows in groups: a line above each group but the first, its heading (if any) over it. Empty groups vanish.
    static func groups(_ groups: [(heading: String?, rows: [LabMenuRow])]) -> [LabMenuRow] {
        var out: [LabMenuRow] = []
        for group in groups where !group.rows.isEmpty {
            var rows = group.rows
            rows[0].startsGroup = !out.isEmpty
            rows[0].heading = group.heading
            out += rows
        }
        return out
    }

    static func groups(_ groups: [[LabMenuRow]]) -> [LabMenuRow] { self.groups(groups.map { (nil, $0) }) }

    private static func split(_ rows: [LabMenuRow]) -> [[LabMenuRow]] {
        rows.reduce(into: []) { out, row in
            if row.startsGroup || out.isEmpty { out.append([row]) } else { out[out.count - 1].append(row) }
        }
    }

    /// Where the rows of a group that cannot run all give one reason (two rows or more), it is said once under the
    /// group, not under each.
    static func reasonOnce(_ rows: [LabMenuRow]) -> [LabMenuRow] {
        // The whole list waiting for one thing: say it once for all of it.
        let choices = rows.filter { !$0.note }
        if choices.count > 1, let why = choices[0].unavailable, choices.allSatisfy({ $0.unavailable == why }) {
            return rows.map(silenced) + [.note(why, id: "why-all")]
        }
        return split(rows).flatMap { group -> [LabMenuRow] in
            let reasons = group.compactMap(\.unavailable)
            guard reasons.count > 1, let why = reasons.first, reasons.allSatisfy({ $0 == why }) else { return group }
            var out = group.map(silenced)
            out.append(.note(why, id: "why-\(group[0].id)"))
            return out
        }
    }

    private static func silenced(_ row: LabMenuRow) -> LabMenuRow {
        guard row.unavailable != nil else { return row }
        var quiet = row
        quiet.unavailable = nil
        quiet.off = true
        return quiet
    }

    /// Only what works now: rows with a reason go, and a page with nothing left to press goes with them.
    static func working(_ rows: [LabMenuRow]) -> [LabMenuRow] {
        let kept = split(rows).map { group -> [LabMenuRow] in
            group.compactMap { row -> LabMenuRow? in
                if row.always { return row }
                if row.unavailable != nil || row.off { return nil }
                guard let page = row.page else { return row }
                guard working(page()).contains(where: { $0.pressable }) else { return nil }
                var next = row
                next.page = { working(page()) }
                return next
            }
        }
        return groups(zip(split(rows), kept).map { (heading: $0.0.first?.heading, rows: $0.1) })
    }

    // MARK: Keys

    /// The row the up (-1) or down (+1) arrow lights, wrapping; nil when nothing can be.
    static func step(_ rows: [LabMenuRow], from lit: String?, by delta: Int) -> String? {
        let able = rows.filter(\.lights).map(\.id)
        guard !able.isEmpty else { return nil }
        guard let lit, let at = able.firstIndex(of: lit) else { return delta > 0 ? able.first : able.last }
        return able[(at + delta + able.count) % able.count]
    }

    /// The next row after the lit one whose title starts with `letter`.
    static func find(_ rows: [LabMenuRow], from lit: String?, letter: String) -> String? {
        let letter = letter.lowercased()
        guard !letter.isEmpty, !rows.isEmpty else { return nil }
        let start = (rows.firstIndex { $0.id == lit } ?? -1) + 1
        return (0..<rows.count).map { rows[(start + $0) % rows.count] }
            .first { $0.lights && $0.title.lowercased().hasPrefix(letter) }?.id
    }

    // MARK: Place

    static let margin: CGFloat = 8
    static let gap: CGFloat = 6
    /// Under this much room on both sides of its button, the card covers the button and takes the window's height.
    static let tight: CGFloat = 220
    static let minWidth: CGFloat = 200
    static let maxWidth: CGFloat = 360

    /// Under the anchor with their left edges in line; flipped where it would cross the window's edge; never outside
    /// the window, and no taller than the room there is (it scrolls). `above` prefers over the anchor.
    static func place(anchor: CGRect, size: CGSize, window: CGSize, above: Bool = false) -> CGRect {
        let width = min(size.width, window.width - margin * 2)
        var x = anchor.minX
        if x + width > window.width - margin { x = anchor.maxX - width }
        x = max(margin, min(x, window.width - margin - width))

        let tall = min(size.height, window.height - margin * 2)
        let below = window.height - margin - (anchor.maxY + gap)
        let over = anchor.minY - gap - margin
        let wantsOver = above ? (over >= tall || over >= below) : (below < tall && over > below)
        var height = min(tall, max(0, wantsOver ? over : below))
        var y = wantsOver ? anchor.minY - gap - height : anchor.maxY + gap
        if height < min(tall, tight) {
            height = tall
            y = max(margin, min(y, window.height - margin - height))
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
