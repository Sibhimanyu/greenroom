//
//  RoomsKeyHint.swift
//  Greenroom Rooms
//
//  The keys the labels and menu rows show: the ones that work anywhere, handed down by Live/RoomShortcutHints.swift.
//  A key that is cleared, taken by another app or off for VoiceOver is not in it, and nothing is shown.
//

import SwiftUI

private struct RoomsKeysKey: EnvironmentKey {
    static let defaultValue: [RoomKey: String] = [:]
}

extension EnvironmentValues {
    var roomsKeys: [RoomKey: String] {
        get { self[RoomsKeysKey.self] }
        set { self[RoomsKeysKey.self] = newValue }
    }
}
