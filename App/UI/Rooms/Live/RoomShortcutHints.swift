//
//  RoomShortcutHints.swift
//  Greenroom Rooms
//
//  Hands the keys that work to what names them: the labels over the toolbar's buttons and More. The same choice
//  as the Room menu's: the key from any app, else the Command key where Rooms is in front, else none.
//

import SwiftUI

struct RoomShortcutHints: ViewModifier {
    /// In Rooms' own window, where the Command keys work. The bar over other apps is not.
    let front: Bool
    @ObservedObject private var shortcuts = RoomShortcuts.shared

    func body(content: Content) -> some View {
        let keys = RoomMenuKeys(map: shortcuts.map, off: shortcuts.off,
                                anywhere: shortcuts.anywhere && !shortcuts.voiceOver)
        var shown: [RoomKey: String] = [:]
        for key in RoomKey.allCases {
            shown[key] = keys.working(key)?.glyphs ?? (front && key.hasCommandKey ? key.keys : nil)
        }
        return content.environment(\.roomsKeys, shown)
    }
}
