//
//  RoomIslandDesk.swift
//  Greenroom Rooms
//
//  Which of the island\u{2019}s cards (`RoomIslandRules`) is up, for how long, and which were closed. Pure; time comes in.
//  Tests `Tests/RoomIslandRulesTests.swift`, `RoomAskingRulesTests.swift`.
//

import Foundation

/// Which card is up, and whose turn it is in the whole room (`RoomAskingQueue`): the island shows the one question
/// whose turn it is, "Share your screen?" among them. News waits while anything is asked, and is then told if it is
/// still true and not old. "Text may look blurry" comes after everything.
struct RoomIslandDesk {
    static let stale: TimeInterval = 20
    /// How much longer news stays while VoiceOver reads it.
    static let voiceOver: Double = 3
    /// How long after the last question before the blurry line.
    static let quiet: TimeInterval = 1
    static let blurryCard = "blurry"
    /// Said with the count down, question or not.
    static let recordingCard = "event|" + RoomIslandSaid.recording

    private var last: RoomModel?
    private var standing: [IslandCard] = []
    private var queue = RoomAskingQueue()
    /// Whose turn it is; the store puts it on the model.
    private(set) var turn = RoomTurn.nothing
    private var waits: [IslandCard] = []
    /// Something is asked, up or about to be.
    private var asked = false
    private var quietSince: TimeInterval?
    /// A dialog or a sheet is open in the room\u{2019}s window.
    private var dialog = false
    private var saidBlurry = false
    private var passing: IslandCard?
    private var passingSince: TimeInterval = 0
    private var shownFor: TimeInterval = 0
    private var line: [(card: IslandCard, since: TimeInterval)] = []
    /// News the model still holds that has been said.
    private var heard: Set<String> = []
    /// Closed and still so: each key with the messages said by then. Forgotten once the room no longer holds the card.
    private var putAway: [String: Int] = [:]
    /// Warnings closed with the x, or gone by themselves, and still held: by `mark`.
    private var closed: Set<String> = []
    /// Who was at the door when the card for several was closed.
    private var doorAway: Set<String> = []
    /// How long each standing suggestion has been shown.
    private var stayed: [String: TimeInterval] = [:]
    private var clock: TimeInterval?
    private var countedAt: TimeInterval = -.infinity

    var card: IslandCard? {
        if let passing, passing.key == Self.recordingCard, waits.first?.urgent != true { return passing }
        return waits.first ?? passing
    }

    /// The toolbar\u{2019}s mark: the closed warnings the room still holds, less any whose card is up or coming.
    var closedWarning: RoomClosedWarning? {
        guard let m = last, !closed.isEmpty else { return nil }
        let coming = Set((standing + [passing].compactMap { $0 } + line.map(\.card)).map { Self.mark($0.key) })
        let still = RoomIslandRules.warnings(m).filter {
            let mark = Self.mark($0.key)
            return closed.contains(mark) && !coming.contains(mark)
        }
        return still.first.map { RoomClosedWarning(words: $0.title, count: still.count) }
    }

    /// The mark, pressed: nothing closed is put away any more, so it is asked again in the usual order. Returns the
    /// kinds of line the room itself may have put away, for it to bring back.
    mutating func showAgain() -> Set<RoomProblem.Kind> {
        guard let m = last else { return [] }
        let again = closed
        closed = []
        putAway = putAway.filter { !again.contains(Self.mark($0.key)) }
        heard = heard.filter { !again.contains(Self.mark($0)) }
        return Set(([m.problem].compactMap { $0 } + m.otherWarnings)
            .filter { again.contains(Self.mark("problem|\($0.text)")) }.map(\.kind))
    }

    /// A warning\u{2019}s key with its numbers out: "12 more minutes" turning to 11 is the same warning.
    private static func mark(_ key: String) -> String {
        guard key.hasPrefix("problem|") else { return key }
        return key.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
    }

    private mutating func shut(_ card: IslandCard) {
        if card.key.hasPrefix("problem|") || card.key.hasPrefix("sound|") { closed.insert(Self.mark(card.key)) }
    }

    /// The room went: nothing of it is said in the next.
    mutating func clear() { self = RoomIslandDesk() }

    /// A new look at the room.
    mutating func take(_ m: RoomModel, at now: TimeInterval) {
        if m.countdown != nil { countedAt = now }
        let all = RoomIslandRules.standing(m)
        let there = Set(all.map(\.key))
        // A message said again is said again, in the same words too.
        putAway = putAway.filter { there.contains($0.key) && (!$0.key.hasPrefix("toast|") || $0.value == m.toastsSaid) }
        stayed = stayed.filter { there.contains($0.key) }
        closed.formIntersection(RoomIslandRules.warnings(m).map { Self.mark($0.key) })
        doorAway.formIntersection(m.knocks.map(\.id))
        standing = all.filter { !isAway($0) }
        let held = RoomIslandRules.news(m)
        let keys = Set(held.map(\.key))
        heard.formIntersection(keys)
        // What the model no longer holds is not said late.
        let ours = { (card: IslandCard) in !card.key.hasPrefix("event|") && card.key != Self.blurryCard }
        if let showing = passing, ours(showing), !keys.contains(showing.key) { passing = nil }
        line.removeAll { ours($0.card) && !keys.contains($0.card.key) }
        if m.room.setup?.onePicture != true { saidBlurry = false }
        if passing?.key == Self.blurryCard && !m.pictureBlurry { passing = nil }
        var fresh: [IslandCard] = []
        if let last, last.room.id == m.room.id {
            fresh = RoomIslandRules.events(from: last, to: m, counted: now - countedAt < 15)
        } else if let saved = held.first(where: { $0.key.hasPrefix("saved|") }) {
            heard.insert(saved.key)   // saved before this look at the room: not news
        }
        for card in held where !heard.contains(card.key) {
            heard.insert(card.key)
            fresh.append(card)
        }
        line += fresh.map { ($0, now) }
        last = m
        settle(at: now)
    }

