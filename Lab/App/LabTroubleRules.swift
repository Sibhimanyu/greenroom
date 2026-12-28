//
//  LabTroubleRules.swift
//
//  What looks like trouble in one tester's take (docs/specs/lab.md R51): suggestions to look, worded as what was seen.
//  Worked out from the screens file, the pointer, keys, speech and events each time it is read; nothing is stored.
//  Foundation only; tested in Lab/Tests/LabTroubleRulesTests.swift.
//
import Foundation

enum LabTroubleRules {
    /// Quick clicks: this far apart at most, all this close (of the screen's width).
    static let repeatGapMs = 700
    static let repeatReach = 0.03
    static let repeatCount = 3
    /// This many is trouble whether or not the screen answered.
    static let repeatAlways = 6
    static let typingMs = 3_000
    static let mergeMs = 5_000
    static let pauseMs = 20_000
    static let backAndForthMs = 60_000
    static let shortVisitMs = 1_000
    /// Less than this is the pointer lying still.
    static let pointerStill = 0.003
    /// Screen heights to widths: positions are 0 to 1 both ways.
    static let heightOverWidth = 9.0 / 16

    /// In time order. `device` is the tester's id in `events`; with `inputWasOff` or no pointer data only
    /// `backAndForth` can be told.
    static func find(screens: LabScreenFile?, pointer: LabPointerTrack?, keysMs: [Int], speech: [(start: Int, end: Int)],
                     events: [LabEvent], device: String?, totalMs: Int, inputWasOff: Bool) -> [LabTrouble] {
        let mine = LabEventRules.sorted(events).filter { e in device.map { LabEventRules.concerns(e, device: $0) } ?? true }
        let control = spans(mine, from: .controlStart, to: .controlEnd, totalMs: totalMs)
        let talk = spans(mine, from: .talkStart, to: .talkEnd, totalMs: totalMs)

        var found = backAndForth(screens)
        if !inputWasOff, let pointer, !pointer.isEmpty {
            let unanswered = Set(screens?.unansweredClicks ?? [])
            let left = pointer.clicks.filter { $0.button == "left" }.sorted { $0.t < $1.t }
            let repeated = repeatedClicks(left, unanswered: unanswered)
            found += repeated
            found += unansweredClicks(left, unanswered: unanswered, keys: keysMs, repeated: repeated)
            found += pauses(screens: screens, pointer: pointer, keys: keysMs, speech: speech, totalMs: totalMs)
                .filter { pause in !talk.contains { overlaps(pause, $0) } }
        }
        return found.filter { trouble in !control.contains { overlaps(trouble, $0) } }
            .sorted { ($0.startMs, $0.kind.rawValue) < ($1.startMs, $1.kind.rawValue) }
    }

    static func words(_ t: LabTrouble) -> String {
        switch t.kind {
        case .repeatedClicks: return "Clicked \(t.count) times in the same place"
        case .unansweredClick: return t.count > 1 ? "Clicked \(t.count) times, and nothing changed" : "Clicked, and nothing changed"
        case .longPause: return "Nothing happened for \((t.endMs - t.startMs) / 1000) s"
        case .backAndForth: return "Went back and forth between two screens \(t.count) times"
        }
    }

    // MARK: Clicks

    private static func close(_ a: LabPointerClick, _ b: LabPointerClick) -> Bool {
        let dx = a.x - b.x, dy = (a.y - b.y) * heightOverWidth
        return (dx * dx + dy * dy).squareRoot() <= repeatReach
    }

    private static func repeatedClicks(_ clicks: [LabPointerClick], unanswered: Set<Int>) -> [LabTrouble] {
        var out: [LabTrouble] = []
        var run: [LabPointerClick] = []
        func close_() {
            defer { run = [] }
            guard run.count >= repeatCount, let first = run.first, let last = run.last else { return }
            let dead = run.filter { unanswered.contains($0.t) }.count
            guard run.count >= repeatAlways || dead * 2 >= run.count else { return }
            out.append(LabTrouble(kind: .repeatedClicks, startMs: first.t, endMs: last.t, count: run.count))
        }
        for click in clicks {
            if let last = run.last, click.t - last.t > repeatGapMs || !run.allSatisfy({ close($0, click) }) { close_() }
            run.append(click)
        }
        close_()
        return out
    }

