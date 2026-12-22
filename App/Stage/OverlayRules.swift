//
//  OverlayRules.swift
//  Greenroom
//
//  The pure parts of the chat and reactions overlays on the recording (docs/specs/studio-recording.md,
//  R21): the saved settings, which chat messages may appear at all, the
//  comment column of R44 (chats as rows that slide in at the bottom, fade as they rise and leave
//  after their hold), the floating reactions of R52 (each rises along the right side, swaying, and
//  fades), both pure functions of (events with arrival times, now), and the sizes in the 1920x1080 frame. Foundation and CoreGraphics only; the tests compile this file as it
//  is. The drawing is `ShotDrawing.applyOverlays`; the state is on `ProgramCompositor`.
//
//  Times are seconds on one clock (the host's `systemUptime`); geometry is pixels in the 1920x1080
//  frame, y down.
//

import CoreGraphics
import Foundation

/// R21.1, R44.6, R133: the choices, as saved (`SavedSettings.overlayChatStyle`, `overlayReactions`). Chat and reactions are two
/// plain, independent switches; the chat is always the comment column, bottom-left of its box (or of the picture). A scene
/// with a Chat or Reactions box shows it whatever its switch says (`effective(regions:)`).
struct OverlaySettings: Equatable {
    /// R44.6: "Chat on the recording". The saved key is still `overlayChatStyle` ("off", "window", "liveComments"):
    /// `migratedChatOn` reads it.
    var chatOn = false
    /// What the owner chose for reactions; nil means never chosen, which is off.
    var reactionsChosen: Bool?
    /// R133, never saved: this session has a meeting chat (false in Record and Stage). False: nothing shows, box or not.
    var available = true
    /// R143, never saved: the scene has a Chat box, so the chat panel shows in it.
    var chatPanel = false
    /// R143, never saved: live comments in the scenes that have a Chat box. Off until the owner turns them on there, whatever
    /// `chatOn` says for the other scenes: the chat is already in the picture.
    var liveCommentsWithChatBox = false

    /// R44.6: on or off by itself; reactions show as rows even with the chat Off. Never chosen is off, so a host
    /// who never opens the panel gets today's recording (R12.2).
    var reactionsOn: Bool { reactionsChosen ?? false }

    /// Nothing to draw, whatever arrives.
    var isOff: Bool { !chatOn && !reactionsOn && !chatPanel }

    /// R133, R143: THE rule for what a scene shows, given where its Chat and Reactions boxes are. A Chat box holds the chat
    /// panel, always; live comments are the switch's (its own answer in a scene with a Chat box, off to begin with). A
    /// Reactions box shows reactions whatever the switch says. Without a meeting chat, nothing. Everything that draws the
    /// program, checks it has content or snapshots it goes through here.
    func effective(regions: OverlayRegions) -> OverlaySettings {
        var s = self
        s.chatPanel = available && regions.chat != nil
        s.chatOn = available && (regions.chat != nil ? liveCommentsWithChatBox : chatOn)
        s.reactionsChosen = available && (reactionsOn || regions.reactions != nil)
        return s
    }

    /// The Live comments switch pressed while a scene with (or without) a Chat box is on air: each remembers its own answer.
    func settingLiveComments(_ on: Bool, sceneHasChatBox: Bool) -> OverlaySettings {
        var s = self
        if sceneHasChatBox { s.liveCommentsWithChatBox = on } else { s.chatOn = on }
        return s
    }

    /// R44.6: the saved chat style as it loads. There is no style choice any more: "off" (or nothing) is off, and both
    /// "liveComments" and the old "window" are on (a Window user gets the comment column).
    static func migratedChatOn(savedStyle: String?) -> Bool {
        guard let savedStyle else { return false }
        return savedStyle != "off"
    }

    /// R44.6: the saved reactions value as it loads. Until now an unchosen value followed the chat (on when the chat
    /// was on), so a nil with the chat on becomes on: nobody loses the reactions they were seeing. An explicit
    /// choice always wins.
    static func migratedReactions(saved: Bool?, chatOn: Bool) -> Bool? {
        saved ?? (chatOn ? true : nil)
    }

    /// What is written back to the saved key (`overlayChatStyle`), kept in the old vocabulary so an older build still reads it.
    var savedChatStyle: String { chatOn ? "liveComments" : "off" }

    /// R21.6: what the layer timeline notes at each change, so the editor can show or redo it.
    var timelineFields: [String: String] {
        ["chat": chatOn ? "on" : "off", "reactions": reactionsOn ? "on" : "off"]
    }
}

struct OverlayMessage: Equatable {
    let id: String
    let sender: String
    /// Already admitted and cut (`OverlayRules.admit`).
    let text: String
    /// When it went on the recording: the time it arrived.
    let arrival: TimeInterval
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

    /// R133: this frame as a scene with these boxes shows it.
    func effective(regions: OverlayRegions) -> OverlayFrame {
        var f = self
        f.settings = settings.effective(regions: regions)
        return f
    }
}

