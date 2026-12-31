//
//  RoomLiveThinking.swift
//  Greenroom Rooms
//
//  The live page asking the assistant: at a short pause, while they may still be speaking, with every word it has not
//  answered and the room as it was before them. Its steps go into the draft one at a time. Newer words ask again and
//  the older answer is dropped, so two never fight. If nothing has come in a while, the word lists place the parts.
//

import Foundation

@MainActor final class RoomLiveThinking {
    /// What has been said and not yet answered in full.
    private struct Run {
        var from: Int
        var to: Int
        /// The room before the first of the words.
        var room: RoomAssistantRoom
        var settled: [String] = []
        var hearing = ""
        var asked: String? = nil
        var answering = false

        var words: String { (settled + [hearing]).filter { !$0.isEmpty }.joined(separator: " ") }
    }

    /// Everything said since the last thing done by hand, for the check once they stop.
    private struct Whole {
        var from: Int
        var to: Int
        var room: RoomAssistantRoom
        var sayings: [String] = []
        /// The first saying the page\u{2019}s own words settled alone: it stands over the check.
        var moved: Int? = nil
    }

    let assistant: RoomAssistant?
    /// How long they have stopped before the whole description is checked.
    private let stopped: Duration
    private var whole: Whole?
    private var checking: Task<Void, Never>?
    private var round = 0
    /// Parts moved by the words themselves while an answer was on its way: it may not touch them.
    private var locked: Set<RoomLiveSpot> = []
    private let pause: Duration
    /// Without a first step by then, the word lists place the parts.
    private let patience: Duration
    private var run: Run?
    private var resting: Task<Void, Never>?
    private var overdue: Task<Void, Never>?
    private var gaveUp = false
    private var ticket = 0
    /// Since when they have been talking with nothing asked.
    private var unasked: ContinuousClock.Instant?

    /// Changes the draft and draws it again.
    var change: ((inout RoomSpokenDraft) -> Void) -> Void = { _ in }
    /// The assistant\u{2019}s own "I didn\u{2019}t get", or that it did not answer; nil clears it.
    var line: (String?) -> Void = { _ in }

    init(assistant: RoomAssistant?, pause: Duration, patience: Duration, stopped: Duration) {
        self.stopped = stopped
        self.assistant = assistant
        self.pause = pause
        self.patience = patience
    }

    var working: Bool { assistant?.status.working == true }

    /// The first saying whose parts are the assistant\u{2019}s to place.
    func holding(upcoming: Int) -> Int? {
        working && !gaveUp ? run?.from ?? upcoming : nil
    }

    /// Still being heard. `number` is what it will be once said.
    func hearing(_ words: String, number: Int, room: () -> RoomAssistantRoom) {
        guard working, !words.isEmpty else { return }
        // Still talking.
        checking?.cancel()
        round += 1
        begin(number, room)
        run?.hearing = words
        run?.to = number
        // Words come about once a second while somebody talks, each a new asking if each were taken for a stop. So
        // only a longer quiet asks, or a long stretch with nothing asked; a finished sentence asks at once (`said`).
        let long = unasked.map { ContinuousClock.now - $0 > pause * 16 } ?? false
        if unasked == nil { unasked = .now }
        wait(long && run?.answering == false ? pause : pause * 5)
    }

    /// Settled words, saying number `number`.
    func said(_ words: String, number: Int, room: () -> RoomAssistantRoom) {
        guard working, !words.isEmpty else { return }
        if whole == nil { whole = Whole(from: number, to: number, room: run?.room ?? room()) }
        whole?.sayings.append(words)
        whole?.to = number
        checkOnceStopped()
        begin(number, room)
        // A part spoken of again may be moved again.
        let named = RoomNudgeWords.parts(" " + RoomNudgeWords.words(words).joined(separator: " ") + " ")
        locked = locked.filter { !named.contains($0.role) }
        run?.settled.append(words)
        run?.hearing = ""
        run?.to = number
        // Already asked with these words as they were being heard, and answered.
        if let now = run, !now.answering, Self.same(now.words, now.asked) {
            resting?.cancel()
            run = nil
            return
        }
        wait()
    }

