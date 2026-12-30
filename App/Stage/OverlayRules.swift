//
//  OverlayRules.swift
//  Greenroom
//
//  The pure parts of the chat and reactions overlays on the recording (docs/specs/studio-recording.md,
//  R21): the saved settings, which chat messages may appear at all, the
//  two looks of a Chat box (R149.2: the panel of R143, or see-through comment rows), pictures, files
//  and links (R149.5 to R149.7), the reactions that rise all over the picture (R149.9) and, for takes from before
//  R149, the comment column of R44 and the reactions of R52; all pure functions of (events with arrival times,
//  now), and the sizes in the 1920x1080 frame. Foundation and CoreGraphics only; the tests compile this file as it
//  is. The drawing is `ShotDrawing.applyOverlays`; the state is on `ProgramCompositor`.
//
//  Times are seconds on one clock (the host's `systemUptime`); geometry is pixels in the 1920x1080
//  frame, y down.
//

import CoreGraphics
import Foundation

/// R149.2: how the chat of a Chat box is drawn. Kept in a take's layout entries, so playback never recomputes it.
enum ChatLook: String, Equatable {
    /// The panel of R143: a plate, a title, the messages.
    case solid
    /// No plate: the comment rows of R44.1 over whatever the box lies on.
    case seeThrough
}

/// R21.1, R44.6, R149: what goes on the recording. Reactions are a switch; chat is on exactly when the scene has a Chat box
/// (`effective(regions:)`), and there is no chat switch.
struct OverlaySettings: Equatable {
    /// The old chat switch, as saved (`SavedSettings.overlayChatStyle`). R149.1: read and written untouched, so an older build
    /// keeps its answer; NOTHING acts on it.
    var savedChatOn = false
    /// What the owner chose for reactions; nil means never chosen, which is off.
    var reactionsChosen: Bool?
    /// R133, never saved: this session has a meeting chat (false in Record and Stage). False: nothing shows.
    var available = true
    /// R149.2, never saved: how the scene's Chat box draws; nil: no Chat box, no chat.
    var chatLook: ChatLook?
    /// R149.4, never saved: a see-through box too small to keep messages.
    var chatTicker = false
    /// R149.10: a take from before R149 had live comments on: the column of R44 (never set while recording).
    var comments = false
    /// R149.9, R149.10: reactions rise from anywhere; false only for a take from before R149 (the right side, R52).
    var reactionsRise = true

    var chatPanel: Bool { chatLook == .solid }
    var showsChat: Bool { chatLook != nil || comments }

    /// R44.6: never chosen is off, so a host who never opens the panel gets today's recording (R12.2).
    var reactionsOn: Bool { reactionsChosen ?? false }

    /// Nothing to draw, whatever arrives.
    var isOff: Bool { !showsChat && !reactionsOn }

    /// R149.1, R149.2: THE rule for what a scene shows, given where its Chat box is and whether other boxes lie under it.
    /// A Chat box holds the chat; reactions are the switch's. Without a meeting chat, nothing. Everything that draws the
    /// program, checks it has content or snapshots it goes through here.
    func effective(regions: OverlayRegions) -> OverlaySettings {
        var s = self
        s.chatLook = available ? regions.chat.map { _ in regions.chatSeeThrough ? .seeThrough : .solid } : nil
        s.chatTicker = s.chatLook == .seeThrough && regions.chat.map { ChatLookRules.isTicker(boxHeight: $0.height) } == true
        s.comments = false
        s.reactionsRise = true
        s.reactionsChosen = available && reactionsOn
        return s
    }

    /// R44.6: the saved chat style as it loads: "off" (or nothing) is off, "liveComments" and the old "window" are on.
    static func migratedChatOn(savedStyle: String?) -> Bool {
        guard let savedStyle else { return false }
        return savedStyle != "off"
    }

    /// R44.6: the saved reactions value as it loads. Until then an unchosen value followed the chat (on when the chat
    /// was on), so a nil with the chat on becomes on: nobody loses the reactions they were seeing. An explicit
    /// choice always wins.
    static func migratedReactions(saved: Bool?, chatOn: Bool) -> Bool? {
        saved ?? (chatOn ? true : nil)
    }

