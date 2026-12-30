//
//  RoomLongText.swift
//  Greenroom Rooms
//
//  A long spoken paragraph, as dictation tools give it, cut into its sentences. Pure.
//

import Foundation

enum RoomLongText {
    /// Sentences; what dictation left unpunctuated is cut into overlapping runs.
    static func sentences(_ text: String) -> [String] {
        var out: [String] = [], current: [Substring] = []
        func end() {
            defer { current = [] }
            guard current.count > 45 else {
                if !current.isEmpty { out.append(current.joined(separator: " ")) }
                return
            }
            var at = 0
            while at < current.count {
                out.append(current[at..<min(at + 30, current.count)].joined(separator: " "))
                at += 24
                if at + 6 >= current.count { break }
            }
        }
        for line in text.split(whereSeparator: \.isNewline) {
            for word in line.split(whereSeparator: \.isWhitespace) {
                current.append(word)
                if let last = word.last, ".!?".contains(last) { end() }
            }
            end()
        }
        return out
    }
}
