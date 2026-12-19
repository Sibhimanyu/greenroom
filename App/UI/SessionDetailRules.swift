//
//  SessionDetailRules.swift
//
//  The session (watch) page's pure rules, kept free of views so tests can
//  compile them: when the rail drops under the picture, how the picture is
//  fitted, the timeline's click maths, the playback speeds, the order of the
//  moments list, and when the space bar may play and pause.
//
import SwiftUI

/// One thing marked on the recording: a clip or a note. Plain values, so the
/// list can be ordered and drawn without knowing where they came from.
struct SessionMoment: Identifiable, Equatable {
    enum Kind: Equatable { case clip, note }
    let id: String
    let kind: Kind
    /// Where it sits in the recording, in seconds.
    let at: Double
    /// "Clip \u{00B7} 2 min", or the note's own words.
    let label: String
    /// Clips only: already cut to a file.
    var exported = false
}

/// The side panel's tabs; the raw value is the label.
enum SessionSideTab: String, CaseIterable {
    /// Everything that happened in the take, one list with a filter (docs/specs/studio-recording.md R63):
    /// clips, notes, chat, reactions, scene cuts, shares and pauses. Replaces Notes and Chat.
    case timeline = "Timeline"
    /// The written feedback and the crew's timed feedback, one section (owner, 2026-12-19; formerly "Get feedback" and Notes).
    case feedback = "Feedback"
    case transcript = "Transcript"
    /// Every video of the session in one list: takes in time order, each
    /// take's clips under it (docs/specs/editor-redesign.md R7).
    case takesAndClips = "Takes and clips"
    /// This take's separate voice files.
    case voices = "Voices"
    /// What Cues offered in the class and the teacher opened or sent.
    case links = "Links"
}

enum SessionDetailRules {
    /// The right rail's width on a wide page.
    static let railWidth: CGFloat = 320

    /// Below this page width the rail moves under the picture and the page
    /// scrolls (the page minimum is 900 less the sidebar, which a session
    /// does not show).
    static let narrowBelow: CGFloat = 960

    static func isNarrow(width: CGFloat) -> Bool { width > 0 && width < narrowBelow }

    /// The picture's size: the largest rectangle of `aspect` (width over
    /// height) that fits `available`. Anything unusable falls back to 16:9.
    static func fit(aspect: CGFloat, in available: CGSize) -> CGSize {
        guard available.width > 0, available.height > 0 else { return .zero }
        let ratio = aspect.isFinite && aspect > 0.05 && aspect < 20 ? aspect : 16.0 / 9.0
        let byWidth = CGSize(width: available.width, height: available.width / ratio)
        if byWidth.height <= available.height { return byWidth }
        return CGSize(width: available.height * ratio, height: available.height)
    }

    // MARK: The block under the picture in Edit mode (docs/specs/editor-redesign.md R3, R4)

    static let editBlockMin: CGFloat = 150
    static let editBlockMaxFraction: CGFloat = 0.4
    static let pictureMin: CGFloat = 120
    /// The divider's handle between the picture and the block.
    static let editHandleHeight: CGFloat = 10
    /// Used until the content has been measured.
    static let editBlockFallback: CGFloat = 250

    /// The tallest the block may be: 40% of the column, and never so tall that
    /// the picture falls under 120. `fixed` is what else is in the column
    /// (header, gaps, the handle). Never below the minimum.
    static func editBlockCap(columnHeight: CGFloat, fixed: CGFloat) -> CGFloat {
        max(editBlockMin, min(columnHeight * editBlockMaxFraction, columnHeight - fixed - pictureMin))
    }

    /// The block's height: as chosen by hand when it was (R4), else as tall as
    /// its content (R3), kept between 150 and the cap.
    static func editBlockHeight(natural: CGFloat?, manual: CGFloat?, columnHeight: CGFloat, fixed: CGFloat) -> CGFloat {
        let cap = editBlockCap(columnHeight: columnHeight, fixed: fixed)
        let wanted = manual ?? natural ?? editBlockFallback
        return min(cap, max(editBlockMin, wanted))
    }

    /// The stored by-hand height, when there is one (0 or less means none).
    static func storedManual(_ stored: Double) -> CGFloat? { stored > 0 ? CGFloat(stored) : nil }

    /// The movie's shape from its presentation size; 16:9 until it is known.
    static func aspect(of size: CGSize) -> CGFloat {
        size.width > 0 && size.height > 0 ? size.width / size.height : 16.0 / 9.0
    }

    /// A click or drag on the timeline's track, as a time in the recording.
    static func seekTime(x: CGFloat, width: CGFloat, duration: Double) -> Double? {
        guard duration > 0, width > 0 else { return nil }
        return min(duration, max(0, duration * Double(x / width)))
    }

