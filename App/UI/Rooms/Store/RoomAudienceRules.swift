//
//  RoomAudienceRules.swift
//  Greenroom Rooms
//
//  The audience screen in a room: what its card shows and the decisions behind it, as plain values.
//  Foundation only, so the test target compiles it as it is.
//

import Foundation

/// A thing the host can put on the audience screen. Any number at once; Greenroom places them.
enum RoomAudiencePart: String, CaseIterable, Equatable, Codable {
    case room, recording, sharedScreen, picture, people, chat, questions, code

    var title: String {
        switch self {
        case .room: return "Same as the room"
        case .sharedScreen: return "Shared screen"
        case .picture: return "Picture"
        case .recording: return "Same as recording"
        case .people: return "People"
        case .chat: return "Chat"
        case .questions: return "Questions"
        case .code: return "Code to ask"
        }
    }

    var icon: String {
        switch self {
        case .room: return "macwindow"
        case .sharedScreen: return "display"
        case .picture: return "photo"
        case .recording: return "film"
        case .people: return "person.2"
        case .chat: return "bubble.left.and.bubble.right"
        case .questions: return "text.bubble"
        case .code: return "qrcode"
        }
    }
}

/// What the host wants on the screen. The room keeps it, whether or not each thing is there today.
struct RoomAudienceShow: Equatable, Codable {
    var wanted: Set<RoomAudiencePart> = [.room] {
        // Anything that changes the parts is a choice of parts.
        didSet { if wanted != oldValue { pick = nil } }
    }
    /// Auto or an own layout (`layout`), which have no parts of their own.
    var pick: String? = nil

    private enum Key: String, CodingKey { case pick, parts, rooms, main, questionsBeside, chatBeside, corner, beside }

    /// What a new room started with before it started as the room: saved so, it was never adjusted.
    private static let oldDefault: Set<RoomAudiencePart> = [.sharedScreen, .code]

    init(wanted: Set<RoomAudiencePart> = [.room]) { self.wanted = wanted }

    /// Also reads what was saved as one main choice with things beside it. Anything unknown is left out; an old
    /// code to join is ignored, and Blank is not kept.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        self.init()
        // `rooms` marks what was saved since, where the old default is the host\u{2019}s own choice.
        defer {
            if !box.contains(.rooms), wanted == Self.oldDefault { wanted = [.room] }
            // Saved with both, before day 23.
            if !wanted.isDisjoint(with: RoomAudienceRules.holdPeople) { wanted.remove(.people) }
        }
        if let parts = try box.decodeIfPresent([String].self, forKey: .parts) {
            wanted = Set(parts.compactMap(RoomAudiencePart.init(rawValue:)))
            // After the parts, which would take it off.
            pick = try box.decodeIfPresent(String.self, forKey: .pick)
            return
        }
        guard let main = try box.decodeIfPresent(String.self, forKey: .main), main != "blank" else { return }
        let old = try box.decodeIfPresent(String.self, forKey: .beside)
        switch main {
        case "thisQuestion", "allQuestions": wanted = [.questions]
        default: wanted = [RoomAudiencePart(rawValue: main) ?? .sharedScreen]
        }
        guard main == "sharedScreen" || main == "recording" else { return }
        if try box.decodeIfPresent(Bool.self, forKey: .questionsBeside) ?? (old == "questions") { wanted.insert(.questions) }
        if try box.decodeIfPresent(Bool.self, forKey: .chatBeside) ?? (old == "chat") { wanted.insert(.chat) }
        if main == "sharedScreen", try box.decodeIfPresent(Bool.self, forKey: .corner) ?? true { wanted.insert(.code) }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(wanted.map(\.rawValue).sorted(), forKey: .parts)
        try box.encode(true, forKey: .rooms)
        try box.encodeIfPresent(pick, forKey: .pick)
    }
}

/// What holds only for now, and is never kept: Blank, and a share that went up by itself.
struct RoomAudienceNow: Equatable {
    var blank = false
    /// A share started while nothing was up, so it went up.
    var brought = false
    var shareWasThere = false
    /// The whiteboard is shared and the host has not put it on this screen: it never goes up by itself.
    var boardHeld = false
    var boardWasThere = false
}

