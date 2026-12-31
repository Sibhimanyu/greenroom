//
//  RoomSharingRules.swift
//  Greenroom Rooms
//
//  While you share your screen the room is a bar (step 13): when it folds and comes back, what comes to the bar,
//  and where the bar sits. Pure.
//

import Foundation

/// The one line about the room, above the picture or on the bar: one at a time, the most important first. The next
/// comes when this one is answered or goes by itself.
enum RoomNotice: Equatable {
    case problem(RoomProblem), callEnding(RoomCallEnding), callOnAgain, laptop(String), cable(String), helper(RoomHelperNote, more: Int), saved, slideShow, news(RoomToast)

    /// `onBar`: the bar has no card to say "Saved" in, so the line says it.
    static func current(_ m: RoomModel, onBar: Bool = false) -> RoomNotice? {
        if let problem = m.problem, problem.isUrgent { return .problem(problem) }
        if let ending = m.callEnding { return .callEnding(ending) }
        if let name = m.laptopAsking { return .laptop(name) }
        if let name = m.cableAsking { return .cable(name) }
        if let note = m.helperNotes.first { return .helper(note, more: m.helperNotes.count - 1) }
        if let problem = m.problem, !problem.button.isEmpty { return .problem(problem) }
        if m.callOnAgain { return .callOnAgain }
        if onBar ? m.justSaved != nil && (m.justSaved?.problem == nil || m.justSaved?.failed == true) && !m.isRecording : m.saysSavedAbove { return .saved }
        if m.slideShowOffer { return .slideShow }
        if let toast = m.toast { return .news(toast) }
        // What only informs waits behind everything with something to press.
        return m.problem.map(RoomNotice.problem)
    }

    /// True while the toast is waiting its turn.
    static func newsWaits(_ m: RoomModel, onBar: Bool) -> Bool {
        guard m.toast != nil else { return false }
        if case .news = current(m, onBar: onBar) {
            // On the bar a new screen's question and the door are cards of their own, ahead of it.
            return onBar && (m.audience?.ask != nil || !m.knocks.isEmpty)
        }
        return true
    }
}

/// Passing news is dropped once it has waited too long for its turn. Anything else waits for as long as it takes.
struct RoomNewsWait {
    static let longest: Double = 10
    private var text: String?
    private var since: Double = 0

    /// True: drop it now.
    mutating func drops(_ toast: RoomToast?, waits: Bool, at now: Double) -> Bool {
        guard let toast, toast.passes else { text = nil; return false }
        if text == toast.text && now - since > Self.longest { text = nil; return true }
        if !waits {
            text = nil
        } else if text != toast.text {
            text = toast.text
            since = now
        }
        return false
    }
}

/// The one small card above the bar.
enum RoomBarCard: Equatable {
    case callEnding(RoomCallEnding), callOnAgain, door(RoomKnock), doors([RoomKnock]), problem(String, button: String?, second: String? = nil), saved(RoomSavedTake), questions(Int), message(RoomToast)
    /// A screen just plugged in asks what it is for; one put off, or a mirrored one, waits behind `newScreen`.
    case screen(DisplayAsk), newScreen, helper(RoomHelperNote, more: Int), shareAsk(RoomShareCard)
    // MARK: Slide show (controls)
    case slideShow
    /// Somebody else\u{2019}s laptop shares while something is shown (day 12).
    case laptop(String)
    /// The screen may have moved to somebody\u{2019}s laptop (day 13).
    case cable(String)

