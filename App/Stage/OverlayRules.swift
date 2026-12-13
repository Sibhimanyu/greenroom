//
//  OverlayRules.swift
//  Greenroom
//
//  The pure parts of the chat and reactions overlays on the recording (docs/specs/studio-recording.md,
//  R21): the saved settings, which chat messages may appear at all, the chat window's list, the
//  live-comment bubbles' life (rise, hold, fade and drift, at most four at once, the oldest leaving
//  first) and the reactions' float, each a pure function of (events with arrival times, now), and the
//  sizes in the 1920x1080 frame. Foundation and CoreGraphics only; the tests compile this file as it
//  is. The drawing is `ShotDrawing.applyOverlays`; the state is on `ProgramCompositor`.
//
//  Times are seconds on one clock (the host's `systemUptime`); geometry is pixels in the 1920x1080
//  frame, y down.
//

import CoreGraphics
import Foundation

/// R21.1: how the chat shows on the recording.
enum ChatOverlayStyle: String, Codable, Equatable, CaseIterable {
    case off
    /// A glass-like panel in a corner listing the latest messages.
    case window
    /// Each new message rises as a bubble, holds, fades and drifts up.
    case liveComments

    /// The gear popover's words.
    var title: String {
        switch self {
        case .off: return "Off"
        case .window: return "Chat window"
        case .liveComments: return "Live comments"
        }
    }
}

/// R21.1, R21.3: the choices, as saved (`SavedSettings.overlayChatStyle`, `overlayChatCorner`,
/// `overlayReactions`).
struct OverlaySettings: Equatable {
    var chatStyle: ChatOverlayStyle = .off
    /// The corner or side the chat sits in (both styles).
    var chatCorner: Corner = .bottomLeft
    /// What the owner chose for reactions; nil until they choose, which means "on when the chat is on".
    var reactionsChosen: Bool?
    /// R22.1: each qualifying message waits for the owner's Show. On by default (it matters only while a
    /// chat overlay is on).
    var approveFirst = true
    /// R22.4: messages with a word from the built-in list or `ownerWords` are held back. On by default.
    var filterOn = true
    /// R22.4: the owner's own words, tidied (`ChatModerationRules.tidy`).
    var ownerWords: [String] = []

    /// R21.3: on/off, default on when the chat overlay is on. With the chat off and nothing chosen it is
    /// off, so a host who never opens the panel gets today's recording (R12.2).
    var reactionsOn: Bool { reactionsChosen ?? (chatStyle != .off) }

    /// Nothing to draw, whatever arrives.
    var isOff: Bool { chatStyle == .off && !reactionsOn }

    /// R21.6: what the layer timeline notes at each change, so the editor can show or redo it.
    var timelineFields: [String: String] {
        ["chat": chatStyle.rawValue, "corner": chatCorner.rawValue, "reactions": reactionsOn ? "on" : "off"]
    }
}

struct OverlayMessage: Equatable {
    let id: String
    let sender: String
    /// Already admitted and cut (`OverlayRules.admit`).
    let text: String
    /// When it went on the recording: the time it arrived, or the time the owner pressed Show (R22.1).
    let arrival: TimeInterval
    /// R22.3: when the owner pressed Hide. A bubble fades out over `hideFade`; the window drops the line.
    var hiddenAt: TimeInterval?
}

struct OverlayReaction: Equatable {
    let id: String
    let sender: String
    let glyph: String
    let arrival: TimeInterval
}

/// Everything one drawing pass needs: the choices and the events, with the clock now.
struct OverlayFrame: Equatable {
    var settings = OverlaySettings()
    var messages: [OverlayMessage] = []
    var reactions: [OverlayReaction] = []
    var now: TimeInterval = 0
}

/// R30.6: the overlay style is a saved start setting (Settings > Studio) that carries into every meeting, so
/// whenever chat or reactions are on the recording the owner can see it, on the Studio button and on the Bar.
enum OverlayIndicator {
    struct Line: Equatable {
        /// "Chat on the recording", "Reactions on the recording", "Chat and reactions on the recording",
        /// with " \u{00B7} 2 waiting" while approve-first holds messages.
        var text: String
        /// Messages waiting for Show (0 unless the chat is on and approve-first holds them).
        var waiting: Int
    }

