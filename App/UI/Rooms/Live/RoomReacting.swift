//
//  RoomReacting.swift
//  Greenroom Rooms
//
//  Day 28: the one owner of what is up (`RoomReactions`): the call’s emoji and hands, and the questions page’s
//  taps. Published at most four times a second, with one timer, only while something is up.
//

import Combine
import Foundation

/// One emoji as it came in. `person` nil: the questions page.
struct RoomReactionArrival {
    var emoji: String
    var count: Int
    var person: String?
    var at: TimeInterval
}

@MainActor final class RoomReacting: ObservableObject {
    @Published private(set) var reactions = RoomReactions()
    /// Every one, unthrottled.
    let arrivals = PassthroughSubject<RoomReactionArrival, Never>()
    /// The room draws again, and the web is told.
    var changed: () -> Void = {}

    static let between: TimeInterval = 0.25

    private weak var coordinator: CoordinatorController?
    private var truth = RoomReactions()
    /// Which the screens draw now: a line of "Coming in" says whether it was one of them.
    private var filter = RoomShownReactions.standard
    private var feed = RoomReactionFeed()
    private var names: [String: String] = [:]
    private var own = RoomOwnReactions()
    /// The take `takeCount` is of.
    private var take: (began: Double, count: Int)?
    private var said = false
    private var dirty = false
    private var news = RoomHandNews()
    private var timer: Timer?
    /// Writes every one of them beside the take.
    private var keeper: RoomReactionKeeper?
    private var publishedAt: TimeInterval = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(_ coordinator: CoordinatorController) {
        self.coordinator = coordinator
        coordinator.zoomChatClient.roomEvents.onRoomReaction = { [weak self] userID, glyph in
            self?.call(userID, glyph)
        }
        CoHostService.shared.roomTaps = { [weak self] in self?.taps($0) }
        keeper = RoomReactionKeeper(coordinator, arrivals: arrivals.eraseToAnyPublisher())
    }

    /// Who has a tile on each screen of this Mac now: everyone else\u{2019}s emoji is on their row.
    private var tiles: [String: Set<String>] = [:]
    private var inSight: Set<String> { tiles.values.reduce(into: []) { $0.formUnion($1) } }

    func sees(_ surface: String, _ ids: Set<String>) {
        let before = inSight
        tiles[surface] = ids.isEmpty ? nil : ids
        // A turn later: a screen may say this while it is being drawn.
        if inSight != before { DispatchQueue.main.async { [weak self] in self?.changed() } }
    }

    private func call(_ userID: UInt32, _ glyph: String) {
        guard let coordinator, coordinator.roomIsThere else { return }
        let mine = coordinator.zoomChatClient.meetingRoster().contains { $0.id == userID && $0.isMyself }
        // Your own back from the call is the one already up.
        if mine, own.isEcho(glyph, at: now) { return }
        came(glyph, from: mine ? "you" : "zoom:\(userID)")
    }

    private func came(_ glyph: String, from person: String) {
        let at = now
        truth.person(person, glyph, at: at)
        note(glyph, count: 1, person: person)
        arrivals.send(RoomReactionArrival(emoji: glyph, count: 1, person: person, at: at))
        soon()
    }

    private func note(_ emoji: String, count: Int, person: String?) {
        feed.add(emoji, count: count, person: person, at: Date(), shown: filter.shows(emoji))
        dirty = true
        guard let coordinator, coordinator.isRecording, !coordinator.isRecordingPaused,
              let began = coordinator.recorder?.takeBegan else { return }
        if take?.began != began { take = (began, 0) }
        take?.count += count
    }

    func wire(_ a: inout RoomActions, _ saying: RoomSaying) {
        a.sendReaction = { [weak self, weak saying] emoji in
            guard let line = self?.send(emoji) else { return }
            saying?.offer(line, button: "OK", run: {})
        }
    }

    /// The host\u{2019}s own, to the call and then as anybody\u{2019}s. Returns a line to say, once, when the call refuses.
    func send(_ emoji: String) -> String? {
        guard let coordinator, coordinator.roomIsThere, own.take(at: now) else { return nil }
        var refused = false
        if coordinator.roomIsCall, coordinator.roomIsLive,
           let index = RoomOwnReactions.card.firstIndex(where: { RoomShownReactions.key($0) == RoomShownReactions.key(emoji) }) {
            let kinds: [ZoomMeetingSDKClient.Reaction] = [.clap, .thumbsUp, .heart, .joy, .openMouth, .tada]
            own.wait(for: emoji, at: now)
            if !coordinator.zoomChatClient.send(kinds[index]) {
                _ = own.isEcho(emoji, at: now)
                refused = true
            }
        }
        came(emoji, from: "you")
        guard refused, !said else { return nil }
        said = true
        return "The call didn\u{2019}t take your reaction. It still shows here."
    }

    private func taps(_ taps: [String: Int]) {
        guard coordinator?.roomIsThere == true else { return }
        let at = now
        truth.taps(taps, at: at)
        for (emoji, count) in taps where count > 0 {
            note(emoji, count: count, person: nil)
            arrivals.send(RoomReactionArrival(emoji: emoji, count: count, person: nil, at: at))
        }
        soon()
    }

    /// What is up, on the people and the room as drawn. Gives back the line to say for hands that just went up.
    func write(into m: inout RoomModel, hands up: [String], inCall: Bool, canLower: Bool, listIsOpen: Bool) -> String? {
        filter = m.room.setup?.shownReactions ?? .standard
        m.shownReactions = filter
        for person in m.people { names[person.id] = person.isYou ? "You" : person.name }
        m.reactionsCame = feed.came
        m.reactionsIn = feed.rows { names[$0] ?? ($0 == "you" ? "You" : "Someone") }
        if coordinator?.isRecording == true {
            m.recordingReactionCount = take.flatMap { $0.began == coordinator?.recorder?.takeBegan ? $0.count : nil } ?? 0
        }
        if !m.offersReact { m.reactCardOpen = false }
        let new = truth.raised(up)
        let named = news.step(new: new, up: truth.hands, inCall: inCall, listIsOpen: listIsOpen, now: now)
        if reactions.hands != truth.hands { reactions = truth }
        m.react(reactions, canLower: canLower)
        keeper?.hands(truth.hands, people: m.people)
        m.inSight = inSight
        return named.flatMap { ids in
            RoomHandWords.said(ids.compactMap { id in m.people.first { $0.id == id }?.name })
        }
    }

    /// The room has closed.
    func end() {
        keeper?.end()
        timer?.invalidate()
        timer = nil
        truth = RoomReactions()
        news = RoomHandNews()
        (feed, names, own, take, said, filter) = (RoomReactionFeed(), [:], RoomOwnReactions(), nil, false, .standard)
        if reactions != truth { reactions = truth }
        tiles = [:]
    }

    /// Now, unless it was just done: then once more after the rest of the quarter second.
    private func soon() {
        if now - publishedAt >= Self.between { flush() } else { wait(publishedAt + Self.between) }
    }

    private func flush() {
        let at = now
        truth.prune(at: at)
        if reactions != truth || dirty {
            dirty = false
            reactions = truth
            publishedAt = at
            changed()
        }
        timer?.invalidate()
        timer = nil
        if let next = truth.next(after: at) { wait(next) }
    }

    private func wait(_ until: TimeInterval) {
        if let timer, timer.isValid, timer.fireDate.timeIntervalSinceNow <= until - now + 0.01 { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(until - now, 0.01), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.flush()
            }
        }
    }
}
