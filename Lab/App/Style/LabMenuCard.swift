//
//  LabMenuCard.swift
//
//  The Lab menu as drawn: 36 pt rows (taller with a reason), pages that replace the rows in the same card, switches,
//  sliders. As wide as its longest line, no taller than the window has room for.
//

import AppKit
import SwiftUI

/// The longest line of a menu, measured with the menu's own type.
enum LabMenuMeasure {
    static func text(_ words: String, _ size: LabTextSize = .small, weight: CGFloat = 600) -> CGFloat {
        (words as NSString).size(withAttributes: [.font: LabFont.named(size.rawValue, weight: weight)]).width.rounded(.up)
    }

    /// Over the menu and each of its pages, so the card does not jump from page to page. Reasons and notes wrap.
    static func width(_ rows: [LabMenuRow]) -> CGFloat {
        var longest: CGFloat = 0
        func take(_ rows: [LabMenuRow], question: String?) {
            // The card's padding and the row's.
            let frame: CGFloat = 36
            let ticks: CGFloat = rows.contains { $0.checked != nil } ? 22 : 0
            if let question { longest = max(longest, text(question) + 22 + frame) }
            for row in rows where !row.note {
                var line = text(row.title) + ticks + frame
                if row.symbol != nil { line += 26 }
                if let keys = row.keys { line += text(keys, .caption) + 16 }
                if row.isOn != nil { line += 46 }
                if row.page != nil { line += 24 }
                if row.level != nil { line = max(line, 250) }
                longest = max(longest, line)
                if let page = row.page { take(page(), question: row.title) }
            }
        }
        take(rows, question: nil)
        return min(LabMenuRules.maxWidth, max(LabMenuRules.minWidth, longest + 6))
    }
}

/// Puts the one card where `LabMenuRules.place` says, sized by what is in it.
private struct LabMenuPlace: Layout {
    let anchor: CGRect
    let above: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for card in subviews {
            let ideal = card.sizeThatFits(.unspecified)
            let at = LabMenuRules.place(anchor: anchor, size: ideal, window: bounds.size, above: above)
            card.place(at: CGPoint(x: bounds.minX + at.minX, y: bounds.minY + at.minY), proposal: ProposedViewSize(at.size))
        }
    }
}

struct LabMenuLayer: View {
    @ObservedObject var menus: LabMenus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ZStack {
            if let open = menus.open {
                // A press anywhere else only closes the menu.
                Color.clear.contentShape(Rectangle()).onTapGesture { menus.close() }.accessibilityHidden(true)
                LabMenuPlace(anchor: open.anchor, above: open.above) {
                    LabMenuCard(menus: menus, open: open)
                }
                .opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : 6)
                .onAppear { withAnimation(.easeOut(duration: 0.14)) { shown = true } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .labBase()
    }
}

struct LabMenuCard: View {
    @ObservedObject var menus: LabMenus
    let open: LabMenus.Open
    @AccessibilityFocusState private var spoken: Bool