    static func current(_ m: RoomModel, seenQuestions: Set<String>, putAway: String? = nil) -> RoomBarCard? {
        let line = RoomNotice.current(m, onBar: true)
        func card(_ problem: RoomProblem) -> RoomBarCard {
            .problem(problem.text, button: problem.button.isEmpty || problem.unavailable != nil ? nil : problem.button,
                     second: problem.second)
        }
        // People may still hear or see you, or the recording is in trouble: before everything.
        if case .problem(let problem) = line, problem.isUrgent { return card(problem) }
        if case .callEnding(let ending) = line { return .callEnding(ending) }
        if let asked = RoomBarCard.question(m) { return asked }   // one at a time: `RoomAskingRules`
        switch line {
        case .laptop(let name): return .laptop(name)
        case .cable(let name): return .cable(name)
        case .helper(let note, let more): return .helper(note, more: more)
        case .problem(let problem) where !problem.button.isEmpty: return card(problem)
        case .callOnAgain: return .callOnAgain
        case .saved: if let saved = m.justSaved { return .saved(saved) }
        case .slideShow: return .slideShow   // MARK: Slide show (controls)
        default: break
        }
        // By who has been seen: answered ones leave the list, so a count would miss the next one.
        let new = m.questions.filter { !seenQuestions.contains($0.id) }.count
        if m.room.questionsOn && new > 0 { return .questions(new) }
        if case .news(let toast) = line { return .message(toast) }
        if case .problem(let problem) = line { return card(problem) }
        if let missing = m.recordingInfo?.sounds.first(where: { $0.missing && $0.text != putAway }) {
            return .problem(missing.text, button: "OK")
        }
        return m.audience?.hasNewScreen == true && m.countdown == nil ? .newScreen : nil
    }

    var isDoor: Bool {
        if case .door = self { return true }
        if case .doors = self { return true }
        return false
    }

    var questionWords: String {
        guard case .questions(let count) = self else { return "" }
        return RoomsWords.count(count, "new question")
    }
}

/// The bar over other apps, its drawing tools and the G's place beside it: slim (day 22). Its own measures; the
/// room's toolbar has its own (`RoomPillRules`).
enum RoomSlimBar {
    static let button: CGFloat = 36, padding: CGFloat = 6
    static let height = button + 2 * padding
    /// Record, Stop and Stop sharing.
    static let main: CGFloat = 34
    /// A small arrow's press area. It is drawn against the button it belongs to; the rest of it is the gap.
    static let arrow: CGFloat = 32
    static let spacing: CGFloat = 4
    /// Kept clear round the pill, above, below and at the edges of the screen.
    static let margin: CGFloat = 8
    /// Until the pill has been measured; never wider than it is, so a place kept at an edge is not pushed in.
    static let narrowest: CGFloat = 420

    /// What a pill this wide takes of the screen.
    static func footprint(_ width: CGFloat) -> CGSize { CGSize(width: width + 2 * margin, height: height + 2 * margin) }

    /// How far a card or menu, centred over the pill, moves sideways to stay on the screen. `leading` and `trailing`
    /// are how much of the bar's window hangs off each side.
    static func shift(card: CGFloat, window: CGFloat, leading: CGFloat, trailing: CGFloat) -> CGFloat {
        let side = (window - card) / 2
        let right = leading > 0 ? max(0, leading + margin - side) : 0
        let left = trailing > 0 ? max(0, trailing + margin - side) : 0
        return right - left
    }

    /// The same for a card that belongs to one button: centred over `spot`, that button\u{2019}s middle in a row
    /// `row` wide, as far as the screen lets it.
    static func shift(card: CGFloat, over spot: CGFloat, row: CGFloat, window: CGFloat, leading: CGFloat,
                      trailing: CGFloat) -> CGFloat {
        let window = window > 0 ? window : row
        let wanted = (window - row) / 2 + spot - card / 2
        let left = max(leading + margin, min(wanted, window - trailing - margin - card))
        return left - (window - card) / 2
    }
}

/// Where the bar sits: the middle of its bottom edge, remembered per display as a share of the screen.
enum RoomBarPlacement {
    static let margin: CGFloat = 24

    /// Places are kept as a share of `screen`; the bar may be anywhere in `reach`, over the Dock too.
    static func point(saved: CGPoint?, screen: CGRect, bar: CGSize, reach: CGRect? = nil) -> CGPoint {
        var p = CGPoint(x: screen.midX, y: screen.minY + margin)
        if let saved {
            p = CGPoint(x: screen.minX + saved.x * screen.width, y: screen.minY + saved.y * screen.height)
        }
        return clamped(p, screen: reach ?? screen, bar: bar)
    }

