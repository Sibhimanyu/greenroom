//
//  RoomShownReactions.swift
//  Greenroom Rooms
//
//  Day 28: which reactions the audience screen and the recording draw. It hides nothing anywhere else: the room,
//  the helpers’ pages, the log and the graph have all of them.
//

import Foundation

struct RoomShownReactions: Codable, Equatable, Hashable {
    var list: [String]
    var everything = false

    static let standard = RoomShownReactions(list: ["👏", "👍", "❤️", "😂", "🎉"])
    static let most = 24
    static let chooseWords = "Choose the emoji"
    /// The emoji that are shown, in one line under "Reactions".
    var line: String {
        if everything { return "Every emoji" }
        if list.isEmpty { return "None" }
        return list.prefix(8).joined(separator: " ") + (list.count > 8 ? " \u{2026}" : "")
    }
    /// What "+" offers: the questions page\u{2019}s own picker.
    static let picker = ["😀", "😂", "🤣", "😍", "🤩", "😎", "🥳", "🤯", "😮", "😬", "😅", "😢", "😭", "😡", "😴", "🤔", "🥹", "🤞",
                         "👍", "👎", "👏", "🙌", "🙏", "💪", "👌", "🤝", "👀", "🔥", "❤️", "💔", "💯", "✨", "🎉", "💡", "✅", "❌", "❓", "❗", "🚀", "⭐"]

    /// Skin tones, and the heart with or without its variation mark, count as the same emoji.
    static func key(_ emoji: String) -> String {
        String(String.UnicodeScalarView(emoji.unicodeScalars.filter {
            $0.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains($0.value)
        }))
    }

    /// In the list, whatever "Everything" says.
    func has(_ emoji: String) -> Bool {
        let wanted = Self.key(emoji)
        return list.contains { Self.key($0) == wanted }
    }

    func shows(_ emoji: String) -> Bool { everything || has(emoji) }

    /// Let show, or not; one let in goes to the end.
    func with(_ emoji: String, _ shown: Bool) -> RoomShownReactions {
        var next = self
        let wanted = Self.key(emoji)
        if !shown { next.list.removeAll { Self.key($0) == wanted } }
        else if !has(emoji), next.list.count < Self.most { next.list.append(emoji) }
        return next
    }

    /// One emoji each, no two the same, at most `most`: what a list from outside is kept as.
    var cleaned: RoomShownReactions {
        var seen: Set<String> = []
        let kept = list.filter { $0.count == 1 && $0.utf16.count <= 16 && seen.insert(Self.key($0)).inserted }
        return RoomShownReactions(list: Array(kept.prefix(Self.most)), everything: everything)
    }
}
