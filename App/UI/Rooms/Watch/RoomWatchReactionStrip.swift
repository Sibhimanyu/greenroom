//
//  RoomWatchReactionStrip.swift
//  Greenroom Rooms
//
//  The reactions along the Watch page's line: one soft green shape, all emoji together. Point at it, or move along it
//  with the arrows, to read what came at a moment; press to go there. It is shown only to whoever has the recording
//  on this Mac.
//

import SwiftUI

/// The small press in the pill that opens and shuts the graph, with how many there were.
struct RoomWatchReactionsButton: View {
    let reactions: [RoomWatchReaction]
    @Binding var open: Bool

    var body: some View {
        let count = RoomWatchReactionRules.total(reactions)
        return Button { open.toggle() } label: {
            HStack(spacing: RoomsSpace.x1) {
                RoomsIcon("face.smiling")
                Text("\(count)").font(.rooms(.small, .semibold)).monospacedDigit()
            }
            .fixedSize()
            .padding(.horizontal, RoomsSpace.x2)
            .frame(minHeight: 34)
            .background(open ? Brand.quiet : .clear, in: Capsule())
        }
        .buttonStyle(RoomsHoverStyle())
        .accessibilityLabel("Reactions, \(count)")
        .accessibilityValue(open ? "Shown" : "Hidden")
        .accessibilityAddTraits(open ? .isSelected : [])
        .roomsTip(open ? "Hide reactions" : "Show reactions", above: true)
    }
}

/// The graph above the pill, as wide as the line it is put on: a peak sits over its moment.
struct RoomWatchReactionsAbove: ViewModifier {
    let reactions: [RoomWatchReaction]
    let total: Double
    let open: Bool
    let seek: (Double) -> Void
    @Binding var focused: Bool
    var pointer: Double?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if open && total > 0 && !reactions.isEmpty {
                RoomWatchReactionStrip(reactions: reactions, total: total, seek: seek, focused: $focused, pointer: pointer)
                    .frame(height: RoomWatchReactionStrip.height)
                    // The line is 30 high in a pill of 60: 15 to the pill\u{2019}s top, and a little air.
                    .offset(y: -(RoomWatchReactionStrip.height + 19))
                    .onDisappear { focused = false }
            }
        }
    }
}

struct RoomWatchReactionStrip: View {
    static let height: CGFloat = 40

    let reactions: [RoomWatchReaction]
    let total: Double
    let seek: (Double) -> Void
    @Binding var focused: Bool
    /// A render's pointer, in seconds.
    var pointer: Double? = nil

    @State private var under: Double?
    @FocusState private var hasKeys: Bool

    private var shown: Double? { under ?? pointer }

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.surface)
                    .shadow(color: Brand.shadow, radius: 10, y: 5)
                RoomReactionShape(heights: RoomWatchReactionRules.shape(reactions, total: total))
                    .fill(Brand.green.opacity(0.7))
                    .padding(.top, 5)
                if let shown {
                    Rectangle().fill(Brand.ink)
                        .frame(width: 1.5)
                        .offset(x: width * min(max(shown / total, 0), 1) - 0.75)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { under = seconds(point.x, width) } else { under = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { under = seconds($0.location.x, width) }
                .onEnded { go(seconds($0.location.x, width)) })
            .overlay {
                if let shown {
                    RoomCardOver(x: width * min(max(shown / total, 0), 1)) { card(shown) }
                }
            }
        }
        .focusable()
        .focused($hasKeys)
        .onChange(of: hasKeys) { _, has in
            focused = has
            if !has { under = nil }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            if let next = RoomWatchReactionRules.next(from: under, forward: press.key == .rightArrow, in: reactions) {
                under = next
            }
            return .handled
        }
        .onKeyPress(keys: [.return, .space]) { _ in
            if let under { go(under) }
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(RoomWatchReactionRules.sentence(reactions))
        .accessibilityHint("Goes to the busiest moment")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let most = RoomWatchReactionRules.busiest(reactions) { seek(most.seconds) } }
    }

    private func seconds(_ x: CGFloat, _ width: CGFloat) -> Double {
        min(max(x / max(width, 1), 0), 1) * total
    }

    /// A press goes where the card says.
    private func go(_ seconds: Double) {
        seek(RoomWatchReactionRules.at(seconds, in: reactions, total: total)?.seconds ?? seconds)
    }

    /// The time and the counts, above the strip and never off its ends.
    private func card(_ seconds: Double) -> some View {
        let there = RoomWatchReactionRules.at(seconds, in: reactions, total: total)
        return HStack(spacing: RoomsSpace.x3) {
            Text(RoomsDigits.steady(RoomsClock.mmss(Int(there?.seconds ?? seconds)), .small))
            ForEach(RoomWatchReactionRules.ordered(there?.counts ?? [:]).prefix(6), id: \.emoji) { one in
                Text("\(one.emoji) \(one.count)").font(.rooms(.small, .semibold)).monospacedDigit()
            }
        }
        .lineLimit(1)
        .padding(.horizontal, RoomsSpace.x3)
        .padding(.vertical, RoomsSpace.x2)
        .background(Brand.surface, in: Capsule())
        .shadow(color: Brand.shadow, radius: 10, y: 5)
        .fixedSize()
        .allowsHitTesting(false)
    }
}

/// Its one view stands above the top edge, centred on `x` and never off either end.
private struct RoomCardOver: Layout {
    let x: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let size = card.sizeThatFits(.unspecified)
        let left = max(0, min(x - size.width / 2, bounds.width - size.width))
        card.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY - size.height - 6), proposal: .unspecified)
    }
}

/// A filled curve over evenly spaced heights, resting on the bottom edge.
private struct RoomReactionShape: Shape {
    let heights: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard heights.count > 1 else { return path }
        let each = rect.width / CGFloat(heights.count)
        let points = heights.enumerated().map {
            CGPoint(x: rect.minX + (CGFloat($0.offset) + 0.5) * each, y: rect.maxY - rect.height * $0.element)
        }
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: points[0].y))
        // Through the midpoints, each point bending the line: no corners, and never above a point.
        for (at, next) in zip(points, points.dropFirst()) {
            path.addQuadCurve(to: CGPoint(x: (at.x + next.x) / 2, y: (at.y + next.y) / 2), control: at)
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: points[points.count - 1].y))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
