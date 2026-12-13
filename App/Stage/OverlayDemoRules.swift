//
//  OverlayDemoRules.swift
//  Greenroom
//
//  The sample chat and reactions Home's Recording preview plays outside a meeting (docs/specs/
//  studio-recording.md, R25.6): a short looping script of neutral sample messages and reactions, as a
//  pure function of the time since it started, so the REAL overlay drawing (`OverlayDrawing`, the code the
//  recording uses) can draw it and the tests can pin it. In a meeting the preview draws the real recent
//  chat and reactions instead (`OverlayPreviewSource`). Foundation only; the tests compile this file as it is.
//

import Foundation

enum OverlayDemoRules {
    struct Line: Equatable { let at: TimeInterval; let sender: String; let text: String }
    struct Reaction: Equatable { let at: TimeInterval; let sender: String; let glyph: String }

    /// One run of the script, then it starts over (the window empties, the comments have long since faded).
    static let period: TimeInterval = 24

    /// The preview's rate: gentle, and only while Home shows it (the preview's own frame rate is higher).
    static let framesPerSecond = 10.0

    static let lines: [Line] = [
        Line(at: 1.0, sender: "Ana", text: "Hi everyone!"),
        Line(at: 3.5, sender: "Sam", text: "Can you hear me okay?"),
        Line(at: 7.0, sender: "Priya", text: "Great slides so far"),
        Line(at: 10.5, sender: "Ana", text: "Could you share the link?"),
        Line(at: 13.5, sender: "Sam", text: "Thanks, that helps"),
        Line(at: 17.0, sender: "Priya", text: "See you next week"),
    ]

    /// A reaction floats up every few seconds; the last starts early enough to finish inside the period.
    static let reactions: [Reaction] = [
        Reaction(at: 4.5, sender: "Priya", glyph: "\u{1F44F}"),
        Reaction(at: 9.5, sender: "Sam", glyph: "\u{2764}\u{FE0F}"),
        Reaction(at: 15.0, sender: "Ana", glyph: "\u{1F602}"),
        Reaction(at: 20.0, sender: "Sam", glyph: "\u{1F44F}"),
    ]

    /// The overlay as it is `seconds` after the demo began, for the chosen settings. Nothing when the
    /// overlays are off. The time inside the loop is the "now" of the frame, so the same rules that run the
    /// recording's bubbles, window and floaters run the demo.
    static func frame(settings: OverlaySettings, secondsSinceStart seconds: TimeInterval) -> OverlayFrame? {
        guard !settings.isOff else { return nil }
        let t = loopTime(seconds)
        let loop = Int((max(seconds, 0) / period).rounded(.down))
        let messages: [OverlayMessage] = settings.chatStyle == .off ? [] : lines.enumerated().compactMap { i, l in
            l.at <= t ? OverlayMessage(id: "demo-m\(i)", sender: l.sender, text: l.text, arrival: l.at) : nil
        }
        let floating: [OverlayReaction] = !settings.reactionsOn ? [] : reactions.enumerated().compactMap { i, r in
            r.at <= t ? OverlayReaction(id: "demo-r\(loop)-\(i)", sender: r.sender, glyph: r.glyph, arrival: r.at) : nil
        }
        return OverlayFrame(settings: settings, messages: messages, reactions: floating, now: t)
    }

    /// Where in the script `seconds` falls.
    static func loopTime(_ seconds: TimeInterval) -> TimeInterval {
        let s = max(seconds, 0)
        return s - (s / period).rounded(.down) * period
    }
}

/// Where Home's Recording preview takes its chat and reactions from (R25.6).
enum OverlayPreviewSource: Equatable {
    /// Outside a meeting: the looping sample, marked "Sample" in the header.
    case sample
    /// In a meeting: the real recent chat and reactions, after moderation, exactly as the recording draws them.
    case live

    static func forMeeting(_ inMeeting: Bool) -> OverlayPreviewSource { inMeeting ? .live : .sample }

    /// The small "Sample" chip in the preview's header: only on the Recording preview, only while overlays are
    /// on, only for the sample (never over the picture).
    static func showsSampleChip(mode: PreviewMode, inMeeting: Bool, overlays: OverlaySettings) -> Bool {
        mode == .recording && !inMeeting && !overlays.isOff
    }
    static let sampleChipText = "Sample"
}