/// R30.6: the overlay style is a saved start setting (Settings > Studio) that carries into every meeting, so
/// whenever chat or reactions are on the recording the owner can see it, on the Studio button and on the Bar.
enum OverlayIndicator {
    struct Line: Equatable {
        /// "Chat on the recording", "Reactions on the recording", "Chat and reactions on the recording".
        var text: String
    }

    /// nil when nothing is on the recording.
    static func line(settings: OverlaySettings) -> Line? {
        let chat = settings.chatOn || settings.chatPanel
        let reactions = settings.reactionsOn
        guard chat || reactions else { return nil }
        return Line(text: chat && reactions ? "Chat and reactions on the recording"
                        : chat ? "Chat on the recording" : "Reactions on the recording")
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

    // MARK: The comment column (R44)
    //
    // Chats only (R52.1; reactions float, below): like a live-stream's comments, a new row slides in at
    // the bottom and pushes the others up; a row grows fainter the higher it sits; it leaves by fading after
    // its hold time, or at the top when pushed past the last row. All of it is a pure function of the
    // events, their arrival times and now.

    /// A new row slides in (and pushes the others up) over this long, eased out.
    static let rowSlide: TimeInterval = 0.35
    /// A comment stays 7 s, then fades over 0.8 s.
    static let commentHold: TimeInterval = 7
    static let rowFade: TimeInterval = 0.8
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
        /// The comment's id.
        let id: String
        let sender: String
        let text: String
        /// 0 to 1: its fade for the time it has been up, its place in the column and arrival.
        let opacity: Double
        /// Where it sits, in rows up from the bottom: 0 is the bottom row, 1.5 is half way to the third. A
        /// row arriving is between -1 (just below the column) and 0.
        let slot: Double
    }

    /// The rows on screen at `now`, oldest first (the top of the column first, the newest last).
    static func feed(messages: [OverlayMessage], now: TimeInterval, maxRows: Int = maxRowsLimit) -> [Row] {
        let items = Array(messages.filter { $0.arrival <= now }.sorted { ($0.arrival, $0.id) < ($1.arrival, $1.id) }.suffix(feedHistory))

        let limit = Double(max(maxRows, 1))
        var carried = 0.0                     // rows' worth of newer, still-present items above which this one sits
        var rows: [Row] = []
        for item in items.reversed() {
            let leave = item.arrival + commentHold
            let present = now < leave ? 1.0 : max(0, 1 - (now - leave) / rowFade)
            guard present > 0 else { continue }
            let entered = easeOut((now - item.arrival) / rowSlide)
            let slot = entered - 1 + carried
            carried += entered * present
            let opacity = ageOpacity(slot: slot, rows: limit) * present * entered
            guard opacity > 0.01 else { continue }
            rows.append(Row(id: item.id, sender: item.sender, text: item.text, opacity: opacity, slot: slot))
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

    // MARK: Floating reactions (R52)
    //
    // Reactions are not rows: each rises from the bottom of its area along the right side, swaying a little,
    // grows slightly and fades out near the top. A pure function of the reactions, their arrival times and now.

    /// How long a reaction is in the air.
    static let reactionLife: TimeInterval = 3.6
    /// At most this many at once (the newest).
    static let maxReactions = 12
    /// The band is this many lanes wide; a reaction takes the lane its id hashes to, or the next free one.
    static let reactionLanes = 4
    /// A lane is free again this long after its last reaction (a rise of about a bubble).
    static let laneGap: TimeInterval = 0.9
    static let reactionFadeIn: TimeInterval = 0.25
    static let reactionFadeOut: TimeInterval = 1.1

    /// One reaction in the air.
    struct Floater: Equatable {
        let id: String
        let glyph: String
        /// 0 (left edge of the band) to 1 (right edge): its lane, a little jitter and the sway.
        let x: Double
        /// 0 (bottom) to 1 (top of the rise).
        let rise: Double
        /// Of the bubble's full size: it pops in and grows a little.
        let scale: Double
        let opacity: Double
    }

    /// The same id always gives the same number (`hashValue` is different on every launch).
    static func stableHash(_ id: String) -> Int {
        id.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0xFFFFFF }
    }

    /// The reactions in the air at `now`, oldest first, at most the newest `maxReactions`. Lanes are handed out in
    /// arrival order from everything that has arrived (the last `feedHistory`), so a reaction keeps its lane for its
    /// whole life; a burst spreads across the lanes instead of stacking, and the same emoji from several people
    /// stays individual.
    static func floaters(_ reactions: [OverlayReaction], now: TimeInterval) -> [Floater] {
        let arrived = Array(reactions.filter { $0.arrival <= now }.sorted { ($0.arrival, $0.id) < ($1.arrival, $1.id) }.suffix(feedHistory))
        var lastInLane = [TimeInterval](repeating: -.infinity, count: reactionLanes)
        var out: [Floater] = []
        for r in arrived {
            let h = stableHash(r.id)
            let wanted = h % reactionLanes
            let order = (0..<reactionLanes).map { (wanted + $0) % reactionLanes }
            let lane = order.first { r.arrival - lastInLane[$0] >= laneGap } ?? order.min { lastInLane[$0] < lastInLane[$1] }!
            lastInLane[lane] = r.arrival
            let age = now - r.arrival
            guard age < reactionLife else { continue }
            let p = age / reactionLife
            let jitter = (Double((h / 7) % 100) / 100 - 0.5) * 0.16
            let phase = Double(h % 628) / 100
            let x = min(max(Double(lane) / Double(reactionLanes - 1) + jitter + 0.07 * sin(age * 2.1 + phase), 0), 1)
            let pop = 0.6 + 0.4 * easeOut(age / 0.3)
            let opacity = min(1, age / reactionFadeIn, (reactionLife - age) / reactionFadeOut)
            out.append(Floater(id: r.id, glyph: r.glyph, x: x, rise: 1 - pow(1 - p, 1.25), scale: pop * (1 + 0.2 * p),
                               opacity: max(0, opacity)))
        }
        return Array(out.suffix(maxReactions))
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
        if s.chatPanel { return true }   // the panel itself, also before the first message
        if s.chatOn, !feed(messages: frame.messages, now: frame.now).isEmpty { return true }
        if s.reactionsOn, !floaters(frame.reactions, now: frame.now).isEmpty { return true }
        return false
    }

    // MARK: Sizes in the 1920x1080 frame (R21.7)

    enum Metrics {
        static let margin: CGFloat = 48
        /// The dark plate of a name chip (`ShotDrawing`).
        static let plateAlpha: CGFloat = 0.7
        /// The words: at least 28 px tall in the frame, so they read from a phone-size playback.
        static let textSize: CGFloat = 28
        static let nameSize: CGFloat = 28
        // The comment column (R44): a soft, translucent bubble with a round avatar to its left.
        static let rowBubbleMaxWidth: CGFloat = 640
        static let rowBubbleRadius: CGFloat = 34
        static let rowBubbleAlpha: CGFloat = 0.6
        static let avatarSize: CGFloat = 80
        static let avatarGap: CGFloat = 14
        static let rowGap: CGFloat = 16
        // Floating reactions (R52.3): the emoji in the same see-through dark as the bubbles.
        static let reactionSize: CGFloat = 88
        /// The band the reactions rise in, along the right side of the picture, and how far up they get.
        static let reactionBandWidth: CGFloat = 420
        static let reactionRiseFraction: CGFloat = 0.72
        /// A one-line comment's row height, to count how many rows a box takes.
        static let rowHeightEstimate: CGFloat = 96
        /// Every font size the overlays use.
        static var fontSizes: [CGFloat] { [textSize, nameSize] }
    }
}

/// R143: the chat panel a Chat box holds: a chat window made for a recording. A title, then the messages from the top down;
/// once they fill it, the newest stays at the bottom and the older ones move up and out. Nothing fades with age. Pure.
enum ChatPanelRules {
    static let title = "Chat"
    static let emptyText = "No messages yet"

