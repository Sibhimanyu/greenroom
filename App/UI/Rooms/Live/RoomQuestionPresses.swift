//
//  RoomQuestionPresses.swift
//  Greenroom Rooms
//
//  The audience’s questions and the notes left on a take. Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor protocol RoomQuestionEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    /// The rolling take's length, to the moment.
    func roomTakeElapsed() -> TimeInterval?
    func putRoomQuestion(_ id: String)
    func takeRoomQuestionDown()
    func removeRoomQuestion(_ id: String)
    func answerRoomQuestion(_ id: String)
    func roomQuestionIsOnScreen(_ id: String) -> Bool
    /// Back from answered, on the screen again if it was there.
    func reopenRoomQuestion(_ id: String, onScreen: Bool)
    func askFromRoomChat(_ messageID: String)
    /// The host's own question, or one put in for `name`. Nil when the service took it, else why not.
    func addRoomQuestion(_ text: String, name: String) async -> String?
    func retryRoomServices()
    /// To the crew's service, so everyone helping sees it; false when it did not take it.
    func postRoomNote(_ text: String, take: Double?) async -> Bool
    /// Into the take's folder on this Mac.
    func saveRoomNote(_ text: String) -> Bool
    /// New words for a line the service has, or its removal with nil. False when it did not go through.
    func changeRoomNote(_ id: String, text: String?) async -> Bool
}

@MainActor final class RoomQuestionPresses {
    private let engine: RoomQuestionEngine
    private let visit: RoomVisit
    /// The note being waited for.
    private(set) var task: Task<Void, Never>?

    var redraw: () -> Void = {}
    var say: (String) -> Void = { _ in }
    var sayUndo: (String, _ undo: @escaping () -> Void) -> Void = { _, _ in }

    init(engine: RoomQuestionEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    private func change(_ body: () -> Void) {
        body()
        redraw()
    }

    /// A typed note goes to the crew's service, so everyone helping sees it; else it is saved on this Mac.
    private func leaveNote(_ text: String) {
        let take = engine.roomFacts.isRecording ? engine.roomTakeElapsed() : nil
        let room = visit.openID
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            if !(await self.engine.postRoomNote(text, take: take)) {
                let lost = "Your feedback wasn\u{2019}t saved. Write it again: \(text)"
                // The room has closed or another is open: it is neither listed there nor written into its folder.
                if !self.visit.isStillOpen(room) {
                    self.say(lost)
                } else if self.engine.saveRoomNote(text) {
                    self.visit.state.keptNotes.append(RoomFeedbackLine(id: UUID().uuidString, text: text,
                                                                       byline: RoomFeedbackLine.byline("You", take: take, at: Date()),
                                                                       mine: true))
                } else {
                    self.visit.state.toast = RoomToast(text: lost, button: "OK")
                }
            }
            self.redraw()
        }
    }

    private func changeFeedback(_ id: String, _ text: String?) {
        let lost = text.map { "Your change wasn\u{2019}t saved. Write it again: \($0)" }
            ?? "That feedback wasn\u{2019}t deleted. Try again."
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            if !(await self.engine.changeRoomNote(id, text: text)) { self.say(lost) }
            self.redraw()
        }
    }

    /// The words stay in the box until the service says yes; a press while one is on its way adds nothing, and the same
    /// words sent again are one question to the service.
    private func addQuestion() {
        let draft = visit.state.askDraft, text = draft.text, name = draft.name
        guard RoomAskBoxRules.canSend(text, busy: draft.busy) else { return }
        draft.busy = true
        draft.problem = nil
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            let why = await self.engine.addRoomQuestion(RoomAskBoxRules.words(text), name: RoomAskBoxRules.words(name))
            draft.busy = false
            if let why {
                draft.problem = why
            } else {
                // Only what was sent: anything typed meanwhile is theirs.
                if draft.text == text { draft.text = "" }
                if draft.name == name { draft.name = "" }
            }
            self.redraw()
        }
    }

    static let answeredWords = "Marked answered."

    private func markAnswered(_ id: String) {
        let room = visit.openID, onScreen = engine.roomQuestionIsOnScreen(id)
        engine.answerRoomQuestion(id)
        sayUndo(Self.answeredWords) { [weak self] in
            guard let self, self.visit.isStillOpen(room) else { return }
            self.engine.reopenRoomQuestion(id, onScreen: onScreen)
        }
        redraw()
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        a.putOnScreen = { [weak self] in self?.engine.putRoomQuestion($0) }
        a.takeDown = { [weak self] in self?.engine.takeRoomQuestionDown() }
        a.hideQuestion = { [weak self] in self?.engine.removeRoomQuestion($0) }
        a.markAnswered = { [weak self] in self?.markAnswered($0) }
        a.askFromChat = { [weak self] id in self?.change { self?.engine.askFromRoomChat(id) } }
        a.retryServices = { [weak self] in self?.change { self?.engine.retryRoomServices() } }
        a.leaveNote = { [weak self] in self?.leaveNote($0) }
        a.addQuestion = { [weak self] in self?.addQuestion() }
        a.editFeedback = { [weak self] id, text in self?.changeFeedback(id, text) }
        a.deleteFeedback = { [weak self] id in self?.changeFeedback(id, nil) }
        a.sawFeedback = { [weak self] ids in
            guard let self, !self.visit.state.seenFeedback.isSuperset(of: ids) else { return }
            self.change { self.visit.state.seenFeedback.formUnion(ids) }
        }
    }
}
