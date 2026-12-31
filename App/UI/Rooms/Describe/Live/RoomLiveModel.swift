//
//  RoomLiveModel.swift
//  Greenroom Rooms
//
//  The live page\u{2019}s state: what was said, pressed and typed (`RoomSpokenDraft`), the microphone, a model\u{2019}s lines, and
//  where everything on the page is at this moment (`RoomLiveScene`). No views. Nothing is made or saved here.
//

import Combine
import CoreGraphics
import Foundation

/// What changes many times a second while something moves. Apart from the model, so that only the stage is drawn again.
@MainActor final class RoomLiveMotion: ObservableObject {
    @Published fileprivate(set) var scene = RoomLiveScene()
    /// The screens as the stage has them: what is still being said may be ahead of it.
    fileprivate(set) var shown: [RoomLiveScreen: [RoomLayoutPart]] = [:]
}

@MainActor final class RoomLiveModel: ObservableObject {
    @Published private(set) var draft: RoomSpokenDraft
    @Published private(set) var state: RoomSpokenDraft.State
    let motion = RoomLiveMotion()
    /// Something on the page is still on its way.
    @Published private(set) var moving = false
    /// No screen is drawn: the page asks what the room is like.
    @Published private(set) var bare = true
    @Published private(set) var typed = ""
    /// The last settled words, shown in ink.
    @Published private(set) var settled = ""
    @Published private(set) var listening = false
    @Published private(set) var hearing = RoomHearingAvailability.none
    /// The voice, 0 to 1.
    @Published private(set) var level = 0.0
    /// The underline under words just understood: 1 while it shows, then 0.
    @Published private(set) var understood = 0.0
    @Published private(set) var trouble: String?
    /// The trouble is that the Mac refuses the microphone: the line has a button to Settings.
    @Published private(set) var micRefused = false
    var openMicSettings: () -> Void = {}
    @Published private(set) var assistantStatus = RoomAssistantStatus()
    /// The assistant\u{2019}s own "I didn\u{2019}t get", or that it did not answer.
    @Published private(set) var assistantLine: String?

    private let thinking: RoomLiveThinking

    private let source: RoomHearingSource?
    private let commandModel: RoomCommandModel?
    private let rest: Duration
    /// Words held over a pause in the middle of a sentence.
    private var carried = ""
    private var breath: Task<Void, Never>?
    private let silence: Duration
    private var stage = CGSize.zero
    private var gather = RoomLiveGather()
    private var fade = 0.0
    private var reader: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var models: [Task<Void, Never>] = []
    private var bumps = 0

    init(draft: RoomSpokenDraft, hearing source: RoomHearingSource? = nil, model: RoomCommandModel? = nil,
         assistant: RoomAssistant? = nil, pause: Duration = .milliseconds(250), patience: Duration = .seconds(3),
         stopped: Duration = .milliseconds(500),
         rest: Duration = .milliseconds(250), silence: Duration = .seconds(60)) {
        thinking = RoomLiveThinking(assistant: assistant, pause: pause, patience: patience, stopped: stopped)
        self.draft = draft
        state = draft.state()
        self.source = source
        commandModel = model
        self.rest = rest
        self.silence = silence
        refresh()
        assistantStatus = assistant?.status ?? RoomAssistantStatus()
        assistant?.onStatus = { [weak self] in
            guard let self, let status = self.thinking.assistant?.status, status != self.assistantStatus else { return }
            self.assistantStatus = status
        }
        thinking.line = { [weak self] in self?.assistantLine = $0 }
        thinking.change = { [weak self] body in
            guard let self else { return }
            let was = self.state.now
            body(&self.draft)
            self.refresh(answering: true)
            if self.state.now != was { self.underline() }
        }
    }

    /// The line over the box. While an assistant works, the word lists\u{2019} "I didn\u{2019}t get" waits for its word.
    var notice: String? {
        if let assistantLine { return assistantLine }
        guard let line = state.notice else { return nil }
        return assistantStatus.working && line.hasPrefix("I didn") ? nil : line
    }

    /// The words not yet settled, as they stand in the draft: heard or typed.
    var pending: String { draft.partial }
    /// Kept beside `state`: the page asks for it several times in one drawing.
    private(set) var changes: [RoomChange] = []
    var somethingSaid: Bool { !draft.entries.isEmpty }
    /// There is something to make, or to save.
    var canOpen: Bool { !changes.isEmpty }
    var scene: RoomLiveScene { motion.scene }