    /// Where a mark sits along the track, 0...1.
    static func fraction(of seconds: Double, in duration: Double) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, seconds / duration))
    }

    static let speeds: [Float] = [1, 1.25, 1.5, 2]

    /// "1\u{00D7}", "1.25\u{00D7}".
    static func speedLabel(_ speed: Float) -> String {
        let text = speed == speed.rounded() ? String(Int(speed)) : String(format: "%g", speed)
        return "\(text)\u{00D7}"
    }

    /// "4:05", or "1:02:09" past the hour.
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Clips and notes in one list, in time order. Equal times keep clips
    /// before notes so the order never flickers.
    static func ordered(_ moments: [SessionMoment]) -> [SessionMoment] {
        moments.enumerated().sorted { a, b in
            if a.element.at != b.element.at { return a.element.at < b.element.at }
            if a.element.kind != b.element.kind { return a.element.kind == .clip }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Whether the Links tab is shown: Cues is released AND this meeting has
    /// links kept (in session.json) or Cues' own file (cues.txt, written the
    /// first time Cues finds a link). Otherwise the row is Notes and Transcript.
    static func showsLinksTab(cuesReleased: Bool, savedLinks: Int, hasCuesFile: Bool) -> Bool {
        cuesReleased && (savedLinks > 0 || hasCuesFile)
    }

    /// The side panel's tabs, in order. "Takes and clips" shows when the
    /// session holds more than one video: two takes, or any clip (a clip file
    /// always sits beside a take or on its own, and the list is how to go
    /// back to the take). Links is the Cues rule above.
    static func sideTabs(takeCount: Int, clipCount: Int, showsLinks: Bool,
                         hasVoices: Bool = false) -> [SessionSideTab] {
        var tabs: [SessionSideTab] = [.timeline, .feedback, .transcript]
        if clipCount > 0 || takeCount > 1 { tabs.append(.takesAndClips) }
        if hasVoices { tabs.append(.voices) }
        if showsLinks { tabs.append(.links) }
        return tabs
    }

    /// The tab to draw: the chosen one if it is still shown, else the first.
    static func resolved(_ raw: String, in shown: [SessionSideTab]) -> SessionSideTab {
        SessionSideTab(rawValue: raw).flatMap { shown.contains($0) ? $0 : nil } ?? shown.first ?? .timeline
    }

    /// The space bar plays and pauses the picture only when nothing is being
    /// typed: no text input has the keyboard, no modifier is held, no sheet
    /// is up, and the page is the one on screen.
    static func spaceTogglesPlayback(textInputFocused: Bool, controlFocused: Bool,
                                     hasModifiers: Bool, sheetUp: Bool, pageActive: Bool) -> Bool {
        pageActive && !textInputFocused && !controlFocused && !hasModifiers && !sheetUp
    }

    // MARK: Watch / Edit

    /// The transcript sits beside the picture in Edit when the picture's
    /// column is at least this wide; narrower, it moves into the side panel.
    static let besideMinColumn: CGFloat = 640
    static let besideWidth: CGFloat = 250

    static func transcriptBeside(columnWidth: CGFloat) -> Bool { columnWidth >= besideMinColumn }

    /// A transcript stamp, "0:04:12" or "4:12", in seconds.
    static func stampSeconds(_ stamp: String) -> Double? {
        let parts = stamp.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// The stretch a transcript line covers: from its own stamp to the next
    /// line's, never longer than `maxSpan` (a long silence after a sentence is
    /// not the sentence) and never past the end of the recording. Nil when it
    /// would be shorter than the editor's smallest cut.
    static func transcriptSpan(starts: [Double], from first: Int, to last: Int? = nil,
                               duration: Double, maxSpan: Double = 25) -> ClosedRange<Double>? {
        let last = last ?? first
        guard starts.indices.contains(first), starts.indices.contains(last) else { return nil }
        let lo = min(first, last), hi = max(first, last)
        let start = starts[lo]
        let nextStart = hi + 1 < starts.count ? starts[hi + 1] : duration
        let end = min(nextStart, starts[hi] + maxSpan, duration)
        guard end - start >= 0.15 else { return nil }
        return start...end
    }

    /// The index of the chat message at or just before `time` (R9.2).
    static func currentMessage(starts: [Double], at time: Double) -> Int? {
        currentLine(starts: starts, at: time)
    }

    /// The index of the line being spoken at `time`.
    static func currentLine(starts: [Double], at time: Double) -> Int? {
        starts.lastIndex { $0 <= time + 0.05 }
    }
}
