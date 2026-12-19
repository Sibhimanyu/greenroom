//
//  TimelineLaneRules.swift
//
//  The lane timeline as pure rules (Foundation + CoreGraphics only,
//  Tests/TimelineLaneRulesTests.swift, docs/specs/editor-redesign.md R15 to R30):
//  one clock for every lane (`TimelineAxis`), which lanes show and how tall
//  they are (`LanePlan`), what a press means where it lands (`LaneHitRules`),
//  edge snapping, zoom, ruler steps, and the plain words the lanes say to
//  VoiceOver and in the Voices summary.
//
import CoreGraphics
import Foundation

// MARK: - One clock (R18)

/// The only place time becomes a point and back. Every lane, band, handle and
/// the gesture layer use the same axis, so a removed stretch lines up on every
/// lane. `origin` is the room the lane headers take on the left of the content.
struct TimelineAxis: Equatable {
    var duration: Double
    /// Width of the time area in points (the viewport times the zoom).
    var width: CGFloat
    var origin: CGFloat = 0

    func x(for seconds: Double) -> CGFloat {
        guard duration > 0 else { return origin }
        return origin + CGFloat(seconds / duration) * width
    }

    /// The time under a point, kept inside the timeline.
    func time(at x: CGFloat) -> Double {
        guard width > 0, duration > 0 else { return 0 }
        return min(max(0, Double((x - origin) / width) * duration), duration)
    }

    var secondsPerPoint: Double { duration / Double(max(1, width)) }

    /// Content width of the zoomed time area: `viewport` at zoom 1.
    static func zoomedWidth(viewport: CGFloat, zoom: Double) -> CGFloat {
        max(viewport, viewport * CGFloat(TimelineZoom.clamp(zoom)))
    }
}

// MARK: - Zoom (R22)

enum TimelineZoom {
    static let range: ClosedRange<Double> = 1...16

    static func clamp(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(max(zoom, range.lowerBound), range.upperBound)
    }

    static func stepIn(_ zoom: Double) -> Double { clamp(zoom * 2) }
    static func stepOut(_ zoom: Double) -> Double { clamp(zoom / 2) }
    /// Fit: the whole timeline across the viewport.
    static let fit = 1.0
    static func isFit(_ zoom: Double) -> Bool { zoom <= 1.0001 }

    /// The slider runs 0...1 and is logarithmic, so each step of the slider is the same ratio.
    static func slider(forZoom zoom: Double) -> Double {
        log(clamp(zoom)) / log(range.upperBound)
    }

    static func zoom(forSlider value: Double) -> Double {
        clamp(pow(range.upperBound, min(max(value, 0), 1)))
    }

    /// "4×", "1.5×".
    static func label(_ zoom: Double) -> String {
        let z = clamp(zoom)
        return abs(z - z.rounded()) < 0.05 ? "\(Int(z.rounded()))×" : String(format: "%.1f×", z)
    }
}

// MARK: - Ruler

enum TimelineRuler {
    /// The smallest step that keeps ruler labels at least 70 pt apart.
    static func step(duration: Double, width: CGFloat) -> Double {
        let candidates: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1200, 1800]
        let length = max(duration, 0.1)
        for candidate in candidates where CGFloat(candidate / length) * width >= 70 { return candidate }
        return 3600
    }
}

// MARK: - Which lanes, how tall (R15, R16, R17, R19)

enum LaneKind: Equatable {
    case sections, clips, questions, video, notes, screen, camera, voices, music
}

/// The lane stack under the ruler, top to bottom, with a gap between lanes.
struct LanePlan: Equatable {
    static let ruler: CGFloat = 24
    static let clipsHeight: CGFloat = 20
    /// The Sections lane (sections.md): a block per section of the take, above Clips.
    static let sectionsHeight: CGFloat = SectionLane.height
    /// The Questions lane (stage-questions Q3.1): a bar per time a question was on screen.
    static let questionsHeight: CGFloat = 20
    static let videoHeight: CGFloat = 56
    static let noteRowHeight: CGFloat = 20
    /// The Voices lane: the combined lane when collapsed, and its first row when open.
    static let voicesHeight: CGFloat = 28
    static let voiceHeight: CGFloat = 26
    static let musicHeight: CGFloat = 28
    /// The Screen and Camera lanes (R59): one row of blocks, taller with overlapping edits.
    static let layerRowHeight: CGFloat = 22
    static let layerLaneMinHeight: CGFloat = 28
    static let gap: CGFloat = 2
    /// The open voices list scrolls past this height: five people.
    static let voiceListCap: CGFloat = 5 * voiceHeight + 4 * gap

