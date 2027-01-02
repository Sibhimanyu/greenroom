//
//  RoomsMenuCard.swift
//  Greenroom Rooms
//
//  The rooms menu as drawn (day-26 short menus): 44 pt rows, pick rows whose choices replace them in the same
//  card, segments, switches. As wide as its longest line, at most 400 tall, clear of the window's buttons.
//

import AppKit
import SwiftUI

/// The longest line of a menu, measured with the menu's own type.
enum RoomsMenuMeasure {
    static func text(_ words: String, _ size: RoomsTextSize = .body, weight: CGFloat = 600) -> CGFloat {
        let font = RoomsFont.named(size.rawValue, weight: weight) as NSFont
        return (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    static func width(header: [String], rows: [RoomsMenuRow]) -> CGFloat {
        // The card's padding and the row's, and the row's gap before its spacer: without it the longest line was cut.
        let frame: CGFloat = 40 + RoomsSpace.x2
        var longest = header.map { text($0, .small) + 12 }.max() ?? 0
        func take(_ rows: [RoomsMenuRow], question: String?) {
            let ticks: CGFloat = rows.contains { $0.isChosen != nil } ? 28 : 0
            if let question { longest = max(longest, text(question) + 28) }
            for row in rows {
                if let segments = row.segments {
                    let widest = segments.map { text($0.title, .small) }.max() ?? 0
                    longest = max(longest, CGFloat(segments.count) * (widest + 24), text(row.title, .small))
                    continue
                }
                var line = text(row.title) + ticks
                if row.icon != nil || row.leading != nil { line += 30 }
                if row.accessory != nil { line += row.accessoryWidth + 16 }
                if row.isOn != nil { line += 54 }
                if let why = row.unavailable { line = max(line, text(why, .small, weight: 450)) }
                if let choices = row.choices {
                    let answers = row.lazy ? [row.answer ?? ""] : choices.rows().map(\.title) + [row.answer ?? ""]
                    line += 36 + (answers.map { text($0, weight: 450) }.max() ?? 0)
                    take(choices.rows(), question: row.title)
                } else if let answer = row.answer {
                    line += 36 + text(answer, weight: 450)
                }
                longest = max(longest, line)
            }
        }
        take(rows, question: nil)
        return CGFloat(RoomMenuRules.width(longest: Double(longest + frame)))
    }
}

struct RoomsMenuLayer: View {
    @ObservedObject private var menus = RoomsMenus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.roomsSolid) private var still   // off-screen pictures
    @Environment(\.roomsWindowDots) private var dots
    @State private var place = RoomsWindowBox()

    /// Only the menu opened in this window.
    private var mine: RoomsMenus.Open? {
        guard let open = menus.open else { return nil }
        if let there = open.window, let here = place.window, there !== here { return nil }
        return open
    }

    var body: some View {
        GeometryReader { space in
            let origin = space.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                if let open = mine {
                    // A press anywhere else only closes the menu.
                    Color.clear.contentShape(Rectangle()).onTapGesture { menus.close() }.accessibilityHidden(true)
                    let rows = menus.shown(open)
                    let at = RoomMenuRules.place(anchor: open.anchor.offsetBy(dx: -origin.x, dy: -origin.y),
                                                 width: Double(open.width),
                                                 height: Double(RoomsMenuCard.height(open, rows: rows, page: menus.page)),
                                                 window: space.size, buttons: dots || hasButtons,
                                                 whole: rows.allSatisfy { $0.isChosen == nil && $0.choices == nil
                                                     && $0.segments == nil && $0.isOn == nil })
                    RoomsMenuCard(open: open, rows: rows, page: menus.page, width: at.width, height: at.height)
                        .offset(x: at.minX, y: at.minY)
                        .id(open.id)
                        .transition(still ? .identity : reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(still ? nil : .easeOut(duration: 0.16), value: menus.open?.id)
            .animation(still || reduceMotion ? nil : .easeOut(duration: 0.16), value: menus.page)
        }
        .background(RoomsWindowReader(box: place))
        // In a panel over other apps the menu has the keyboard only while it is open.
        .onChange(of: mine != nil) { _, open in (place.window as? RoomsPressPanel)?.needsKeys("menu", open) }
        .allowsHitTesting(mine != nil)
    }

    private var hasButtons: Bool {
        guard let window = place.window, window.styleMask.contains(.titled) else { return false }
        return window.standardWindowButton(.closeButton)?.isHidden == false
    }
}

struct RoomsMenuCard: View {
    static func height(_ open: RoomsMenus.Open, rows: [RoomsMenuRow], page: String?) -> CGFloat {
        var total = RoomMenuRules.padding * 2
        // The back row and its line, or the header.
        if page != nil { total += RoomMenuRules.row + RoomMenuRules.line }
        else if !open.header.isEmpty { total += Double(open.header.count) * 20 + 6 + RoomMenuRules.line }
        for (index, row) in rows.enumerated() {
            if row.startsGroup && index > 0 { total += RoomMenuRules.line }
            if row.heading != nil { total += RoomMenuRules.heading }
            if let segments = row.segments {
                if !row.title.isEmpty { total += RoomMenuRules.heading }
                total += (segments.contains { $0.drawing != nil } ? RoomMenuRules.drawnSegments : RoomMenuRules.row) + RoomMenuRules.afterSegments
            } else {
                total += row.unavailable == nil ? RoomMenuRules.row : RoomMenuRules.tallRow
            }
        }
        return CGFloat(total)
    }

    let open: RoomsMenus.Open
    let rows: [RoomsMenuRow]
    let page: String?
    let width: CGFloat
    let height: CGFloat
    /// One row that can be ticked gives every row the tick's space, so their words line up.
    private var ticks: Bool { rows.contains { $0.isChosen != nil } }
    private var holds: Bool { rows.contains(where: \.pinned) }
    @State private var lit: Int?
    @State private var monitor: Any?
    @AccessibilityFocusState private var spoken: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if holds { top.padding(.horizontal, RoomsSpace.x2).padding(.top, Self.edge) }
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !holds { top }
                        list(pinned: false)
                    }
                    .padding(.horizontal, RoomsSpace.x2)
                    .padding(.bottom, holds ? 0 : Self.edge)
                    .padding(.top, holds ? 0 : Self.edge)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: lit) { _, now in if let now { scroll.scrollTo(now) } }
            }
            if holds {
                VStack(alignment: .leading, spacing: 0) { list(pinned: true) }
                    .padding(.horizontal, RoomsSpace.x2).padding(.bottom, Self.edge)
            }
        }
        .frame(width: width, height: height)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .shadow(color: Brand.shadow, radius: 20, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(open.name)
        .accessibilityAddTraits(.isModal)
        // Another page starts at its own top, with nothing lit.
        .onChange(of: page) { was, now in
            lit = now == nil ? open.rows.firstIndex { $0.id == was } : nil
            spoken = true
        }
        .onAppear {
            spoken = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                MainActor.assumeIsolated { roomsKeyIsFor(event, window: open.window) && key(event) ? nil : event }
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    /// Above the first row and under the last.
    private static let edge = CGFloat(RoomMenuRules.padding)

    @ViewBuilder private var top: some View {
        if let page, let question = open.rows.first(where: { $0.id == page })?.title {
            Button { RoomsMenus.shared.page = nil } label: {
                HStack(spacing: RoomsSpace.x2) {
                    Image(systemName: "chevron.left").font(.rooms(.small, .semibold)).imageScale(.small)
                        .foregroundStyle(Brand.muted)
                    Text(question).font(.rooms(.body, .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, RoomsSpace.x3)
                .frame(height: CGFloat(RoomMenuRules.row))
                .contentShape(Rectangle())
            }
            .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.smallTile))
            .accessibilityLabel("Back, \(question)")
            .accessibilityFocused($spoken)
            line
        } else if !open.header.isEmpty {
            header
        }
    }

    private func list(pinned: Bool) -> some View {
        ForEach(Array(rows.enumerated()).filter { $0.element.pinned == pinned }, id: \.element.id) { index, item in
            if item.startsGroup && index > 0 { line }
            if let words = item.heading { caption(words) }
            row(item, index).id(index)
        }
    }

    private func caption(_ words: String) -> some View {
        Text(words).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1).accessibilityAddTraits(.isHeader)
            .padding(.horizontal, RoomsSpace.x3).frame(height: CGFloat(RoomMenuRules.heading), alignment: .leading)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(open.header.enumerated()), id: \.offset) { index, words in
                Text(words).font(.rooms(.small, index == 0 ? .semibold : .regular))
                    .foregroundStyle(index == 0 ? Brand.ink : Brand.muted)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(height: 20)
            }
            line
        }
        .padding(.horizontal, RoomsSpace.x3)
        .padding(.top, 6)
    }

    private var line: some View {
        Rectangle().fill(Brand.line).frame(height: 1).padding(.vertical, CGFloat(RoomMenuRules.line - 1) / 2).accessibilityHidden(true)
    }

    @ViewBuilder private func row(_ item: RoomsMenuRow, _ index: Int) -> some View {
        if let segments = item.segments {
            VStack(alignment: .leading, spacing: 0) {
                if !item.title.isEmpty { caption(item.title) }
                RoomsSegments(items: segments, fills: true).padding(.horizontal, RoomsSpace.x1)
                    .frame(height: CGFloat(segments.contains { $0.drawing != nil } ? RoomMenuRules.drawnSegments : RoomMenuRules.row))
                    .padding(.bottom, CGFloat(RoomMenuRules.afterSegments))
            }
            .background(lit == index ? Brand.quiet : Color.clear,
                        in: RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous))
            .onHover { if $0 { lit = index } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.title)
        } else {
            rowButton(item, index)
        }
    }

    private func rowButton(_ item: RoomsMenuRow, _ index: Int) -> some View {
        Button { pick(item) } label: {
            HStack(spacing: RoomsSpace.x2) {
                if ticks {
                    RoomsIcon(RoomsSymbol.check, small: true).opacity(item.isChosen == true ? 1 : 0)
                }
                if let icon = item.icon { RoomsIcon(icon) }
                if let leading = item.leading { leading }
                // An answer with no choices behind it leads to a page: drawn the same.
                if item.choices != nil || item.answer != nil {
                    RoomsPickLine(question: item.title, answer: item.answer ?? "", accessory: item.accessory)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        // Beside a meter there is less room than the usual mic's name needs: a little smaller, not cut.
                        Text(item.title).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                            .minimumScaleFactor(item.accessory == nil ? 1 : 0.9)
                        if let why = item.unavailable {
                            Text(why).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                        }
                    }
                    // Beside a meter the name takes the room itself: a spacer would cost it one more gap.
                    .frame(maxWidth: item.accessory == nil ? nil : .infinity, alignment: .leading)
                    if item.accessory == nil { Spacer(minLength: 0) }
                    if let accessory = item.accessory { accessory.fixedSize() }
                    if let isOn = item.isOn { RoomsSwitchKnob(isOn: isOn) }
                }
            }
            .foregroundStyle(item.unavailable != nil ? Brand.muted : item.destructive ? Brand.red : Brand.ink)
            .padding(.horizontal, RoomsSpace.x3)
            .frame(height: CGFloat(item.unavailable == nil ? RoomMenuRules.row : RoomMenuRules.tallRow))
            .background(lit == index ? Brand.quiet : Color.clear,
                        in: RoundedRectangle(cornerRadius: RoomsCorner.smallTile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { lit = index } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, item.answer ?? item.unavailable ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(item.isOn.map { $0 ? "on" : "off" } ?? "")
        .accessibilityAddTraits(item.isChosen == true ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick(item) }
        .accessibilityFocused($spoken, when: index == 0 && page == nil)
    }

    private func pick(_ item: RoomsMenuRow) {
        let menus = RoomsMenus.shared
        guard item.unavailable == nil else { return }
        if item.choices != nil { menus.page = item.id; return }
        if item.isOn != nil || item.stays { return item.action() }
        // Picked from a pick row's choices: back to the short menu, which shows the new answer.
        if menus.page != nil && item.isChosen != nil {
            item.action()
            menus.page = nil
            return
        }
        menus.close()
        item.action()
    }

    /// The next or the one before of a segments row.
    private func step(_ segments: [RoomsSegments.Item], by: Int) {
        let now = segments.firstIndex(where: \.isChosen)
        let next = now.map { ($0 + by + segments.count) % segments.count } ?? 0
        segments[next].action()
    }

    private func key(_ event: NSEvent) -> Bool {
        let menus = RoomsMenus.shared
        guard !event.modifierFlags.contains(.command), let open = menus.open else { return false }
        // Read now: this was made when the card came up.
        let rows = menus.shown(open)
        let count = rows.count
        guard count > 0 else { return false }
        let row = lit.flatMap { rows.indices.contains($0) ? rows[$0] : nil }
        switch event.keyCode {
        case 53: if menus.page != nil { menus.page = nil } else { menus.close() }  // Escape
        case 48: menus.close()                                                    // Tab
        case 125: lit = ((lit ?? -1) + 1) % count                                 // down
        case 126: lit = ((lit ?? count) + count - 1) % count                      // up
        case 123:                                                                 // left
            if let segments = row?.segments { step(segments, by: -1) } else { menus.page = nil }
        case 124:                                                                 // right
            if let segments = row?.segments { step(segments, by: 1) } else if let row, row.choices != nil { pick(row) }
        case 36, 76, 49:
            if let segments = row?.segments { step(segments, by: 1) } else if let row { pick(row) }
        default:
            guard let letter = event.charactersIgnoringModifiers?.lowercased(), !letter.isEmpty else { return false }
            let start = (lit ?? -1) + 1
            if let found = (0..<count).map({ (start + $0) % count })
                .first(where: { rows[$0].title.lowercased().hasPrefix(letter) }) { lit = found }
        }
        return true
    }
}

private extension View {
    /// Marks one row as where VoiceOver starts.
    @ViewBuilder func accessibilityFocused(_ binding: AccessibilityFocusState<Bool>.Binding, when first: Bool) -> some View {
        if first { accessibilityFocused(binding) } else { self }
    }
}