/// What decides whether a thing is there now.
struct RoomAudienceFacts: Equatable {
    /// The room has its picture.
    var roomPicture = false
    /// Somebody\u{2019}s screen is being shared, with a picture.
    var sharing = false
    /// What is shared is the room\u{2019}s own whiteboard.
    var board = false
    /// The recording has its own layout, and there is a picture to record.
    var separateRecording = false
    /// Somebody would be seen: your camera is on, or a guest is in.
    var people = false
    /// Somebody is here from elsewhere.
    var remote = false
    /// Somebody is there who can write to everyone, or something is written.
    var chat = false
    var questionsOn = false
    var questionsReason: String?
    var questionWaits = false
    var questionUp = false
    /// Why there is no code to ask with; nil when there is.
    var askReason: String?
    /// The room has a picture of its own for this screen.
    var picture = false
}

/// The chat lines that were there when chat was first wanted on a screen that is on, in this room: they stay off it.
/// Taken even while there is nothing to show yet, so the first line written after counts as new. Never taken again: what
/// was said since stays through a rejoin, the screen going off and on, and chat taken off and put back.
struct RoomAudienceChat: Equatable {
    private(set) var before: Set<String>?

    mutating func follow(wantedOnScreen: Bool, _ lines: [RoomChatLine]) {
        if wantedOnScreen, before == nil { before = Set(lines.map(\.id)) }
    }
}

/// A tile is pessimistic: a camera or a share that drops is held for a moment, then let go.
struct RoomAudienceHold: Equatable {
    static let seconds: TimeInterval = 2
    private var last: TimeInterval?

    mutating func holds(_ there: Bool, at now: TimeInterval) -> Bool {
        if there { last = now; return true }
        guard let last, now - last < Self.seconds else { return false }
        return true
    }

    /// Held by the hold alone: it is looked at again when the time is up.
    func isWaiting(at now: TimeInterval) -> Bool { last.map { now > $0 && now - $0 < Self.seconds } ?? false }
}

struct RoomAudienceDisplay: Equatable, Identifiable {
    var id: String
    var name: String
    /// "LG TV 1" where several share a name; nil otherwise.
    var short: String? = nil
}

