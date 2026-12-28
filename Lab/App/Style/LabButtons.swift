//
//  LabButtons.swift
//
//  The one button: a pill. Sand at rest (white on a sand card), deep green for the main action, red for Stop and
//  anything that destroys, soft lime for a tool that is on. Menus wear the same pill (`labPillMenu`).
//

import SwiftUI

struct LabPillStyle: ButtonStyle {
    enum Kind { case quiet, white, main, stop, on, plain }
    enum Size {
        case large, medium, small, mini
        var height: CGFloat {
            switch self {
            case .large: return 44
            case .medium: return 38
            case .small: return 34
            case .mini: return 28
            }
        }
        var padding: CGFloat {
            switch self {
            case .large: return 20
            case .medium: return 17
            case .small: return 14
            case .mini: return 11
            }
        }
        var text: LabTextSize { self == .large || self == .medium ? .body : (self == .small ? .small : .caption) }
    }

    var kind: Kind = .quiet
    var size: Size = .large
    /// A round button round one icon.
    var round = false
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        Look(configuration: configuration, style: self)
    }

    private struct Look: View {
        let configuration: ButtonStyle.Configuration
        let style: LabPillStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.lab(style.size.text, .semibold))
                .lineLimit(1)
                .foregroundStyle(style.foreground)
                .padding(.horizontal, style.round ? 0 : style.size.padding)
                .frame(width: style.round ? style.size.height : nil)
                .frame(maxWidth: style.fullWidth ? .infinity : nil)
                .frame(height: style.size.height)
                .background(style.fill(hovering: hovering && enabled), in: Capsule())
                .contentShape(Capsule())
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.85 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .onHover { hovering = $0 }
        }
    }

    private var foreground: Color {
        switch kind {
        case .main, .stop: return LabColor.onAct
        case .on: return LabColor.liveText
        case .quiet, .white, .plain: return LabColor.ink
        }
    }

    private func fill(hovering: Bool) -> Color {
        switch kind {
        case .main: return LabColor.act.opacity(hovering ? 0.9 : 1)
        case .stop: return LabColor.red.opacity(hovering ? 0.9 : 1)
        case .on: return LabColor.liveSoft
        case .quiet: return hovering ? LabColor.quietDeep : LabColor.quiet
        case .white: return hovering ? LabColor.quietDeep : LabColor.surface
        case .plain: return hovering ? LabColor.quiet : .clear
        }
    }
}

extension ButtonStyle where Self == LabPillStyle {
    static func labPill(_ kind: LabPillStyle.Kind = .quiet, _ size: LabPillStyle.Size = .large,
                        round: Bool = false, fullWidth: Bool = false) -> LabPillStyle {
        LabPillStyle(kind: kind, size: size, round: round, fullWidth: fullWidth)
    }
}

extension View {
    /// A native menu (same items, same keys) drawn as a pill. Put it on the `Menu`.
    func labPillMenu(_ kind: LabPillStyle.Kind = .quiet, _ size: LabPillStyle.Size = .small, round: Bool = false) -> some View {
        menuStyle(.button).buttonStyle(LabPillStyle(kind: kind, size: size, round: round)).menuIndicator(.hidden).fixedSize()
    }
}

/// A menu button's words and its chevron: "Group: None ⌄".
struct LabMenuLabel: View {
    let title: String
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).labIcon(13) }
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").labIcon(10, .semibold)
        }
    }
}

/// An icon and words in a pill.
struct LabIconLabel: View {
    let title: String
    let symbol: String
    var iconSize: CGFloat = 14

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).labIcon(iconSize, .semibold)
            Text(title).lineLimit(1)
        }
    }
}
