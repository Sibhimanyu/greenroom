//
//  LabBarParts.swift
//
//  The pieces of a floating bar over a machine's picture, shared by the machine window's view controls and full screen's top
//  bar: a 28 pt button label (filled while on), the hairline between groups, the one pill style and the chip label. And the toolbar's glyph, filled while on.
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
    /// While on: the microphone's level, 0 to 1 (Talk).
    var level: Double?
    /// While on: three bars that move while the tester speaks (Listen). nil: none.
    var speaking: Bool?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, symbol: String, keys: String? = nil, on: Bool = false, menu: Bool = false,
         level: Double? = nil, speaking: Bool? = nil) {
        self.title = title; self.symbol = symbol; self.keys = keys; self.on = on; self.menu = menu
        self.level = level; self.speaking = speaking
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            Text(title).font(.system(size: 12, weight: .medium)).fixedSize()
            if on, let level {
                Capsule().fill(.white.opacity(0.35)).frame(width: 28, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(4, 28 * level), height: 4) }
                    .accessibilityHidden(true)
            }
            // Its room is kept while nobody speaks, so the bar does not change width with every word.
            if on, let speaking {
                LabSpeakingBars(speaking: speaking, reduceMotion: reduceMotion, color: .white).frame(width: 12, height: 14)
            }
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

/// The one floating pill: everything that floats over a picture or a page (notices, toasts, hints, bars) is this tall, this
/// round and in this type. A bar is `inset` around 28 pt items, which gives the same height.
enum LabPill {
    static let height: CGFloat = 36
    static let inset: CGFloat = 4
    static let padding: CGFloat = 14
    static let font = Font.system(size: 12, weight: .medium)
}

extension View {
    /// A pill of words (and small buttons). It grows only when its words wrap.
    func labPill(trailing: CGFloat = LabPill.padding, interactive: Bool = false) -> some View {
        font(LabPill.font)
            .padding(.leading, LabPill.padding).padding(.trailing, trailing).padding(.vertical, LabPill.inset)
            .frame(minHeight: LabPill.height)
            .greenroomGlass(in: Capsule(), interactive: interactive)
    }

    /// A row of 28 pt items as a pill.
    func labPillBar() -> some View {
        padding(LabPill.inset).frame(height: LabPill.height).greenroomGlass(in: Capsule(), interactive: true)
    }
}

/// A menu's label in a row under a picture (the player's speed, sound, show and heatmap).
struct LabChipLabel: View {
    /// nil: the symbol alone, when the row is narrow.
    let title: String?
    let symbol: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11))
            if let title { Text(title).font(LabPill.font).monospacedDigit().lineLimit(1) }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .contentShape(Capsule())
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
