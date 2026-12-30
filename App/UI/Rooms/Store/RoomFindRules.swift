//
//  RoomFindRules.swift
//  Greenroom Rooms
//
//  Find on Recordings. Foundation only, test-compiled.
//

import Foundation

enum RoomFindRules {

    /// Find: every word typed is in the name, the room's name or someone who was there.
    static func matches(_ row: RoomRecording, _ typed: String) -> Bool {
        let words = typed.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = ([row.name, row.roomName ?? ""] + row.people).joined(separator: "\n")
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}