    /// All of the bar stays on the screen.
    static func clamped(_ point: CGPoint, screen: CGRect, bar: CGSize) -> CGPoint {
        CGPoint(x: min(max(point.x, screen.minX + bar.width / 2), screen.maxX - bar.width / 2),
                y: min(max(point.y, screen.minY), screen.maxY - bar.height))
    }

    /// The height of the card or menu above the bar that decides which way it opens.
    static let wanted: CGFloat = 480

    /// The bar's window for a pill whose bottom is `point.y + inset`: the cards and menus open upward, or downward
    /// when there is not room above and more below. The window never passes the top or bottom of the screen.
    static func window(point: CGPoint, screen: CGRect, size: CGSize, pill: CGFloat, inset: CGFloat)
        -> (frame: CGRect, down: Bool) {
        let bottom = point.y + inset, top = bottom + pill
        let above = screen.maxY - top, below = bottom - screen.minY
        let down = above < wanted && below > above
        let height = min(size.height, (down ? below : above) + pill + inset)
        let y = down ? top + inset - height : point.y
        return (CGRect(x: point.x - size.width / 2, y: y, width: size.width, height: height), down)
    }

    static func saved(_ point: CGPoint, screen: CGRect) -> CGPoint {
        CGPoint(x: (point.x - screen.minX) / max(screen.width, 1), y: (point.y - screen.minY) / max(screen.height, 1))
    }

    /// Never a display in use for the audience or people; while one is, the bar stays on the laptop.
    static func display(roomOn: UInt32, laptop: UInt32?, used: Set<UInt32>, present: [UInt32],
                        people: UInt32? = nil) -> UInt32 {
        let wanted = used.isEmpty ? [roomOn, laptop] : [laptop, roomOn]
        return (wanted.compactMap { $0 } + present).first { present.contains($0) && !used.contains($0) }
            // None free: on the people and chat screen, never on the audience's.
            ?? people ?? laptop ?? roomOn
    }

    /// Where the bar goes on this pass. It stays where it is, all of it on the screen, while that display is there
    /// and free; else the laptop, at the place kept for it. `at` is nil when the bar is first put up.
    static func settle(at: CGPoint?, screens: [RoomBarScreen], roomOn: UInt32, laptop: UInt32?, used: Set<UInt32>,
                       places: [UInt32: CGPoint], bar: CGSize,
                       people: UInt32? = nil) -> (display: UInt32, point: CGPoint)? {
        if let at {
            // The display its middle is on; partly off every one (a smaller resolution), the one showing most of it.
            let pill = CGRect(x: at.x - bar.width / 2, y: at.y, width: bar.width, height: bar.height)
            func shown(_ s: RoomBarScreen) -> CGFloat {
                let part = s.frame.intersection(pill)
                return part.isNull ? 0 : part.width * part.height
            }
            let most = screens.filter { shown($0) > 0 }.max { shown($0) < shown($1) }
            if let here = screens.first(where: { $0.frame.contains(CGPoint(x: pill.midX, y: pill.midY)) }) ?? most,
               !used.contains(here.id) {
                return (here.id, clamped(at, screen: here.reach, bar: bar))
            }
        }
        let id = display(roomOn: at == nil ? roomOn : laptop ?? roomOn, laptop: laptop, used: used,
                         present: screens.map(\.id), people: people)
        guard let screen = screens.first(where: { $0.id == id }) ?? screens.first else { return nil }
        return (screen.id, point(saved: places[screen.id], screen: screen.visible, bar: bar, reach: screen.reach))
    }
}

struct RoomBarScreen: Equatable {
    var id: UInt32
    var frame: CGRect
    /// Without the menu bar and the Dock.
    var visible: CGRect
    /// The height a camera housing takes at the top: nothing there can be seen.
    var notch: CGFloat = 0

