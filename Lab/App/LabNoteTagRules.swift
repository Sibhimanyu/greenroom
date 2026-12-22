//
//  LabNoteTagRules.swift
//
//  Whose note it is (docs/specs/lab-ux.md, "Notes"): while a tile is focused the note is tagged to that tester, and `@2`
//  at the start tags Tester 2 instead. The tag is stripped from the text that is saved. Pure: Foundation only; tested.
//
import Foundation

enum LabNoteTagRules {
    struct Parsed: Equatable {
        /// Index into the session's devices, nil for a note about the whole session.
        var testerIndex: Int?
        var text: String
    }

    /// `@N ` (or `@N:`) at the start picks tester N (1 to `testerCount`); otherwise the focused tile's tester, if any.
    static func parse(_ typed: String, testerCount: Int, focusedIndex: Int?) -> Parsed {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") {
            let digits = trimmed.dropFirst().prefix { $0.isASCII && $0.isNumber }
            if let n = Int(digits), (1...max(1, testerCount)).contains(n), n <= testerCount {
                var rest = trimmed.dropFirst(1 + digits.count)
                if rest.hasPrefix(":") { rest = rest.dropFirst() }
                // "@2x" is not a tag: it must be followed by a space, a colon or nothing.
                let boundary = trimmed.dropFirst(1 + digits.count).first
                if boundary == nil || boundary == " " || boundary == ":" {
                    return Parsed(testerIndex: n - 1, text: rest.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        return Parsed(testerIndex: focusedIndex, text: trimmed)
    }

    /// The small chip in the notes bar: "Tester 2" while something would tag, nil for a session note.
    static func chip(_ typed: String, labels: [String], focusedIndex: Int?) -> String? {
        let p = parse(typed, testerCount: labels.count, focusedIndex: focusedIndex)
        guard let i = p.testerIndex, labels.indices.contains(i) else { return nil }
        return labels[i]
    }

    /// The bar's placeholder.
    static func placeholder(focusedLabel: String?) -> String {
        focusedLabel.map { "Note about \($0), stamped when you start typing\u{2026}" }
            ?? "Note, stamped when you start typing. @2 tags Tester 2\u{2026}"
    }
}