    /// nil when nothing is on the recording.
    static func line(settings: OverlaySettings, waiting: Int) -> Line? {
        let chat = settings.chatStyle != .off
        let reactions = settings.reactionsOn
        guard chat || reactions else { return nil }
        var text = chat && reactions ? "Chat and reactions on the recording"
                 : chat ? "Chat on the recording" : "Reactions on the recording"
        let held = chat && settings.approveFirst ? max(0, waiting) : 0
        if held > 0 { text += " \u{00B7} \(held) waiting" }
        return Line(text: text, waiting: held)
    }
}

enum OverlayRules {

    // MARK: Which messages (R21.2)

    static let maxCharacters = 140

    /// The text that may go on the recording, or nil: private messages never, empty ones (a file with
    /// no words) never. Line breaks become spaces; more than 140 characters is cut so that the result,
    /// with its ellipsis, is 140.
    static func admit(content: String, isPrivate: Bool) -> String? {
        guard !isPrivate else { return nil }
        let flat = content.components(separatedBy: .newlines).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        guard flat.count > maxCharacters else { return flat }
        return String(flat.prefix(maxCharacters - 1)) + "\u{2026}"
    }

    // MARK: The chat window (R21.1)

    static let windowLines = 6
    /// A line older than this leaves the window, so a quiet chat does not sit on the recording for ever
    /// (and a default-off-by-silence recording goes back to passing the Stage through).
    static let windowIdle: TimeInterval = 60

    /// The lines to list, oldest first so the newest is at the bottom: the latest six not yet idle.
    static func windowList(_ messages: [OverlayMessage], now: TimeInterval) -> [OverlayMessage] {
        let live = messages.filter { $0.arrival <= now && now - $0.arrival < windowIdle && ($0.hiddenAt ?? .infinity) > now }
        return Array(live.sorted { $0.arrival < $1.arrival }.suffix(windowLines))
    }

    // MARK: Live comments (R21.1)

    static let bubbleRise: TimeInterval = 0.4
    static let bubbleHold: TimeInterval = 6
    static let bubbleFade: TimeInterval = 0.8
    /// A bubble pushed out by a fifth leaves faster.
    static let bubbleDisplacedFade: TimeInterval = 0.25
    static let maxBubbles = 4
    /// R22.3: a hidden bubble fades out this fast.
    static let hideFade: TimeInterval = 0.3
    /// How far below its place a bubble starts, and how far up it drifts while fading.
    static let bubbleRiseDistance: CGFloat = 36
    static let bubbleDriftDistance: CGFloat = 48
    /// Older messages cannot matter to what is on screen; the function looks at this many.
    static let bubbleHistory = 40

    struct Bubble: Equatable {
        let id: String
        /// 0 to 1.
        let opacity: Double
        /// From its place in the stack, down positive: below while rising in, negative while drifting up.
        let offsetY: CGFloat
    }

    /// The bubbles on screen at `now`, oldest first (the newest is at the bottom of the stack). A message
    /// rises in over 0.4 s, holds 6 s, then fades over 0.8 s drifting up. At most four are on screen at
    /// any instant: the fifth waits until the oldest has gone, and the oldest leaves (0.25 s) the moment
    /// the fifth arrives.
    static func bubbles(_ messages: [OverlayMessage], now: TimeInterval) -> [Bubble] {
        let list = Array(messages.filter { $0.arrival <= now }.sorted { $0.arrival < $1.arrival }.suffix(bubbleHistory))
        var start: [TimeInterval] = [], leave: [TimeInterval] = [], end: [TimeInterval] = []
        for i in list.indices {
            let s = i >= maxBubbles ? max(list[i].arrival, end[i - maxBubbles]) : list[i].arrival
            let natural = s + bubbleRise + bubbleHold
            var l = natural, fade = bubbleFade
            if i + maxBubbles < list.count, list[i + maxBubbles].arrival < natural {
                l = max(s, list[i + maxBubbles].arrival)
                fade = bubbleDisplacedFade
            }
            if let h = list[i].hiddenAt, h < l {
                // R22.3: Hide takes it out at once (a quick fade); one hidden before its turn never shows.
                l = max(s, h); fade = h <= s ? 0 : hideFade
            }
            start.append(s); leave.append(l); end.append(l + fade)
        }
        var out: [Bubble] = []
        for i in list.indices where start[i] <= now && now < end[i] {
            if now < start[i] + bubbleRise && now < leave[i] {
                let p = easeOut((now - start[i]) / bubbleRise)
                out.append(Bubble(id: list[i].id, opacity: p, offsetY: CGFloat(1 - p) * bubbleRiseDistance))
            } else if now < leave[i] {
                out.append(Bubble(id: list[i].id, opacity: 1, offsetY: 0))
            } else {
                let q = (now - leave[i]) / (end[i] - leave[i])
                out.append(Bubble(id: list[i].id, opacity: 1 - q, offsetY: -CGFloat(q) * bubbleDriftDistance))
            }
        }
        return out
    }

