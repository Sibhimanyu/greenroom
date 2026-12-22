//
//  LabBarParts.swift
//
//  The pieces of a floating bar over a machine's picture, shared by the machine window's view controls and full screen's top
//  bar: a 28 pt button label (filled while on) and the hairline between groups. And the toolbar's glyph, filled while on.
//
import SwiftUI

struct LabBarLabel: View {
    let title: String
    let symbol: String
    /// The key that does the same, shown small after the title.
    var keys: String?
    var on = false
    /// Opens a menu: a small chevron says so.
    var menu = false
    @State private var hovering = false

    init(_ title: String, symbol: String, keys: String? = nil, on: Bool = false, menu: Bool = false) {
        self.title = title; self.symbol = symbol; self.keys = keys; self.on = on; self.menu = menu
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            Text(title).font(.system(size: 12, weight: .medium))
            if let keys { Text(keys).font(.system(size: 11)).opacity(0.6) }
            if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).opacity(0.6).accessibilityHidden(true) }
        }
        .foregroundStyle(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(on ? Brand.buttonFill : Color.primary.opacity(hovering ? 0.14 : 0)))
        .contentShape(Capsule())
        .labHandCursor(hovering: $hovering)
    }
}

struct LabBarDivider: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 16).padding(.horizontal, 2).accessibilityHidden(true)
    }
}

/// A toolbar item's glyph: filled and white while what it stands for is on.
struct LabToolLabel: View {
    let title: String
    let symbol: String
    var on = false
    var fill = Brand.buttonFill

    init(_ title: String, _ symbol: String, on: Bool = false, fill: Color = Brand.buttonFill) {
        self.title = title; self.symbol = symbol; self.on = on; self.fill = fill
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                .frame(width: 26, height: 24)
                .background { if on { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill) } }
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(title)
    }
}
