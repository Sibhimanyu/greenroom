//
//  RoomOpenChat.swift
//  Greenroom Rooms
//
//  The one rule for chat that anyone but you can see or keep: only what is known to have gone to everyone, and no
//  quote of anything else. A private message names its other person; a panelist-only or waiting-room one names
//  nobody, so `toEveryone` is what decides, and unknown counts as private. Pure.
//

import Foundation

enum RoomOpenChat {
    static func isOpen(_ line: RoomChatLine) -> Bool { line.toEveryone && line.privateWith == nil && line.partner == nil }

    /// The open lines of `lines`, each keeping its quote only when another of them says those words. Give it only
    /// what may be shown: a line left out for any other reason is not quoted back either.
    static func lines(_ lines: [RoomChatLine]) -> [RoomChatLine] {
        // Greenroom\u{2019}s own line about itself is for the call: never drawn, shown or recorded.
        let open = lines.filter { isOpen($0) && !RoomRunsOn.isLine($0) }
        return open.map { line in
            var line = line
            if let quote = line.quote, quote != ChatReplyRules.earlier {
                let others = open.filter { $0.id != line.id }
                let shown = line.answersID.map { id in others.contains { $0.id == id } } ?? says(quote, others)
                if !shown { (line.quote, line.answersID) = (nil, nil) }
            }
            return line
        }
    }

    /// A quote is only words ("Maya: Can you see them?"), cut short when long.
    private static func says(_ quote: String, _ lines: [RoomChatLine]) -> Bool {
        guard let cut = quote.range(of: ": ") else { return false }
        let name = String(quote[..<cut.lowerBound])
        var words = String(quote[cut.upperBound...])
        if words.hasSuffix("\u{2026}") { words.removeLast() }
        guard !words.isEmpty else { return false }
        return lines.contains { line in
            // Your own line is "You" here, and "Host" to a guest.
            (line.name == name || (line.mine && (name == "You" || name == "Host")))
                && (line.file.map(RoomChatRules.fileWords) == words || line.file?.name == words || line.text.replacingOccurrences(of: "\n", with: " ").hasPrefix(words))
        }
    }
}