    /// Fast at first, settling: 0 to 1.
    private static func easeOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return 1 - (1 - x) * (1 - x)
    }

    // MARK: Reactions (R21.3)

    static let reactionLifetime: TimeInterval = 3
    static let maxReactions = 6
    static let reactionRiseDistance: CGFloat = 420
    static let reactionFadeIn: TimeInterval = 0.2
    static let reactionFadeOut: TimeInterval = 0.7
    static let reactionLanes = 3
    static let reactionLaneWidth: CGFloat = 190

    struct Floater: Equatable {
        let id: String
        let opacity: Double
        /// Pixels up from the bottom edge's resting place.
        let rise: CGFloat
        /// Pixels in from the side the reactions float on, lane plus a small sway.
        let inset: CGFloat
    }

    /// The reactions in the air at `now`, oldest first: 3 s each, at most the newest six, floating up
    /// from the bottom corner with the sender's name.
    static func floaters(_ reactions: [OverlayReaction], now: TimeInterval) -> [Floater] {
        let live = reactions.filter { $0.arrival <= now && now - $0.arrival < reactionLifetime }
            .sorted { $0.arrival < $1.arrival }.suffix(maxReactions)
        return live.map { r in
            let age = now - r.arrival
            let inn = min(1, age / reactionFadeIn)
            let out = min(1, (reactionLifetime - age) / reactionFadeOut)
            let lane = stableLane(r.id)
            let sway = 14 * sin(age * 2.2 + Double(lane))
            return Floater(id: r.id, opacity: max(0, min(inn, out)),
                           rise: CGFloat(age / reactionLifetime) * reactionRiseDistance,
                           inset: CGFloat(lane) * reactionLaneWidth + CGFloat(sway))
        }
    }

    /// The same id always takes the same lane (`hashValue` is different on every launch).
    static func stableLane(_ id: String) -> Int {
        id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % reactionLanes
    }

    /// Reactions float up the bottom-right; with the chat in that corner they take the bottom-left.
    static func reactionCorner(chat: ChatOverlayStyle, chatCorner: Corner) -> Corner {
        chat != .off && chatCorner == .bottomRight ? .bottomLeft : .bottomRight
    }

    // MARK: Whether anything shows

    /// False when drawing would change nothing, so the program can still pass the Stage through
    /// untouched (R12.2) while the overlays are on but quiet.
    static func hasContent(_ frame: OverlayFrame) -> Bool {
        let s = frame.settings
        if s.chatStyle == .window, !windowList(frame.messages, now: frame.now).isEmpty { return true }
        if s.chatStyle == .liveComments, !bubbles(frame.messages, now: frame.now).isEmpty { return true }
        if s.reactionsOn, !floaters(frame.reactions, now: frame.now).isEmpty { return true }
        return false
    }

    // MARK: Sizes in the 1920x1080 frame (R21.7)

    enum Metrics {
        static let margin: CGFloat = 48
        /// The words: at least 28 px tall in the frame, so they read from a phone-size playback.
        static let textSize: CGFloat = 30
        static let nameSize: CGFloat = 28
        static let reactionNameSize: CGFloat = 28
        static let glyphSize: CGFloat = 64
        static let windowWidth: CGFloat = 620
        static let bubbleMaxWidth: CGFloat = 640
        static let plateRadius: CGFloat = 20
        static let plateAlpha: CGFloat = 0.7
        static let padding: CGFloat = 20
        static let lineGap: CGFloat = 14
        static let bubbleGap: CGFloat = 12
        /// Every font size the overlays use.
        static var fontSizes: [CGFloat] { [textSize, nameSize, reactionNameSize] }
    }
}
