//
//  QuestionLaneRules.swift
//  Greenroom
//
//  The editor's Questions lane as pure rules (docs/specs/stage-questions.md Q3.1): a bar per stretch a question was on
//  screen, a tick where it was answered. Placed on the timeline the way the Clips row places marks: each take's question
//  log is read on its own (`QuestionTrack`), moved by the take's offset on the joined timeline and cut to the take's
//  length. Cuts and speed change nothing here: like Clips, the lane stays on the timeline's own clock and the removed
//  bands and the speed badges run through it. Foundation only; the tests compile this file.
//

import Foundation

enum QuestionLane {
    /// One take on the joined timeline: where it starts and how long it is (the same pieces the Clips row uses).
    struct Piece: Equatable {
        var offset: Double
        var duration: Double
        var track: QuestionTrack
    }

    /// One bar: a stretch on screen.
    struct Bar: Equatable, Identifiable {
        var id: String
        var question: String
        var piece: Int
        /// Timeline seconds.
        var start: Double
        var end: Double
        /// The words on the bar.
        var label: String
        /// Who asked, when known.
        var asker: String
        /// Answered when the bar ends (the tick sits on the bar's end).
        var answeredAtEnd: Bool
        var answeredAt: Double?
        /// Still up when the take ended.
        var upAtEnd: Bool
        /// How the stretch ended, in words ("answered", "hidden", "replaced by the next question").
        var endedBy: QuestionLogEvent.End?
    }

    /// A tick with no bar to sit on: answered without being shown, or answered a while after it came off.
    struct Tick: Equatable, Identifiable {
        var id: String
        var question: String
        var piece: Int
        var at: Double
        var label: String
        var asker: String
    }

    struct Placed: Equatable {
        var bars: [Bar] = []
        var ticks: [Tick] = []
        var isEmpty: Bool { bars.isEmpty && ticks.isEmpty }
    }

    /// How close an answer must be to a bar's end to count as that bar's tick.
    static let tickSnap = 1.0

    static func placed(_ pieces: [Piece]) -> Placed {
        var out = Placed()
        for (index, piece) in pieces.enumerated() {
            for item in piece.track.visible {
                let label = item.text.isEmpty ? "A question" : item.text
                let asker = QuestionWords.asker(item)
                // The stretch nearest the answer takes its tick.
                var tickBar: Int?
                if let a = item.answeredAt {
                    let candidates = item.spans.enumerated().filter { abs($0.element.end - a) <= tickSnap }
                    tickBar = candidates.min { abs($0.element.end - a) < abs($1.element.end - a) }?.offset
                }
                for (k, span) in item.spans.enumerated() {
                    let start = min(max(0, span.start), piece.duration)
                    let end = min(max(start, span.end), piece.duration)
                    guard span.start < piece.duration else { continue }
                    let answeredHere = tickBar == k
                    out.bars.append(Bar(id: "\(item.id)-\(index)-\(k)", question: item.id, piece: index,
                                        start: piece.offset + start, end: piece.offset + end, label: label, asker: asker,
                                        answeredAtEnd: answeredHere, answeredAt: answeredHere ? item.answeredAt : nil,
                                        upAtEnd: span.endedBy == nil, endedBy: span.endedBy))
                }
                if let a = item.answeredAt, tickBar == nil, a <= piece.duration {
                    out.ticks.append(Tick(id: "\(item.id)-\(index)-answered", question: item.id, piece: index,
                                          at: piece.offset + a, label: label, asker: asker))
                }
            }
        }
        out.bars.sort { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
        out.ticks.sort { $0.at < $1.at }
        return out
    }

    // MARK: Words (R29: what VoiceOver says)

    /// "Question: How do I start? Maya"
    static func label(_ bar: Bar) -> String {
        "Question: \(QuestionWords.short(bar.label, limit: 80))" + (bar.asker.isEmpty ? "" : ", asked by \(bar.asker)")
    }

    /// "On screen 3:10 to 3:55, answered 3:55" / "On screen 3:10 to 5:00, still up when the recording ended"
    static func value(_ bar: Bar) -> String {
        var s = "On screen \(QuestionWords.clock(bar.start)) to \(QuestionWords.clock(bar.end))"
        if let a = bar.answeredAt { s += ", answered \(QuestionWords.clock(a))" }
        else if bar.upAtEnd { s += ", still up when the recording ended" }
        else if let end = bar.endedBy {
            switch end {
            case .replaced: s += ", then replaced by the next question"
            case .hidden: s += ", then hidden"
            case .answered: s += ", then answered"
            case .deleted: break
            }
        }
        return s
    }

    static func label(_ tick: Tick) -> String {
        "Question answered: \(QuestionWords.short(tick.label, limit: 80))" + (tick.asker.isEmpty ? "" : ", asked by \(tick.asker)")
    }

    static func value(_ tick: Tick) -> String { "Answered at \(QuestionWords.clock(tick.at)), not on screen" }

    /// The lane's header, for VoiceOver: "Questions lane, 3 questions".
    static func laneLabel(_ placed: Placed) -> String {
        let n = Set(placed.bars.map(\.question) + placed.ticks.map(\.question)).count
        return "Questions lane, \(n) question\(n == 1 ? "" : "s")"
    }
}