    /// What is written back to the saved key (`overlayChatStyle`), kept in the old vocabulary so an older build still reads it.
    var savedChatStyle: String { savedChatOn ? "liveComments" : "off" }

    /// R21.6: what the layer timeline notes at each change of the switch. (Chat follows the scene, which is noted itself.)
    var timelineFields: [String: String] {
        ["reactions": reactionsOn ? "on" : "off"]
    }
}

/// R149.8: a picture as the chat draws it, decoded once (`ChatPictures`), with the small file kept beside a take.
final class OverlayPicture: Equatable, @unchecked Sendable {
    /// The file's name in the take's chat folder; made from the message's id, never from what was sent.
    let name: String
    /// The kept picture's size in pixels (what "never enlarged" is measured against).
    let pixels: CGSize
    /// Decoded already, small enough to draw.
    let image: CGImage
    /// The kept file's bytes.
    let data: Data

    init(name: String, pixels: CGSize, image: CGImage, data: Data) {
        self.name = name; self.pixels = pixels; self.image = image; self.data = data
    }

    static func == (a: OverlayPicture, b: OverlayPicture) -> Bool { a === b || (a.name == b.name && a.pixels == b.pixels) }
}

struct OverlayMessage: Equatable {
    let id: String
    let sender: String
    /// Already admitted, links shortened and cut (`OverlayRules.admit`). Empty for a file.
    let text: String
    /// When it went on the recording: the time it arrived.
    let arrival: TimeInterval
    /// R149.7: the shortened links inside `text`, drawn underlined.
    var links: [String] = []
    /// R149.6: a file's name; nil for a message of words.
    var file: String? = nil
    /// R149.5: the picture, once there is one; without it a file is a row.
    var picture: OverlayPicture? = nil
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
    /// A room\u{2019}s rising reactions at `now`, in program pixels (`RoomFloatRules`): only a take drawn again from its
    /// layers has them here; the recorded picture already has them.
    var rising: [RoomFloatRules.Drawn] = []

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
        let chat = settings.showsChat
        let reactions = settings.reactionsOn
        guard chat || reactions else { return nil }
        return Line(text: chat && reactions ? "Chat and reactions on the recording"
                        : chat ? "Chat on the recording" : "Reactions on the recording")
    }
}

enum OverlayRules {

    // MARK: Which messages (R21.2)

    static let maxCharacters = 140
    /// R149.7: a link is shown this long at most.
    static let maxLinkCharacters = 40
    static let maxFileNameCharacters = 200

    /// The text that may go on the recording, or nil: private messages never, empty ones never. Line breaks become
    /// spaces, links are shortened, then more than 140 characters is cut so that the result, with its ellipsis, is 140.
    static func admit(content: String, isPrivate: Bool) -> String? { admitted(content: content, isPrivate: isPrivate)?.text }

    /// The same, with the shortened links.
    static func admitted(content: String, isPrivate: Bool) -> (text: String, links: [String])? {
        guard !isPrivate else { return nil }
        let flat = content.components(separatedBy: .newlines).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        let (text, links) = shorteningLinks(flat)
        guard text.count > maxCharacters else { return (text, links) }
        return (String(text.prefix(maxCharacters - 1)) + "\u{2026}", links)
    }

