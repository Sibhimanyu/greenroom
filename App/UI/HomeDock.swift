//
//  HomeDock.swift
//  Greenroom
//
//  The small views Home's dock is made of (face, button style, chip flow, mini meters).
//  Split out of HomeView.swift; behaviour unchanged.
//
import SwiftUI

// MARK: - Pieces

extension View {
    /// A dock button that opens a menu.
    func dockMenu() -> some View {
        self.menuStyle(.button)
            .buttonStyle(DockButtonStyle())
            .menuIndicator(.hidden)
    }
}

/// Watches the microphone monitor on its own, so a level change redraws these
/// bars and nothing else. Drawn only once a tap is genuinely running.
struct LiveMiniMeter: View {
    @ObservedObject var monitor: MicLevelMonitor

    var body: some View {
        if monitor.isRunning { MiniMeter(level: monitor.level) }
    }
}

/// The microphone's level as four thin bars, only drawn while there is a level
/// to read.
struct MiniMeter: View {
    let level: Double

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                let weight = [0.55, 1.0, 0.8, 0.45][index]
                Capsule()
                    .fill(Brand.green)
                    .frame(width: 2, height: 3 + 9 * min(1, level * weight * 1.4))
            }
        }
        .frame(height: 12, alignment: .bottom)
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

/// Wraps its children onto as many rows as the width needs, left-aligned.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in rows.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, widest, y + rowHeight)
    }
}

/// A dock button: no box at rest, a soft wash under the pointer, the orb
/// lifts 1pt. Under Reduce Motion only the wash changes.
struct DockButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DockBody(configuration: configuration)
    }

    struct DockBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .environment(\.dockLift, hovering && enabled && !reduceMotion)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.quaternary.opacity(hovering && enabled ? 1 : 0))
                }
                .opacity(enabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

struct DockLiftKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var dockLift: Bool {
        get { self[DockLiftKey.self] }
        set { self[DockLiftKey.self] = newValue }
    }
}

/// The face of a dock button: orb and value, the whole cell clickable.
struct DockFace: View {
    let symbol: String
    var symbolBadge: String?
    let value: String
    var lit = false
    var warn = false
    var meter: MicLevelMonitor?
    @Environment(\.dockLift) private var lift

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(lit ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.quaternary))
                    .frame(width: 36, height: 34)
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(lit ? Color.white : Color.primary)
                            .symbolBadge(symbolBadge, size: 9)
                    }
                if warn {
                    Circle().fill(Brand.net)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .offset(x: 3, y: -3)
                }
            }
            .offset(y: lift ? -1 : 0)
            HStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(warn ? Brand.netText : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .truncationMode(.middle)
                if let meter { LiveMiniMeter(monitor: meter) }
            }
            .padding(.horizontal, 3)
        }
        .padding(.top, 4)
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// R25.1: the preview's mode for the run of the app. Not saved: every launch opens on Meeting.