    enum Metrics {
        static let pad: CGFloat = 28
        static let headerHeight: CGFloat = 76
        /// A box shorter than this has no room for a title.
        static let minHeightForHeader: CGFloat = 260
        static let avatarSize: CGFloat = 56
        static let avatarGap: CGFloat = 16
        static let messageGap: CGFloat = 24
        /// Between two messages of the same person (the second has no name or avatar).
        static let sameSenderGap: CGFloat = 8
        /// The panel: `--ink` lifted with this much white, so it reads as a surface on the Ink backdrop.
        static let lift: CGFloat = 0.08
    }

    static func showsHeader(boxHeight: CGFloat) -> Bool { boxHeight >= Metrics.minHeightForHeader }

    /// A message under another by the same person continues it.
    static func continues(_ i: Int, in messages: [OverlayMessage]) -> Bool { i > 0 && messages[i - 1].sender == messages[i].sender }

    /// How far in a message is, 0 to 1, over `OverlayRules.rowSlide`.
    static func entered(_ m: OverlayMessage, now: TimeInterval) -> Double {
        let x = min(max((now - m.arrival) / OverlayRules.rowSlide, 0), 1)
        return 1 - (1 - x) * (1 - x)
    }

    /// The top of each message below the top of the list, given their heights (oldest first), the gap before each, how far
    /// in each is, and the list's height. Fits: from the top down. Does not: the newest sits at the bottom, the rest above it.
    static func tops(heights: [CGFloat], gaps: [CGFloat], entered: [Double], list: CGFloat) -> [CGFloat] {
        var tops: [CGFloat] = [], y: CGFloat = 0
        for i in heights.indices {
            let e = CGFloat(entered[i])
            if i > 0 { y += gaps[i] * e }
            tops.append(y)
            y += heights[i] * e
        }
        let over = max(0, y - list)
        return tops.map { $0 - over }
    }
}

/// R33: where a shot design's Chat and Reactions boxes sit, in the program's 1920x1080 space (top-left origin);
/// nil for a side means the settings' corner of the whole picture.
struct OverlayRegions: Equatable {
    var chat: CGRect?
    var reactions: CGRect?
}