    /// R149.7: every web address shortened. Nothing is fetched: this reads the words only.
    static func shorteningLinks(_ text: String) -> (text: String, links: [String]) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return (text, []) }
        var out = text, links: [String] = []
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let scheme = match.url?.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let range = Range(match.range, in: out) else { continue }
            let short = shortLink(String(out[range]))
            out.replaceSubrange(range, with: short)
            links.insert(short, at: 0)
        }
        return (out, links)
    }

    /// No "https://" or "www.", no query, at most 40 characters.
    static func shortLink(_ link: String) -> String {
        var s = link
        for prefix in ["https://", "http://", "www."] where s.lowercased().hasPrefix(prefix) { s.removeFirst(prefix.count) }
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        while s.hasSuffix("/") { s.removeLast() }
        return s.count > maxLinkCharacters ? String(s.prefix(maxLinkCharacters - 1)) + "\u{2026}" : s
    }

    /// Where `links` sit in `text`, for the underline; a link the 140 cut went through is underlined up to the cut.
    static func linkRanges(in text: String, links: [String]) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], from = text.startIndex
        let cut = text.hasSuffix("\u{2026}")
        for link in links where !link.isEmpty {
            if let r = text.range(of: link, range: from..<text.endIndex) {
                out.append(r); from = r.upperBound
                continue
            }
            guard cut else { continue }
            let body = text.dropLast()
            var part = Substring(link)
            while part.count > 3, !body.hasSuffix(part) { part.removeLast() }
            if part.count > 3, let r = body.range(of: part, options: [.backwards, .anchored]), r.lowerBound >= from {
                out.append(r.lowerBound..<text.endIndex)
                break
            }
        }
        return out
    }

    // MARK: Files and pictures (R149.5, R149.6)

    /// A received file's name as words to show: no folders, no line breaks or direction marks, never empty. It is shown,
    /// never used as a path.
    static func fileName(_ raw: String) -> String {
        let last = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let direction: Set<UInt32> = [0x200E, 0x200F, 0x061C, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        var clean = ""
        clean.unicodeScalars.append(contentsOf: last.unicodeScalars.filter {
            !direction.contains($0.value) && !CharacterSet.controlCharacters.subtracting(.init(charactersIn: "\u{200D}")).contains($0)
        })
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "File" : String(clean.suffix(maxFileNameCharacters))
    }

    /// The name cut in the middle, so the ending shows, as short as `fits` asks.
    static func cutMiddle(_ name: String, fits: (String) -> Bool) -> String {
        guard !fits(name) else { return name }
        let ending = (name as NSString).pathExtension
        var tail = min(name.count - 1, ending.isEmpty ? 6 : ending.count + 5)
        while tail > 0 {
            var head = name.count - tail - 1
            while head >= 1 {
                let candidate = String(name.prefix(head)) + "\u{2026}" + String(name.suffix(tail))
                if fits(candidate) { return candidate }
                head -= 1
            }
            tail -= 1
        }
        return "\u{2026}"
    }

    /// R149.5: a thumbnail's size in the 1920x1080 frame: whole, never enlarged, at most `maxWidth` wide, 260 px tall
    /// (180 px see-through) and 60% of the box's height.
    static func pictureSize(pixels: CGSize, maxWidth: CGFloat, boxHeight: CGFloat, seeThrough: Bool) -> CGSize {
        guard pixels.width > 0, pixels.height > 0, maxWidth > 0, boxHeight > 0 else { return .zero }
        let maxHeight = min(seeThrough ? Metrics.pictureHeightSeeThrough : Metrics.pictureHeightSolid, boxHeight * Metrics.pictureBoxShare)
        let k = min(1, maxWidth / pixels.width, maxHeight / pixels.height)
        return CGSize(width: (pixels.width * k).rounded(), height: (pixels.height * k).rounded())
    }

    /// The name a picture is kept under: from the message's id, never from the sender's file name.
    static func pictureFileName(id: String, png: Bool) -> String {
        String(format: "%016llx", mixedHash(id)) + (png ? ".png" : ".jpg")
    }

    /// A name read back from a take's timeline (which may have come from someone else's Mac) is used only in this form.
    static func isPictureFileName(_ name: String) -> Bool {
        name.range(of: "^[0-9a-f]{16}\\.(jpg|png)$", options: .regularExpression) != nil
    }

    /// FNV-1a with a final mix: the same on every launch, and ids that differ by one character land far apart.
    static func mixedHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        h = (h ^ (h >> 30)) &* 0xbf58476d1ce4e5b9
        h = (h ^ (h >> 27)) &* 0x94d049bb133111eb
        return h ^ (h >> 31)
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
    static func easeOut(_ t: Double) -> Double {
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
        if !frame.rising.isEmpty { return true }
        if s.chatPanel { return true }   // the panel itself, also before the first message
        if s.chatLook == .seeThrough, frame.messages.contains(where: {
            $0.arrival <= frame.now && (!s.chatTicker || frame.now < $0.arrival + commentHold + rowFade)
        }) { return true }
        if s.comments, !feed(messages: frame.messages, now: frame.now).isEmpty { return true }
        if s.reactionsOn {
            if s.reactionsRise { return !RisingReactionRules.risers(frame.reactions, now: frame.now).isEmpty }
            return !floaters(frame.reactions, now: frame.now).isEmpty
        }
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
        // R149.5: thumbnails.
        static let pictureHeightSolid: CGFloat = 260
        static let pictureHeightSeeThrough: CGFloat = 180
        static let pictureBoxShare: CGFloat = 0.6
        static let pictureRadius: CGFloat = 16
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

/// R149.2: which of the two looks a Chat box takes.
enum ChatLookRules {
    /// Other boxes under this much of the Chat box make it see-through.
    static let coveredFraction: CGFloat = 0.15
    /// R149.4: under this height (fewer than 3 rows) a see-through box does not keep messages.
    static let tickerHeight: CGFloat = 320

    static func isTicker(boxHeight: CGFloat) -> Bool { boxHeight < tickerHeight }

    /// The area of `rects` inside `box`, counting a part under several of them once.
    static func coveredArea(of box: CGRect, by rects: [CGRect]) -> CGFloat {
        let parts = rects.map { $0.intersection(box) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        let xs = Set(parts.flatMap { [$0.minX, $0.maxX] }).sorted()
        var area: CGFloat = 0
        for (left, right) in zip(xs, xs.dropFirst()) {
            var reached = -CGFloat.infinity, height: CGFloat = 0
            for p in parts.filter({ $0.minX <= left && $0.maxX >= right }).sorted(by: { $0.minY < $1.minY }) where p.maxY > reached {
                height += p.maxY - max(p.minY, reached)
                reached = p.maxY
            }
            area += height * (right - left)
        }
        return area
    }

    static func seeThrough(chat: CGRect, under others: [CGRect]) -> Bool {
        let whole = chat.width * chat.height
        return whole > 0 && coveredArea(of: chat, by: others) >= whole * coveredFraction - 0.5
    }
}

/// R149.3, R149.4: where the see-through rows sit. Pure: of the messages, when they arrived, now, and their heights.
enum ChatStreamRules {
    static let fadeZone: CGFloat = 48
    /// The fade is whole once this much has crossed the edge (so it grows in as a row slides, and never leaves a half-cut row).
    static let fadeRamp: CGFloat = 12

    struct Placed: Equatable {
        /// Into the messages given (oldest first).
        let index: Int
        /// The row's foot, up from the foot of the area; below 0 while it slides in.
        let bottom: CGFloat
        let height: CGFloat
        let opacity: Double
    }

    struct Layout: Equatable {
        /// Newest first.
        var rows: [Placed] = []
        /// The top `zone` of the area fades to `1 - strength` at the very top; both 0 when nothing crosses it.
        var zone: CGFloat = 0
        var strength: Double = 0
    }

    /// `area` is the height from the rows' foot to the box's top edge; `height` is asked only for rows that may show.
    static func place(messages: [OverlayMessage], now: TimeInterval, ticker: Bool, area: CGFloat, gap: CGFloat,
                      height: (Int) -> CGFloat) -> Layout {
        var out = Layout()
        var carried: CGFloat = 0, top: CGFloat = 0
        for index in messages.indices.reversed() {
            let m = messages[index]
            guard m.arrival <= now else { continue }
            let leave = m.arrival + OverlayRules.commentHold
            let present = !ticker || now < leave ? 1.0 : max(0, 1 - (now - leave) / OverlayRules.rowFade)
            guard present > 0 else { continue }
            guard carried < area else { break }
            let h = height(index)
            let entered = OverlayRules.easeOut((now - m.arrival) / OverlayRules.rowSlide)
            let bottom = carried + CGFloat(entered - 1) * (h + gap)
            carried += (h + gap) * CGFloat(entered * present)
            guard entered * present > 0.01 else { continue }
            out.rows.append(Placed(index: index, bottom: bottom, height: h, opacity: entered * present))
            top = max(top, bottom + h)
        }
        if let newest = out.rows.first, top > area {
            // Never over the newest message.
            out.zone = min(fadeZone, max(0, area - newest.height))
            out.strength = Double(min(1, (top - area) / fadeRamp))
        }
        return out
    }
}

/// R149.9: reactions rise from places all over the picture. Pure, of the reactions, when they arrived and now.
enum RisingReactionRules {
    static let life = OverlayRules.reactionLife
    /// The newest this many are placed: enough that a reaction's place does not change while it is in the air.
    static let history = 120
    static let spacing: CGFloat = 160
    static let tries = 24
    static let margin = OverlayRules.Metrics.margin
    static let maxScale: CGFloat = 1.2
    static let radius = OverlayRules.Metrics.reactionSize * maxScale / 2
    static let sway: CGFloat = 24
    static let rise = DirectorRules.programSize.height / 4

    struct Riser: Equatable {
        let id: String
        let glyph: String
        /// The centre, in the 1920x1080 frame, y down.
        let x: CGFloat
        let y: CGFloat
        /// Of the bubble's size: it pops in and grows a little.
        let scale: Double
        let opacity: Double
    }

    /// Where a flight may start so that all of it stays inside the margin.
    static var startArea: CGRect {
        let p = DirectorRules.programSize, side = margin + radius + sway
        return CGRect(x: side, y: margin + radius + rise, width: p.width - 2 * side, height: p.height - 2 * (margin + radius) - rise)
    }

    private struct Flight { let reaction: OverlayReaction; let start: CGPoint; let phase: Double }

    private static func position(_ f: Flight, age: TimeInterval) -> CGPoint {
        let p = min(max(age / life, 0), 1)
        return CGPoint(x: f.start.x + sway * CGFloat(sin(age * 2.1 + f.phase)), y: f.start.y - rise * CGFloat(1 - pow(1 - p, 1.25)))
    }

    /// The reactions in the air at `now`, oldest first, at most the newest 12. Each starts at a place picked from its id; one
    /// that would start near another still in the air takes the next place its id gives (the farthest, when none is clear).
    static func risers(_ reactions: [OverlayReaction], now: TimeInterval) -> [Riser] {
        let arrived = reactions.filter { $0.arrival <= now }.sorted { ($0.arrival, $0.id) < ($1.arrival, $1.id) }.suffix(history)
        guard let newest = arrived.last, now - newest.arrival < life else { return [] }
        let area = startArea
        var flights: [Flight] = [], first = 0
        for r in arrived {
            while first < flights.count, r.arrival - flights[first].reaction.arrival >= life { first += 1 }
            let others = flights[first...].map { position($0, age: r.arrival - $0.reaction.arrival) }
            let phase = Double(OverlayRules.mixedHash(r.id) % 628) / 100
            var best: (flight: Flight, room: CGFloat)?
            for k in 0..<tries {
                let h = OverlayRules.mixedHash("\(r.id)#\(k)")
                let start = CGPoint(x: area.minX + area.width * CGFloat(h & 0xFFFF) / 0xFFFF,
                                    y: area.minY + area.height * CGFloat((h >> 32) & 0xFFFF) / 0xFFFF)
                let flight = Flight(reaction: r, start: start, phase: phase)
                let here = position(flight, age: 0)
                let room = others.map { hypot($0.x - here.x, $0.y - here.y) }.min() ?? .infinity
                if best == nil || room > best!.room { best = (flight, room) }
                if room >= spacing { break }
            }
            if let best { flights.append(best.flight) }
        }
        let out: [Riser] = flights[first...].compactMap { f in
            let age = now - f.reaction.arrival
            guard age < life else { return nil }
            let at = position(f, age: age)
            let pop = 0.6 + 0.4 * OverlayRules.easeOut(age / 0.3)
            let opacity = min(1, age / OverlayRules.reactionFadeIn, (life - age) / OverlayRules.reactionFadeOut)
            return Riser(id: f.reaction.id, glyph: f.reaction.glyph, x: at.x, y: at.y, scale: pop * (1 + 0.2 * age / life), opacity: max(0, opacity))
        }
        return Array(out.suffix(OverlayRules.maxReactions))
    }
}

/// R33: where a shot design's Chat and Reactions boxes sit, in the program's 1920x1080 space (top-left origin);
/// nil for a side means the settings' corner of the whole picture.
struct OverlayRegions: Equatable {
    var chat: CGRect?
    /// Only takes from before R149 have a Reactions box.
    var reactions: CGRect?
    /// R149.2: other boxes lie under the Chat box.
    var chatSeeThrough = false
}

// MARK: A room's rising reactions (day 28)
//
// Greenroom Rooms only, and only while the room's own "Reactions" switch is on: each reaction is its own emoji that
// starts at the bottom edge of the main picture, at a place drawn from its id, moves up and fades. No counts, no
// names. The audience screen, the recorded picture and a take composed again all draw from these rules, so what is
// on screen is a function of (the reactions in the order they came, what is in the picture, the time).

/// What is in a picture, in its own pixels, y down.
struct RoomFloatParts: Equatable {
    /// A shared screen or a room's picture.
    var content: [CGRect] = []
    var cameras: [CGRect] = []
    /// Chat, questions and other words.
    var words: [CGRect] = []
}

/// One emoji on its way up.
struct RoomFloat: Equatable {
    var id: String
    var emoji: String
    /// When it starts.
    var t: Double
    /// Across the free width, 0 to 1.
    var u: Double
    /// When it was tapped.
    var came: Double = 0
}

/// The reactions in the order they start.
struct RoomFloats: Equatable {
    private(set) var risen: [RoomFloat] = []

    /// Takes one in. False: too many are waiting and this one is dropped.
    @discardableResult
    mutating func add(id: String, emoji: String, at: Double) -> Bool {
        let last = risen.last
        let start = max(at, last.map { $0.t + RoomFloatRules.apart } ?? at)
        guard start - at <= RoomFloatRules.wait + 0.001 else { return false }
        risen.append(RoomFloat(id: id, emoji: emoji, t: start, u: RoomFloatRules.across(id, after: last?.u), came: at))
        return true
    }

    /// The ones tapped from `began` on: what a take that began then may show.
    func since(_ began: Double) -> [RoomFloat] { risen.filter { $0.came >= began } }

    /// What the previews of the recording show. In a take (`began`), only what was tapped since it began; with
    /// none, all of them while the recording\u{2019}s switch is on.
    func preview(began: Double?, on: Bool) -> [RoomFloat] { began.map(since) ?? (on ? risen : []) }

    /// Forgets what has gone. The last is kept: the next one keeps its distance from it.
    mutating func prune(at now: Double) {
        while risen.count > 1, risen[0].t + RoomFloatRules.life <= now { risen.removeFirst() }
    }

    /// When the last one is gone; nil with nothing to show from `now` on.
    func until(after now: Double) -> Double? {
        risen.last.map { $0.t + RoomFloatRules.life }.flatMap { $0 > now ? $0 : nil }
    }
}

enum RoomFloatRules {
    // Every number of the look is here.
    /// An emoji's height against the picture's, and the spread from one to the next.
    static let size = 0.058, sizes = 0.85...1.15
    /// Where it starts across the free width, and how far from the one before at least.
    static let places = 0.04...0.92, distance = 0.14
    /// How high it goes against the picture's height, how long it takes, and how it slows.
    static let rise = 0.45, life = 2.8, slowing = 1.6
    /// The sway to either side and its foot above the bottom edge, against the picture's height.
    static let sway = (4.0 / 392)...(9.0 / 392), foot = 7.0 / 392
    static let opacity = 0.9, fadeIn = 0.08, fadeFrom = 0.35
    /// One starts at most this often; an extra waits this long, then is dropped.
    static let apart = 0.2, wait = 2.0
    /// With only cameras and no gap beside them: this much of the width at each side.
    static let side = 0.12

    /// A reaction is in a take only if it was tapped while the take was being written: not before it began
    /// (`began` nil: nothing records) and not in a pause.
    static func inTake(came: Double, began: Double?, paused: Bool) -> Bool {
        began.map { !paused && came >= $0 } ?? false
    }

    /// The same id and salt always give the same number, 0 to 1.
    static func unit(_ id: String, _ salt: Int) -> Double {
        var h: UInt64 = 0xcbf29ce484222325
        for b in "\(salt)|\(id)".utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
        return Double(h % 1_000_000) / 1_000_000
    }

    private static func within(_ range: ClosedRange<Double>, _ unit: Double) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    static func across(_ id: String, after before: Double?) -> Double {
        for salt in 0..<12 {
            let u = within(places, unit(id, salt))
            if before.map({ abs(u - $0) >= distance }) ?? true { return u }
        }
        let u = (before ?? 0) + 0.4
        return u <= places.upperBound ? u : u - 0.8
    }

    /// Where they may rise: the bottom edge they start from, and the stretches their middles may be on.
    struct Lanes: Equatable {
        var bottom: CGFloat
        var free: [ClosedRange<CGFloat>]

        func x(_ u: Double) -> CGFloat? {
            var left = CGFloat(u) * free.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
            for stretch in free {
                let width = stretch.upperBound - stretch.lowerBound
                if left <= width { return stretch.lowerBound + left }
                left -= width
            }
            return free.last?.upperBound
        }
    }

    /// Never over a camera tile or the words. With cameras alone: the gaps beside them, else the outer sides.
    static func lanes(canvas: CGSize, parts: RoomFloatParts) -> Lanes {
        let whole = CGRect(origin: .zero, size: canvas)
        func inside(_ rects: [CGRect]) -> [CGRect] {
            rects.map { $0.intersection(whole) }.filter { !$0.isNull && $0.width > 1 && $0.height > 1 }
        }
        let content = inside(parts.content), cameras = inside(parts.cameras), words = inside(parts.words)
        func union(_ rects: [CGRect]) -> CGRect? { rects.first.map { rects.dropFirst().reduce($0) { $0.union($1) } } }
        let biggest = content.map { $0.width * $0.height }.max() ?? 0
        let main = union(content.filter { $0.width * $0.height >= biggest * 0.9 }) ?? union(cameras) ?? whole
        let tallest = canvas.height * CGFloat(size * sizes.upperBound)
        let margin = tallest / 2 + canvas.height * CGFloat(sway.upperBound)
        let low = main.maxY - canvas.height * CGFloat(rise) - tallest
        func free(_ stretches: [(CGFloat, CGFloat)], without taken: [CGRect]) -> [ClosedRange<CGFloat>] {
            var out = stretches.filter { $0.1 > $0.0 }
            for r in taken where r.maxY > low && r.minY < main.maxY {
                let from = r.minX - margin, to = r.maxX + margin
                out = out.flatMap { s -> [(CGFloat, CGFloat)] in
                    [(s.0, min(s.1, from)), (max(s.0, to), s.1)].filter { $0.1 > $0.0 }
                }
            }
            return out.map { $0.0...$0.1 }
        }
        var lanes = free([(main.minX + margin, main.maxX - margin)], without: cameras + words)
        if lanes.isEmpty {
            let reach = max(main.width * CGFloat(side), margin + 1)
            lanes = free([(main.minX + margin, main.minX + reach), (main.maxX - reach, main.maxX - margin)], without: words)
        }
        return Lanes(bottom: main.maxY, free: lanes)
    }

    /// One emoji as it is drawn now: its middle (y down) and its height.
    struct Drawn: Equatable {
        var id: String
        var emoji: String
        var centre: CGPoint
        var size: CGFloat
        var opacity: Double
    }

    /// `still`: Reduce Motion on the audience screen, each only fades where it is. A recording is never still.
    static func shown(_ risen: [RoomFloat], at now: Double, canvas: CGSize, parts: RoomFloatParts, still: Bool = false) -> [Drawn] {
        // By start, so the ones up now are a run of the list.
        var low = 0, high = risen.count
        while low < high { let mid = (low + high) / 2; if risen[mid].t + life <= now { low = mid + 1 } else { high = mid } }
        guard low < risen.count, risen[low].t <= now else { return [] }
        let lanes = lanes(canvas: canvas, parts: parts)
        let height = Double(canvas.height)
        return risen[low...].prefix { $0.t <= now }.compactMap { one in
            guard let x = lanes.x(one.u) else { return nil }
            let age = (now - one.t) / life
            let side = height * size * within(sizes, unit(one.id, 101))
            let up = still ? 0.5 * unit(one.id, 102) : 1 - pow(1 - age, slowing)
            let swing = still ? 0 : sin(age * 4 + 6.28 * unit(one.id, 103)) * height * within(sway, unit(one.id, 104))
            let seen = min(1, age / fadeIn) * (age < fadeFrom ? 1 : 1 - (age - fadeFrom) / (1 - fadeFrom))
            return Drawn(id: one.id, emoji: one.emoji,
                         centre: CGPoint(x: x + CGFloat(swing),
                                         y: lanes.bottom - CGFloat(height * (foot + rise * up) + side / 2)),
                         size: CGFloat(side), opacity: max(0, opacity * seen))
        }
    }
}
