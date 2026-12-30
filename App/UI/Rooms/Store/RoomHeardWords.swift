//
//  RoomHeardWords.swift
//  Greenroom Rooms
//
//  What the recogniser is apt to make of the few words this page turns on, put right before anybody reads them: the
//  page, the word lists and the assistant all get the same words. Only what nobody describing a room would say.
//

import Foundation

enum RoomHeardWords {
    private static let fixes: [(String, String)] = [
        ("\\bshat\\b|\\bchart\\b|(?<=\\b(the|my|and|screen) )shadow\\b|\\bshadow(?= only\\b)", "chat"),
        ("(?<=\\bin a )street\\b", "strip"),
        ("(?<=\\bon the )world\\b", "wall"),
        ("\\bproject (truna|tuna)\\b", "audience screen"),
        ("\\b(joint|joined) link\\b", "join link"),
        ("\\bsafe (video|file|recording)\\b", "saved $1"),
        ("\\b(my|the) slide\\b(?! (show|deck))", "$1 slides"),
        ("^C,? (?=for\\b)", "See, "),
        ("(?<=\\b(other|same) )weigh\\b", "way"),
        ("\\bad(?= (the |a |my )?(chat|slides|questions|camera|cutout)\\b)", "add"),
    ]

    /// Words no sentence ends on: a full stop after one is only somebody drawing breath.
    private static let open: Set<String> = ["a", "an", "the", "and", "or", "but", "with", "on", "in", "at", "to", "of", "my",
                                            "is", "are", "be", "like", "for", "from", "so", "then", "put", "as", "into"]

    /// "Questions on" is finished, unlike "the chat is on".
    private static let switched = "(?i)(?<!put )(?<!put the )\\b(questions?|sharing|screen share)( (are|is|stays?|can stay))? on\\W*$|\\bturn (it|them) on\\W*$"

    static func isHalfSaid(_ words: String) -> Bool {
        guard words.range(of: switched, options: .regularExpression) == nil else { return false }
        return words.split { !$0.isLetter }.last.map { open.contains($0.lowercased()) } ?? false
    }

    /// What was carried over a breath, and what came after it: no stop between them, and no capital.
    static func joined(_ carried: String, _ next: String) -> String {
        guard !carried.isEmpty, !next.isEmpty else { return carried + next }
        var start = next
        if let first = start.split(separator: " ").first, first != "I", !first.hasPrefix("I\u{2019}"), !first.hasPrefix("I\'") {
            start = start.prefix(1).lowercased() + start.dropFirst()
        }
        return carried.trimmingCharacters(in: CharacterSet(charactersIn: " .,")) + " " + start
    }

    static func fixed(_ words: String) -> String {
        fixes.reduce(words) { text, fix in
            text.replacingOccurrences(of: fix.0, with: fix.1, options: [.regularExpression, .caseInsensitive])
        }
    }
}
