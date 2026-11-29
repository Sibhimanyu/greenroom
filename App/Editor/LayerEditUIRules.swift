//
//  LayerEditUIRules.swift
//  Greenroom
//
//  The editor's controls for the stage 3 layer edits, as pure rules (Foundation + CoreGraphics only,
//  Tests/LayerEditUIRulesTests.swift, docs/specs/editor-redesign.md R55 to R66 and editor-layers.md R18):
//  the editor's clock against the recording's, whether the layers can be edited and what an action
//  offers for a picked stretch (and why not), the blocks on the Screen and Camera lanes, the words, the
//  overlap line and the blur strengths. The engine is LayerEdits.swift; the UI is TimelineLanesView,
//  EditorInspector and EditorLayerEdits.
//
import CoreGraphics
import Foundation

// MARK: - One clock again (R55)

/// The lanes, cuts and picks are in TIMELINE time (the video file's own clock, joined clips after it); a layer edit is
/// in RECORDING time (seconds from the take's first frame, `LayerTimeMap`). For the take itself they differ by the
/// MP4's first picture time (`videoStart`, a few hundredths of a second); a joined clip has no recording time.
enum LayerEditTimes {
    /// An edit is never shorter than this, so a blip of a click does not make an edit nobody can see.
    static let minLength = 0.15

    static func recording(_ timeline: Double, videoStart: Double) -> Double { max(0, timeline - videoStart) }
    static func timeline(_ recording: Double, videoStart: Double) -> Double { recording + videoStart }

    /// The recording-time range of a timeline stretch: cut to the take (`takeDuration` is the file's length on the
    /// timeline); nil when too little of it lies in the take (it is in a joined clip).
    static func recordingRange(start: Double, end: Double, takeDuration: Double, videoStart: Double) -> (start: Double, end: Double)? {
        let lo = max(0, min(start, end)), hi = min(takeDuration, max(start, end))
        guard hi - lo >= minLength else { return nil }
        return (recording(lo, videoStart: videoStart), recording(hi, videoStart: videoStart))
    }

    /// A range moved or typed in the editor's clock, kept inside the take and at least `minLength` long.
    static func clamped(start: Double, end: Double, takeDuration: Double, videoStart: Double) -> (start: Double, end: Double) {
        var lo = min(max(0, min(start, end)), takeDuration - minLength)
        var hi = min(takeDuration, max(max(start, end), lo + minLength))
        lo = max(0, min(lo, hi - minLength))
        hi = max(hi, lo + minLength)
        return (recording(lo, videoStart: videoStart), recording(hi, videoStart: videoStart))
    }
}

// MARK: - Can the layers be edited (R56)

/// What the editor knows about the take's layers, as one value.
enum LayerAccess: Equatable {
    /// The take saved no layers.
    case none
    /// Saved but not usable: the one line `LayerSourceRules` gives.
    case unusable(String)
    /// Usable. `on` is "Edit from layers".
    case usable(on: Bool)

    init(_ availability: LayerAvailability, on: Bool) {
        switch availability {
        case .none: self = .none
        case .unavailable(let line): self = .unusable(line)
        case .usable: self = .usable(on: on)
        }
    }

    var isUsable: Bool { if case .usable = self { return true }; return false }
    /// The Screen and Camera lanes show only while the layers are usable and the picture is drawn from them.
    var lanesShown: Bool { self == .usable(on: true) }
}

// MARK: - A picked stretch (R57, R58)

enum LayerPickAction: Hashable {
    case hideCamera
    case shape(WebcamShape)
    case background(CameraBackground)
    case blurScreen
}

struct LayerActionState: Equatable {
    var enabled: Bool
    /// Why it is off (shown under a disabled row).
    var reason: String?
    /// A caution on an enabled row: part of the stretch cannot take it.
    var note: String?

    static let on = LayerActionState(enabled: true)
    static func off(_ reason: String) -> LayerActionState { LayerActionState(enabled: false, reason: reason) }
}

enum LayerBlurLevel: String, CaseIterable, Equatable {
    case soft, strong, solid

    var strength: Double {
        switch self { case .soft: 0.35; case .strong: 0.7; case .solid: 1 }
    }

    var label: String { rawValue.capitalized }

