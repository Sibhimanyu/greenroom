//
//  OverlayRules.swift
//  Greenroom
//
//  The pure parts of the chat and reactions overlays on the recording (docs/specs/studio-recording.md,
//  R21): the saved settings, which chat messages may appear at all, the chat window's list, the
//  comment column of R44 (comments and reactions as rows that slide in at the bottom, fade as they
//  rise and leave after their hold), a pure function of (events with arrival times, now), and the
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

    // MARK: The comment column (R44)
    //
    // Live comments and reactions share one column, like a live-stream's comments: a new row slides in at
    // the bottom and pushes the others up; a row grows fainter the higher it sits; it leaves by fading after
    // its hold time, or at the top when pushed past the last row. All of it is a pure function of the
    // events, their arrival times and now.

    /// A new row slides in (and pushes the others up) over this long, eased out.
    static let rowSlide: TimeInterval = 0.35
    /// A comment stays 7 s, then fades over 0.8 s; a reaction is quicker (4 s) so a burst clears itself.
    static let commentHold: TimeInterval = 7
    static let reactionHold: TimeInterval = 4
    static let rowFade: TimeInterval = 0.8
    /// R22.3: a hidden comment fades out this fast.
    static let hideFade: TimeInterval = 0.3
    /// R44.3: the same reaction from several people within this long of the first one is one row ("x3").
    static let collapseWindow: TimeInterval = 1.5
    /// Rows the column may show, by the room there is; a row that rises past the last one is gone.
    static let maxRowsLimit = 5
    static let minRows = 2
    /// Older events cannot matter to what is on screen; the function looks at this many.
    static let feedHistory = 40

    /// How many rows fit in `height` pixels of the 1920x1080 frame (the whole picture, or a design's Chat box).
    static func maxRows(boxHeight: CGFloat) -> Int {
        let each = Metrics.rowHeightEstimate + Metrics.rowGap
        return min(maxRowsLimit, max(minRows, Int((boxHeight + Metrics.rowGap) / each)))
    }

    /// One row of the column, as drawn.
    struct Row: Equatable {
        /// The comment's id; a collapsed reaction's is its first reaction's id.
        let id: String
        /// The sender; for several people "Ana and 2 others".
        let sender: String
        /// A comment's words; nil for a reaction.
        let text: String?
        /// A reaction's emoji; nil for a comment.
        let glyph: String?
        /// People in a collapsed reaction (1 for a comment or a lone reaction).
        let count: Int
        /// 0 to 1: its fade for the time it has been up, its place in the column and arrival.
        let opacity: Double
        /// Where it sits, in rows up from the bottom: 0 is the bottom row, 1.5 is half way to the third. A
        /// row arriving is between -1 (just below the column) and 0.
        let slot: Double

        var isReaction: Bool { glyph != nil }
    }

    /// The rows on screen at `now`, oldest first (the top of the column first, the newest last).
    static func feed(messages: [OverlayMessage], reactions: [OverlayReaction], now: TimeInterval,
                     maxRows: Int = maxRowsLimit) -> [Row] {
        struct Item {
            var id: String, sender: String, text: String?, glyph: String?
            var first: TimeInterval, last: TimeInterval, count: Int, hiddenAt: TimeInterval?
            var names: [String]
        }
        var items: [Item] = messages.filter { $0.arrival <= now }.map {
            Item(id: $0.id, sender: $0.sender, text: $0.text, glyph: nil, first: $0.arrival, last: $0.arrival,
                 count: 1, hiddenAt: $0.hiddenAt, names: [$0.sender])
        }
        var groups: [Item] = []
        for r in reactions.filter({ $0.arrival <= now }).sorted(by: { $0.arrival < $1.arrival }) {
            if let i = groups.lastIndex(where: { $0.glyph == r.glyph }), r.arrival - groups[i].first <= collapseWindow {
                groups[i].last = r.arrival
                groups[i].count += 1
                if !groups[i].names.contains(r.sender) { groups[i].names.append(r.sender) }
            } else {
                groups.append(Item(id: r.id, sender: r.sender, text: nil, glyph: r.glyph, first: r.arrival, last: r.arrival,
                                   count: 1, hiddenAt: nil, names: [r.sender]))
            }
        }
        items += groups
        items = Array(items.sorted { ($0.first, $0.id) < ($1.first, $1.id) }.suffix(feedHistory))

        let limit = Double(max(maxRows, 1))
        var carried = 0.0                     // rows' worth of newer, still-present items above which this one sits
        var rows: [Row] = []
        for item in items.reversed() {
            var leave = item.last + (item.glyph == nil ? commentHold : reactionHold), fade = rowFade
            if let h = item.hiddenAt, h < leave { leave = max(item.first, h); fade = h <= item.first ? 0 : hideFade }
            let present = now < leave ? 1.0 : (fade > 0 ? max(0, 1 - (now - leave) / fade) : 0)
            guard present > 0 else { continue }
            let entered = easeOut((now - item.first) / rowSlide)
            let slot = entered - 1 + carried
            carried += entered * present
            let opacity = ageOpacity(slot: slot, rows: limit) * present * entered
            guard opacity > 0.01 else { continue }
            let people = item.count > 1 ? "\(item.names[0]) and \(item.count - 1) other" + (item.count > 2 ? "s" : "") : item.sender
            rows.append(Row(id: item.id, sender: item.glyph == nil ? item.sender : people, text: item.text, glyph: item.glyph,
                            count: item.count, opacity: opacity, slot: slot))
        }
        return rows.reversed()
    }

    /// Fully opaque at the bottom, fading with each row up, nothing by the row past the last.
    static func ageOpacity(slot: Double, rows: Double) -> Double {
        guard slot > 0 else { return 1 }
        guard slot < rows else { return 0 }
        return 1 - pow(slot / rows, 1.4)
    }

    /// Fast at first, settling: 0 to 1.
    private static func easeOut(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return 1 - (1 - x) * (1 - x)
    }

    /// R44.3: reactions join the comments in one column with Live comments; with the Chat window, or when a
    /// shot design has its own Reactions box, they have a column of their own.
    static func reactionsJoinComments(chat: ChatOverlayStyle, designHasReactionsBox: Bool) -> Bool {
        chat == .liveComments && !designHasReactionsBox
    }

    /// A reaction column of its own takes the bottom-right; with the chat in that corner, the bottom-left.
    static func reactionCorner(chat: ChatOverlayStyle, chatCorner: Corner) -> Corner {
        chat != .off && chatCorner == .bottomRight ? .bottomLeft : .bottomRight
    }

    // MARK: The avatar (R44.1)

    /// Up to two initials: first letters of the first and last words ("Ana Ruiz" is AR, "Sam" is S).
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: { $0.isLetter || $0.isNumber || $0.unicodeScalars.contains { $0.value > 0x2000 } }) }
        guard let first = words.first?.first else { return "?" }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }

    /// The avatar colours: mid-tone, so white initials read on each.
    static let avatarPalette: [(red: Double, green: Double, blue: Double)] = [
        (0.86, 0.36, 0.36), (0.90, 0.55, 0.20), (0.78, 0.62, 0.12), (0.30, 0.62, 0.40),
        (0.20, 0.60, 0.66), (0.28, 0.48, 0.84), (0.52, 0.40, 0.82), (0.80, 0.36, 0.62),
    ]

    /// The same name always has the same colour (`hashValue` is different on every launch).
    static func avatarColourIndex(_ name: String) -> Int {
        name.lowercased().unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } % avatarPalette.count
    }

    // MARK: Whether anything shows

    /// False when drawing would change nothing, so the program can still pass the Stage through
    /// untouched (R12.2) while the overlays are on but quiet.
    static func hasContent(_ frame: OverlayFrame) -> Bool {
        let s = frame.settings
        if s.chatStyle == .window, !windowList(frame.messages, now: frame.now).isEmpty { return true }
        let comments = s.chatStyle == .liveComments ? frame.messages : []
        let reactions = s.reactionsOn ? frame.reactions : []
        if !feed(messages: comments, reactions: reactions, now: frame.now).isEmpty { return true }
        return false
    }

    // MARK: Sizes in the 1920x1080 frame (R21.7)

    enum Metrics {
        static let margin: CGFloat = 48
        /// The words: at least 28 px tall in the frame, so they read from a phone-size playback.
        static let textSize: CGFloat = 28
        static let nameSize: CGFloat = 28
        static let windowWidth: CGFloat = 620
        static let plateRadius: CGFloat = 20
        static let plateAlpha: CGFloat = 0.7
        static let padding: CGFloat = 20
        static let lineGap: CGFloat = 14
        // The comment column (R44): a soft, translucent bubble with a round avatar to its left.
        static let rowBubbleMaxWidth: CGFloat = 640
        static let rowBubbleRadius: CGFloat = 34
        static let rowBubbleAlpha: CGFloat = 0.6
        static let avatarSize: CGFloat = 80
        static let avatarGap: CGFloat = 14
        static let rowGap: CGFloat = 16
        /// A one-line comment's row height, to count how many rows a box takes.
        static let rowHeightEstimate: CGFloat = 96
        /// Every font size the overlays use.
        static var fontSizes: [CGFloat] { [textSize, nameSize] }
    }
}