    /// With nothing older still being answered, nothing needs keeping from an answer.
    private func begin(_ number: Int, _ room: () -> RoomAssistantRoom) {
        guard run == nil else { return }
        locked = []
        run = Run(from: number, to: number, room: room())
    }

    /// The page\u{2019}s own words did all that saying `number` asked.
    func settledByWords(_ spots: Set<RoomLiveSpot>, number: Int) {
        locked.formUnion(spots)
        if whole != nil { whole?.to = number; if whole?.moved == nil { whole?.moved = number } }
        run?.hearing = ""
        if run?.settled.isEmpty == true && run?.answering == false { run = nil }
    }

    /// They did part of it: the answer may do the rest.
    func keep(_ spots: Set<RoomLiveSpot>, number: Int) {
        guard !spots.isEmpty else { return }
        locked.formUnion(spots)
        if whole != nil && whole?.moved == nil { whole?.moved = number }
    }

    private func checkOnceStopped() {
        checking?.cancel()
        round += 1
        checking = Task { [weak self, stopped] in
            try? await Task.sleep(for: stopped)
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func check() {
        guard let assistant, assistant.status.second != nil, let now = whole, !now.sayings.isEmpty else { return }
        let mine = round, words = now.sayings.joined(separator: " ")
        Task { [weak self] in
            var steps: [RoomBuildStep] = []
            let outcome = await assistant.check(words, room: now.room) { steps.append($0) }
            // Newer words, or a hand, came meanwhile.
            guard let self, mine == self.round, case .done = outcome, !steps.isEmpty else { return }
            // Its word is the later one: what the first voice still has to say is not waited for.
            self.ticket += 1
            self.run = nil
            self.overdue?.cancel()
            self.gaveUp = false
            self.change { $0.checked(steps, from: now.from, to: now.to, words: words, moved: now.moved) }
        }
    }

    /// The words being heard came to nothing.
    func heardNothing() {
        run?.hearing = ""
        if run?.settled.isEmpty == true && run?.answering == false { drop() }
    }

    /// A change by hand, or taking back: what is on its way no longer counts.
    func drop() {
        resting?.cancel()
        overdue?.cancel()
        checking?.cancel()
        round += 1
        whole = nil
        locked = []
        ticket += 1
        let was = run
        run = nil
        gaveUp = false
        assistant?.cancel()
        // What had come of it stays as it is.
        if let was { change { $0.finished(from: was.from) } }
    }

    private static func same(_ a: String, _ b: String?) -> Bool {
        func plain(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
        return b.map { plain(a) == plain($0) } ?? false
    }

    private func wait(_ quiet: Duration? = nil) {
        resting?.cancel()
        resting = Task { [weak self, quiet = quiet ?? pause] in
            try? await Task.sleep(for: quiet)
            guard !Task.isCancelled else { return }
            self?.ask()
        }
    }

    private func ask() {
        guard let assistant, working, let now = run, !Self.same(now.words, now.asked) else { return }
        let words = now.words
        unasked = nil
        run?.asked = words
        run?.answering = true
        ticket += 1
        let mine = ticket
        change { $0.asking(from: now.from, to: now.to, words: words) }
        overdue?.cancel()
        overdue = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, self.ticket == mine else { return }
            self.gaveUp = true
            self.change { _ in }
        }
        Task { [weak self] in
            let outcome = await assistant.ask(words, room: now.room) { [weak self] step in
                guard let self, self.ticket == mine, let run = self.run,
                      !(step.spot.map(self.locked.contains) ?? false) else { return }
                self.overdue?.cancel()
                self.gaveUp = false
                self.line(nil)
                self.change { $0.take(step, from: run.from, to: run.to, words: words) }
            }
            self?.answered(outcome, mine)
        }
    }

    private func answered(_ outcome: RoomAssistantOutcome, _ mine: Int) {
        guard mine == ticket, let now = run, outcome != .superseded else { return }
        overdue?.cancel()
        run?.answering = false
        switch outcome {
        case .superseded: return
        case .done(let said):
            line(said)
            // Words that came meanwhile ask again, against the same room.
            if now.hearing.isEmpty && Self.same(now.words, now.asked) { run = nil }
        case .trouble(_, let said):
            line(said)
            run = nil
        }
        gaveUp = false
        change { $0.finished(from: now.from) }
    }
}