    struct Row: Equatable {
        var kind: LaneKind
        /// From the top of the lanes (below the ruler).
        var top: CGFloat
        var height: CGFloat
    }

    var rows: [Row]
    /// The height of the lanes, not counting the ruler.
    var total: CGFloat
    /// How many people the Voices lane has (0: no lane).
    var voiceCount: Int
    var voicesOpen: Bool

    var totalWithRuler: CGFloat { Self.ruler + total }

    func row(_ kind: LaneKind) -> Row? { rows.first { $0.kind == kind } }

    /// The area under the combined Voices lane that holds the per-person lanes.
    var voiceListHeight: CGFloat { Self.voiceListHeight(count: voicesOpen ? voiceCount : 0) }

    /// True when the open list is taller than its cap and scrolls by itself.
    var voiceListScrolls: Bool { voicesOpen && Self.voiceContent(count: voiceCount) > Self.voiceListCap }

    static func voiceContent(count: Int) -> CGFloat {
        count > 0 ? CGFloat(count) * voiceHeight + CGFloat(count - 1) * gap : 0
    }

    static func voiceListHeight(count: Int) -> CGFloat { min(voiceListCap, voiceContent(count: count)) }

    /// A layer lane holding `rows` rows of blocks (0 or 1 rows: the minimum).
    static func layerLaneHeight(rows: Int) -> CGFloat {
        rows <= 1 ? layerLaneMinHeight : CGFloat(rows) * layerRowHeight + CGFloat(rows - 1) * gap
    }

    static func noteHeight(rows: Int) -> CGFloat {
        rows > 0 ? CGFloat(rows) * noteRowHeight + CGFloat(rows - 1) * gap : 0
    }

    /// - hasClips: the take has marked clips (the Clips lane only shows then).
    /// - noteRows: rows for blur / text / arrow bars (0: no lane).
    /// - voiceCount: people with a voice lane (0: none; the take's own sound plays).
    /// - layerRows: the rows of Screen and Camera blocks, or nil when those lanes are not shown (R59).
    static func make(hasSections: Bool = false, hasClips: Bool, hasQuestions: Bool = false, noteRows: Int, voiceCount: Int, voicesOpen: Bool,
                     layerRows: (screen: Int, camera: Int)? = nil) -> LanePlan {
        var items: [(LaneKind, CGFloat)] = []
        if hasSections { items.append((.sections, sectionsHeight)) }
        if hasClips { items.append((.clips, clipsHeight)) }
        if hasQuestions { items.append((.questions, questionsHeight)) }
        items.append((.video, videoHeight))
        if noteRows > 0 { items.append((.notes, noteHeight(rows: noteRows))) }
        if let layerRows {
            items.append((.screen, layerLaneHeight(rows: layerRows.screen)))
            items.append((.camera, layerLaneHeight(rows: layerRows.camera)))
        }
        let open = voicesOpen && voiceCount > 0
        if voiceCount > 0 {
            items.append((.voices, voicesHeight + (open ? gap + voiceListHeight(count: voiceCount) : 0)))
        }
        items.append((.music, musicHeight))
        var rows: [Row] = []
        var y: CGFloat = 0
        for (kind, height) in items {
            rows.append(Row(kind: kind, top: y, height: height))
            y += height + gap
        }
        return LanePlan(rows: rows, total: max(0, y - gap), voiceCount: voiceCount, voicesOpen: open)
    }

    /// Where bars of one kind go inside a lane: a speed badge lives on the Video lane.
    static func speedBadgeHeight() -> CGFloat { 16 }
}

/// Greedy interval packing so overlapping blur / text / arrow bars get their own row (up to 3).
enum LaneRows {
    static func pack(_ items: [(id: UUID, start: Double, end: Double)]) -> (rows: [UUID: Int], count: Int) {
        var ends: [Double] = []
        var rows: [UUID: Int] = [:]
        for item in items.sorted(by: { $0.start < $1.start }) {
            if let free = ends.firstIndex(where: { $0 <= item.start + 0.01 }) {
                ends[free] = item.end
                rows[item.id] = free
            } else if ends.count < 3 {
                ends.append(item.end)
                rows[item.id] = ends.count - 1
            } else {
                rows[item.id] = 2
            }
        }
        return (rows, ends.count)
    }
}

enum LaneLayout {
    /// 184 for a wide timeline, 140 below (names truncate; the full name is on hover).
    static func headerWidth(forWidth width: CGFloat) -> CGFloat { width >= 1000 ? 184 : 140 }

    /// Text inside a bar shows from 70 pt wide (R19).
    static let labelMinWidth: CGFloat = 70
    static func showsLabel(barWidth: CGFloat) -> Bool { barWidth >= labelMinWidth }
}

