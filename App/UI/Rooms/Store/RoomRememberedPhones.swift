//
//  RoomRememberedPhones.swift
//  Greenroom Rooms
//
//  The phones this Mac remembers as cameras, as Settings lists them, and what forgetting one asks. Foundation only.
//

import Foundation

struct RoomRememberedPhone: Identifiable, Equatable {
    /// The camera id.
    var id: String
    var name: String

    /// In the order paired, named as the camera lists name them: two of one name are told apart.
    static func list(_ paired: [WifiPairedDevice]) -> [RoomRememberedPhone] {
        WifiDeviceRules.rows(book: WifiDeviceBook(devices: paired), now: 0, sending: false)
            .map { RoomRememberedPhone(id: $0.uid, name: $0.name) }
    }

    static let heading = "Phone cameras"
    static let line = "Open a room, then the camera page on the phone: it connects by itself."
    static let forget = "Forget"

    var forgetPrompt: RoomPrompt {
        RoomPrompt(title: "Forget \(name)?", text: "To use it as a camera again, scan the code in Greenroom.",
                   presses: [RoomPress(Self.forget, .destructive), RoomPress(RoomPrompt.cancel, .wayOut)])
    }
}