    /// Everywhere on it that can be seen.
    var reach: CGRect { CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - notch) }
}

/// The shrink into the bar and the growing back each take a moment; what is asked meanwhile counts.
struct RoomBarFold: Equatable {
    enum State: Equatable { case room, folding, bar, unfolding }
    private(set) var state = State.room
    private var turn = 0

    var isFolded: Bool { state == .folding || state == .bar }

    /// A number to finish with when a fold starts; nil when the bar is folding or up already.
    mutating func fold() -> Int? {
        guard !isFolded else { return nil }
        state = .folding
        turn += 1
        return turn
    }

    /// The same for growing back; nil when the room is there or on its way.
    mutating func unfold() -> Int? {
        guard isFolded else { return nil }
        state = .unfolding
        turn += 1
        return turn
    }

    /// False when something newer was asked while it moved: nothing is to be shown for it.
    mutating func finish(_ finished: Int) -> Bool {
        guard finished == turn else { return false }
        state = state == .folding ? .bar : .room
        return true
    }
}

/// What is really shared, as against what was asked for.
struct RoomShareWatch: Equatable {
    /// How long a share may take to give a picture, or to come back after losing it.
    static let grace: TimeInterval = 8
    static let failedWords = "Your screen couldn\u{2019}t be shared. Try again."
    static let permissionWords = "Screen sharing stopped. Allow Screen Recording for \(AppIdentity.appName), then reopen it."
    static let unpluggedWords = "That screen was unplugged. Screen sharing stopped."
    /// How long the shared screen may be missing: less than the capture takes to move to another one.
    static let gone: TimeInterval = 1.5

    struct Facts: Equatable {
        var asked = false
        /// It is the whiteboard that is shared.
        var board = false
        /// A picture of the screen is coming in.
        var live = false
        /// The display is asleep or locked: no picture is expected.
        var asleep = false
        var permissionLost = false
        /// The whole screen being captured (nil for one window, which may move between screens), and those plugged in.
        var display: String?
        var connected: [String] = []
    }

    enum Verdict: Equatable { case off, starting, live, ended(String) }

    private var wasLive = false
    private var since: TimeInterval?
    /// The screen the share began on: another is never shown in its place.
    private var screen: String?
    private var missingSince: TimeInterval?

    mutating func follow(_ facts: Facts, at now: TimeInterval) -> Verdict {
        guard facts.asked else {
            self = RoomShareWatch()
            return .off
        }
        if facts.permissionLost { return .ended(Self.permissionWords) }
        if facts.live {
            wasLive = true
            if screen == nil, let shown = facts.display, facts.connected.contains(shown) { screen = shown }
        }
        // Narrowed to one window: there is no screen to lose any more.
        if facts.display == nil { screen = nil }
        if let screen, !facts.asleep, !facts.connected.contains(screen) {
            let start = missingSince ?? now
            missingSince = start
            if now - start >= Self.gone { return .ended(Self.unpluggedWords) }
        } else {
            missingSince = nil
        }
        if facts.live || facts.asleep {
            since = nil
        } else {
            let start = since ?? now
            since = start
            if now - start >= Self.grace { return .ended(wasLive ? RoomSharing.lostWords : Self.failedWords) }
        }
        return wasLive ? .live : .starting
    }

    static func refusedWords(recording: Bool, laptop: Bool = false) -> String {
        "Participants can\u{2019}t see \(laptop ? "the laptop\u{2019}s" : "your") screen."
            + (recording ? " It is still in your recording." : "")
    }

    /// Only the call refused it: the screen stays on the stage and in the recording, and the room says so.
    static func sayRefused(_ m: inout RoomModel, laptop: Bool = false) {
        guard m.problem?.button.isEmpty != false else { return }
        m.problem = RoomProblem(kind: .shareRefused, text: refusedWords(recording: m.isRecording, laptop: laptop),
                                button: "Stop sharing")
    }
}

