//
//  LabScreenShowRules.swift
//
//  What the player shows of the screens found in a take (docs/specs/lab.md R51): which screen is under the playhead, the
//  map's events that happened on it, the strip's cards, the words over a map of one screen or of all, and the trouble
//  spots as timeline lines. Pure: Foundation only; tested in Lab/Tests/LabScreenShowTests.swift.
//
import Foundation

/// Which screens a map is of, when the take's screens are known.
enum LabHeatScope: String, CaseIterable, Identifiable {
    case thisScreen, all
    var id: String { rawValue }
    var title: String { self == .all ? "All screens" : "This screen" }
}

/// One card of the strip.
struct LabScreenCard: Equatable, Identifiable {
    var id: Int
    /// "Screen 2", or "Screen 2, scrolled" for a part of a page further down.
    var title: String
    var scrolled: Bool
    var stillMs: Int
    var clicks: Int
    var timeMs: Int
    var visits: Int

    var countWords: String { "\(clicks) \(clicks == 1 ? "click" : "clicks")" }
    var visitWords: String { "\(visits) \(visits == 1 ? "visit" : "visits")" }
    var timeWords: String { ChatLogRules.clock(ms: timeMs) }

    /// For VoiceOver.
    var spoken: String {
        let s = max(0, timeMs / 1000)
        let minutes = s / 60, seconds = s % 60
        var time: [String] = []
        if minutes > 0 { time.append("\(minutes) \(minutes == 1 ? "minute" : "minutes")") }
        if seconds > 0 || minutes == 0 { time.append("\(seconds) \(seconds == 1 ? "second" : "seconds")") }
        return [title, countWords, time.joined(separator: " ") + " on screen", visitWords].joined(separator: ", ")
    }
}

enum LabScreenShowRules {
    /// The screen up at `ms`. Before the first visit it is the first screen, after the last it is the last.
    static func screen(atMs ms: Int, in file: LabScreenFile) -> Int? {
        (file.visits.last { $0.startMs <= ms } ?? file.visits.first)?.screen
    }

    /// The stretches `screen` was up. The take's first visit reaches back to the start and its last to the end.
    static func spans(of screen: Int, in file: LabScreenFile) -> [Range<Int>] {
        file.visits.indices.compactMap { i in
            let v = file.visits[i]
            guard v.screen == screen else { return nil }
            let from = i == 0 ? 0 : v.startMs
            let to = i == file.visits.count - 1 ? Int.max / 2 : v.endMs
            return to > from ? from..<to : nil
        }
    }

    /// The events that happened while `screen` was up. A position held past the end of a visit stops there.
    static func events(_ events: [LabHeatEvent], on screen: Int, in file: LabScreenFile) -> [LabHeatEvent] {
        let spans = spans(of: screen, in: file)
        var out: [LabHeatEvent] = [], next = 0
        for e in events.sorted(by: { $0.t < $1.t }) {
            while next < spans.count, spans[next].upperBound <= e.t { next += 1 }
            guard next < spans.count else { break }
            guard e.t >= spans[next].lowerBound else { continue }
            var kept = e
            // 0 is a click: a held position keeps at least 1.
            if e.durationMs > 0 { kept.durationMs = max(1, min(e.durationMs, spans[next].upperBound - e.t)) }
            out.append(kept)
        }
        return out
    }

    /// One card a screen: pages in the order first seen, each followed by its scrolled parts.
    static func cards(_ file: LabScreenFile, clicksMs: [Int]) -> [LabScreenCard] {
        let pages = Set(file.screens.map(\.page)).sorted()
        var out: [LabScreenCard] = []
        for (n, page) in pages.enumerated() {
            let group = file.screens.filter { $0.page == page }.sorted { ($0.scrollOf == nil ? 0 : 1, $0.id) < ($1.scrollOf == nil ? 0 : 1, $1.id) }
            for screen in group {
                let visits = file.visits.filter { $0.screen == screen.id }
                let spans = spans(of: screen.id, in: file)
                let scrolled = screen.scrollOf != nil
                out.append(LabScreenCard(id: screen.id, title: "Screen \(n + 1)" + (scrolled ? ", scrolled" : ""), scrolled: scrolled, stillMs: screen.stillMs,
                                         clicks: clicksMs.filter { t in spans.contains { $0.contains(t) } }.count,
                                         timeMs: visits.reduce(0) { $0 + max(0, $1.endMs - $1.startMs) }, visits: visits.count))
            }
        }
        return out
    }