/// The audience screen's card, and whether it is on.
struct RoomAudience: Equatable {
    /// Chat lines the host took off this screen: they stay out of a recording\u{2019}s chat too.
    var chatRemoved: Set<String> = []
    var isOn = false
    /// This Mac draws the audience screen: not while a presenter\u{2019}s laptop has it.
    var drawnHere = false
    /// The screen showing people and chat, by id.
    var peopleDisplayID: String?
    /// What is ticked for the second display that is on, asked about, or being chosen for.
    var ticked: [SecondPiece] = SecondPiece.first
    var isCardOpen = false
    /// The card was asked for by hand, not raised by a screen's question.
    var asked = false
    /// Something waits behind the "New screen" pill. `displaysRead`: the screens have been looked at once.
    var hasNewScreen = false, displaysRead = false
    /// The one display being asked about (day 27, displays by device).
    var ask: DisplayAsk? = nil
    /// The displays this room has met: those here first, then the remembered ones.
    var known: [DisplayKnown] = [], mineWindows: [String: Bool] = [:]   // false: you closed that screen's window
    /// "Something else" or "Choose" was pressed for this display: its card shows all the layouts.
    var picking: String? = nil
    /// What the host wants, and what of it is on the screen now.
    var show = RoomAudienceShow()
    var lit: Set<RoomAudiencePart> = []
    /// The buttons there are: only what would show something now, never a dead one.
    var offered: [RoomAudiencePart] = []
    /// What the tiles are offered from, and why the picture is as it is (`RoomAudienceLayouts`).
    var facts: RoomAudienceFacts? = nil
    var sentence = ""
    /// Chosen but not there just now: offered so that it can be taken off.
    var waiting: Set<RoomAudiencePart> = []
    /// The question the host shows is on the screen.
    var questionIsUp = false
    /// "Show join card": on or off; nil while a press would show nothing. `joinCardBy`: a helper showed it.
    var joinCard: Bool? = nil
    var joinCardBy: String? = nil
    /// What the chosen laptop\u{2019}s page draws over its screen (`RoomOverlayRules.laptop`).
    var laptopCards = RoomOverlayRules.Show()
    /// The room\u{2019}s pictures, and the one ticked for this screen.
    var pictures: [RoomPictureItem] = []
    var picture: String?
    /// The chat lines on the screen, which the host may take off.
    var chatLines: [RoomChatLine] = []
    /// Those of them in view on the screen now.
    var onScreenChat: [RoomChatLine] { isOn ? chatLines : [] }
    /// The page has a place for chat now, on this screen or beside a laptop\u{2019}s slides.
    var chatShown = false
    /// What the chat says about that screen; nil while it is off or shows no chat.
    var chatScreen: RoomChatScreen? {
        isOn && chatShown ? RoomChatScreen(shown: Set(chatLines.map(\.id)), removed: chatRemoved) : nil
    }
    /// Every screen that is not the laptop's own, and the one in use.
    var displays: [RoomAudienceDisplay] = []
    var displayID = ""
    /// The page's width over its height, which is the display's.
    var pageShape: CGFloat = 16.0 / 9
    var isMirrored = false
    /// Mirrored screens are to be said, until closed.
    var saysMirrored = false
    /// "The display was unplugged.", said once.
    var note: String?
    /// Somebody presents from a laptop: which machine the screen is plugged into.
    var laptop: RoomLaptopPanel? = nil

    var displayName: String { displays.first { $0.id == displayID }?.name ?? displays.first?.name ?? "" }
}

struct RoomAudienceActions {
    /// System Settings, at Displays.
    var openDisplaySettings: () -> Void = {}
    /// A tile: on, or off again.
    var press: (RoomAudiencePart) -> Void = { _ in }
    /// A layout tile, "Use the room", or "Use on the audience screen too".
    var choose: (RoomAudienceLayout) -> Void = { _ in }
    /// The editor saved one, or one was made: "Saved: …" with the button for the other side.
    var savedLayout: (RoomOwnLayout, _ fromAudience: Bool) -> Void = { _, _ in }
    var blank: () -> Void = {}
    /// The join card over whatever the audience screen shows, and off it again.
    var setJoinCard: (Bool) -> Void = { _ in }
    var takeOffChat: (String) -> Void = { _ in }
    var showChat: (String) -> Void = { _ in }
    var turnOn: (String) -> Void = { _ in }
    var turnOff: () -> Void = {}
    var pieces: ([SecondPiece], String?) -> Void = { _, _ in }
    var openCard: () -> Void = {}
    var closeCard: () -> Void = {}
    /// The question closed by hand without an answer: it waits behind the pill.
    var dismissQuestion: () -> Void = {}
    /// A display shows this, and the room remembers it. For one that is not here it changes what is remembered.
    var showOn: (String, DisplayShow) -> Void = { _, _ in }
    /// Not this visit; what is remembered stays.
    var displayNotNow: (String) -> Void = { _ in }
    /// Ask me later: the pill stays.
    var displayLater: () -> Void = {}
    var pickDisplay: (String?) -> Void = { _ in }
    var forgetDisplay: (String) -> Void = { _ in }
    var mineWindow: (String, RoomMineWindowPress) -> Void = { _, _ in }
    /// A display is this screen, and the room remembers it. A screen of yours is on one display at a time.
    var give: (String, RoomScreenRole) -> Void = { _, _ in }
    /// One of your screens is named, laid out, added or removed.
    var editScreen: (RoomScreenEdit) -> Void = { _ in }
    /// Day 13. A presenter\u{2019}s laptop for the audience screen; nil is My Mac, and Cancel.
    var useLaptop: (Int?) -> Void = { _ in }
    var remindLaptop: () -> Void = {}
    /// "Turn it off" while a laptop is showing it.
    var turnOffLaptop: () -> Void = {}
    var cableYes: () -> Void = {}
    var cableNotNow: () -> Void = {}
}

