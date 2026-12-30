//
//  RoomPanels.swift
//  Greenroom Rooms
//
//  Every panel, card, menu and question of the open room: opening, closing and putting away. One rule: asking for a
//  panel puts every other one away, so nothing waits behind it to come back. Which of them is drawn is
//  `RoomModel.card`. What it remembers is the visit's; the recordings list, the audience screen's card and the
//  recording layout's panel have owners of their own, told here. Foundation only, so the walks drive it.
//

import Foundation

/// What the panels need of the engine.
@MainActor protocol RoomPanelEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    var roomQuestionsOn: Bool { get set }
    var oneLinkIsInUse: Bool { get }
    var oneLinkGaveUp: Bool { get }
    func openRoomQuestionsIfWanted(rolling: Bool)
    func switchRoomQuestionsOff()
    func askForRoomLaptop()
    func disarmExit()
    /// Waiting questions that turning them off now would take away.
    var roomQuestionsLostIfOff: Int { get }
}

extension RoomVisitState {
    /// `doorShowing`: who is on the door's card when it is up, which puts that card away too (the pill still says
    /// they wait).
    mutating func putAwayPanels(doorShowing: [String] = []) {
        add = nil; cardOpen = false; recordingCardOpen = false; menuOpen = false; person = nil
        reactionsCardOpen = false; reactCardOpen = false
        saved = nil
        doorSeen.formUnion(doorShowing)
    }
}

@MainActor final class RoomPanels {
    private let engine: RoomPanelEngine
    private let visit: RoomVisit
    private let entrance: RoomEntrance

    var redraw: () -> Void = {}
    /// The room as it was last drawn.
    var shown: () -> RoomModel? = { nil }
    var page: () -> RoomsPage = { .room }
    var turnToRoom: () -> Void = {}
    var showSettings: () -> Void = {}
    // The three with owners of their own.
    var hideList: () -> Void = {}
    var closeAudienceCard: () -> Void = {}
    var openAudienceFromMore: () -> Void = {}
    var putAwayLayout: () -> Void = {}
    /// The "Recording" pill: whether the layout's panel, the one showing what is recorded, is what comes up.
    var layoutWantsForward: (_ onRoom: Bool) -> Bool = { _ in false }
    var bringLayoutForward: () -> Void = {}
    /// The layout's panel was asked for over the people at the door now.
    var layoutSawDoor: () -> Void = {}
    var signOut: () -> Void = {}

    /// "Delete this room?", "Remove Maya?": up until it is answered, cancelled or its room has gone.
    private(set) var question: RoomDeleteQuestion? { willSet { if newValue != question { questionWillChange() } } }
    var questionWillChange: () -> Void = {}

    init(engine: RoomPanelEngine, visit: RoomVisit, entrance: RoomEntrance) {
        self.engine = engine
        self.visit = visit
        self.entrance = entrance
    }

    private func change(_ body: () -> Void) {
        body()
        redraw()
    }

    // MARK: Putting away

    /// One card at a time, the one asked for last: the others close. A screen's unanswered question goes behind its
    /// pill.
    func putAway() {
        visit.state.putAwayPanels(doorShowing: shown()?.card == .knock ? shown()?.knocks.map(\.id) ?? [] : [])
        hideList()
        closeAudienceCard()
        putAwayLayout()
    }

    /// The others put away, on the room's page.
    func clearTheRoom() {
        putAway()
        turnToRoom()
    }

    // MARK: Questions that wait for an answer

    func ask(_ asked: RoomDeleteQuestion, then: @escaping () -> Void) {
        visit.state.deleting = then
        question = asked
    }

    /// The question's second way: stop first, then do it.
    func andStop(_ then: @escaping () -> Void) { visit.state.stoppingAndDeleting = then }

    private func confirm(_ answer: (() -> Void)?) {
        visit.state.deleting = nil
        visit.state.stoppingAndDeleting = nil
        question = nil
        answer?()
    }

    /// Its room has gone, or another is open. What a press on it would have done goes with the visit.
    func dropQuestion() { question = nil }

    // MARK: The audience's questions

    /// The open room's questions, on or off, told to the engine at once.
    func takeQuestions(_ on: Bool) {
        guard engine.roomFacts.isOpen else { return }
        engine.roomQuestionsOn = on
        if on { engine.openRoomQuestionsIfWanted(rolling: false) } else { engine.switchRoomQuestionsOff() }
    }

