//
//  RoomShareEscape.swift
//  Greenroom Rooms
//
//  "Share your screen?" is on the island, which takes no keys. Escape in the room or on the small bar is still
//  Not now, only while nothing else open would take it. No key shares: Return in a text field must never share.
//

import SwiftUI

extension View {
    func roomsShareEscape(_ model: RoomModel, _ actions: RoomActions) -> some View {
        modifier(RoomShareEscape(model: model, press: actions.shareAsk))
    }
}

private struct RoomShareEscape: ViewModifier {
    let model: RoomModel
    let press: (RoomShareChoice) -> Void
    @ObservedObject private var menus = RoomsMenus.shared

    func body(content: Content) -> some View {
        content.background {
            if model.asksShare && model.cardTakesEscape && model.confirm == nil && !model.reactCardOpen
                && menus.open == nil {
                Button("") { press(.notNow) }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
    }
}
