//
//  RoomAfterValues.swift
//  Greenroom Rooms
//
//  The recordings that were not made here: the question about what was made before signing in, and an old
//  feedback report to read. Values and words only.
//

import Foundation

/// "Add these to your account?", for what was made on this Mac while signed out.
struct RoomAdoption: Equatable {
    struct Item: Identifiable, Equatable {
        var id: String
        var name: String
        /// "Friday, 9:02".
        var when: String
    }
    var items: [Item]

    static let title = "Add these to your account?"
    static let line = "They were made on this Mac before you signed in. Added, you see them on the web and on your other Macs. "
        + "Nobody else sees them, nothing is sent to anyone, and no video is uploaded."
    static let later = "What you leave out stays on this Mac, and you will not be asked again."
    static let no = "No, keep them on this Mac"

    /// Nothing ticked is the same answer as No.
    static func yes(_ ticked: Int) -> String { "Add \(ticked)" }
}

/// An old feedback report, to read.
struct RoomReport: Equatable {
    struct Line: Identifiable, Equatable {
        enum Kind: Equatable { case title, heading, text, point, pair, note }
        var id: Int
        var kind: Kind
        var words: String
        /// What goes on the right of a `pair`.
        var value = ""
        /// What goes under a `pair`.
        var detail = ""
    }
    var name: String
    var lines: [Line]

    static let menu = "Open report"

    /// The report's own markdown (`report.md`) as lines to draw. Tables become pairs; rules and empty lines go.
    static func lines(_ markdown: String) -> [Line] {
        var found: [Line] = []
        func add(_ kind: Line.Kind, _ words: String, _ value: String = "", _ detail: String = "") {
            guard !words.isEmpty else { return }
            found.append(Line(id: found.count, kind: kind, words: words, value: value, detail: detail))
        }
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line == "---" { continue }
            if line.hasPrefix("|") {
                let cells = line.replacingOccurrences(of: "\\|", with: "\u{1}")
                    .split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast()
                    .map { plain($0.replacingOccurrences(of: "\u{1}", with: "|")) }
                // The rule under a table's head, and a head with nothing in it or only column names.
                if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" } }) || cells == ["", "Score", ""] { continue }
                guard cells.count >= 2 else { continue }
                add(.pair, cells[0], cells[1], cells.count > 2 ? cells[2] : "")
            } else if line.hasPrefix("## ") || line.hasPrefix("### ") {
                add(.heading, plain(String(line.drop { $0 == "#" })))
            } else if line.hasPrefix("# ") {
                add(.title, plain(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                add(.point, plain(String(line.dropFirst(2))))
            } else if line.hasPrefix("_") && line.hasSuffix("_") && line.count > 2 {
                add(.note, plain(String(line.dropFirst().dropLast())))
            } else {
                add(.text, plain(line))
            }
        }
        return found
    }

    private static func plain(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespaces)
        for mark in ["**", "`"] { out = out.replacingOccurrences(of: mark, with: "") }
        return out.replacingOccurrences(of: "\\|", with: "|")
    }
}

/// The presses of the two cards, and the report's menu row.
struct RoomAfterActions {
    var openReport: (String) -> Void = { _ in }
    var closeReport: () -> Void = {}
    /// The ticked ones are added; the rest stay on this Mac for good.
    var addToAccount: (Set<String>) -> Void = { _ in }
    /// Escape: asked again at the next launch.
    var askAccountLater: () -> Void = {}
}