enum RoomAudienceRules {
    static let mirroredButton = "Open Display settings"

    static let mirrored = "Both displays show the same picture, so there is nothing to put up. In System Settings, "
        + "under Displays, set the second display to \u{201C}Extended display\u{201D}."
    static let noDisplay = "Choose what to show. It starts when a display is plugged in."
    static let unplugged = "The screen was unplugged."
    static let lidShut = "The audience screen is off. Open the laptop to have both."
    static let nothingThere = "Share your screen or turn on your camera to show something here."
    static let noChatLines = "No messages yet"

    /// The code to ask and Question need questions to be running. `guestReason` is set while a guest is in the room.
    static func codeBlocked(guestReason: String?, questionsOn: Bool, signInReason: String?, recording: Bool,
                            hasCode: Bool) -> String? {
        if let guestReason { return guestReason }
        if !questionsOn { return "Turn on Questions to use these." }
        if let signInReason { return signInReason }
        if !hasCode { return recording ? "The code is on its way." : "The code appears when you press Record." }
        return nil
    }

    /// Choosing what to show with no screen yet tells the room it has an audience screen, so the one that is
    /// connected starts by itself. The new uses to keep; nil when nothing changes.
    static func told(_ uses: RoomScreenUses?, choosing wanted: Set<RoomAudiencePart>, noScreen: Bool) -> RoomScreenUses? {
        guard noScreen, !wanted.isEmpty, uses?.audience != true else { return nil }
        var told = uses ?? RoomScreenUses()
        told.audience = true
        return told
    }

    /// Somebody to write, or something written: an open chat lets the host write even alone.
    static func chatThere(hasRemote: Bool, lines: [RoomChatLine]) -> Bool { hasRemote || !RoomOpenChat.lines(lines).isEmpty }

    /// The things that would show something now.
    static func there(_ facts: RoomAudienceFacts) -> Set<RoomAudiencePart> {
        var out: Set<RoomAudiencePart> = []
        if facts.roomPicture { out.insert(.room) }
        if facts.sharing { out.insert(.sharedScreen) }
        if facts.picture { out.insert(.picture) }
        if facts.separateRecording { out.insert(.recording) }
        if facts.people { out.insert(.people) }
        if facts.chat { out.insert(.chat) }
        if facts.questionsOn, facts.questionsReason == nil, facts.questionWaits || facts.questionUp { out.insert(.questions) }
        // The code is for asking, never for joining: whoever looks at this screen is in the room.
        if facts.askReason == nil { out.insert(.code) }
        return out
    }

    private static func chosen(_ wanted: Set<RoomAudiencePart>, _ now: RoomAudienceNow) -> Set<RoomAudiencePart> {
        (now.blank ? [] : wanted).union(now.brought ? [.sharedScreen] : [])
            .subtracting(now.boardHeld ? [.sharedScreen] : [])
    }

    /// The pictures with the people in them already: nobody is on the screen twice.
    static let holdPeople: Set<RoomAudiencePart> = [.room, .recording]

    /// The whole pictures: one of them at a time. The room\u{2019}s and the recording\u{2019}s hold the people, so People and
    /// either take each other\u{2019}s place; a shared screen has no faces and can have them beside it.
    static func pressed(_ part: RoomAudiencePart, takesOff wanted: Set<RoomAudiencePart>) -> Set<RoomAudiencePart> {
        switch part {
        case .room: return [.recording, .sharedScreen, .people, .picture]
        case .sharedScreen: return [.recording, .room]
        case .recording: return [.room, .sharedScreen, .people, .picture]
        case .picture: return holdPeople
        case .people: return holdPeople
        case .chat, .questions, .code: return []
        }
    }