// MARK: - Removed bands across every lane (R20)

struct RemovedBand: Equatable {
    var start: CGFloat
    var end: CGFloat
    /// "Removed 4:00" when the band is wide enough to carry it, else nil.
    var label: String?
}

enum RemovedBands {
    static func make(cuts: [(start: Double, end: Double)], axis: TimelineAxis) -> [RemovedBand] {
        cuts.map { cut in
            let x0 = axis.x(for: cut.start)
            let x1 = max(x0 + 2, axis.x(for: cut.end))
            let seconds = cut.end - cut.start
            return RemovedBand(start: x0, end: x1,
                               label: LaneLayout.showsLabel(barWidth: x1 - x0) ? "Removed \(LaneWords.clock(seconds))" : nil)
        }
    }
}

// MARK: - Where a press lands (R21)

enum LaneHitTarget: Equatable {
    case ignore
    case scrub
    case trimLead
    case trimTrail
    case mergeTrimLead(Int)
    case mergeTrimTrail(Int)
    case cutEdge(id: UUID, isLead: Bool)
    /// An edge of a section block on the Sections lane (sections.md SC10).
    case sectionEdge(id: String, isLead: Bool)
    case select(anchor: Double)
}

enum LaneHitRules {
    /// Handle hit width: 24 pt (R30), so 12 each side.
    static let tolerance: CGFloat = 12

    /// A press at `point` (in the content, y from the top of the ruler).
    /// - The ruler scrubs.
    /// - Handles count only on the Video lane; the closest one within the tolerance wins.
    /// - Anywhere else on any lane starts a pick (a click is a seek, decided on release).
    static func decide(point: CGPoint, plan: LanePlan, axis: TimelineAxis,
                       handles: [(x: CGFloat, target: LaneHitTarget)]) -> LaneHitTarget {
        if point.y < LanePlan.ruler { return .scrub }
        let y = point.y - LanePlan.ruler
        if let video = plan.row(.video), y >= video.top - 4, y <= video.top + video.height + 4 {
            if let best = handles.min(by: { abs($0.x - point.x) < abs($1.x - point.x) }),
               abs(best.x - point.x) <= tolerance {
                return best.target
            }
        }
        return .select(anchor: axis.time(at: point.x))
    }

    /// A pick from `anchor` to `current`, kept inside the timeline; nil when shorter than 0.15 s.
    static func pick(anchor: Double, current: Double, duration: Double, minimum: Double = 0.15) -> ClosedRange<Double>? {
        let a = min(max(anchor, 0), duration)
        let b = min(max(current, 0), duration)
        let range = min(a, b)...max(a, b)
        return range.upperBound - range.lowerBound >= minimum ? range : nil
    }
}

// MARK: - Snapping (R21)

enum LaneSnap {
    /// Within 6 pt an edge snaps to the nearest candidate (R21); nil when none is close.
    static let distance: CGFloat = 6

    static func snapped(_ seconds: Double, candidates: [Double], axis: TimelineAxis, enabled: Bool = true) -> Double {
        guard enabled, axis.width > 0 else { return seconds }
        let x = axis.x(for: seconds)
        var best: (distance: CGFloat, time: Double)?
        for candidate in candidates {
            let d = abs(axis.x(for: candidate) - x)
            if d <= distance, best == nil || d < best!.distance { best = (d, candidate) }
        }
        return best?.time ?? seconds
    }
}

// MARK: - Voices lane (R15, R16, R23)

struct LaneVoice: Equatable, Identifiable {
    var file: String
    var name: String
    var id: String { file }
}

