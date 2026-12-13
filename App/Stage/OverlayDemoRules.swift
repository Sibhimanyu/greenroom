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
        Line(at: 1.0, sender: "Ana Ruiz", text: "Hi everyone!"),
        Line(at: 3.0, sender: "Sam Okoye", text: "Can you hear me okay?"),
        Line(at: 5.5, sender: "Priya Nair", text: "Great slides so far, the third one especially"),
        Line(at: 9.0, sender: "Ana Ruiz", text: "Could you share the link?"),
        Line(at: 12.5, sender: "Sam Okoye", text: "Thanks, that helps"),
        Line(at: 16.0, sender: "Priya Nair", text: "See you next week"),
    ]

    /// Reactions join the column between the comments; three hearts within a moment show as one row (R44.3).
    /// The last ends well inside the period.
    static let reactions: [Reaction] = [
        Reaction(at: 4.5, sender: "Priya Nair", glyph: "\u{1F44F}"),
        Reaction(at: 7.5, sender: "Sam Okoye", glyph: "\u{2764}\u{FE0F}"),
        Reaction(at: 7.8, sender: "Ana Ruiz", glyph: "\u{2764}\u{FE0F}"),
        Reaction(at: 8.1, sender: "Priya Nair", glyph: "\u{2764}\u{FE0F}"),
        Reaction(at: 14.5, sender: "Ana Ruiz", glyph: "\u{1F602}"),
        Reaction(at: 19.0, sender: "Sam Okoye", glyph: "\u{1F44F}"),
    ]

    /// The overlay as it is `seconds` after the demo began, for the chosen settings. Nothing when the
    /// overlays are off. The time inside the loop is the "now" of the frame, so the same rules that run the
    /// recording's comment column and window run the demo.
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

}
