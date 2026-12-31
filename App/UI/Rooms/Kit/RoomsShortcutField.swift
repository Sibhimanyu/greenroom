//
//  RoomsShortcutField.swift
//  Greenroom Rooms
//
//  The field that takes a new key: press it, then press the keys. While it listens every key is its own, so
//  Escape and Delete reach it and nothing else in the app does.
//

import AppKit
import SwiftUI

struct RoomsShortcutField: View {
    static let width: CGFloat = 128

    /// The key as it is written; "" for none.
    let keys: String
    let listening: Bool
    /// What VoiceOver calls it, the key included.
    let spoken: String
    let press: () -> Void
    /// The key code and the modifiers as AppKit counts them.
    let pressed: (UInt32, UInt) -> Void

    @State private var monitor: Any?
    @State private var place = RoomsWindowBox()

    var body: some View {
        Button(action: press) {
            Text(listening ? "Press the keys" : keys.isEmpty ? "None" : keys)
                .font(.rooms(listening || keys.isEmpty ? .small : .body, .semibold))
                .foregroundStyle(keys.isEmpty && !listening ? Brand.muted : Brand.ink)
                .lineLimit(1)
                .frame(width: Self.width, height: 26)
                .background(listening ? Brand.surface : Brand.quietDeep, in: Capsule())
                .overlay { if listening { Capsule().strokeBorder(Brand.ink, lineWidth: 2) } }
                .contentShape(Capsule())
        }
        .buttonStyle(RoomsAsDrawnStyle())
        .accessibilityLabel(spoken)
        .accessibilityHint(listening ? "Escape keeps the old one. Delete clears it." : "Press to choose another")
        .background(RoomsWindowReader(box: place))
        .onChange(of: listening, initial: true) { _, on in listen(on) }
        .onDisappear { listen(false) }
    }

    private func listen(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        // Ahead of the menu bar's keys and the card's Escape.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                guard roomsKeyIsFor(event, window: place.window) else { return event }
                if !event.isARepeat { pressed(UInt32(event.keyCode), event.modifierFlags.rawValue) }
                return nil
            }
        }
    }
}