    var body: some View {
        Group {
            switch open.content {
            case .view(let content):
                ScrollView(.vertical) { content() }.scrollBounceBehavior(.basedOnSize)
            case .rows(let root):
                // Read again twice a second: apps, outputs, levels and states change under an open card.
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in list(root: root()) }
            }
        }
        .background(LabColor.surface, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LabColor.line, lineWidth: 1))
        .shadow(color: LabColor.shadow, radius: 18, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(open.name)
        .accessibilityAddTraits(.isModal)
        .accessibilityFocused($spoken)
        .onAppear { spoken = true }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous) }

    private func list(root: [LabMenuRow]) -> some View {
        var rows = root
        var title: String?
        for id in menus.path {
            guard let row = rows.first(where: { $0.id == id }), let page = row.page else { break }
            title = row.title
            rows = page()
        }
        let ticks = rows.contains { $0.checked != nil }
        return ScrollViewReader { scroll in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if let title {
                        back(title)
                        line
                    }
                    ForEach(rows) { row in
                        if row.startsGroup && row.id != rows.first?.id { line }
                        if let heading = row.heading { caption(heading) }
                        LabMenuRowView(menus: menus, row: row, ticks: ticks, lit: menus.lit == row.id).id(row.id)
                    }
                }
                .padding(6)
                .frame(width: LabMenuMeasure.width(root))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: menus.lit) { _, now in if let now { scroll.scrollTo(now) } }
        }
    }

    private func back(_ title: String) -> some View {
        Button { menus.back() } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left").labIcon(11, .semibold).foregroundStyle(LabColor.muted)
                Text(title).font(.lab(.small, .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back, \(title)")
    }

    private func caption(_ words: String) -> some View {
        Text(words).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).lineLimit(1)
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private var line: some View {
        Rectangle().fill(LabColor.line).frame(height: 1).padding(.horizontal, 4).padding(.vertical, 5).accessibilityHidden(true)
    }
}

private struct LabMenuRowView: View {
    let menus: LabMenus
    let row: LabMenuRow
    let ticks: Bool
    let lit: Bool

    var body: some View {
        if row.note {
            Text(row.title).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 5)
        } else if let level = row.level {
            LabMenuLevelRow(row: row, level: level)
                .background(highlight)
                .onHover { if $0 && row.lights { menus.lit = row.id } }
        } else {
            button
        }
    }

    private var highlight: some View {
        RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous).fill(lit ? LabColor.quiet : .clear)
    }

    private var ink: Color { !row.pressable ? LabColor.muted : row.destructive ? LabColor.red : LabColor.ink }

    private var button: some View {
        Button { menus.pick(row) } label: {
            HStack(spacing: 8) {
                if ticks { Image(systemName: "checkmark").labIcon(11, .bold).frame(width: 14).opacity(row.checked == true ? 1 : 0) }
                if let symbol = row.symbol { Image(systemName: symbol).labIcon(12).frame(width: 18) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.lab(.small, .semibold)).lineLimit(1).truncationMode(.middle)
                    if let why = row.unavailable {
                        Text(why).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let keys = row.keys { Text(keys).font(.lab(.caption)).foregroundStyle(LabColor.muted) }
                if let isOn = row.isOn { knob(isOn) }
                if row.page != nil { Image(systemName: "chevron.right").labIcon(10, .semibold).foregroundStyle(LabColor.muted) }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 10).padding(.vertical, row.unavailable == nil ? 0 : 6)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(highlight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { menus.lit = row.pressable ? row.id : nil } }
        .help(row.unavailable ?? row.help ?? "")
        .disabled(!row.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.title, row.unavailable ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(row.isOn.map { $0 ? "on" : "off" } ?? (row.page != nil ? "submenu" : ""))
        .accessibilityAddTraits(row.checked == true ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { menus.pick(row) }
    }

    private func knob(_ isOn: Bool) -> some View {
        Capsule(style: .circular)
            .fill(isOn ? LabColor.act : LabColor.surface)
            .overlay(Capsule(style: .circular).strokeBorder(isOn ? LabColor.act : LabColor.controlLine, lineWidth: 1.5))
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(isOn ? LabColor.onAct : LabColor.controlLine).padding(3.5)
            }
            .frame(width: 34, height: 20)
    }
}

/// A title, the value and a slider. While it is dragged its own value shows, and it sends at the usual pace.
private struct LabMenuLevelRow: View {
    let row: LabMenuRow
    let level: LabMenuRow.Level
    @State private var dragging: Double?
    @State private var lastSent = Date.distantPast

    var body: some View {
        let value = dragging ?? level.value
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.title).font(.lab(.small, .semibold))
                Spacer()
                Text(value.map(LabLevelRules.percent) ?? "").font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
            }
            Slider(value: Binding(get: { value ?? 0 }, set: { new in
                dragging = new
                if Date().timeIntervalSince(lastSent) >= LabLevelRules.sendInterval { lastSent = Date(); level.set(new, false) }
            }), in: 0...1) { editing in
                if !editing, let new = dragging { dragging = nil; level.set(new, true) }
            }
            .controlSize(.small)
            .disabled(row.unavailable != nil)
            .accessibilityLabel(row.title)
            if let why = row.unavailable {
                Text(why).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}
