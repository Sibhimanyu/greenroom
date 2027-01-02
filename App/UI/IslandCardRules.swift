//
//  IslandCardRules.swift
//  Greenroom
//
//  What a room hands the island to say: one card at a time, its buttons as plain values, and which display the
//  island goes on. Foundation only, so the queue (NotchStatusRules) and the tests read it alone.
//

import Foundation

/// What pressing a button on a room\u{2019}s card does; `LiveRoomIsland` runs it.
enum IslandCardPress: Equatable {
    case fixProblem, dismissProblem
    case letIn(String), notNow(String), letAll([String]), seeDoor, letHelper(String, role: String)
    case tellCallEnding, copyLink, closeCallEnding, closeCallOnAgain
    case showLaptop, laptopNotNow, cableYes, cableNotNow, helperOK(String)
    case showSlideShow, keepWindow, showQuestions, showPeople
    case toast, toastSecond
    case watchSaved, showInFinder(String), dismissSaved
    /// The card\u{2019}s x; `RoomIslandDesk.close` says what it runs.
    case close
    /// The plugged-in display\u{2019}s question (by the display\u{2019}s id; `role` is `RoomScreenRole.word`).
    case displayShow(String, role: String), displayPick(String), displayNotNow(String), displayLater(String)
    case closeMirrored, seeDisplays
    /// An answer to "Share your screen?".
    case share(RoomShareChoice)
}

enum IslandTone: Equatable {
    /// News; something that wants you (honey); the recording (red); something wrong (honey).
    case plain, attention, record, problem
}

/// The small picture beside a card\u{2019}s words: what is being recorded, or what would be shared.
enum IslandStill: Equatable {
    case recorded
    case share(RoomShareCard.Subject)
}

/// What the round x on a card does.
enum IslandClose: Equatable {
    /// The card is put away, nothing else.
    case putAway
    /// The card\u{2019}s own press for it.
    case run(IslandCardPress)
}

struct IslandCard: Equatable {
    struct Button: Equatable {
        var label: String
        var press: IslandCardPress
        /// Red: it removes or stops something.
        var destructive = false
        /// In a grid or a stacked card, the one drawn white: the screen it has now, the main answer.
        var chosen = false
        /// A spinner and no press; `spoken` is what VoiceOver says of it.
        var busy = false
        var spoken: String? = nil
    }

    /// The same for as long as it says the same thing.
    var key: String
    var title: String
    var detail: String? = nil
    var symbol: String
    /// A display's number: its mark stands where the symbol would.
    var number: Int? = nil
    var tone = IslandTone.plain
    /// The first is the main one.
    var buttons: [Button] = []
    var still: IslandStill? = nil
    /// A line under the detail, and one under that which says something has not happened yet.
    var note: String? = nil
    var owed: String? = nil
    var waiting = false
    /// A bigger picture beside all the words, every answer under them, none main unless `chosen`.
    var stacked = false
    /// Before everything, the count down too.
    var urgent = false
    /// Choices of one kind: they wrap under the words, and none is the main one unless `chosen`.
    var grid = false
    /// How long it is shown before it goes; nil: until it is answered or over.
    var seconds: TimeInterval? = nil
    /// A suggestion, news or a warning: it has an x (`RoomIslandRules.closable`).
    var close: IslandClose? = nil
    /// Run when its time is up (an "OK" line put away).
    var after: IslandCardPress? = nil

    /// Longer than two lines at the island\u{2019}s width: it opens on a press.
    var isLong: Bool { IslandText.isLong(title) || IslandText.isLong(detail ?? "") }
}

enum IslandText {
    /// About two lines of the island\u{2019}s words.
    static let twoLines = 84
    static func isLong(_ words: String) -> Bool { words.count > twoLines }
}

/// The count down shows what will be recorded, when that is not what the room shows: the layout\u{2019}s name.
struct IslandCountdownLook: Equatable {
    var layout: String
    static let words = "This will be recorded"
}

/// A card that has just changed its buttons takes no press: one meant for what stood there before does nothing.
struct IslandSteadyButtons {
    static let settle: TimeInterval = 0.4
    private var presses: [IslandCardPress] = []
    private var closes: String?
    private var since: TimeInterval = -.infinity

    mutating func see(_ card: IslandCard?, at now: TimeInterval) {
        let shown = card?.buttons.map(\.press) ?? []
        // The x is a press too: another card\u{2019}s is not this one\u{2019}s.
        let closing = card?.close == nil ? nil : card?.key
        if shown != presses || closing != closes { (presses, closes, since) = (shown, closing, now) }
    }

    func takes(at now: TimeInterval) -> Bool { now - since >= Self.settle }
}

/// Which display the island is on: where the bar is, else the room\u{2019}s window, else the main one. Never one that
/// shows the audience screen; with no other, the main one.
enum IslandPlace {
    static func display(bar: UInt32?, room: UInt32?, main: UInt32, audience: Set<UInt32>, present: [UInt32]) -> UInt32 {
        ([bar, room, main].compactMap { $0 } + present).first { present.contains($0) && !audience.contains($0) } ?? main
    }
}