/// The bar's whole decision while something is shared, from plain facts, so every way in and out can be walked.
struct RoomShareFlow: Equatable {
    var sharing = RoomSharing()
    private var watch = RoomShareWatch()

    /// What the call will not send to guests.
    enum Refused: Equatable { case yourScreen, laptop }

    /// `words` when the share ended by itself; `stop` when it is still asked for.
    mutating func follow(_ m: inout RoomModel, _ facts: RoomShareWatch.Facts, refused: Refused?, needsRoom: Bool,
                         at now: TimeInterval) -> (words: String?, stop: Bool) {
        let verdict = watch.follow(facts, at: now)
        if facts.board { sharing.toBoard() }
        let lost = !facts.board && sharing.follow(sharing: verdict == .live, roomOpen: true)
        if needsRoom { sharing.openRoom() }
        if sharing.stand == .beside { m.hides.remove(.fold) }
        if case .ended(let why) = verdict { return (why, true) }
        // The engine has already dropped the call's share, and only that.
        switch refused {
        case .yourScreen where verdict != .off: RoomShareWatch.sayRefused(&m)
        case .laptop: RoomShareWatch.sayRefused(&m, laptop: true)
        default: break
        }
        return (lost ? RoomSharing.lostWords : nil, false)
    }
}

/// The room's own window never stays hidden behind the audience or people picture.
enum RoomWindowKeep: Equatable {
    /// Leave it, at its usual level.
    case asItIs
    /// Being dragged: nothing yet.
    case waits
    case move(CGRect)
    /// No screen is free: it stays in front of the people and chat picture.
    case inFront

    static func decide(window: CGRect, screens: [RoomBarScreen], used: Set<UInt32>, laptop: UInt32?,
                       dragging: Bool, people: UInt32? = nil) -> RoomWindowKeep {
        func shown(_ s: RoomBarScreen) -> CGFloat {
            let part = s.frame.intersection(window)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let on = screens.filter({ shown($0) > 0 }).max(by: { shown($0) < shown($1) }),
              used.contains(on.id) else { return .asItIs }
        if dragging { return .waits }
        let free = screens.filter { !used.contains($0.id) }
        guard let to = free.first(where: { $0.id == laptop }) ?? free.first
            ?? screens.first(where: { $0.id == people && $0.id != on.id }) else { return .inFront }
        let size = CGSize(width: min(window.width, to.visible.width), height: min(window.height, to.visible.height))
        return .move(CGRect(x: to.visible.midX - size.width / 2, y: to.visible.midY - size.height / 2,
                            width: size.width, height: size.height))
    }
}

/// When a room keeps the Mac and its screens awake without a recording (a recording holds its own): somebody is
/// there, or something is being shown to somebody. A room only left open lets the Mac sleep.
enum RoomAwake {
    static func wanted(open: Bool, someoneHere: Bool, sharing: Bool, pictureOnAScreen: Bool) -> Bool {
        open && (someoneHere || sharing || pictureOnAScreen)
    }
}

/// The bar is looked at every half second and drawn again only when what it shows has changed. `count` is how often.
struct RoomBarRedraw {
    private struct Shown: Equatable {
        var model: RoomModel
        var opensDown: Bool
        var height: CGFloat
        var small: Bool
        var overhang: CGFloat
    }
    private var last: Shown?
    private(set) var count = 0

    mutating func needed(_ model: RoomModel, opensDown: Bool, height: CGFloat, small: Bool = false,
                         overhang: CGFloat = 0) -> Bool {
        let shown = Shown(model: model, opensDown: opensDown, height: height, small: small, overhang: overhang)
        guard shown != last else { return false }
        last = shown
        count += 1
        return true
    }

    /// The bar went: the next one is drawn whatever it shows.
    mutating func forget() { last = nil }
}

extension RoomAudience {
    /// A screen still waiting is asked about on the bar itself; anything else is in the audience screen's window.
    var asksOnTheBar: Bool { !isOn && (ask != nil || hasNewScreen && !isMirrored) }
}