    /// The level nearest a saved strength (a file may hold any value from 0 to 1).
    static func nearest(to strength: Double) -> LayerBlurLevel {
        allCases.min { abs($0.strength - strength) < abs($1.strength - strength) } ?? .strong
    }
}

enum LayerPickRules {
    /// The shapes the engine can draw, in the order the tiles show them (m3: Circle, Rounded, Square, Cutout; then Presenter).
    static let shapes: [WebcamShape] = [.circle, .roundedRectangle, .square, .cutout, .presenterLarge]
    static let backdrops: [CameraBackground] = [.normal, .blur, .image]

    /// R58: the strength a new blur starts with.
    static let defaultBlur = LayerBlurLevel.strong
    /// A new screen blur's length when nothing is picked (the playhead on).
    static let defaultLength = 4.0

    // MARK: Words

    static let screenTitle = "The screen"
    static let cameraTitle = "The camera"

    static func name(_ action: LayerPickAction) -> String {
        switch action {
        case .hideCamera: "Hide the camera"
        case .shape: "Change the shape"
        case .background: "Camera background"
        case .blurScreen: "Blur part of the screen"
        }
    }

    static func detail(_ action: LayerPickAction, access: LayerAccess) -> String {
        let turnsOn = access == .usable(on: false) ? ". Turns on Edit from layers" : ""
        switch action {
        case .hideCamera: return "The screen fills the picture" + turnsOn
        case .shape: return "Circle, rounded, square, cutout or Presenter" + turnsOn
        case .background: return "Original, blurred or a picture behind you" + turnsOn
        case .blurScreen: return "Then drag a box. The camera stays sharp" + turnsOn
        }
    }

    static func key(_ action: LayerPickAction) -> String {
        switch action {
        case .hideCamera: "H"
        case .blurScreen: "\u{21E7}B"
        default: ""
        }
    }

    static func shapeName(_ shape: WebcamShape) -> String { shape.label }

    static func backdropName(_ mode: CameraBackground) -> String {
        switch mode { case .normal: "Original"; case .blur: "Blur"; case .image: "Picture" }
    }

    // MARK: What an action offers

    static let noLayersReason = "This take has no screen and camera layers."
    static let joinedReason = "This stretch is in a joined video, which has no layers."
    static let noCutoutReason = "This take had no person cut-out here."

    /// The edit an action makes for a stretch of the take (recording time). The blur needs its box, so it is made by
    /// `blurEdit`.
    static func edit(for action: LayerPickAction, start: Double, end: Double, image: String = "") -> LayerEdit? {
        switch action {
        case .hideCamera: .hideCamera(start: start, end: end)
        case .shape(let shape): .shape(shape, start: start, end: end)
        case .background(let mode): .background(mode, image: mode == .image ? image : "", start: start, end: end)
        case .blurScreen: nil
        }
    }

    static func blurEdit(region: NormRect, level: LayerBlurLevel = defaultBlur, start: Double, end: Double) -> LayerEdit {
        .blur(region, strength: level.strength, start: start, end: end)
    }

    /// R57, R58: can this action be taken on the stretch (recording time, nil when it is not in the take)? An action
    /// the take cannot do is off with the reason; one that works only in part says so (the engine leaves the recorded
    /// look where the take had no mask, `LayerEditSupport.unavailableSpans`).
    static func state(_ action: LayerPickAction, access: LayerAccess, stretch: (start: Double, end: Double)?,
                      index: LayerSceneIndex?, duration: Double) -> LayerActionState {
        switch access {
        case .none: return .off(noLayersReason)
        case .unusable(let line): return .off(line)
        case .usable: break
        }
        guard let stretch else { return .off(joinedReason) }
        guard let probe = edit(for: action, start: stretch.start, end: stretch.end, image: "x") else { return .on }
        guard let index else { return .on }
        let length = stretch.end - stretch.start
        let missing = LayerEditSupport.unavailableSpans(of: probe, index: index, duration: duration)
            .reduce(0) { $0 + ($1.end - $1.start) }
        if missing <= 0.01 { return .on }
        if missing >= length - 0.01 { return .off(noCutoutReason) }
        return LayerActionState(enabled: true, reason: nil,
                                note: "\(spoken(missing)) of this stretch has no person cut-out and stays as recorded.")
    }

