//
//  CoordinatorController+RoomWeb.swift
//  Greenroom Rooms
//
//  "Control from the web": the Mac behind `RoomWebLink`, the service it calls, and the web presses that go the way of
//  the room's own menus (`RoomWebPress`). It runs beside the room: nothing here is waited for by opening, recording
//  or closing.
//

import AppKit

/// Made at the first room opened; the coordinator keeps it (`webBeside`).
@MainActor final class RoomWebBeside: RoomWebHost {
    private weak var coordinator: CoordinatorController?
    private let service = RoomWebServiceClient()
    private lazy var link = RoomWebLink(host: self, service: service)
    private let helperService = RoomHelperCodeServiceClient()
    /// The room\u{2019}s helper code and who came with it.
    private(set) lazy var helpers = RoomHelperCodeLink(host: self, service: helperService)
    private lazy var kick = NetworkKick(onBack: { [weak self] in self?.wake() })
    private var opening = 0
    private var since: Int64 = 1
    /// The room has been up once: a room that fails to open is never told.
    private var wasUp = false
    private var timer: Timer?
    /// "Control from the web" as last seen, and the opening whose helpers\u{2019} side was made only for it.
    private var switchWasOn = true
    private var madeForWeb: Int?
    /// What the helpers\u{2019} snapshot last said of the room\u{2019}s controls.
    private var controlsSaid: CoHostRules.WebRoom?
    private var lateSaid = RoomWebSaid()
    /// Listing windows is not free, and the snapshot is made often.
    private var windows: (facts: RoomShareFacts, at: TimeInterval)?
    private var looks: (list: [RoomDeviceChoice], at: TimeInterval, room: UUID)?

