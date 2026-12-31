//
//  RoomsSeenPill.swift
//  Greenroom Rooms
//
//  "Only you" / "Everyone sees this" in a popped-out window's header, left of Put back and Close. While others see
//  the window, this cluster and the honey edge are drawn on sheets of their own over it (`Live/RoomSeenOverlay`),
//  which the capture leaves out: others never see them.
//

import SwiftUI

/// What a window that can be shown gives its header.
struct RoomsSeen {
    var look = RoomSeenLook()
    var press: () -> Void = {}
    /// Where the header keeps its controls, in the window: the sheet over it puts them there.
    var placed: (RoomSeenPlace) -> Void = { _ in }
}

struct RoomSeenPlace {
    var frame: CGRect
    var markOnly: Bool
    var putBack: (() -> Void)?
    var close: () -> Void
}

private struct RoomsSeenKey: EnvironmentKey { static let defaultValue: RoomsSeen? = nil }

extension EnvironmentValues {
    var roomsSeen: RoomsSeen? {
        get { self[RoomsSeenKey.self] }
        set { self[RoomsSeenKey.self] = newValue }
    }
}

/// Pill, put back, close.
struct RoomSeenCluster: View {
    let state: RoomSeenState?
    var markOnly = false
    var press: () -> Void = {}
    let putBack: (() -> Void)?
    let close: () -> Void

    var body: some View {
        HStack(spacing: RoomsSpace.x1) {
            if let state { RoomSeenPill(state: state, markOnly: markOnly, press: press) }
            if let putBack { RoomPanelButton.window(true, action: putBack) }
            RoomPanelButton(icon: RoomsSymbol.close, name: "Close", action: close)
        }
        .fixedSize()
    }
}

struct RoomSeenPill: View {
    let state: RoomSeenState
    var markOnly = false
    /// For pictures: as under the pointer.
    var pointedAt = false
    let press: () -> Void

    @State private var hovered = false
    /// Just pressed: it says how things stand until the pointer has left.
    @State private var pressed = false
    @FocusState private var focused: Bool

    private var pointed: Bool { pointedAt || (hovered || focused) && !pressed }
    private var shown: Bool { state != .onlyYou }

    var body: some View {
        let words = RoomSeenRules.words(state, pointed: pointed)
        Button {
            pressed = true
            press()
        } label: {
            Group {
                if markOnly {
                    mark
                } else {
                    ZStack {
                        ForEach(RoomSeenRules.allWords, id: \.self) { both($0).hidden() }
                        both(words)
                    }
                }
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, markOnly ? 0 : 10)
            .frame(width: markOnly ? 36 : nil, height: 34)
            .background(shown ? Brand.honey : Brand.surface.opacity(pointed ? 1 : 0.6), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { inside in
            hovered = inside
            if !inside { pressed = false }
        }
        .roomsTip(markOnly ? RoomSeenRules.words(state, pointed: true) : "")
        .accessibilityLabel("Show to everyone")
        .accessibilityValue(RoomSeenRules.spokenValue(state))
    }

    /// The mark and the word, centred together.
    private func both(_ words: String) -> some View {
        HStack(spacing: 6) {
            mark
            Text(words).font(.rooms(.small, .semibold)).lineLimit(1).fixedSize()
        }
    }

    /// Dashed outline: only you. Filled green: everyone has it, or may still.
    @ViewBuilder private var mark: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        Group {
            if shown { shape.fill(Brand.act) }
            else { shape.strokeBorder(Brand.ink, style: StrokeStyle(lineWidth: 1.4, dash: [3, 2.6])) }
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

/// The honey edge of a window everyone sees.
struct RoomSeenEdge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: RoomsFrost.windowCorner, style: .continuous)
            .strokeBorder(Brand.honey, lineWidth: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