    /// "4 seconds", "1 minute 5 seconds" for the notes.
    static func spoken(_ seconds: Double) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total < 60 { return total == 1 ? "1 second" : "\(total) seconds" }
        let m = total / 60, s = total % 60
        let minutes = m == 1 ? "1 minute" : "\(m) minutes"
        return s == 0 ? minutes : "\(minutes) \(s == 1 ? "1 second" : "\(s) seconds")"
    }

    // MARK: Shift-B

    enum BlurTarget: Equatable { case screen, picture }

    /// Shift-B blurs the screen when the take's layers can be edited, else part of the finished picture as before.
    static func blurTarget(access: LayerAccess) -> BlurTarget { access.isUsable ? .screen : .picture }
}

// MARK: - The Screen and Camera lanes (R59 to R61)

enum LayerLane: Equatable { case screen, camera }

/// One edit as a block on a lane, in the editor's clock.
struct LayerBlock: Equatable, Identifiable {
    var id: UUID
    var lane: LayerLane
    var kind: LayerEditKind
    var start: Double
    var end: Double
    var label: String
    var enabled: Bool
    /// Part of the range cannot do what it says (no person cut-out there).
    var partial: Bool
    /// The whole range is cut out of the video, so it shows nothing.
    var cutAway: Bool
}

enum LayerBlocks {
    static func lane(for kind: LayerEditKind) -> LayerLane {
        switch kind {
        case .blurRegion, .screenZoom: .screen
        case .hideCamera, .cameraShape, .cameraBackground, .cameraPlacement: .camera
        }
    }

    /// The words on a block and for VoiceOver.
    static func label(for edit: LayerEdit) -> String {
        switch edit.kind {
        case .hideCamera: return "Hidden"
        case .cameraShape:
            return edit.shape.flatMap(WebcamShape.init(rawValue:))?.label ?? "Shape"
        case .cameraBackground:
            switch edit.background.flatMap(CameraBackground.init(rawValue:)) {
            case .normal?: return "Original background"
            case .blur?: return "Blurred background"
            case .image?: return "Picture background"
            case nil: return "Background"
            }
        case .cameraPlacement: return "Moved"
        case .blurRegion: return "Blur"
        case .screenZoom: return "Zoom"
        }
    }

    /// The names the inspector pages carry.
    static func title(_ kind: LayerEditKind) -> String {
        switch kind {
        case .hideCamera: "Camera hidden"
        case .cameraShape: "Camera shape"
        case .cameraBackground: "Camera background"
        case .cameraPlacement: "Camera moved"
        case .blurRegion: "Blur on the screen"
        case .screenZoom: "Screen zoom"
        }
    }

    /// Where the blocks go on their lane: overlapping ones get their own row (up to three), by the same packing as the
    /// On screen lane.
    static func rows(_ blocks: [LayerBlock]) -> (rows: [UUID: Int], count: Int) {
        LaneRows.pack(blocks.map { (id: $0.id, start: $0.start, end: $0.end) })
    }

    /// R60: every edit as a block, in the editor's clock. `index` and `duration` find where a range has no cut-out.
    static func blocks(from set: LayerEditSet, videoStart: Double, index: LayerSceneIndex?, duration: Double,
                       cuts: [(start: Double, end: Double)], trimStart: Double, trimEnd: Double) -> [LayerBlock] {
        // A camera move is a diamond on the Camera lane (`CameraChanges`), not a block.
        set.edits.filter { !CameraChanges.isChange($0) }.map { edit in
            let start = LayerEditTimes.timeline(edit.start, videoStart: videoStart)
            let end = LayerEditTimes.timeline(edit.end, videoStart: videoStart)
            let partial = index.map { !LayerEditSupport.unavailableSpans(of: edit, index: $0, duration: duration).isEmpty } ?? false
            return LayerBlock(id: edit.id, lane: lane(for: edit.kind), kind: edit.kind, start: start, end: end,
                              label: label(for: edit), enabled: edit.enabled, partial: partial,
                              cutAway: isCutAway(start: start, end: end, cuts: cuts, trimStart: trimStart, trimEnd: trimEnd))
        }
    }