    private init(_ coordinator: CoordinatorController) {
        self.coordinator = coordinator
        AccountStore.shared.beforeRevoke = { [weak self] in self?.link.goodbye() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
        guard RoomsSurface.isOn else { return }
        let crew = CoHostService.shared
        crew.roomWebAllowed = { [weak self] in self?.switchOn ?? true }
        crew.roomControls = { [weak self] in self?.controls() }
        crew.roomPress = { [weak self] in self?.press($0, from: $1) ?? .refused(RoomWebControls.cannot) }
        crew.roomPresenterSay = { [weak self] text, seat, to, cid, done in
            guard let c = self?.coordinator, c.roomIsOpen else { return done(RoomWebControls.cannot) }
            LiveRoomStore.shared(c).presenterChat.helperSays(text, crew: seat, to: to, cid: cid, done: done)
        }
        crew.roomClose = { [weak self] in
            guard let self, let c = self.coordinator, c.roomIsOpen else { return }
            LiveRoomStore.shared(c).actions.confirmClose()
        }
    }

    // MARK: The room\u{2019}s controls on the web (`RoomWebControls`)

    private var hostName: String { AccountRules.hostName(AccountStore.shared.profile) ?? "Host" }

    /// The room as it is on screen, what Share would do, and the presses the screen has.
    private func room(freshWindows: Bool)
        -> (model: RoomModel, share: RoomWebShare?, more: RoomWebMore, actions: RoomActions)? {
        guard let c = coordinator, c.roomIsOpen else { return nil }
        let store = LiveRoomStore.shared(c)
        guard let model = store.current else { return nil }
        let actions = store.actions
        // An operator\u{2019}s page lists the apps; nobody else is worth walking the windows for.
        let operated = CoHostService.shared.panel.people.contains { $0.isOwner || $0.role == CoHostRules.roleOperator }
        let wantsWindows = operated || (model.room.setup?.share?.what == .window && !model.iAmSharing)
        let now = ProcessInfo.processInfo.systemUptime
        var facts: RoomShareFacts
        if wantsWindows, !freshWindows, let held = windows, now - held.at < 5 {
            facts = held.facts
        } else {
            facts = actions.shareFacts(wantsWindows)
            windows = (facts, now)
        }
        // The room\u{2019}s pictures are read from disk: not on every beat.
        if freshWindows || looks?.room != model.room.id || now - (looks?.at ?? 0) >= 5 {
            looks = (actions.looks(), now, model.room.id)
        }
        return (model, RoomWebControls.share(model, facts: facts), RoomWebMore(share: facts, looks: looks?.list ?? []), actions)
    }

    private func controls() -> CoHostRules.WebRoom? {
        guard RoomWebOff.sends(switchOn: switchOn, helpersInvited: helpersInvited) else { return nil }
        return room(freshWindows: false).map {
            var out = RoomWebControls.make($0.model, hostName: hostName, share: $0.share, more: $0.more)
            if let why = lateSaid.follow($0.model, at: ProcessInfo.processInfo.systemUptime) { out.alert = why }
            if let c = coordinator {
                let store = LiveRoomStore.shared(c)
                store.presenterChat.tell(&out)
                store.helpers.serviceFiles.tell(&out, lines: $0.model.chat, wire: RoomWebControls.wire)
            }
            return out
        }
    }

    private func press(_ command: CoHostRules.RoomCommand, from sender: CoHostRules.RoomSender) -> CoHostRules.RoomOutcome {
        guard let now = room(freshWindows: true) else { return .refused(RoomWebControls.cannot) }
        let outcome = RoomWebControls.perform(command, from: sender, model: now.model, hostName: hostName,
                                              share: now.share, more: now.more, actions: now.actions) { [weak self] in
            self?.coordinator.flatMap { LiveRoomStore.shared($0).current }
        }
        looks = nil
        // One line, the newest; never over a message that waits for an answer.
        if outcome == .done, !sender.owner, let c = coordinator, LiveRoomStore.shared(c).current?.toast?.passes != false,
           let line = RoomWebControls.helperLine(command, by: sender.name, model: now.model) {
            saySomething(line)
        }
        lateSaid.pressed(command, before: now.model, outcome: outcome, at: ProcessInfo.processInfo.systemUptime)
        return outcome
    }

    /// The door, the chat and the screens change without the console saying so: looked at on the beat.
    func followControls() {
        guard RoomsSurface.isOn, coordinator?.roomCrewAsked == true else { return }
        let now = controls()
        guard now != controlsSaid else { return }
        controlsSaid = now
        CoHostService.shared.roomControlsChanged()
    }

    private var switchOn: Bool {
        guard let c = coordinator, c.roomIsOpen else { return true }
        return LiveRoomStore.shared(c).current?.room.webControl != false
    }

    private var helpersInvited: Bool {
        let invites = QuestionsService.shared.libraryRowID.flatMap { CrewInviteClient.shared.plan($0)?.invites } ?? []
        return RoomWebOff.helpersInvited(people: CoHostService.shared.panel.people, inviteStates: invites.map(\.state))
    }

    /// The switch moved: said at once, and switched off, what was made only for the web ends.
    private func followSwitch() {
        guard RoomsSurface.isOn, coordinator?.roomIsOpen == true, switchOn != switchWasOn else { return }
        switchWasOn = switchOn
        controlsSaid = nil
        CoHostService.shared.roomControlsChanged()
        guard !switchWasOn else { return }
        let mine = opening
        Task { [weak self] in await self?.endWhatWasForTheWeb(opening: mine) }
    }

    private func endWhatWasForTheWeb(opening mine: Int) async {
        // An invite made from somewhere else is asked for first; offline, what this Mac knows decides.
        if coordinator?.roomCrewAsked == true, let id = QuestionsService.shared.libraryRowID {
            _ = await RoomDeadline.finish(within: 4) { await CrewInviteClient.shared.watch(id) }
        }
        guard let c = coordinator, c.roomIsOpen, mine == opening, !switchOn else { return }
        let ending = RoomWebOff.ending(madeForWeb: madeForWeb == mine, helpersInvited: helpersInvited,
                                       laptopAsked: c.roomLaptopAsked, questionsOn: c.roomQuestionsOn)
        guard ending != .keep else { return }
        madeForWeb = nil
        c.roomCrewAsked = false
        if ending == .end { c.closeRoomServices(reason: RoomWebOff.closeReason) }
    }

    /// The network is back, or the Mac woke: both held calls are made again at once.
    private func wake() {
        link.wake()
        helpers.wake()
    }

    private func saySomething(_ words: String) {
        guard let coordinator else { return }
        LiveRoomStore.shared(coordinator).saying.sayBriefly(words)
    }

    static func opened(_ coordinator: CoordinatorController) {
        let beside = coordinator.webBeside ?? RoomWebBeside(coordinator)
        coordinator.webBeside = beside
        beside.follow()
    }

    /// App quit: said once, and waited for a second at most.
    func quit() async {
        guard let said = link.goodbye() else { return }
        _ = await RoomDeadline.finish(within: 1) { await said.value }
    }

    private func follow() {
        opening += 1
        switchWasOn = true
        since = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        wasUp = false
        guard timer == nil else { return }
        kick.attach()
        let made = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        // Common modes: an open menu or a dialog does not take the room off the web.
        RunLoop.main.add(made, forMode: .common)
        timer = made
    }

    private func tick() {
        link.beat()
        helpers.beat()
        followSwitch()
        followControls()
        guard coordinator?.roomIsOpen != true else { return }
        timer?.invalidate()
        timer = nil
        kick.detach()
    }

    // MARK: RoomWebHost

    var webFacts: RoomWebFacts {
        var facts = RoomWebFacts()
        let account = AccountStore.shared
        facts.account = account.isSignedIn ? account.token : nil
        guard let c = coordinator, c.roomIsOpen else { return facts }
        wasUp = wasUp || c.roomIsLive
        guard wasUp else { return facts }
        facts.opening = opening
        facts.since = since
        // No room on screen yet: nothing is told until its switch can be read.
        facts.allowed = LiveRoomStore.shared(c).current.map { $0.room.webControl != false } ?? false
        facts.name = c.className
        facts.recording = !c.isRecording ? .off : c.isRecordingPaused ? .paused : .on
        facts.recordingMs = Int((c.recordingElapsed() ?? 0) * 1000)
        // You, guests, laptops and helpers. Your own web console is you, and is not among them.
        let here = c.roomPeopleHere
        facts.people = 1 + here.guests.count + here.laptops.count + here.helpers.count
        facts.session = readySession
        if RoomsSurface.isOn {
            facts.saved = RoomCardBeside.of(LiveRoomStore.shared(c)).openRoomOnWeb
            // For the room\u{2019}s own link: only with a call somebody may join.
            if let room = LiveRoomStore.shared(c).current?.room, room.ownLink != nil {
                facts.saved = room.id.uuidString
                facts.linkOnly = !facts.allowed
                if room.remotePeople != .nobody, c.roomMeetingIsOpen { facts.join = c.zoomChatClient.meetingInvite()?.joinURL }
            }
        }
        return facts
    }

    private var readySession: String {
        guard let c = coordinator, c.roomCrewAsked, !c.roomServicesClosing, CoHostService.shared.panel.ready,
              CoHostService.shared.hasPublished else { return "" }
        return QuestionsService.shared.libraryRowID ?? ""
    }

    var webOwnerHere: Bool {
        coordinator?.roomCrewAsked == true && CoHostService.shared.panel.people.contains(where: \.isOwner)
    }

    func webAllowsOwner(_ allowed: Bool?) { CoHostService.shared.setRoomOwnerAllowed(allowed) }

    func webSayControlled() {
        guard let coordinator else { return }
        LiveRoomStore.shared(coordinator).saying.sayBriefly(RoomWebLink.controlledWords)
    }

    func webLog(_ words: String) { coordinator?.log(words) }

    func webForget(session: String) {
        guard coordinator?.roomCrewAsked == true, QuestionsService.shared.libraryRowID == session else { return }
        QuestionsService.shared.startOverVisit()
    }

    /// The way an invite opens its session (`LiveRoomHelpers`), with nobody invited.
    func webConnect() async -> String? {
        let mine = opening, failed = "Greenroom could not reach the service."
        guard let c = coordinator else { return failed }
        if QuestionsService.shared.problem != nil || CoHostService.shared.panel.problem != nil { c.retryRoomServices() }
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            // The room closed, or another one opened: nothing more is asked of it.
            guard !Task.isCancelled, c.roomIsOpen, mine == opening, switchOn else { return nil }
            if !c.roomCrewAsked { madeForWeb = mine }
            c.askForRoomCrew()
            if c.roomCrewAsked && QuestionsService.shared.isReadyForRow {
                if QuestionsService.shared.libraryRowID == nil,
                   await QuestionsService.shared.ensureLibraryRow(title: c.className) == nil { return failed }
                if !readySession.isEmpty { return nil }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return failed
    }
}

// MARK: - The helper code

extension RoomWebBeside: RoomHelperCodeHost {
    var helperFacts: RoomHelperCodeFacts {
        let web = webFacts
        return RoomHelperCodeFacts(account: web.account, opening: web.opening,
                                   room: web.allowed ? link.heardRoom : nil, off: web.opening != nil && !web.allowed)
    }

    func helperConnect() async -> String? {
        let why = await webConnect()
        if let why { webLog("A helper is waiting: \(why)") }
        return why
    }

    func helperSay(_ words: String) { saySomething(words) }
}

// MARK: - Web presses

extension CoordinatorController {
    /// What the room shows changed: the helpers\u{2019} pages are told now, not on the next beat.
    func roomShownChanged() { webBeside?.followControls() }
}

extension CoordinatorController: RoomWebPressEngine {
    private var roomPresses: RoomActions { LiveRoomStore.shared(self).actions }
    var webCameraIsOff: Bool { cameraIsOff }
    var webMainCamera: String { mainCameraUID ?? "" }
    func webSetCamera(on: Bool) { roomPresses.setCamera(on) }
    func webChooseCamera(_ uid: String) { roomPresses.chooseCamera(uid) }
    func webChooseMic(_ uid: String) { roomPresses.chooseMic(uid) }
}