    // MARK: The page

    func resize(_ size: CGSize) {
        guard size != stage else { return }
        let first = stage == .zero
        stage = size
        refresh(changed: false)
        // Opened with a room in it: it is simply there.
        if first {
            motion.scene.settle()
            follow()
        }
    }

    func reduceMotion(_ on: Bool) { motion.scene.reduced = on }

    /// Time has passed, while something moves.
    func step(_ dt: Double) {
        if motion.scene.moving { motion.scene.step(dt) }
        if gather.step(dt) {
            // What was held is shown as it was when it was held.
            aim(changed: true, .now)
        }
        // On, then off: a fade would draw the whole page again, frame after frame, under the movement.
        if fade > 0 {
            fade = max(0, fade - dt / 1.2)
            if fade == 0 { understood = 0 }
        }
        follow()
    }

    private func follow() {
        let now = motion.scene.moving || fade > 0 || gather.waiting
        if now != moving { moving = now }
        if bare != motion.scene.cards.isEmpty { bare = motion.scene.cards.isEmpty }
    }

    private func underline() {
        fade = 1
        understood = 1
        follow()
    }

    func point(_ spot: RoomLiveSpot?) {
        guard draft.pointed != spot, spot != nil else { return }
        draft.pointed = spot
    }

    private func refresh(changed: Bool = true, answering: Bool = false) {
        draft.holding = thinking.holding(upcoming: draft.upcoming)
        let read = draft.read()
        changes = read.changes
        state = read.state
        let speaking = listening && typed.isEmpty && !draft.partial.isEmpty
        aim(changed: changed, speaking ? (Self.awaitsSide(draft.partial) ? .naming : .speaking) : answering ? .answering : .now)
        if state.bumps > bumps, let bumped = state.bumped { motion.scene.bump(bumped.spot, bumped.way) }
        bumps = state.bumps
        follow()
    }

    /// Where everything should go, from what the stage may show now.
    private func aim(changed: Bool, _ pace: RoomLiveGather.Pace) {
        let before = gather.shown
        gather.hear(RoomSpokenDraft.asDrawn(state.screens, state.now.room.setup), pace)
        let shown = gather.shown
        motion.shown = shown
        var target = RoomLiveScene.Target()
        let screens = RoomLiveScreen.allCases.filter { shown[$0] != nil }
        target.cards = RoomLiveLayout.cards(screens, in: stage)
        target.parts = shown
        target.order = RoomNudgeWords.parts(" " + RoomNudgeWords.words(settled + " " + pending).joined(separator: " ") + " ")
        let context = RoomNudgeContext(screens: state.screens, lastScreens: state.lastScreens)
        target.lifted = RoomNudgeWords.named(pending, context: context).map { ($0.screen, $0.role) }
        if let question = state.question {
            // Both get the outline while it is asked.
            for option in question.options {
                for command in option.commands {
                    if let spot = command.spot { target.lifted.append((spot.screen, spot.role)); target.lit.insert(spot.screen) }
                    else if let screen = RoomSpokenDraft.screen(of: command) { target.lit.insert(screen) }
                }
            }
        }
        if changed {
            var touched = Set(screens.filter { Self.seen(before[$0]) != Self.seen(shown[$0]) })
            // Sizes can carry over to another screen; where the words name one, the ring is for that one.
            let about = " " + RoomNudgeWords.words(Self.lastSentence(pending.isEmpty ? settled : pending)).joined(separator: " ") + " "
            let named = touched.intersection(RoomNudgeWords.screenNames.filter { about.contains(" \($0.0) ") }.map(\.1))
            if !named.isEmpty { touched = named }
            target.lit.formUnion(touched)
            for command in state.lastNudge where command.isNudge { if let spot = command.spot { target.nudged.insert(spot) } }
        }
        guard stage != .zero else { return }
        motion.scene.aim(target)
    }

    /// What can be seen of a screen\u{2019}s parts.
    private static func seen(_ parts: [RoomLayoutPart]?) -> [String] {
        (parts ?? []).map { "\($0.known?.rawValue ?? "") \($0.drawnShape) \(($0.rect.x * 40).rounded()) \(($0.rect.y * 40).rounded()) \(($0.rect.w * 40).rounded()) \(($0.rect.h * 40).rounded())" }
    }