    private static func unansweredClicks(_ clicks: [LabPointerClick], unanswered: Set<Int>, keys: [Int],
                                         repeated: [LabTrouble]) -> [LabTrouble] {
        var out: [LabTrouble] = []
        for click in clicks where unanswered.contains(click.t) {
            if repeated.contains(where: { click.t >= $0.startMs && click.t <= $0.endMs }) { continue }
            // A click into a text field changes little; typing after it says it worked.
            if keys.contains(where: { $0 >= click.t && $0 <= click.t + typingMs }) { continue }
            if let last = out.last, click.t - last.endMs <= mergeMs {
                out[out.count - 1].endMs = click.t
                out[out.count - 1].count += 1
            } else {
                out.append(LabTrouble(kind: .unansweredClick, startMs: click.t, endMs: click.t, count: 1))
            }
        }
        return out
    }

    // MARK: Pauses

    private static func pauses(screens: LabScreenFile?, pointer: LabPointerTrack, keys: [Int], speech: [(start: Int, end: Int)],
                               totalMs: Int) -> [LabTrouble] {
        var busy: [(start: Int, end: Int)] = speech
        var instants = keys + pointer.clicks.map(\.t) + (screens?.visits.dropFirst().map(\.startMs) ?? [])
        var at: (x: Double, y: Double)?
        for i in pointer.t.indices {
            let (x, y) = (pointer.x[i], pointer.y[i])
            if let at, abs(x - at.x) < pointerStill, abs(y - at.y) < pointerStill { continue }
            at = (x, y)
            instants.append(pointer.t[i])
        }
        busy += instants.map { ($0, $0) }
        busy.append((totalMs, totalMs))
        var out: [LabTrouble] = []
        var until = 0
        for span in busy.sorted(by: { $0.start < $1.start }) {
            let next = min(span.start, totalMs)
            if next - until >= pauseMs { out.append(LabTrouble(kind: .longPause, startMs: until, endMs: next, count: 0)) }
            until = max(until, span.end)
        }
        return out
    }

    // MARK: Back and forth

    private static func backAndForth(_ file: LabScreenFile?) -> [LabTrouble] {
        guard let file else { return [] }
        let pages = Dictionary(file.screens.map { ($0.id, $0.page) }, uniquingKeysWith: { a, _ in a })
        var visits: [(page: Int, start: Int)] = []
        for v in file.visits where v.endMs - v.startMs >= shortVisitMs {
            let page = pages[v.screen] ?? v.screen
            if visits.last?.page != page { visits.append((page, v.startMs)) }
        }
        var out: [LabTrouble] = []
        var i = 0
        while i + 3 < visits.count {
            // Visits i...i+3 as A B A B, their three changes within the minute; then on while it goes on.
            func alternates(to j: Int) -> Bool {
                j < visits.count && visits[j].page == visits[j - 2].page && visits[j].start - visits[j - 2].start <= backAndForthMs
            }
            guard visits[i + 2].page == visits[i].page, alternates(to: i + 3),
                  visits[i + 3].start - visits[i + 1].start <= backAndForthMs else { i += 1; continue }
            var j = i + 3
            while alternates(to: j + 1) { j += 1 }
            out.append(LabTrouble(kind: .backAndForth, startMs: visits[i + 1].start, endMs: visits[j].start, count: j - i + 1))
            i = j + 1
        }
        return out
    }

    // MARK: Spans

    /// From each `from` event to the next `to`; one never closed runs to the end.
    private static func spans(_ events: [LabEvent], from: LabEventKind, to: LabEventKind, totalMs: Int) -> [(start: Int, end: Int)] {
        var out: [(start: Int, end: Int)] = []
        var open: Int?
        for e in events {
            if e.kind == from, open == nil { open = e.t }
            if e.kind == to, let start = open { out.append((start, e.t)); open = nil }
        }
        if let open { out.append((open, max(open, totalMs))) }
        return out
    }

    private static func overlaps(_ t: LabTrouble, _ span: (start: Int, end: Int)) -> Bool {
        t.startMs <= span.end && t.endMs >= span.start
    }
}