    /// What is on the screen: what is wanted and there. The recording with no layout of its own is the room\u{2019}s
    /// picture, and reads so; without that, the share, else the people.
    static func shown(_ wanted: Set<RoomAudiencePart>, _ there: Set<RoomAudiencePart>,
                      _ now: RoomAudienceNow = RoomAudienceNow()) -> Set<RoomAudiencePart> {
        var out = chosen(wanted, now)
        if out.contains(.recording) {
            out.subtract([.room, .sharedScreen, .people, .picture])
            if !there.contains(.recording) {
                out.remove(.recording)
                out.insert(there.contains(.room) ? .room : there.contains(.sharedScreen) ? .sharedScreen : .people)
            }
        }
        out.formIntersection(there)
        // Whatever stands in for what, and whatever was kept.
        if !out.isDisjoint(with: holdPeople) { out.subtract([.people, .picture]) }
        return out
    }

    /// A share that starts while nothing is up (the code alone counts as nothing) goes up by itself. One that ends
    /// leaves what was wanted.
    static func follow(_ now: inout RoomAudienceNow, _ wanted: Set<RoomAudiencePart>, _ there: Set<RoomAudiencePart>,
                       board: Bool = false) {
        if board {
            if !now.boardWasThere { now.boardHeld = true; now.brought = false }
        } else if !now.boardWasThere || !there.contains(.sharedScreen) {
            now.boardHeld = false
        }
        // A board that has just gone is still held for its last moment.
        now.boardWasThere = board || (now.boardWasThere && there.contains(.sharedScreen))
        let sharing = !board && there.contains(.sharedScreen)
        if sharing, !now.shareWasThere,
           shown(wanted, there.subtracting([.sharedScreen]), now).isSubset(of: [.code]) { now.brought = true }
        if !sharing { now.brought = false }
        now.shareWasThere = sharing
    }

    /// The tiles in the room: what is there now, and what is chosen and waiting. With nothing recorded separately,
    /// the recording is the room.
    static func tiles(_ wanted: Set<RoomAudiencePart>, _ there: Set<RoomAudiencePart>, _ now: RoomAudienceNow,
                      separate: Bool) -> (offered: [RoomAudiencePart], waiting: Set<RoomAudiencePart>) {
        var mine = chosen(wanted, now)
        if !separate, mine.remove(.recording) != nil { mine.insert(.room) }
        let waiting = mine.subtracting(there)
        return (RoomAudiencePart.allCases.filter(there.union(waiting).contains), waiting)
    }

    /// A tile was pressed. A green one goes; another is added. The recording is a whole picture: it and the share or
    /// people take each other off.
    static func press(_ part: RoomAudiencePart, _ show: inout RoomAudienceShow, _ now: inout RoomAudienceNow,
                      there: Set<RoomAudiencePart>) {
        let lit = shown(show.wanted, there, now)
        var wanted = chosen(show.wanted, now)
        // What stands in for the recording is what the host sees, so it is what a press changes.
        let pictures: Set<RoomAudiencePart> = [.room, .sharedScreen, .recording]
        // Picture takes the place of the recording and what stood in for it, as any whole picture does.
        if wanted.contains(.recording), part == .picture { wanted.remove(.recording); wanted.formUnion(lit.intersection([.sharedScreen, .people])) }
        let keepsShare = now.boardHeld && !pictures.contains(part) && show.wanted.contains(.sharedScreen)
        // Put there by the host: the board may show.
        if part == .sharedScreen || part == .room { now.boardHeld = false }
        if wanted.contains(.recording), !lit.contains(.recording), [.room, .sharedScreen, .people].contains(part) {
            wanted.remove(.recording)
            wanted.formUnion(lit.intersection([.room, .sharedScreen, .people]))
        }
        if part == .recording, wanted.contains(.recording), !there.contains(.recording) {
            // What stood in for it stays up.
            wanted.remove(.recording)
            wanted.formUnion(lit.intersection([.room, .sharedScreen, .people]))
        } else if lit.contains(part) || (wanted.contains(part) && !there.contains(part)) {
            wanted.remove(part)
        } else {
            wanted.subtract(pressed(part, takesOff: wanted))
            wanted.insert(part)
        }
        if keepsShare, !wanted.contains(.recording) { wanted.insert(.sharedScreen) }
        show.wanted = wanted
        now.blank = false
        now.brought = false
    }

