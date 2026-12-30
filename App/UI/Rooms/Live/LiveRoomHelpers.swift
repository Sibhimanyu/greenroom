//
//  LiveRoomHelpers.swift
//  Greenroom Rooms
//
//  Inviting someone to help, for the open room: the questions session is opened at the first Send, its account row
//  made (`QuestionsService.ensureLibraryRow`), and the invite sent with `CrewInviteClient`. Nothing is made before
//  Send. The list is read again every 20 seconds while the page is up. What the page holds is the visit's
//  (`RoomHelperState`); what it says is `RoomHelperRules`. What you and a helper write to each other is `RoomHelperChat`\u{2019}s.
//

import AppKit
import Combine

@MainActor final class LiveRoomHelpers {
    private let coordinator: CoordinatorController
    /// The open visit's state, or nil with no room.
    var read: () -> (room: UUID, name: String, state: RoomHelperState)? = { nil }
    var write: (RoomHelperState) -> Void = { _ in }
    var changed: () -> Void = {}

    private let mail: RoomHelperMail
    /// The chat\u{2019}s private conversations with them.
    let talk: RoomHelperChat
    let serviceFiles: RoomServiceFiles
    /// And with each presenter, which they share with you.
    let presenters = RoomPresenterChat(line: PresenterRTC.shared)
    /// Pictures and videos with each presenter: one of the chat's ways.
    let presenterFiles = RoomPresenterFiles(line: PresenterRTC.shared)
    private var here: [CoHostRules.Person] = []
    private var crewWrote: AnyCancellable?
    private var refreshing: Task<Void, Never>?
    /// How long Send waits for the questions session before it says so.
    private static let readyWait: TimeInterval = 20

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        mail = RoomHelperMail(line: coordinator)
        talk = RoomHelperChat(line: coordinator)
        serviceFiles = RoomServiceFiles(line: coordinator)
        talk.file = { [weak serviceFiles] in _ = serviceFiles?.received($0, name: $1) }
        talk.changed = { [weak self] in self?.changed() }
        talk.name = { id in CoHostService.shared.panel.people.first { $0.id == id }?.name }
        presenters.changed = { [weak self] in self?.changed() }
        presenters.hostName = { AccountStore.shared.profile.flatMap(AccountRules.hostName) ?? "Host" }
        presenters.helper = { [weak self] id in
            guard let self, self.coordinator.roomCrewAsked else { return nil }
            return RoomPresenterChat.writer(id, people: CoHostService.shared.panel.people, host: self.presenters.hostName())
        }
        presenterFiles.hostName = { [weak self] in self?.presenters.hostName() ?? "Host" }
        presenterFiles.writer = { [weak self] id in
            self?.presenters.helper(id.hasPrefix("crew:") ? String(id.dropFirst("crew:".count)) : id)
        }
        presenterFiles.crossed = { [weak self] seat, line, mine, from, text, kind, at in
            self?.presenters.noteFile(seat: seat, line: line, mine: mine, from: from, text: text, kind: kind.rawValue, at: at)
        }
        mail.read = { [weak self] in self?.read()?.state.notesForYou }
        mail.write = { [weak self] notes in self?.edit(redraw: false) { $0.notesForYou = notes } }
        mail.changed = { [weak self] in self?.changed() }
        // The Mac has just pulled something new: read now.
        crewWrote = NotificationCenter.default.publisher(for: CrewStore.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.talk.nudge() } }
    }

    private var client: CrewInviteClient { .shared }
    private var rowID: String? { coordinator.roomCrewAsked ? QuestionsService.shared.libraryRowID : nil }
    private var invites: [CrewInviteRules.Invite] { rowID.flatMap { client.plan($0)?.invites } ?? [] }

    private func operatorsTaken(except: [String] = []) -> Int {
        RoomHelperRules.operatorsTaken(
            inRoom: coordinator.roomCrewAsked ? CoHostRules.operatorCount(CoHostService.shared.panel.people) : 0,
            invites: listed, state: read()?.state ?? RoomHelperState(), except: except)
    }

    private var runTaken: String? { RoomHelperRules.runTaken(operatorsHere: operatorsTaken()) }

    private var listed: [RoomHelperInvite] {
        invites.map {
            RoomHelperInvite(id: $0.id, email: $0.email, name: $0.name, canRun: $0.role == CrewInviteRules.roleOperator,
                             state: $0.state, notEmailed: CrewInviteRules.needsHandOver($0), link: client.link(for: $0))
        }
    }

    func page(_ state: RoomHelperState) -> RoomHelperPage {
        var page = RoomHelperPage()
        if !coordinator.roomSignedIn { page.signedOut = RoomPeopleRules.crewSignedOut }
        page.canRun = state.canRun
        page.runTaken = runTaken
        page.problem = state.problem
        page.draft = state.draft
        page.draftVersion = state.draftVersion
        page.rows = pending(state)
        page.taken = invites.filter { $0.state != "revoked" }.map(\.email) + state.outgoing.map(\.email)
        return page
    }

    /// The part of the room's facts that is about helpers.
    func write(into facts: inout RoomScreenFacts, _ state: RoomHelperState) {
        facts.helperRows = pending(state)
        facts.runTaken = runTaken
    }

    /// Who is invited and not in yet.
    func pending(_ state: RoomHelperState) -> [RoomInvitedRow] {
        RoomHelperRules.rows(listed, state: state, runTaken: runTaken)
    }

    /// Someone may still arrive, so the list is read again with no page up too.
    var isWaiting: Bool { RoomHelperRules.isWaiting(listed) }

    func wire(_ a: inout RoomActions) {
        a.sendInvite = { [weak self] in self?.send($0) }
        // No redraw: the field holds what it shows.
        a.helperTyped = { [weak self] typed in
            guard let self else { return }
            self.edit(redraw: false) { $0.draft = typed }
        }
        a.helperCopyLink = { [weak self] in self?.copy($0) }
        a.helperSendAgain = { [weak self] in self?.sendAgain($0) }
        a.helperWithdraw = { [weak self] in self?.withdraw($0) }
        a.helperChange = { [weak self] in self?.change($0, canRun: $1) }
        a.helperNoteOK = { [weak self] id in self?.edit { $0.notesForYou.ok(id) } }
    }

    /// Every beat: what helpers wrote you. The list is kept fresh while the page is up.
    func follow(pageIsUp: Bool) {
        listen()
        guard pageIsUp else {
            refreshing?.cancel()
            refreshing = nil
            return
        }
        guard refreshing == nil else { return }
        refreshing = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if let self, let id = self.rowID {
                    await self.client.watch(id)
                    self.changed()
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    private func listen() {
        guard let open = read() else {
            talk.forget()
            return here = []
        }
        // Before anything can be written to this visit.
        let visit = open.state.talk ?? UUID()
        if open.state.talk == nil { edit(redraw: false) { $0.talk = visit } }
        talk.open(visit)
        guard coordinator.roomCrewAsked else { return here = [] }
        talk.follow(now: ProcessInfo.processInfo.systemUptime)
        let panel = CoHostService.shared.panel
        // Somebody came or went: their invite is no longer waiting.
        if panel.people.map(\.id) != here.map(\.id), let id = rowID {
            Task { @MainActor [weak self] in
                await self?.client.watch(id)
                self?.changed()
            }
        }
        here = panel.people
    }

    private func edit(redraw: Bool = true, _ body: (inout RoomHelperState) -> Void) {
        guard var state = read()?.state else { return }
        body(&state)
        write(state)
        if redraw { changed() }
    }

    /// Only for the visit that asked.
    private func edit(_ token: UUID?, _ body: (inout RoomHelperState) -> Void) {
        guard read()?.state.token == token else { return }
        edit(body)
    }

    private func send(_ typed: String) {
        guard coordinator.roomSignedIn, var state = read()?.state else { return }
        let parsed = CrewInviteRules.parseEmails(typed)
        if let why = CrewInviteRules.badEmailsLine(parsed.bad) ?? (parsed.good.isEmpty ? RoomHelperRules.typeAnEmail : nil) {
            state.draft = typed
            state.problem = why
            write(state)
            return changed()
        }
        // Never invited as something else than the page says.
        let canRun = state.canRun
        let known = Set((listed.filter(\.isLive).map(\.email) + state.outgoing.map(\.email)).map { $0.lowercased() })
        let more = Set(parsed.good.map { $0.lowercased() }).subtracting(known).count
        if canRun, let why = RoomHelperRules.cannotRun(more, taken: operatorsTaken()) {
            state.draft = typed
            state.problem = why
            write(state)
            return changed()
        }
        let fresh = state.send(typed, to: parsed.good, invites: listed)
        write(state)
        changed()
        guard !fresh.isEmpty else { return }
        deliver(fresh, canRun: canRun, token: state.token)
    }

    private func deliver(_ emails: [String], canRun: Bool, token: UUID?) {
        if QuestionsService.shared.problem != nil || CoHostService.shared.panel.problem != nil {
            coordinator.retryRoomServices()
        }
        let role = RoomHelperRules.role(
            canRun: canRun, runTaken: RoomHelperRules.runTaken(operatorsHere: operatorsTaken(except: emails)))
        Task { @MainActor [weak self] in await self?.invite(emails, role: role, token: token) }
    }

    private func invite(_ emails: [String], role: String, token: UUID?) async {
        let failed = { [weak self] in _ = self?.edit(token) { $0.finished(asked: emails, failed: emails) } }
        let deadline = Date().addingTimeInterval(Self.readyWait)
        while true {
            guard read()?.state.token == token else { return }
            // Idempotent: it opens what is not open yet, once the room is up and the last room's services have gone.
            coordinator.askForRoomCrew()
            if coordinator.roomCrewAsked && QuestionsService.shared.isReadyForRow { break }
            if Date() > deadline { return failed() }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let name = read()?.name
        guard let id = await QuestionsService.shared.ensureLibraryRow(title: name) else { return failed() }
        guard read()?.state.token == token else { return }
        await client.watch(id)
        guard read()?.state.token == token else { return }
        let added = await client.invite(emails, role: role, to: id)
        edit(token) { $0.finished(asked: emails, failed: added.failed) }
    }

    private func copy(_ invite: String) {
        guard let found = invites.first(where: { $0.id == invite }), let link = client.link(for: found) else { return }
        roomsCopy(link)
        edit { $0.copied = invite }
    }

    private func sendAgain(_ invite: String) {
        guard let state = read()?.state else { return }
        // One that never went: it is asked for again from the start.
        if let one = state.outgoing.first(where: { RoomHelperOutgoing.id($0.email) == invite }) {
            guard one.failed else { return }
            if one.canRun, let why = RoomHelperRules.runTaken(operatorsHere: operatorsTaken(except: [one.email])) {
                return edit { $0.notes[invite] = why }
            }
            edit { state in
                if let at = state.outgoing.firstIndex(of: one) { state.outgoing[at].failed = false }
                state.notes[invite] = nil
            }
            return deliver([one.email], canRun: one.canRun, token: state.token)
        }
        guard let id = rowID, let token = state.token, !state.resending.contains(invite) else { return }
        // A link that ran out held no place: sent again it would take one.
        if let found = invites.first(where: { $0.id == invite }), found.role == CrewInviteRules.roleOperator,
           let why = RoomHelperRules.runTaken(operatorsHere: operatorsTaken(except: [found.email])) {
            return edit { $0.notes[invite] = why }
        }
        edit { $0.notes[invite] = nil; $0.copied = nil; $0.resending.insert(invite) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let fresh = await self.client.resend(sessionID: id, inviteID: invite)
            guard self.read()?.state.token == token else { return }
            let why = self.client.problem
            self.edit(token) {
                $0.resending.remove(invite)
                if let fresh {
                    // Still not emailed: the row says so itself, and offers the new link.
                    guard !CrewInviteRules.needsHandOver(fresh) else { return }
                    $0.sentAt[invite] = Date()
                    $0.notes[invite] = RoomHelperRules.saidSentAgain
                } else {
                    $0.notes[invite] = RoomHelperRules.notSentAgainWords(why)
                }
            }
        }
    }

    /// The service takes the same email again with another role, and sends them a new link.
    private func change(_ invite: String, canRun: Bool) {
        guard let id = rowID, let token = read()?.state.token, let found = invites.first(where: { $0.id == invite }) else { return }
        edit { $0.notes[invite] = nil; $0.resending.insert(invite) }
        if canRun, let why = RoomHelperRules.runTaken(operatorsHere: operatorsTaken(except: [found.email])) {
            return edit { $0.resending.remove(invite); $0.notes[invite] = why }
        }
        let role = RoomHelperRules.role(canRun: canRun, runTaken: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let added = await self.client.invite([found.email], role: role, to: id)
            self.edit(token) {
                $0.resending.remove(invite)
                if added.failed.isEmpty { $0.sentAt[invite] = Date() }
                $0.notes[invite] = added.failed.isEmpty ? RoomHelperRules.saidSentAgain : RoomHelperRules.notChanged
            }
        }
    }

    private func withdraw(_ invite: String) {
        guard let state = read()?.state else { return }
        if state.outgoing.contains(where: { RoomHelperOutgoing.id($0.email) == invite }) {
            return edit { $0.outgoing.removeAll { RoomHelperOutgoing.id($0.email) == invite } }
        }
        guard let id = rowID, let token = state.token else { return }
        edit { $0.withdrawing.insert(invite) }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let done = await self.client.revoke(sessionID: id, inviteID: invite)
            self.edit(token) {
                $0.withdrawing.remove(invite)
                $0.notes[invite] = done ? nil : RoomHelperRules.notWithdrawn
            }
        }
    }
}

extension RoomHelperChat: RoomHelperChatSource {}
