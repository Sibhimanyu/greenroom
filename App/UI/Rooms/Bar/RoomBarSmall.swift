//
//  RoomBarSmall.swift
//  Greenroom Rooms
//
//  The bar as the small G (day-4, part C): the mark in a round, frosted button, with what you still need to know
//  round it. A press opens the bar; dragging moves it.
//

import AppKit
import SwiftUI

struct RoomBarSmall: View {
    let shows: RoomBarG
    /// What a right click offers (`RoomGMenu`).
    var rows: () -> [RoomsMenuRow] = { [] }
    let open: () -> Void

    var body: some View {
        ZStack {
            RoomsGBacking()
            RoomsMark(height: 28)
            if shows.recording {
                Circle().strokeBorder(Brand.recordRed, lineWidth: 3)
            }
        }
        .frame(width: RoomBarSize.g, height: RoomBarSize.g)
        .background(RoomBarDragArea(isPill: false))
        .overlay(RoomBarHandle(hover: shows.spoken, press: open))
        .overlay { marks.allowsHitTesting(false) }
        .overlay(RoomsRightClick { _, window in
            guard let screen = window?.screen ?? NSScreen.main else { return }
            RoomGMenu.show(rows(), at: NSEvent.mouseLocation, screen: screen.visibleFrame)
        }.accessibilityHidden(true))
        .frame(width: RoomBarSize.box.width, height: RoomBarSize.box.height)
        .accessibilityElement()
        .accessibilityLabel(shows.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions { ForEach(RoomsMenuRow.spoken(rows()), id: \.id) { Button($0.title, action: $0.action) } }
    }

    /// Round the circle: the number at the top right, the mic at the top left, the pen at the right, the time below.
    private var marks: some View {
        ZStack {
            if shows.waiting > 0 {
                Text("\(shows.waiting)")
                    .font(.rooms(.small, .semibold))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Brand.honey, in: Capsule())
                    .offset(x: 23, y: -23)
            } else if shows.needsYou || shows.newMessage {
                Circle().fill(Brand.amber)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Brand.surface, lineWidth: 2))
                    .offset(x: 22, y: -22)
            }
            if shows.muted { mark(RoomsSymbol.micOff, ink: Brand.red).offset(x: -23, y: -23) }
            if shows.drawing { mark(RoomsSymbol.draw, ink: Brand.ink).offset(x: 29, y: 6) }
            if let time = shows.time {
                Text(RoomsDigits.steady(time, .small, weight: 600))
                    .foregroundStyle(Brand.onAct)
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(shows.recording ? Brand.recordRed : Brand.act, in: Capsule())
                    .fixedSize()
                    .offset(y: 30)
            }
        }
    }

    private func mark(_ icon: String, ink: Color) -> some View {
        RoomsIcon(icon)
            .foregroundStyle(ink)
            .scaleEffect(0.8)
            .frame(width: 24, height: 24)
            .background(Brand.surface, in: Circle())
            .overlay(Circle().strokeBorder(Brand.line, lineWidth: 1))
    }
}

/// The round fill: frosted like the pill it came from.
private struct RoomsGBacking: View {
    @Environment(\.roomsSolid) private var solid
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !solid && !reduceTransparency {
            ZStack {
                RoomsFrostShadow(shape: Circle(), radius: 8, y: 4)
                RoomsFrostShape(corner: RoomBarSize.g / 2)
                Circle().fill(RoomsFrost.sand)
            }
        } else {
            Circle().fill(Brand.surface).shadow(color: Brand.shadow, radius: 8, y: 4)
        }
    }
}

/// Takes the press on the G. A drag is the window's (`RoomBarDragArea`), which lets go of it far away.
private struct RoomBarHandle: NSViewRepresentable {
    /// The view that takes the mouse carries the hover text.
    let hover: String
    let press: () -> Void

    final class Handle: NSView {
        var press: () -> Void = {}

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.press = press
        view.toolTip = hover
    }
}