    private func toggleQuestions() {
        flipQuestions { [weak self] on in
            self?.putAway()
            self?.visit.state.tab = on ? .questions : .people
            self?.visit.state.cardOpen = on
            self?.redraw()
        }
    }

    /// More's switch: nothing opens and the menu stays. Turned off, its panel beside the picture goes too.
    private func switchQuestions(asking: Bool = true) {
        flipQuestions(asking: asking) { [weak self] on in
            guard let self else { return }
            if !on && self.visit.state.tab == .questions { self.visit.state.tab = .people; self.visit.state.cardOpen = false }
            self.redraw()
        }
    }

    /// Turning them off with some waiting is asked first; `then` runs once they have changed.
    private func flipQuestions(asking: Bool = true, _ then: @escaping (_ on: Bool) -> Void) {
        guard let id = visit.openID, let room = visit.library.room(id) else { return }
        let on = !room.questionsOn
        let flip = { [weak self] in
            guard let visit = self?.visit else { return }
            RoomChanger.press(.questions(on), in: id, of: visit)
            self?.takeQuestions(on)
            then(on)
        }
        guard asking, !on, let question = RoomAskFirst.questionsOff(lost: engine.roomQuestionsLostIfOff) else { return flip() }
        askFirst(question, then: flip)
    }

    private func askFirst(_ question: RoomDeleteQuestion, then: @escaping () -> Void) {
        ask(question, then: then)
        redraw()
    }

    // MARK: Opening

    private func openAdd(_ panel: RoomAddPanel) {
        change {
            putAway()
            visit.wakeService()
            visit.state.add = panel
            visit.state.linkCopied = false
            switch panel {
            case .choose: break
            case .participant: if !engine.oneLinkIsInUse || engine.oneLinkGaveUp { entrance.addGuest() }
            case .presenter:
                visit.waits.begin(.presenterCode, onlyIfIdle: true)
                engine.askForRoomLaptop()
            case .moderator, .operatorRole:
                // The page is the role; nothing is started until an invite is sent.
                visit.state.helpers.canRun = panel == .operatorRole
                visit.state.helpers.problem = nil
            }
        }
    }

    /// Add people's presenter page; Share's "Presenter\u{2019}s laptop" opens it too.
    private func openPresenter() {
        turnToRoom()
        change {
            putAway()
            visit.state.add = .presenter
            visit.wakeService()
            visit.waits.begin(.presenterCode, onlyIfIdle: true)
            engine.askForRoomLaptop()
        }
    }

    /// The open room's settings, at one page, beside the picture.
    private func openSettings(at part: RoomSetupPart) {
        putAway()
        visit.state.setupAsk = part
        showSettings()
    }

    private func toggleRecordingCard() {
        change {
            // With a separate layout, one press always shows what is recorded.
            if layoutWantsForward(page() == .room) {
                putAway()
                bringLayoutForward()
                turnToRoom()
                return
            }
            // Behind another card it counts as closed: the press brings it forward.
            let opens = RoomPeopleRules.recordingCardOpens(page: page(), showing: shown()?.card == .recording)
            clearTheRoom()
            visit.state.recordingCardOpen = opens
        }
    }

    // MARK: The presses

