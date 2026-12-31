//
//  RoomClosing.swift
//  Greenroom Rooms
//
//  Ending the open room: from the room's own buttons and from its window, what is asked first, and then out
//  through `RoomLife` in that one press. Foundation only, so the tests and the walks close at every moment.
//

import Foundation

/// What closing needs of the engine.
@MainActor protocol RoomClosingEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    var recordingCountdown: Int? { get }
    var isSavingRecording: Bool { get }
    var roomPeopleHere: RoomPeopleHere { get }
    var roomQuestionsWaiting: Int { get }
    var roomQuestionsWords: String { get }
    /// A call is up or being made, or the room\u{2019}s link lets people in.
    var roomMeetingIsOpen: Bool { get }
    var oneLinkIsInUse: Bool { get }
    /// A question about the take, up elsewhere, goes when the room\u{2019}s own takes over.
    func disarmExit()
}

@MainActor final class RoomClosing {
    private let engine: RoomClosingEngine
    private let visit: RoomVisit
    private let panels: RoomPanels

    var redraw: () -> Void = {}
    /// The room as it was last drawn.
    var shown: () -> RoomModel? = { nil }
    var turnToRoom: () -> Void = {}
    var showRoom: () -> Void = {}
    /// Nothing is open: the list.
    var showList: () -> Void = {}
    var closeAudienceCard: () -> Void = {}
    /// The share goes with the room, by your press.
    var youStopped: () -> Void = {}
    /// The room has gone: what the app still holds for it is emptied.
    var left: () -> Void = {}
    /// The window's question, up until it is answered.
    var ask: (_ title: String, _ text: String, _ choices: [RoomSessionRules.CloseChoice]) -> RoomSessionRules.CloseChoice
        = { _, _, _ in .stay }
    /// On the next turn.
    var later: (@escaping @MainActor () -> Void) -> Void = { work in DispatchQueue.main.async { work() } }

    /// Stands before the window, so that it asks before it goes.
    var guardWindow: () -> Void = {}
    /// A still of the room goes up over the window, taken while the room is still drawn: RoomEndingStill.
    var ending: (_ room: UUID) -> Void = { _ in }
    /// The window goes and the room stays: the small bar stands for it.
    var leaveRunning: () -> Void = {}
    /// A window that closed unasked comes back.
    var backOnScreen: () -> Void = {}
    /// The room is about to be left.
    var leaving: (_ room: UUID) -> Void = { _ in }
    init(engine: RoomClosingEngine, visit: RoomVisit, panels: RoomPanels) {
        self.engine = engine
        self.visit = visit
        self.panels = panels
    }

    // MARK: Closing and leaving

    /// The room closes, in this turn. What the engine still has to do goes on behind (`RoomLife`).
    func close() {
        guard let room = visit.openID else { return showList() }
        visit.waits.begin(.close)
        ending(room)
        closeNow()
    }

    /// With no still: the window itself is going.
    private func closeNow() {
        guard visit.openID != nil else { return showList() }
        closeAudienceCard()
        leave(.asked)
    }

    /// Every way out of the room, by a press or not.
    func leave(_ why: RoomClosingWhy = .elsewhere) {
        guard let room = visit.openID else { return }
        leaving(room)
        visit.leave(why)
        panels.dropQuestion()
        left()
        visit.waits.end(.close)
        visit.waits.leftRoom()
    }

    // MARK: The room's own buttons

    private var someoneToLose: Bool { !engine.roomPeopleHere.isEmpty || engine.roomQuestionsWaiting > 0 }
    private var takeToLose: Bool {
        engine.roomFacts.isRecording || engine.recordingCountdown != nil || engine.roomFacts.takeBusy
    }
    private var meetingToEnd: Bool { engine.roomMeetingIsOpen || visit.state.guests.inFlight }
    private var linkKept: Bool {
        engine.oneLinkIsInUse || visit.openID.flatMap { visit.library.room($0) }?.linkGiven != nil
    }

    /// Back asks only when there is something to lose; End always asks.
    private var mustAsk: Bool {
        visit.openID != nil && RoomSessionRules.asksBeforeClosing(
            recording: takeToLose, saving: engine.isSavingRecording, anyoneHere: someoneToLose, meeting: meetingToEnd)
    }

    /// The editor or "Describe changes" has changes not saved.
    private var unsaved: Bool { visit.openID != nil && visit.state.unsaved }