    private static func lastSentence(_ text: String) -> String {
        text.split(whereSeparator: { ".!?;".contains($0) }).last.map(String.init) ?? text
    }

    private static let sides: Set = ["left", "right", "top", "bottom", "corner", "middle", "centre", "center", "full", "whole",
                                     "rest", "half", "side", "above", "below", "beside", "under", "over", "next"]

    /// The clause still being said names a part and no place for it yet, or turns a screen round and has not said which.
    static func awaitsSide(_ partial: String) -> Bool {
        let clauses = partial.lowercased().replacingOccurrences(of: " and ", with: ",")
        guard let clause = clauses.split(omittingEmptySubsequences: false, whereSeparator: { ",.;!?".contains($0) }).last else { return false }
        let words = RoomNudgeWords.words(String(clause))
        let text = " " + words.joined(separator: " ") + " "
        if !["switch", "swap", "flip", "mirror"].allSatisfy({ !words.contains($0) }),
           !RoomNudgeWords.screenNames.contains(where: { text.contains(" \($0.0) ") }) { return true }
        return !RoomNudgeWords.parts(text).isEmpty && sides.isDisjoint(with: words)
    }

    // MARK: Typing

    /// The box was written to: read after a moment\u{2019}s rest, or at once after a clause.
    func type(_ text: String) {
        typed = text
        resting?.cancel()
        if text.hasSuffix(", ") || text.hasSuffix(". ") || text.isEmpty { return readTyped() }
        resting = Task { [weak self, rest] in
            try? await Task.sleep(for: rest)
            if !Task.isCancelled { self?.readTyped() }
        }
    }

    private func readTyped() {
        guard draft.partial != typed else { return }
        draft.partial = typed
        refresh()
    }

    /// Return.
    func submit() {
        resting?.cancel()
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        typed = ""
        guard !words.isEmpty else { draft.partial = ""; return refresh() }
        settle(words)
    }

    /// The whole text, edited.
    func rewrite(_ text: String) {
        thinking.drop()
        draft.replaceText(text)
        settled = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let empty = RoomSpokenDraft(base: draft.base, facts: draft.facts, editing: draft.editing)
        let before = roomBefore(empty)
        let id = draft.upcoming - 1
        thinking.said(empty.forAssistant(settled, over: empty.state()), number: id, room: { before })
        refresh()
    }

    /// The room as it is without what is still being heard.
    private func roomBefore(_ draft: RoomSpokenDraft) -> RoomAssistantRoom {
        var finished = draft
        finished.partial = ""
        return RoomAssistantRoom(finished.state())
    }

    private func settle(_ words: String) {
        let before = state.now
        let undoing = RoomNudgeWords.isUndo(words)
        var finished = draft
        finished.partial = ""
        let was = finished.state()
        let id = draft.say(words)
        settled = words
        // What was said of a private display is done by the words; a model is asked about the rest.
        let asked = draft.forAssistant(words, over: was)
        // A move the page\u{2019}s own words made is done: there is nothing to ask.
        let code = was.question == nil ? draft.settledByCode(asked, over: was) : (spots: [], all: false)
        let done = code.all && draft.state().screens != was.screens
        assistantLine = nil
        // Taking back, and answering the page\u{2019}s own question, are done here and now.
        if undoing { thinking.drop() }
        else if done { thinking.settledByWords(code.spots, number: id) }
        else if was.question != nil || asked.isEmpty { thinking.heardNothing() }
        else if thinking.working {
            let placed = draft.trust(words, number: id)
            thinking.said(asked, number: id, room: { RoomAssistantRoom(was) })
            thinking.keep(code.spots.union(placed), number: id)
        }
        else { ask(commandModel, asked, id) }
        refresh()
        if state.now != before && !undoing { underline() }
    }

    // MARK: The assistant

    func choose(_ choice: RoomAssistantChoice) {
        thinking.drop()
        assistantLine = nil
        thinking.assistant?.choose(choice)
    }

    /// The page is up: the assistant is got ready.
    func arrive() {
        thinking.assistant?.open()
        refresh(changed: false)
    }

