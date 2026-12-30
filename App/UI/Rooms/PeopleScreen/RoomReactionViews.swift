//
//  RoomReactionViews.swift
//  Greenroom Rooms
//
//  Day 28: the emoji and the hand on somebody’s tile, and the counted emoji along the right edge of a picture.
//  Plain values in. Pop in with a spring, drift up a little, fade out; with Reduce Motion, fade only.
//

import SwiftUI

/// Laid over a tile of `height`: the emoji bottom-left above the name, the hand top-left. Nothing moves the tile.
struct RoomTileMarks: View {
    var emoji: String? = nil
    var handUp = false
    let height: CGFloat
    /// What the name tag takes off the bottom.
    var nameZone: CGFloat? = nil
    static let largest: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pad: CGFloat { height < 64 ? RoomsSpace.x1 : height < 200 ? RoomsSpace.x2 : RoomsSpace.x4 }
    private var zone: CGFloat { nameZone ?? pad + (height < 110 ? 28 : 34) }

    var body: some View {
        // About a quarter of the tile, never taller than what the name leaves, nor than `largest` on a large one.
        let size = max(min(height * 0.25, height - zone - pad, Self.largest), 0)
        ZStack {
            if let emoji, size >= 10 {
                Text(emoji).font(.system(size: size * 0.86))
                    .frame(height: size)
                    .modifier(RoomDrift(on: !reduceMotion))
                    .id(emoji)
                    .transition(RoomPop.transition(reduceMotion))
                    .padding(.leading, pad).padding(.bottom, zone)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            if handUp {
                let mark = min(max(height * 0.14, 11), 26)
                Image(systemName: "hand.raised.fill").font(.system(size: mark, weight: .semibold))
                    .foregroundStyle(Brand.paper)
                    .padding(mark * 0.35)
                    .background(Brand.tagScrim, in: RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
                    .padding(pad)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(RoomPop.transition(reduceMotion))
            }
        }
        .animation(RoomPop.spring, value: emoji)
        .animation(RoomPop.spring, value: handUp)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum RoomPop {
    static let spring = Animation.spring(duration: 0.25, bounce: 0.35)
    static func transition(_ reduceMotion: Bool) -> AnyTransition {
        let gone = AnyTransition.opacity.animation(.easeOut(duration: 0.3))
        return .asymmetric(insertion: reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity), removal: gone)
    }
}

/// Up a few points after it appears.
private struct RoomDrift: ViewModifier {
    let on: Bool
    @State private var up = false

    func body(content: Content) -> some View {
        content.offset(y: on && up ? -4 : 0)
            .onAppear { withAnimation(.easeOut(duration: 1.2)) { up = true } }
    }
}

/// The counted emoji along the right inside edge of a picture: `.overlay(alignment: .bottomTrailing)`.
struct RoomReactionEdge: View {
    let groups: [RoomReactionGroup]
    var scale: CGFloat = 1
    /// VoiceOver: the questions page’s say "from the audience"; a mixed column says only the count and kind.
    var names = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: 6 * scale) {
            ForEach(groups) { group in
                HStack(spacing: 6 * scale) {
                    Text(group.emoji).font(.system(size: 22 * scale))
                    if group.count > 1 {
                        Text("\(group.count)").font(Font(RoomsFont.named(15 * scale, weight: 600) as CTFont)).monospacedDigit()
                            .foregroundStyle(Brand.paper)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                }
                .padding(.horizontal, 10 * scale).padding(.vertical, 5 * scale)
                .background(Brand.tagScrim, in: Capsule())
                .modifier(RoomDrift(on: !reduceMotion))
                .transition(RoomPop.transition(reduceMotion))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(names ? "\(group.count) \(RoomReactionWords.name(group.emoji, count: group.count))" : group.spoken)
            }
        }
        .padding(10 * scale)
        .animation(RoomPop.spring, value: groups.map(\.id))
        .allowsHitTesting(false)
    }
}

/// The hands up, at the Participants button\u{2019}s corner.
struct RoomsHandCount: View {
    let count: Int

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "hand.raised.fill").font(.system(size: 8, weight: .bold))
            Text("\(count)").font(.rooms(.small, weight: 700)).monospacedDigit()
        }
        .foregroundStyle(Brand.paper)
        .padding(.horizontal, 4)
        .frame(height: 15)
        .background(Brand.ink, in: Capsule())
        .accessibilityHidden(true)
    }
}