    // MARK: Words

    /// The line over the picture while a map is on and the take's screens are known.
    static func badge(source: LabHeatmapMode, mode: LabPlayerHeatMode, scope: LabHeatScope, shown: Int, clicks: Int, firstMs: Int?) -> String {
        let name = source == .gaze ? "Gaze (Experimental)" : source.title
        let place = scope == .thisScreen ? "on this screen" : "on all screens"
        let span = mode == .whole ? "in the whole take" : "so far"
        let count = "\(clicks) \(clicks == 1 ? "click" : "clicks")"
        if shown == 0 {
            if mode == .whole {
                switch source {
                case .clicks: return "No clicks \(place)."
                case .pointer: return "The pointer was not seen \(place)."
                case .gaze: return "No gaze estimate \(place)."
                case .off: return ""
                }
            }
            guard let firstMs else { return "\(name): nothing \(place)" }
            return "\(name): nothing \(place) yet. Starts at \(ChatLogRules.clock(ms: firstMs))."
        }
        switch source {
        case .clicks: return "\(count) \(place) \(span)"
        case .pointer: return "Pointer and \(count) \(place) \(span)"
        default: return "\(name) \(place) \(span)"
        }
    }

    /// What an exported picture's caption and file name add.
    static func exportPlace(scope: LabHeatScope, screen: Int?, cards: [LabScreenCard]) -> String {
        guard scope == .thisScreen, let card = cards.first(where: { $0.id == screen }) else { return LabHeatScope.all.title }
        return card.title
    }

    // MARK: Trouble spots

    /// The trouble spots as timeline lines. They are read from the take each time and are never events.
    static func items(_ troubles: [LabTrouble], device: String?, words: (LabTrouble) -> String) -> [LabTimelineItem] {
        troubles.sorted { $0.startMs < $1.startMs }.map { t in
            LabTimelineItem(id: t.id, ms: t.startMs, symbol: symbol(t.kind), text: words(t), device: device, isNote: false,
                            category: .trouble, group: .trouble)
        }
    }

    static func symbol(_ kind: LabTroubleKind) -> String {
        switch kind {
        case .repeatedClicks: return "cursorarrow.click.2"
        case .unansweredClick: return "cursorarrow.rays"
        case .longPause: return "hourglass"
        case .backAndForth: return "arrow.left.arrow.right"
        }
    }

    /// Two lists in time order as one; at the same moment the log's line comes first.
    static func merged(_ items: [LabTimelineItem], _ extra: [LabTimelineItem]) -> [LabTimelineItem] {
        guard !extra.isEmpty else { return items }
        var out: [LabTimelineItem] = [], i = 0
        out.reserveCapacity(items.count + extra.count)
        for item in items {
            while i < extra.count, extra[i].ms < item.ms { out.append(extra[i]); i += 1 }
            out.append(item)
        }
        out.append(contentsOf: extra[i...])
        return out
    }

    /// "12 moments · 3 trouble spots": suggestions are not counted as moments.
    static func countWords(shown: [LabTimelineItem], all: [LabTimelineItem], filtered: Bool) -> String {
        let troubles = shown.filter { $0.group == .trouble }.count
        let n = shown.count - troubles
        let total = all.filter { $0.group != .trouble }.count
        let spots = "\(troubles) trouble \(troubles == 1 ? "spot" : "spots")"
        if troubles > 0, n == 0 { return spots }
        let moments = filtered ? "\(n) of \(total) shown" : n == 1 ? "1 moment" : "\(n) moments"
        return troubles > 0 ? "\(moments) \u{00B7} \(spots)" : moments
    }
}