    private func ask(_ model: RoomCommandModel?, _ words: String, _ id: Int) {
        guard let model else { return }
        let room = state.screens.map { screen, parts in
            "\(screen.rawValue): \(parts.compactMap(\.known).map(\.rawValue).joined(separator: " "))"
        }.sorted().joined(separator: "\n")
        models.append(Task { [weak self] in
            for await line in model.lines(for: words, room: room) {
                guard let self, !Task.isCancelled else { return }
                self.draft.add(line: line, to: id)
                self.refresh()
            }
        })
    }

    // MARK: Presses

    func press(_ commands: [RoomSpokenCommand] = [], changes: [RoomChange] = []) {
        thinking.drop()
        draft.press(commands, changes: changes)
        refresh()
    }

    func undo() {
        guard state.canUndo else { return }
        settle("undo")
        settled = ""
    }

    // MARK: The microphone

    func look() async {
        guard let source else { return }
        hearing = await source.availability()
    }

    func pressMicrophone() {
        if listening { return stopListening() }
        guard let source else { return }
        if hearing == .download {
            hearing = .downloading(0)
            Task { [weak self] in
                await source.download { self?.hearing = $0 }
                await self?.look()
            }
            return
        }
        guard hearing == .ready else { return }
        listening = true
        trouble = nil
        micRefused = false
        reader = Task { [weak self] in
            guard let events = await source.start() else {
                // Stopped while it was still opening: nothing is wrong with the microphone.
                guard !Task.isCancelled, self?.listening == true else { return }
                self?.listening = false
                self?.micRefused = source.refused
                self?.trouble = source.refused
                    ? "Greenroom can\u{2019}t use the microphone. Allow it in System Settings, Privacy & Security."
                    : "No microphone is working."
                return
            }
            guard let self, self.listening, !Task.isCancelled else { return source.stop() }
            self.waitForSilence()
            for await event in events {
                if Task.isCancelled || !self.listening { break }
                self.hear(event)
            }
        }
    }

    func hear(_ event: RoomHearingEvent) {
        switch event {
        case .partial(let heard):
            let words = RoomHeardWords.joined(carried, RoomHeardWords.fixed(heard))
            breath?.cancel()
            waitForSilence()
            thinking.hearing(draft.forAssistant(RoomSpokenDraft.firm(words), over: state), number: draft.upcoming, room: { roomBefore(draft) })
            draft.partial = words
            refresh()
        case .final(let words):
            waitForSilence()
            sentence(RoomHeardWords.joined(carried, RoomHeardWords.fixed(words)).trimmingCharacters(in: .whitespacesAndNewlines))
        case .level(let loud):
            level = level * 0.6 + min(max(loud, 0), 1) * 0.4
        case .failed(let why):
            micRefused = false
            stopListening()
            trouble = why
        }
    }

    /// Called done by the recogniser. "\u{2026}the big screen participants are." is somebody drawing breath: it is kept
    /// with what comes next, and settled alone only if nothing does.
    private func sentence(_ words: String) {
        breath?.cancel()
        guard RoomHeardWords.isHalfSaid(words) else {
            carried = ""
            return settle(words)
        }
        carried = words.trimmingCharacters(in: CharacterSet(charactersIn: " .,"))
        draft.partial = carried
        refresh()
        breath = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self, !self.carried.isEmpty else { return }
            let kept = self.carried
            self.carried = ""
            self.settle(kept)
        }
    }

    private func waitForSilence() {
        quiet?.cancel()
        quiet = Task { [weak self, silence] in
            try? await Task.sleep(for: silence)
            if !Task.isCancelled { self?.stopListening() }
        }
    }

    func stopListening() {
        guard listening else { return }
        listening = false
        level = 0
        quiet?.cancel()
        reader?.cancel()
        source?.stop()
        breath?.cancel()
        carried = ""
        // What was half heard stays, as words said.
        if typed.isEmpty, !draft.partial.isEmpty { settle(draft.partial) }
    }

    /// The window is closed: nothing is left running. `arrive` starts it again.
    func shut() {
        stopListening()
        thinking.drop()
        thinking.assistant?.close()
    }

    /// The page is left.
    func leave() {
        shut()
        resting?.cancel()
        models.forEach { $0.cancel() }
        models = []
    }
}
