//
//  LabSessionBrowseRules.swift
//
//  Sessions as a browse grid (docs/specs/lab-ux.md, "Sessions and the session page"): each tile says its name, date,
//  length and testers; a toolbar search filters by name, tester or note text. Pure: Foundation only; tested.
//
import Foundation

enum LabSessionBrowseRules {
    /// "41 min", "1 h 05 min", "under a minute", nil when nothing was recorded.
    static func lengthWords(seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        if seconds < 60 { return "under a minute" }
        let m = seconds / 60
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h " + String(format: "%02d", m % 60) + " min"
    }

    /// "Tester 1, Tester 2" (the labels), or "2 devices" before any labels were set.
    static func testersWords(labels: [String]) -> String { labels.joined(separator: ", ") }

    /// The tile's second line: "22 Dec 2026, 10:30 · 41 min".
    static func subtitle(date: Date, seconds: Int?, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy"
        return [f.string(from: date) + ", " + LabTime.words(date, calendar: calendar), lengthWords(seconds: seconds)].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// Whether a session matches the search text: every word must be found in the name, a tester label or the notes.
    static func matches(query: String, title: String, testers: [String], notes: String) -> Bool {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return true }
        let hay = ([title] + testers + [notes]).joined(separator: "\n").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }

    /// How many first screens the mosaic draws (one, two side by side, or four).
    static func mosaicCount(devices: Int) -> Int { devices >= 3 ? 4 : max(1, min(devices, 2)) }

    /// The words when search finds nothing.
    static func noResults(query: String) -> String { "No session matches \u{201C}\(query)\u{201D}." }
}
