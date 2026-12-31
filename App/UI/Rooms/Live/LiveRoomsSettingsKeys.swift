//
//  LiveRoomsSettingsKeys.swift
//  Greenroom Rooms
//
//  The Keyboard shortcuts card's presses, on the keys that work anywhere (`RoomShortcuts`).
//

import AppKit
import SwiftUI

extension RoomsSettingsActions {
    /// `refused`: why the key last pressed was not taken, which the page keeps.
    @MainActor mutating func wireShortcuts(_ shortcuts: RoomShortcuts, refused: Binding<String?>) {
        recordShortcut = { id in
            refused.wrappedValue = nil
            shortcuts.recording = RoomKey(rawValue: id)
        }
        stopShortcut = {
            refused.wrappedValue = nil
            shortcuts.recording = nil
        }
        resetShortcuts = { shortcuts.reset() }
        setAnywhere = { shortcuts.setAnywhere($0) }
        shortcutPressed = { code, flags in
            guard let key = shortcuts.recording else { return }
            switch RoomShortcutRules.judge(keyCode: code, modifiers: KeyCombo.carbonModifiers(cocoaFlags: flags),
                                           for: key, in: shortcuts.map) {
            case .accept(let chosen): shortcuts.set(chosen, for: key)
            case .clear: shortcuts.clear(key)
            case .cancel: break
            case .reject(let why):
                refused.wrappedValue = why
                return
            }
            refused.wrappedValue = nil
            shortcuts.recording = nil
        }
    }
}

extension View {
    /// A field left listening would keep the keys anywhere off: leaving the page or the app ends it.
    @MainActor func roomsShortcutsStopListening(_ shortcuts: RoomShortcuts) -> some View {
        onDisappear { shortcuts.recording = nil }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                shortcuts.recording = nil
            }
    }
}
