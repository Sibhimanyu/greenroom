//
//  RoomReactCard.swift
//  Greenroom Rooms
//
//  Day 28: the host\u{2019}s own reaction: the call\u{2019}s six in one row above the toolbar. It stays for more until a press
//  elsewhere, Escape or the button again; keys 1 to 6 send while it is up.
//

import AppKit
import SwiftUI

struct RoomReactCard: View {
    let actions: RoomActions
    @State private var monitor: Any?
    @State private var place = RoomsWindowBox()

    var body: some View {
        VStack(spacing: RoomsSpace.x1) {
            HStack(spacing: 2) {
                ForEach(Array(RoomOwnReactions.card.enumerated()), id: \.offset) { index, emoji in
                    Button { actions.sendReaction(emoji) } label: {
                        Text(emoji).font(.system(size: 26)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(RoomsHoverStyle(corner: RoomsCorner.tag))
                    .accessibilityLabel("React \(emoji), key \(index + 1)")
                }
            }
            QuietButton("See all reactions", size: .small) { actions.closeReactCard(); actions.openReactions() }
        }
        .padding(RoomsSpace.x2)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .compositingGroup()
        .shadow(color: Brand.shadow, radius: 20, y: 12)
        // A press anywhere else only closes it.
        .background(Color.clear.frame(width: 4000, height: 3000).contentShape(Rectangle())
            .onTapGesture(perform: actions.closeReactCard).accessibilityHidden(true))
        .background(RoomEscape(action: actions.closeReactCard))
        .background(RoomsWindowReader(box: place))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("React")
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                MainActor.assumeIsolated { roomsKeyIsFor(event, window: place.window) && key(event) ? nil : event }
            }
            // A turn later, when it has its window.
            DispatchQueue.main.async { (place.window as? RoomsPressPanel)?.needsKeys("react", true) }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            (place.window as? RoomsPressPanel)?.needsKeys("react", false)
        }
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if event.keyCode == 53 { actions.closeReactCard(); return true }
        guard let number = event.charactersIgnoringModifiers.flatMap(Int.init),
              RoomOwnReactions.card.indices.contains(number - 1) else { return false }
        actions.sendReaction(RoomOwnReactions.card[number - 1])
        return true
    }
}
