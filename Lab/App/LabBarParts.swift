//
//  LabBarParts.swift
//
//  The pieces of a floating bar over a machine's picture, shared by the machine window's view controls and full screen's top
//  bar: a button label (soft lime while on), the hairline between groups, the one pill style and the chip label. And the
//  top bar's tool glyph and its button style, lit while what it stands for is on.
//
import SwiftUI

struct LabBarLabel: View {
    let title: String
    let symbol: String
    /// The key that does the same, shown small after the title.
    var keys: String?
    var on = false
    /// The one main action on the bar.
    var main = false
    /// Opens a menu: a small chevron says so.
    var menu = false
    /// While on: the microphone's level, 0 to 1 (Talk).
    var level: Double?
    /// While on: three bars that move while the tester speaks (Listen). nil: none.
    var speaking: Bool?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, symbol: String, keys: String? = nil, on: Bool = false, menu: Bool = false, main: Bool = false,
         level: Double? = nil, speaking: Bool? = nil) {
        self.title = title; self.symbol = symbol; self.keys = keys; self.on = on; self.menu = menu
        self.level = level; self.speaking = speaking; self.main = main
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).labIcon(12, .semibold).accessibilityHidden(true)
            Text(title).font(.lab(.small, .semibold)).fixedSize()
            if on, let level {
                Capsule().fill(LabColor.liveText.opacity(0.25)).frame(width: 28, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(LabColor.liveText).frame(width: max(4, 28 * level), height: 4) }
                    .accessibilityHidden(true)
            }
            // Its room is kept while nobody speaks, so the bar does not change width with every word.
            if on, let speaking {
                LabSpeakingBars(speaking: speaking, reduceMotion: reduceMotion, color: LabColor.liveText).frame(width: 12, height: 14)
            }
            if let keys { Text(keys).font(.lab(.caption)).opacity(0.6) }
            if menu { Image(systemName: "chevron.up.chevron.down").labIcon(9, .semibold).opacity(0.6).accessibilityHidden(true) }
        }
        .foregroundStyle(main ? LabColor.onAct : on ? LabColor.liveText : LabColor.ink)
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Capsule().fill(main ? LabColor.act.opacity(hovering ? 0.9 : 1) : on ? LabColor.liveSoft : hovering ? LabColor.quiet : .clear))
        .contentShape(Capsule())
        .labHandCursor(hovering: $hovering)
    }
}

struct LabBarDivider: View {
    var body: some View {
        Rectangle().fill(LabColor.line).frame(width: 1, height: 22).padding(.horizontal, 3).accessibilityHidden(true)
    }
}

/// The one floating pill: everything that floats over a picture or a page (notices, toasts, hints, bars) is this tall, this
/// round and in this type. A bar is `inset` around 34 pt items, which gives the same height.
enum LabPill {
    static let height: CGFloat = 42
    static let inset: CGFloat = 4
    static let padding: CGFloat = 16
    static var font: Font { .lab(.small, .semibold) }
}

extension View {
    /// A pill of words (and small buttons). It grows only when its words wrap.
    func labPill(trailing: CGFloat = LabPill.padding) -> some View {
        font(LabPill.font)
            .foregroundStyle(LabColor.ink)
            .padding(.leading, LabPill.padding).padding(.trailing, trailing).padding(.vertical, LabPill.inset)
            .frame(minHeight: LabPill.height)
            .labFloating()
    }

    /// A row of 34 pt items as a pill.
    func labPillBar() -> some View {
        padding(LabPill.inset).frame(height: LabPill.height).labFloating()
    }
}

/// A menu's label in a row under a picture (the player's speed, sound, show and heatmap).
struct LabChipLabel: View {
    /// nil: the symbol alone, when the row is narrow.
    let title: String?
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).labIcon(12)
            if let title { Text(title).font(LabPill.font).monospacedDigit().lineLimit(1) }
        }
        .foregroundStyle(LabColor.ink)
        .padding(.horizontal, 13).frame(height: 34)
        .background(Capsule().fill(LabColor.quiet))
        .contentShape(Capsule())
    }
}

/// A top bar tool's glyph: lit while what it stands for is on.
struct LabToolLabel: View {
    let title: String
    let symbol: String
    var on = false
    var fill = LabColor.surface

    init(_ title: String, _ symbol: String, on: Bool = false, fill: Color = LabColor.surface) {
        self.title = title; self.symbol = symbol; self.on = on; self.fill = fill
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).labIcon(15)
                .foregroundStyle(!on ? LabColor.ink : fill == LabColor.surface ? LabColor.liveText : LabColor.onAct)
                .frame(width: 40, height: 38)
                .background { if on { Capsule().fill(fill) } }
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(title)
    }
}

/// A tool in a sand group: a quiet highlight under the pointer.
struct LabToolStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Cell(configuration: configuration) }

    private struct Cell: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .background(Capsule().fill(configuration.isPressed ? LabColor.quietDeep
                                           : hovering && enabled ? LabColor.surface.opacity(0.7) : .clear))
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    /// Tools that belong together, on one sand capsule.
    func labToolGroup() -> some View {
        buttonStyle(LabToolStyle()).menuStyle(.button).menuIndicator(.hidden)
            .padding(3).background(LabColor.quiet, in: Capsule()).fixedSize()
    }
}
