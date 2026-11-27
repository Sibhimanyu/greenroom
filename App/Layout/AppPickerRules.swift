//
//  AppPickerRules.swift
//  Greenroom
//
//  What the searchable app picker shows: sections, search order and arrow-key
//  movement. Pure values in, ids out (Tests/AppPickerRulesTests).
//
import Foundation

struct AppPickerEntry: Equatable {
    let id: String
    let name: String
    var isRunning = false
}

struct AppPickerSections: Equatable {
    /// The pinned app (Greenroom Browser). Empty while searching.
    var pinned: [String]
    /// Running regular apps, A-Z. Empty while searching.
    var running: [String]
    /// Everything else, A-Z; while searching, every match, best first.
    var all: [String]
    var searching: Bool

    /// Every id once, in the order the rows are drawn.
    var flat: [String] { pinned + running + all }
}

enum AppPickerRules {
    /// Icons are cached at this size (2x of the 16 pt row icon).
    static let iconPixels = 32

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func sections(_ apps: [AppPickerEntry], pinnedID: String, query: String) -> AppPickerSections {
        var seen = Set<String>()
        let unique = apps.filter { seen.insert($0.id).inserted }
        let byName: (AppPickerEntry, AppPickerEntry) -> Bool = {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let q = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if !q.isEmpty {
            let hits: [(AppPickerEntry, Int)] = unique.compactMap { app in
                matchRank(fold(app.name), q).map { (app, $0) }
            }
            let ordered = hits.sorted { a, b in
                a.1 != b.1 ? a.1 < b.1 : byName(a.0, b.0)
            }
            return AppPickerSections(pinned: [], running: [], all: ordered.map { $0.0.id }, searching: true)
        }
        let pinned = unique.filter { $0.id == pinnedID }
        let rest = unique.filter { $0.id != pinnedID }
        let running = rest.filter(\.isRunning).sorted(by: byName)
        let others = rest.filter { !$0.isRunning }.sorted(by: byName)
        return AppPickerSections(pinned: pinned.map(\.id), running: running.map(\.id),
                                 all: others.map(\.id), searching: false)
    }

    /// 0 = name starts with the query, 1 = a word does, 2 = it appears inside; nil = no match.
    private static func matchRank(_ name: String, _ q: String) -> Int? {
        if name.hasPrefix(q) { return 0 }
        if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { return 1 }
        return name.contains(q) ? 2 : nil
    }

    /// Arrow-key movement over `count` rows: the first press lands on an end, then it clamps.
    static func move(from current: Int?, by step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return step >= 0 ? 0 : count - 1 }
        return min(max(current + step, 0), count - 1)
    }
}
