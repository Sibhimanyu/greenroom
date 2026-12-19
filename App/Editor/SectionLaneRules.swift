//
//  SectionLaneRules.swift
//  Greenroom
//
//  The editor's Sections lane as pure rules (docs/specs/sections.md SC1 to SC4, SC10; Foundation + CoreGraphics only, Tests/SectionLaneRulesTests):
//  where a take's sections sit on the timeline, what dragging an edge edits (a shared edge is the LATER section's start), where an edge may
//  go and snap, and the words the lane, its blocks and the inspector say. The data rules are `SectionRules`.
//
import CoreGraphics
import Foundation

enum SectionLane {
    static let height: CGFloat = 22

    /// One block on the lane, in timeline seconds.
    struct Block: Equatable, Identifiable {
        var id: String
        var name: String
        var start: Double
        var end: Double
        /// "asha@x.com" when someone is set as the person it is for.
        var assignee: String?
        var selected = false
    }

    /// The sections of ONE take on the timeline: the editor opens one take, so its sections are the lane (a joined take's are not drawn).
    /// `duration` is the take's length in seconds; a block is cut to it.
    static func placed(_ sections: [SectionRules.Section], takeNo: Int, duration: Double, selected: String? = nil) -> [Block] {
        sections.filter { $0.takeNo == takeNo }.sorted { $0.startMs < $1.startMs }.compactMap { s in
            let start = Double(s.startMs) / 1000
            guard start < duration || duration <= 0 else { return nil }
            let end = duration > 0 ? min(Double(s.endMs) / 1000, duration) : Double(s.endMs) / 1000
            return Block(id: s.id, name: s.name, start: start, end: max(start, end), assignee: s.assignee?.email, selected: s.id == selected)
        }
    }

    // MARK: What an edge drag edits (SC10)

    /// The change a drag makes, in the shape of `SectionRules.Edit`: this section's start, another's start, or this one's own end.
    struct EdgeChange: Equatable {
        var id: String
        var startMs: Int?
        var endMs: Int?
    }

    /// Where an edge may go: at least `minLengthMs` from its neighbours, inside the take.
    static func clamp(_ ms: Int, id: String, isLead: Bool, in sections: [SectionRules.Section], takeEndMs: Int) -> Int {
        guard let s = sections.first(where: { $0.id == id }) else { return ms }
        let mine = sections.filter { $0.takeNo == s.takeNo }.sorted { $0.startMs < $1.startMs }
        guard let i = mine.firstIndex(where: { $0.id == id }) else { return ms }
        let gap = SectionRules.minLengthMs
        if isLead {
            let low = i > 0 ? mine[i - 1].startMs + gap : 0
            return min(max(ms, low), max(low, s.endMs - gap))
        }
        if i + 1 < mine.count, mine[i + 1].startMs == s.endMs {
            // The shared edge is the next section's start: it may go as far as the next one's end less a gap.
            return min(max(ms, s.startMs + gap), max(s.startMs + gap, mine[i + 1].endMs - gap))
        }
        return min(max(ms, s.startMs + gap), max(s.startMs + gap, takeEndMs))
    }

    /// Dragging `id`'s lead or trail edge to `ms` (already clamped): the lead is this start; the trail is the next section's start when
    /// they share the edge (so nothing overlaps and nothing is left empty), else a hand-set end.
    static func change(_ ms: Int, id: String, isLead: Bool, in sections: [SectionRules.Section]) -> EdgeChange? {
        guard let s = sections.first(where: { $0.id == id }) else { return nil }
        if isLead { return EdgeChange(id: id, startMs: ms, endMs: nil) }
        let mine = sections.filter { $0.takeNo == s.takeNo }.sorted { $0.startMs < $1.startMs }
        if let i = mine.firstIndex(where: { $0.id == id }), i + 1 < mine.count, mine[i + 1].startMs == s.endMs {
            return EdgeChange(id: mine[i + 1].id, startMs: ms, endMs: nil)
        }
        return EdgeChange(id: id, startMs: nil, endMs: ms)
    }

    /// Edges to snap to: every section edge except the one being dragged, and the playhead.
    static func snapCandidates(_ blocks: [Block], dragging id: String, playhead: Double) -> [Double] {
        var out: [Double] = [playhead]
        for b in blocks where b.id != id { out += [b.start, b.end] }
        return out
    }

    // MARK: A new one at the playhead (SC10)

    /// Whether "New section at the playhead" makes sense: not on top of another one's first second.
    static func canAdd(at ms: Int, in sections: [SectionRules.Section], takeNo: Int, takeEndMs: Int) -> Bool {
        guard ms >= 0, ms + SectionRules.minLengthMs <= max(takeEndMs, SectionRules.minLengthMs) || takeEndMs == 0 else { return false }
        return !sections.contains { $0.takeNo == takeNo && abs($0.startMs - ms) < SectionRules.minLengthMs }
    }

    // MARK: Words

    static let laneTitle = "Sections"
    static let hint = "Drag an edge to move it. Select it to rename, set who it is for, or share it."
    static let addTitle = "New section here"
    static let renameTitle = "Rename"
    static let removeTitle = "Remove section"
    static let shareTitle = "Share this section\u{2026}"
    static let assignTitle = "For\u{2026}"
    static let assignPrompt = "Email address (optional)"
    static let removeNote = "Removing a section does not delete anything from the recording. Feedback in it stays with the take."
    static let assignNote = "Setting who it is for does not share anything. Use Share to give them access."

    static func label(_ b: Block) -> String { b.name }
    static func value(_ b: Block) -> String { "\(LaneWords.clock(b.start)) to \(LaneWords.clock(b.end))" }
    static func lane(count: Int) -> String { "Sections lane, \(count == 1 ? "1 section" : "\(count) sections")" }
}
