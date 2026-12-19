//
//  InspectorRules.swift
//
//  What the editor's inspector shows, as pure rules (Foundation only,
//  Tests/InspectorRulesTests.swift, docs/specs/editor-redesign.md R34 to R40):
//  what is selected decides the subject; each subject has its title, its
//  subtitle and the actions it offers; the list of edits on the nothing-selected
//  page; the mark pill's active tool; the words used for lengths.
//
import Foundation

/// What the inspector is about. The cases are in precedence order: a clicked object wins over a
/// picked stretch, because picking one clears the other in the editor and a leftover must never hide it.
enum InspectorSubject: Equatable {
    enum Mark: Equatable { case blur, text, arrow }

    case nothing
    case pick
    case cut
    case speed
    case mark(Mark)
    case music
    case voice
    case clip
    /// A marked clip on the Clips row, clicked (its stretch is picked too) (R86).
    case markedClip
    /// A section block on the Sections lane, clicked (sections.md).
    case section
    /// A layer edit on the Screen or Camera lane (R59 to R63).
    case layer(LayerEditKind)
}

/// The editor's selection, as plain values.
struct InspectorFacts: Equatable {
    var pick: ClosedRange<Double>?
    var cutSelected = false
    var speedSelected = false
    var mark: InspectorSubject.Mark?
    var musicSelected = false
    var voiceSelected = false
    var clipSelected = false
    var markedClip = false
    var sectionSelected = false
    var layerEdit: LayerEditKind?
}

enum InspectorRules {
    static func subject(_ facts: InspectorFacts) -> InspectorSubject {
        if let mark = facts.mark { return .mark(mark) }
        if let kind = facts.layerEdit { return .layer(kind) }
        if facts.speedSelected { return .speed }
        if facts.cutSelected { return .cut }
        if facts.musicSelected { return .music }
        if facts.voiceSelected { return .voice }
        if facts.clipSelected { return .clip }
        if facts.sectionSelected { return .section }
        if facts.markedClip { return .markedClip }
        if facts.pick != nil { return .pick }
        return .nothing
    }

    static func title(_ subject: InspectorSubject) -> String {
        switch subject {
        case .nothing: "This video"
        case .pick: "Picked stretch"
        case .cut: "Removed stretch"
        case .speed: "Speed change"
        case .mark(.blur): "Blur"
        case .mark(.text): "Text"
        case .mark(.arrow): "Arrow"
        case .music: "Music"
        case .voice: "Voice"
        case .clip: "Joined take"
        case .markedClip: "Marked clip"
        case .section: "Section"
        case .layer(let kind): LayerBlocks.title(kind)
        }
    }

    /// "13:40 to 16:50 \u{00B7} 3:10": a range and its length.
    static func rangeLine(_ start: Double, _ end: Double) -> String {
        "\(clock(start)) to \(clock(end)) \u{00B7} \(clock(max(0, end - start)))"
    }

    /// "48:50 \u{00B7} saves as 40:07", or just the length when nothing is edited.
    static func lengthLine(original: Double, saved: Double) -> String {
        abs(original - saved) < 0.5 ? clock(original) : "\(clock(original)) \u{00B7} saves as \(clock(saved))"
    }

    /// "4:05", "1:02:09".
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: A picked stretch (R35)

    enum PickAction: String, Equatable, CaseIterable {
        case remove, speed, blur, text, arrow
    }

    struct PickSection: Equatable {
        var title: String
        var actions: [PickAction]
    }

    /// Everything that can be done to a picked stretch, grouped by what it touches. The camera group
    /// comes with the layer edits (P4) and is absent until then.
    static let pickSections: [PickSection] = [
        PickSection(title: "The whole video", actions: [.remove, .speed]),
        PickSection(title: "On the picture", actions: [.blur, .text, .arrow]),
    ]

    static func name(_ action: PickAction) -> String {
        switch action {
        case .remove: "Remove"
        case .speed: "Speed"
        case .blur: "Blur part of the picture"
        case .text: "Add text"
        case .arrow: "Add an arrow"
        }
    }

    static func detail(_ action: PickAction) -> String {
        switch action {
        case .remove: "Take it out of the video"
        case .speed: "Faster or slower"
        case .blur: "Then drag a box on the picture"
        case .text: "Then drag a box on the picture"
        case .arrow: "Then drag from the tail to the tip"
        }
    }

    /// The key shown on the row ("" when there is none).
    static func key(_ action: PickAction) -> String {
        switch action {
        case .remove: "\u{232B}"
        case .blur: "\u{21E7}B"
        default: ""
        }
    }

    // MARK: The mark pill on the viewer (R39)

    enum MarkTool: String, Equatable, CaseIterable {
        case select, blur, text, arrow, crop
    }

    /// Which tool the pill shows as active: crop while cropping, the armed mark while a box is
    /// waiting to be drawn, else Select.
    static func activeTool(pending: InspectorSubject.Mark?, cropping: Bool) -> MarkTool {
        if cropping { return .crop }
        switch pending {
        case .blur: return .blur
        case .text: return .text
        case .arrow: return .arrow
        case nil: return .select
        }
    }