    /// The question the host shows is first in Questions. With Questions off it takes the page only when nothing
    /// else is up.
    static func questionTakesPage(_ lit: Set<RoomAudiencePart>, _ facts: RoomAudienceFacts) -> Bool {
        facts.questionUp && lit.isSubset(of: [.code])
    }

    /// A big picture is up, so the people are a few in the column beside it: whoever spoke last.
    static func peopleAreAColumn(_ lit: Set<RoomAudiencePart>) -> Bool {
        !lit.isDisjoint(with: [.room, .sharedScreen, .recording, .picture])
    }

    /// The tiles by row, each row filled: up to three across, or two where a word would not fit a third.
    static func rows<Tile>(_ offered: [Tile], columns: Int = 3) -> [[Tile]] {
        let lengths: [Int]
        switch offered.count {
        case 0: lengths = []
        case _ where columns < 3:
            lengths = Array(repeating: 2, count: offered.count / 2) + (offered.count % 2 == 1 ? [1] : [])
        case 1...3: lengths = [offered.count]
        case 4: lengths = [2, 2]
        case 5: lengths = [2, 3]
        case 6: lengths = [3, 3]
        case 8: lengths = [3, 3, 2]
        default: lengths = [3] + Array(repeating: 2, count: (offered.count - 3) / 2) + ((offered.count - 3) % 2 == 1 ? [1] : [])
        }
        var at = 0
        return lengths.map { length in
            defer { at += length }
            return Array(offered[at..<at + length])
        }
    }

    /// Only what was written to everyone: never a private line, never a file, and only since it was put up.
    static func screenLines(_ lines: [RoomChatLine], before: Set<String>, removed: Set<String>) -> [RoomChatLine] {
        // Kept off first, so a quote cannot bring one back.
        // A picture or video is said, and drawn once its still is here.
        RoomOpenChat.lines(lines.map(RoomChatRules.onScreen).filter {
            $0.file == nil && !$0.quiet && !before.contains($0.id) && !removed.contains($0.id)
        })
    }
}

/// Which few faces are in the column beside a share: whoever spoke last. A face keeps its place; a new speaker
/// takes the place of the one quiet longest, after talking for a second, and not more often than every few seconds.
struct RoomAudienceFaces: Equatable {
    static let talkFor: TimeInterval = 1
    static let every: TimeInterval = 4
    private var slots: [String] = []
    private var began: [String: TimeInterval] = [:]
    private var spoke: [String: TimeInterval] = [:]
    private var changed: TimeInterval = -.infinity

    mutating func step(_ present: [String], talking: Set<String>, slots count: Int, at now: TimeInterval) -> [String] {
        for id in present {
            if talking.contains(id) {
                let start = began[id] ?? now
                began[id] = start
                if now - start >= Self.talkFor { spoke[id] = now }
            } else if let start = began.removeValue(forKey: id), now - start >= Self.talkFor {
                spoke[id] = now
            }
        }
        slots.removeAll { !present.contains($0) }
        while slots.count > count {
            slots.remove(at: slots.indices.min { spoke[slots[$0]] ?? -1 < spoke[slots[$1]] ?? -1 }!)
        }
        for id in present where slots.count < count && !slots.contains(id) { slots.append(id) }
        let newcomer = present.filter { !slots.contains($0) && spoke[$0] != nil }.max { spoke[$0]! < spoke[$1]! }
        if let newcomer, now - changed >= Self.every,
           let quietest = slots.indices.min(by: { spoke[slots[$0]] ?? -1 < spoke[slots[$1]] ?? -1 }),
           spoke[newcomer]! > spoke[slots[quietest]] ?? -1 {
            slots[quietest] = newcomer
            changed = now
        }
        return slots
    }
}
