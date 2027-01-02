//
//  RoomPillParts.swift
//  Greenroom Rooms
//
//  The small parts of the pill and the bar over other apps: a button\u{2019}s round, the buttons at the bar\u{2019}s ends, a
//  right click, and the ring round a press that has not taken yet.
//

import SwiftUI

/// The round of one button of the pill: the narrowest toolbar asks for a smaller one.
struct RoomPillFace: View {
    let icon: String
    let ink: Color
    let side: CGFloat
    let fill: Color
    let waits: Bool
    @Environment(\.roomPillSide) private var tight

    var body: some View {
        RoomsIcon(icon)
            .foregroundStyle(ink)
            .frame(width: tight ?? side, height: tight ?? side)
            .background(fill, in: Circle())
            .overlay { if waits { RoomWaitingRing() } }
    }
}

private struct RoomPillSideKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    var roomPillSide: CGFloat? {
        get { self[RoomPillSideKey.self] }
        set { self[RoomPillSideKey.self] = newValue }
    }
}

/// A small icon at an end of the bar over other apps, with its name where the bar's window has room for it.
struct RoomBarEndButton: View {
    let icon: String
    let spoken: String
    let tipsBelow: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { RoomsIcon(icon).frame(width: RoomSlimBar.button, height: RoomSlimBar.button) }
            .buttonStyle(RoomsHoverStyle())
            .accessibilityLabel(spoken)
            .roomsTip(spoken, above: !tipsBelow)
    }
}

/// What the bar over other apps folded into More to fit.
struct RoomBarFolded: PreferenceKey {
    static let defaultValue: RoomPillRules.Level? = nil
    static func reduce(value: inout RoomPillRules.Level?, nextValue: () -> RoomPillRules.Level?) { value = value ?? nextValue() }
}

/// The smile button\u{2019}s middle along the bar over other apps, for its card.
struct RoomSmileSpot: PreferenceKey {
    static let space = "rooms.bar"
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}

/// Right click on a button of the pill, and the same for VoiceOver; nothing where there is no menu.
struct RoomPillMenu: ViewModifier {
    let name: String
    let rows: (() -> [RoomsMenuRow])?

    func body(content: Content) -> some View {
        if let rows { content.roomsContextMenu(name: name, rows: rows) } else { content }
    }
}

/// Round a button whose press has not taken effect yet. Only when that lasts: most take a moment.
struct RoomWaitingRing: View {
    @State private var shown = false

    var body: some View {
        Circle().strokeBorder(Brand.red, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
            }
    }
}