    static func name(_ tool: MarkTool) -> String { tool.rawValue.capitalized }

    // MARK: Nothing selected: the list of edits (R36)

    /// What a click on a row of the list selects.
    enum EditTarget: Equatable {
        case trim, cut, speed, mark, crop, music, joined
    }

    struct EditRow: Equatable {
        var target: EditTarget
        var title: String
        var detail: String
    }

    struct EditFacts: Equatable {
        var trimStart = 0.0
        var trimEnd = 0.0
        var duration = 0.0
        var cuts: [Double] = []
        var speeds: [(factor: Double, length: Double)] = []
        var blurs = 0
        var texts = 0
        var arrows = 0
        var crop = false
        var musicName: String?
        var joinedCount = 0

        static func == (a: EditFacts, b: EditFacts) -> Bool {
            a.trimStart == b.trimStart && a.trimEnd == b.trimEnd && a.duration == b.duration && a.cuts == b.cuts
                && a.speeds.map(\.factor) == b.speeds.map(\.factor) && a.speeds.map(\.length) == b.speeds.map(\.length)
                && a.blurs == b.blurs && a.texts == b.texts && a.arrows == b.arrows && a.crop == b.crop
                && a.musicName == b.musicName && a.joinedCount == b.joinedCount
        }
    }

    static func editRows(_ f: EditFacts) -> [EditRow] {
        var rows: [EditRow] = []
        let head = f.trimStart > 0.05, tail = f.trimEnd < f.duration - 0.05
        if head || tail {
            let detail: String
            if head && tail { detail = "\(clock(f.trimStart)) and \(clock(f.duration - f.trimEnd)) off the ends" }
            else if head { detail = "\(clock(f.trimStart)) off the start" }
            else { detail = "\(clock(f.duration - f.trimEnd)) off the end" }
            rows.append(EditRow(target: .trim, title: "Trimmed", detail: detail))
        }
        if !f.cuts.isEmpty {
            let total = f.cuts.reduce(0, +)
            rows.append(EditRow(target: .cut,
                                title: f.cuts.count == 1 ? "1 stretch removed" : "\(f.cuts.count) stretches removed",
                                detail: "\(clock(total)) in all"))
        }
        if !f.speeds.isEmpty {
            if f.speeds.count == 1, let one = f.speeds.first {
                rows.append(EditRow(target: .speed, title: one.factor < 1 ? "Slower" : "Faster",
                                    detail: "\(factorText(one.factor)) for \(clock(one.length))"))
            } else {
                rows.append(EditRow(target: .speed, title: "\(f.speeds.count) speed changes",
                                    detail: f.speeds.map { factorText($0.factor) }.joined(separator: ", ")))
            }
        }
        var marks: [String] = []
        if f.blurs > 0 { marks.append(f.blurs == 1 ? "1 blur" : "\(f.blurs) blurs") }
        if f.texts > 0 { marks.append(f.texts == 1 ? "1 text" : "\(f.texts) texts") }
        if f.arrows > 0 { marks.append(f.arrows == 1 ? "1 arrow" : "\(f.arrows) arrows") }
        if !marks.isEmpty {
            rows.append(EditRow(target: .mark, title: "On the picture", detail: marks.joined(separator: ", ")))
        }
        if f.crop { rows.append(EditRow(target: .crop, title: "Cropped", detail: "The picture is cut to a box")) }
        if let name = f.musicName { rows.append(EditRow(target: .music, title: name, detail: "Music under the video")) }
        if f.joinedCount > 0 {
            rows.append(EditRow(target: .joined,
                                title: f.joinedCount == 1 ? "1 video joined" : "\(f.joinedCount) videos joined",
                                detail: "After this one"))
        }
        return rows
    }

    /// "2\u{00D7}", "0.5\u{00D7}".
    static func factorText(_ factor: Double) -> String {
        let text = factor == factor.rounded() ? String(Int(factor)) : String(format: "%g", factor)
        return "\(text)\u{00D7}"
    }

    /// The four hints of an unedited video stay while nothing is edited (m5).
    static let emptyHints: [String] = [
        "Drag the ends of the video bar to trim it.",
        "Drag across the timeline to pick a stretch, then remove it, speed it up or blur it.",
        "Click a sentence in the transcript to cut it out.",
        "Click the timeline to jump to that moment.",
    ]

    /// The recorded clicks and keys switches only mean something for a screen recording that has events.
    static func showsRecordedInput(hasEvents: Bool) -> Bool { hasEvents }

    // MARK: Words for the take's switches

    static func voicesLine(on: Bool, people: Int) -> String {
        on ? "Each person is a lane under the video. Open Voices to mute, solo or turn one up."
           : "The recording's own mixed sound is used."
    }

    // MARK: The footer

    static func footerNote() -> String { "Save keeps your edits as a version. This recording stays as it is." }
}