    /// Whose turn it is now, and what that leaves of the news.
    private mutating func settle(at now: TimeInterval) {
        guard let m = last else { return }
        turn = queue.take(standing.map { RoomQuestionWaiting(key: $0.key, urgent: $0.urgent) },
                          countingDown: m.countdown != nil, roomUp: m.phase != .opening,
                          displaysRead: m.audience?.displaysRead == true, at: now)
        if case .island(let key) = turn { waits = standing.filter { $0.key == key } } else { waits = [] }
        // On the count down the share is not asked, and holds nothing back.
        asked = standing.contains { m.countdown == nil || !RoomQuestionWaiting(key: $0.key).isShare }
        let busy = asked || dialog || m.sheet != nil || m.confirm != nil || m.windowChooser != nil
        quietSince = busy || m.phase == .opening || !queue.opened ? nil : quietSince ?? now
        if let up = passing {
            if up.key == Self.blurryCard {
                if busy { passing = nil }   // said again, after
            } else if asked && up.key != Self.recordingCard {
                line.insert((up, passingSince), at: 0)
                passing = nil
            }
        }
        next(at: now)
    }

    /// Time goes by. `showing`: the island has the desk\u{2019}s card up (not a count down); `held`: the pointer is on
    /// it; `dialog`: one is open in the room. Returns what to run when a piece of news ends.
    mutating func tick(at now: TimeInterval, showing: Bool, held: Bool, voiceOver: Bool = false,
                       dialog: Bool = false) -> IslandCardPress? {
        defer { clock = now }
        self.dialog = dialog
        // News that waited too long is not said; a warning among it is marked instead.
        for old in line where now - old.since > Self.stale { shut(old.card) }
        line.removeAll { now - $0.since > Self.stale }
        settle(at: now)
        let went = showing && !held ? max(0, now - (clock ?? now)) : 0
        let slower = voiceOver ? Self.voiceOver : 1
        if let up = waits.first, card?.key == up.key, let seconds = up.seconds {
            stayed[up.key, default: 0] += went
            guard stayed[up.key, default: 0] >= seconds * slower else { return nil }
            away(up, at: now)
            return up.after
        }
        guard let up = passing, card?.key == up.key else { return nil }
        shownFor += went
        guard shownFor >= (up.seconds ?? 3) * slower else { return nil }
        passing = nil
        shut(up)
        if up.key == Self.blurryCard { saidBlurry = true }
        next(at: now)
        return up.after
    }

    /// A button was pressed on the card with this key.
    mutating func answered(_ key: String) {
        if passing?.key == key {
            passing = nil
            if key == Self.blurryCard { saidBlurry = true }
        }
    }

    /// The x of the card with this key. News goes and the next comes; anything else is put away until it happens
    /// again. Returns the card\u{2019}s own press for it, to run.
    mutating func close(_ key: String, at now: TimeInterval) -> IslandCardPress? {
        guard let up = card, up.key == key, let close = up.close else { return nil }
        if passing?.key == key {
            shut(up)
            answered(key)
            next(at: now)
        } else {
            away(up, at: now)
        }
        if case .run(let press) = close { return press }
        return nil
    }

    private mutating func away(_ card: IslandCard, at now: TimeInterval) {
        shut(card)
        putAway[card.key] = last?.toastsSaid ?? 0
        if card.key.hasPrefix("door|") { doorAway = Self.atDoor(card.key) }
        stayed[card.key] = nil
        standing.removeAll { $0.key == card.key }
        settle(at: now)
    }

    /// The card for several stays closed while nobody new is among them.
    private func isAway(_ card: IslandCard) -> Bool {
        if putAway[card.key] != nil { return true }
        return card.close != nil && card.key.hasPrefix("door|") && Self.atDoor(card.key).isSubset(of: doorAway)
    }

    private static func atDoor(_ key: String) -> Set<String> {
        Set(key.dropFirst("door|".count).split(separator: ",").map(String.init))
    }

    private mutating func next(at now: TimeInterval) {
        guard passing == nil else { return }
        if let at = line.firstIndex(where: { !asked || ($0.card.key == Self.recordingCard && waits.first?.urgent != true) }) {
            (passing, passingSince) = line.remove(at: at)
        } else if line.isEmpty, !saidBlurry, last?.pictureBlurry == true, let quietSince,
                  now - quietSince >= Self.quiet {
            passing = RoomIslandRules.closable(IslandCard(key: Self.blurryCard, title: RoomPictureLayout.blurry,
                                                          symbol: "info.circle.fill", seconds: 4))
            passingSince = now
        } else {
            return
        }
        shownFor = 0
        clock = now
    }
}