    private func askInTheRoom(fromBack: Bool = false) {
        engine.disarmExit()
        visit.state.closeAsked = true
        visit.state.closeFromBack = fromBack
        visit.state.menuOpen = false
    }

    private func backToRooms() {
        guard mustAsk || unsaved else { return close() }
        askInTheRoom(fromBack: true)
        showRoom()
    }

    /// End, More, the menu and its key: always asked, where the press was made. On the sharing bar the room stays
    /// folded (`RoomSheet.asksOnTheBar`); asked again while the question is up, it is the same question.
    private func askToClose() {
        guard visit.openID != nil else { return showList() }
        turnToRoom()
        askInTheRoom()
        redraw()
    }

    // MARK: The window

    /// Before the window goes: with people here, what happens to them is asked first. False keeps the window, which
    /// is also how a room left running keeps it until the bar has taken its place.
    func mayCloseWindow() -> Bool {
        guard asksAtWindow else {
            guard takeKeepsRoom else { return true }
            foldNext()
            return false
        }
        switch askAboutClosing() {
        case .end: closeAndDiscard()
        case .discard: visit.discardDrafts()
        case .leave:
            foldNext()
            return false
        case .stay: return false
        }
        visit.state.closeAnswered = true
        return true
    }

    func windowClosed() {
        if visit.state.closeAnswered {
            visit.state.closeAnswered = false
            return
        }
        guard asksAtWindow else {
            if closingWindow == .closeRoom { closeNow() }
            if takeKeepsRoom { foldNext() }
            return
        }
        // Closed without being asked: asked on the next turn.
        later { [weak self] in
            // By then the room may have closed some other way.
            guard let self, self.asksAtWindow else { return }
            switch self.askAboutClosing() {
            case .end: self.closeAndDiscard()
            case .discard: self.visit.discardDrafts()
            case .leave: self.leaveRunning()
            case .stay: if self.visit.openID != nil { self.backOnScreen() }
            }
        }
    }

    /// Nothing to ask, but a take holds the room open: closing its window folds it too.
    private var takeKeepsRoom: Bool { visit.openID != nil && closingWindow == .carryOn }

    /// A turn later: the window is not folded from inside its own delegate.
    private func foldNext() {
        later { [weak self] in
            guard let self, self.visit.openID != nil else { return }
            self.leaveRunning()
        }
    }

    private func closeAndDiscard() {
        if visit.unsavedWork { visit.discardDrafts() }
        closeNow()
    }

    /// Closing the window asks: there is somebody or something to lose, or changes not saved. While a take keeps
    /// the room open nothing is asked about changes: the page and its choices are there when the window comes back.
    private var asksAtWindow: Bool {
        if visit.openID == nil { return visit.unsavedWork }
        return closingWindow == .ask || closingWindow == .closeRoom && visit.unsavedWork
    }

    private var closingWindow: RoomSessionRules.WindowClose {
        return RoomSessionRules.closingWindow(
            roomIsOpen: visit.openID != nil, recording: engine.roomFacts.isRecording,
            countdown: engine.recordingCountdown != nil, takeStarting: engine.roomFacts.takeBusy,
            remoteHere: someoneToLose || meetingToEnd)
    }

    private func askAboutClosing() -> RoomSessionRules.CloseChoice {
        // One question, never two: with nothing else to lose it is about the changes.
        if closingWindow != .ask {
            return ask(RoomAskFirst.discardOnClose.title, RoomAskFirst.unsavedLost,
                       [visit.openID == nil ? .discard : .end, .stay])
        }
        let here = engine.roomPeopleHere
        let question = RoomSessionRules.closeQuestion(recording: engine.roomFacts.isRecording, here: here,
                                                      waiting: engine.roomQuestionsWords, meeting: meetingToEnd,
                                                      linkKept: linkKept, linkSent: visit.state.sentALink)
        let title = RoomSessionRules.closeWords(meeting: meetingToEnd, linkKept: linkKept,
                                                recording: engine.roomFacts.isRecording, here: here.names,
                                                linkSent: visit.state.sentALink).title
        return ask(title, visit.unsavedWork ? question.text + " " + RoomAskFirst.unsavedLost : question.text, question.choices)
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        a.retryClosing = { [weak self] in self?.visit.life.tryAgain() }
        a.guardWindow = { [weak self] in self?.guardWindow() }
        a.showRooms = { [weak self] in self?.backToRooms() }
        a.askToClose = { [weak self] in self?.askToClose() }
        a.confirmClose = { [weak self] in self?.youStopped(); self?.close() }
    }
}