    /// Call after the list's, the audience screen's and the layout panel's own presses are in `a`: each is wrapped so
    /// that it puts the rest away first.
    func wire(_ a: inout RoomActions) {
        a.toggleMenu = { [weak self] in self?.change { self?.turnToRoom(); self?.visit.state.reactCardOpen = false; self?.visit.state.menuOpen.toggle() } }
        a.closeMenu = { [weak self] in self?.change { self?.visit.state.menuOpen = false } }
        a.showRoomSettings = { [weak self] in self?.openSettings(at: .main) }
        a.showRoomSettingsAt = { [weak self] in self?.openSettings(at: $0) }
        a.chooseBackground = { [weak self] in self?.openSettings(at: .you) }
        a.setup.tookAsk = { [weak self] in self?.change { self?.visit.state.setupAsk = nil } }
        a.openAdd = { [weak self] in self?.openAdd($0) }
        a.closeAdd = { [weak self] in self?.change { self?.visit.state.add = nil } }
        a.addLaptop = { [weak self] in self?.openPresenter() }
        a.audience.pickDisplay = { [weak self] id in self?.change { self?.visit.state.pickingDisplay = id } }
        a.openPerson = { [weak self] id in
            self?.change { self?.clearTheRoom(); self?.visit.state.person = id; self?.visit.state.cardOpen = true }
        }
        a.closePerson = { [weak self] in self?.change { self?.visit.state.person = nil } }
        a.chooseTab = { [weak self] tab in
            self?.change { self?.clearTheRoom(); self?.visit.state.tab = tab; self?.visit.state.cardOpen = true }
        }
        a.closeCard = { [weak self] in
            self?.change {
                self?.visit.state.cardOpen = false; self?.visit.state.person = nil; self?.visit.state.tab = .people
                self?.visit.state.reactionsCardOpen = false
            }
        }
        a.toggleRecordingCard = { [weak self] in self?.toggleRecordingCard() }
        a.openReactions = { [weak self] in
            self?.change { self?.clearTheRoom(); self?.visit.state.reactionsCardOpen = true }
        }
        a.toggleReactCard = { [weak self] in
            self?.change {
                self?.visit.state.menuOpen = false
                self?.visit.state.reactCardOpen.toggle()
            }
        }
        a.closeReactCard = { [weak self] in
            guard self?.visit.state.reactCardOpen == true else { return }
            self?.change { self?.visit.state.reactCardOpen = false }
        }
        // The sounds card's own X: the pill's press may bring up the layout panel instead, and X must not.
        a.closeRecordingCard = { [weak self] in self?.change { self?.visit.state.recordingCardOpen = false } }
        a.showDoor = { [weak self] in self?.change { self?.clearTheRoom(); self?.visit.state.doorSeen = [] } }
        a.closeDoor = { [weak self] in
            self?.change { self?.visit.state.doorSeen = Set(self?.shown()?.knocks.map(\.id) ?? []) }
        }
        a.toggleAudienceScreen = { [weak self] in
            self?.change { self?.clearTheRoom(); self?.openAudienceFromMore() }
        }
        let openAudience = a.audience.openCard
        a.audience.openCard = { [weak self] in self?.change { self?.clearTheRoom(); openAudience() } }
        let openLayout = a.openRecordingLayout
        a.openRecordingLayout = { [weak self] in
            self?.change { self?.clearTheRoom(); self?.layoutSawDoor(); openLayout() }
        }
        let showList = a.showPastSessions
        a.showPastSessions = { [weak self] in self?.putAway(); showList() }
        a.toggleQuestions = { [weak self] in self?.toggleQuestions() }
        a.switchQuestions = { [weak self] in self?.switchQuestions() }
        a.setQuestionsConfirmed = { [weak self] on in
            guard let self, let id = self.visit.openID, self.visit.library.room(id)?.questionsOn == !on else { return }
            self.switchQuestions(asking: false)
        }

        // Presses other owners answer, asked about first. Call this after theirs are in `a`.
        let hide = a.hideQuestion, withdraw = a.helperWithdraw, unshare = a.sendRemove
        let drop = a.deleteFeedback
        a.deleteFeedback = { [weak self] id in self?.askFirst(RoomAskFirst.deleteFeedback) { drop(id) } }
        a.hideQuestion = { [weak self] id in self?.askFirst(RoomAskFirst.hideQuestion) { hide(id) } }
        a.helperWithdraw = { [weak self] id in
            let row = self?.shown()?.invited.first { $0.id == id }
            guard let question = row.flatMap(RoomAskFirst.withdraw) else { return withdraw(id) }
            self?.askFirst(question) { withdraw(id) }
        }
        a.sendRemove = { [weak self] email in self?.askFirst(RoomAskFirst.removeWatcher(email)) { unshare(email) } }
        a.signOut = { [weak self] in self?.askFirst(RoomAskFirst.signOut) { self?.signOut() } }

        a.confirmDelete = { [weak self] in self?.confirm(self?.visit.state.deleting) }
        a.confirmDeleteAndStop = { [weak self] in self?.confirm(self?.visit.state.stoppingAndDeleting) }
        a.cancelSheet = { [weak self] in
            guard let self else { return }
            self.question = nil
            self.visit.state.deleting = nil
            self.visit.state.closeAsked = false
            self.engine.disarmExit()
            self.redraw()
        }
    }
}