    /// R61: no kept stretch of the take (inside the trims, outside the removed stretches) overlaps the range.
    static func isCutAway(start: Double, end: Double, cuts: [(start: Double, end: Double)],
                          trimStart: Double, trimEnd: Double) -> Bool {
        var spans: [(Double, Double)] = [(max(start, trimStart), min(end, trimEnd))]
        for cut in cuts.sorted(by: { $0.start < $1.start }) {
            spans = spans.flatMap { s -> [(Double, Double)] in
                if cut.end <= s.0 || cut.start >= s.1 { return [s] }
                var out: [(Double, Double)] = []
                if cut.start > s.0 { out.append((s.0, cut.start)) }
                if cut.end < s.1 { out.append((cut.end, s.1)) }
                return out
            }
        }
        return !spans.contains { $0.1 - $0.0 > 0.01 }
    }

    /// R62: "Camera lane, 3 edits, 1 hidden stretch".
    static func laneWords(_ lane: LayerLane, blocks: [LayerBlock], cameraMoves: Int = 0) -> String {
        let mine = blocks.filter { $0.lane == lane }
        let moves = lane == .camera ? cameraMoves : 0
        let name = lane == .screen ? "Screen lane" : "Camera lane"
        guard !mine.isEmpty || moves > 0 else { return "\(name), no edits" }
        var parts = [name]
        if !mine.isEmpty { parts.append(mine.count == 1 ? "1 edit" : "\(mine.count) edits") }
        if moves > 0 { parts.append(CameraChanges.laneCount(moves)) }
        let hidden = mine.filter { $0.kind == .hideCamera }.count
        if hidden > 0 { parts.append(hidden == 1 ? "1 hidden stretch" : "\(hidden) hidden stretches") }
        return parts.joined(separator: ", ")
    }

    /// R60: "Blur on the screen, 26:00 to 30:00" is the label plus this value.
    static func value(_ block: LayerBlock) -> String {
        var text = LaneWords.range(block.start, block.end)
        if !block.enabled { text += ", off" }
        if block.cutAway { text += ", removed from the video" }
        if block.partial { text += ", partly not possible" }
        return text
    }

    // MARK: Overlap (R63)

    /// Which of two overlapping edits of the same kind shows: the later in the list (engine R11.2). Blurs never conflict.
    static func overlapLine(id: UUID, in set: LayerEditSet) -> String? {
        guard let index = set.edits.firstIndex(where: { $0.id == id }) else { return nil }
        let edit = set.edits[index]
        guard edit.kind != .blurRegion, edit.enabled else { return nil }
        let overlaps = { (other: LayerEdit) in
            other.enabled && other.kind == edit.kind && other.id != edit.id && other.start < edit.end && other.end > edit.start
        }
        if set.edits[(index + 1)...].contains(where: overlaps) {
            return "A later edit of the same kind covers part of this one. The later one shows."
        }
        if set.edits[..<index].contains(where: overlaps) {
            return "This one shows where it overlaps an earlier edit of the same kind."
        }
        return nil
    }

    // MARK: Faint ticks (R59)

    /// Where the recording itself changed the look (an event in layers.json), in the editor's clock, for faint ticks on
    /// the Camera lane: the start of every scene after the first.
    static func recordedChanges(index: LayerSceneIndex?, videoStart: Double, takeDuration: Double) -> [Double] {
        guard let index else { return [] }
        return index.spans.dropFirst().map { LayerEditTimes.timeline($0.start, videoStart: videoStart) }
            .filter { $0 > 0 && $0 < takeDuration }
    }
}

// MARK: - Words under the timeline and in the inspector (R64)

enum LayerWords {
    /// R64: no Screen or Camera lanes; one quiet line under the timeline.
    static let noLayersLine = "No screen and camera layers with this take, so the picture is edited as recorded."
    static let offLine = "This take has screen and camera layers. Pick a stretch to hide the camera or blur the screen."

    /// The line under the timeline for each access, nil when the lanes show.
    static func timelineLine(_ access: LayerAccess) -> String? {
        switch access {
        case .none: noLayersLine
        case .unusable(let line): line
        case .usable(on: false): offLine
        case .usable(on: true): nil
        }
    }

    static let hiddenNote = "The camera is not drawn here, so the screen fills the picture."
    static let cutAwayNote = "This stretch is removed from the video, so it shows nothing. It stays here in case you put it back."
    static let blurNote = "Covers the shared screen only. The camera stays sharp on top."
    static let blurBoxNote = "Or drag the box and its handles on the picture. This draws a new box."
    static let unusedNote = "Made by an earlier version of Greenroom or a file. It still shows in the video; its settings are not editable here."
}