enum VoiceLaneSummary {
    /// What is not default, in a short line: "2 muted · Priya soloed · Arun −6 dB".
    /// Nil when everything is as recorded.
    static func text(voices: [LaneVoice], settings: VoiceMixSettings) -> String? {
        var muted: [String] = []
        var soloed: [String] = []
        var changed: [(name: String, volume: Double)] = []
        for voice in voices {
            let lane = settings.lane(voice.file)
            if lane.mute { muted.append(voice.name) }
            else if lane.solo { soloed.append(voice.name) }
            else if abs(lane.volume - 1) > 0.005, decibels(lane.volume) != "0 dB" { changed.append((voice.name, lane.volume)) }
        }
        var parts: [String] = []
        if muted.count == 1 { parts.append("\(muted[0]) muted") }
        else if muted.count > 1 { parts.append("\(muted.count) muted") }
        if soloed.count == 1 { parts.append("\(soloed[0]) soloed") }
        else if soloed.count > 1 { parts.append("\(soloed.count) soloed") }
        if changed.count > 0, changed.count <= 2 {
            for item in changed { parts.append("\(item.name) \(decibels(item.volume))") }
        } else if changed.count > 2 {
            parts.append("\(changed.count) volumes changed")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A volume factor in decibels, with a true minus sign: 0.5 is "−6 dB", 2 is "+6 dB".
    static func decibels(_ factor: Double) -> String {
        guard factor > 0.0001 else { return "silent" }
        let db = Int((20 * log10(factor)).rounded())
        if db == 0 { return "0 dB" }
        return db < 0 ? "\u{2212}\(-db) dB" : "+\(db) dB"
    }
}

extension VoiceMixSettings {
    /// A lane's new setting folded in through the mix rules, so Mute and Solo never both stay on (R2.5).
    func applying(_ new: VoiceLaneSetting, for file: String) -> VoiceMixSettings {
        var next = self
        let old = lane(file)
        if new.mute != old.mute { next.setMute(new.mute, for: file) }
        if new.solo != old.solo { next.setSolo(new.solo, for: file) }
        if new.volume != old.volume { next.setVolume(new.volume, for: file) }
        return next
    }
}

enum VoiceCombine {
    /// One waveform for everyone: per bucket, the loudest voice as it is heard
    /// (its peak times its volume, up to 1). A muted voice adds nothing.
    static func peaks(_ lanes: [[Float]], volumes: [Float]) -> [Float] {
        let count = lanes.map(\.count).max() ?? 0
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        for (index, lane) in lanes.enumerated() {
            let volume = index < volumes.count ? volumes[index] : 1
            guard volume > 0 else { continue }
            for (bucket, peak) in lane.enumerated() {
                out[bucket] = max(out[bucket], min(1, peak * volume))
            }
        }
        return out
    }
}

/// The lane group's open or closed choice, kept per take beside its voice mix (R15).
/// It is a view setting, not an edit: it is not in undo.
struct LaneViewState: Codable, Equatable {
    var voicesOpen = false

    static let fileName = "editor-view.json"

    static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

    static func load(in folder: URL) -> LaneViewState {
        guard let data = try? Data(contentsOf: url(in: folder)),
              let found = try? JSONDecoder().decode(LaneViewState.self, from: data) else { return LaneViewState() }
        return found
    }

    @discardableResult
    static func save(_ state: LaneViewState, in folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(state) else { return false }
        return (try? data.write(to: url(in: folder), options: .atomic)) != nil
    }
}

// MARK: - Words (R29)

enum LaneWords {
    /// "13:40", "1:02:03" (matches SessionDetailRules.clock for these ranges).
    static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "3 minutes 10 seconds".
    static func spoken(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hour\(h == 1 ? "" : "s")") }
        if m > 0 { parts.append("\(m) minute\(m == 1 ? "" : "s")") }
        if s > 0 || parts.isEmpty { parts.append("\(s) second\(s == 1 ? "" : "s")") }
        return parts.joined(separator: " ")
    }

    /// A clip's accessibility value: "26:00 to 30:00".
    static func range(_ start: Double, _ end: Double) -> String { "\(clock(start)) to \(clock(end))" }

    /// Announced when picking ends.
    static func picked(_ range: ClosedRange<Double>) -> String {
        "Picked \(clock(range.lowerBound)) to \(clock(range.upperBound)), \(spoken(range.upperBound - range.lowerBound))"
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }

    /// "Video lane, 2 removed stretches, 1 speed change".
    static func videoLane(removed: Int, speeds: Int, joins: Int, splits: Int = 0) -> String {
        var parts = ["Video lane"]
        if splits > 0 { parts.append(count(splits, "split", "splits")) }
        if removed > 0 { parts.append(count(removed, "removed stretch", "removed stretches")) }
        if speeds > 0 { parts.append(count(speeds, "speed change", "speed changes")) }
        if joins > 0 { parts.append(count(joins, "joined clip", "joined clips")) }
        return parts.joined(separator: ", ")
    }

    /// The Voices lane header: "Voices lane, 8 people" with its state and summary as the value.
    static func voicesLane(people: Int) -> String { "Voices lane, \(count(people, "person", "people"))" }

    static func voicesValue(open: Bool, summary: String?, separate: Bool) -> String {
        guard separate else { return "Using the recording's own sound" }
        let state = open ? "Expanded" : "Collapsed"
        return summary.map { "\(state). \($0)" } ?? state
    }

    /// "Volume 50 percent" for the adjustable voice header.
    static func volume(_ factor: Double) -> String { "\(Int((factor * 100).rounded())) percent" }

    /// The Voices header line: "Voices, 8 people".
    static func voicesTitle(people: Int) -> String { "Voices, \(count(people, "person", "people"))" }
}
