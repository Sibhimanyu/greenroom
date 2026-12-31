//
//  CoordinatorController+RoomLink.swift
//  Greenroom Rooms
//
//  The room's own meeting (App/Zoom/RoomGuestLink.swift) on the coordinator. `prepareRoomMeeting()`
//  (CoordinatorController.swift) is the one way to get "the meeting to host for this room"; it starts nothing.
//  Nothing here logs a link or a passcode.
//
import CryptoKit
import Foundation

/// The saved rooms, as far as links go. The live store owns rooms.json and sets this.
@MainActor
struct RoomLinkKeeper {
    var openRoom: () -> UUID?
    var room: (UUID) -> (name: String, link: RoomGuestLink?)?
    var save: (UUID, RoomGuestLink?) -> Void
    /// The personal meeting link the room goes by now, nil while it goes by its own.
    var personal: (UUID) -> RoomGuestLink? = { _ in nil }
    /// The same link, read again.
    var savePersonal: (UUID, RoomGuestLink) -> Void = { _, _ in }
    /// The account no longer has it: the room is back on its own link, and stays there.
    var dropPersonal: (UUID) -> Void = { _ in }
    /// The room\u{2019}s own link until the room is next opened. The choice is kept.
    var holdOwn: (UUID) -> Void = { _ in }
}

/// What is known of the personal meeting while the app runs.
@MainActor
private enum RoomPersonalState {
    static var found: RoomGuestLink?
    static var looking = false
    /// Why the call was not started on it: asked about once.
    static var block: RoomPersonalBlock?
    static var opening = RoomPersonalOpening()
    /// The personal number the call now being made or up is on. Nil on the room\u{2019}s own link.
    static var inCall: Int64?
    /// Every personal number seen: none of them is ever renamed, changed or deleted here.
    static var numbers: Set<Int64> = []
}

/// What the last join or two heard (night 3): one request for one question.
@MainActor
private enum RoomCallReads {
    static let memo = RoomCallMemo()
}

extension ZoomRESTAccess: RoomMeetingService {
    /// Who makes this route's meetings, as a digest: a link from another account is not ours to start.
    var roomAccount: String {
        let who: String
        switch self {
        case .signedIn(let user): who = "user|\(user.profile?.accountID ?? "")|\(user.profile?.email ?? "")"
        case .ownApps(let account, _, _): who = "apps|\(account)"
        }
        return SHA256.hash(data: Data(who.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

extension CoordinatorController {

    /// Every road to a room's link takes its turn here: opening, copying, "Make a new link" and the one link's address.
    static let roomLinkTurns = RoomLinkTurns()

    /// The room's meeting, found or made and saved with the room.
    private func findRoomLink(_ id: UUID, _ meetings: RoomMeetings) async throws -> (link: RoomGuestLink, replaced: Bool) {
        try await Self.roomLinkTurns.take(id.uuidString) { [weak self] in
            // Read in turn: what the one before saved is what is found.
            guard let self, let keeper = self.roomLinks, let room = keeper.room(id) else {
                throw ZoomServerToServerError.unexpectedResponse
            }
            let found = try await meetings.link(name: room.name, stored: room.link)
            // Saved before anything else can fail, so a second try does not make a second one.
            keeper.save(id, found.link)
            return found
        }
    }

    private var roomMeetings: RoomMeetings? {
        loadSecretsIfNeeded()
        return zoomAccess.map {
            RoomMeetings(service: remembering($0), account: $0.roomAccount, protected: RoomPersonalState.numbers)
        }
    }

    private func remembering(_ access: ZoomRESTAccess) -> RoomRememberingService {
        RoomCallReads.memo.log = { [weak self] in self?.log($0) }
        return RoomRememberingService(base: access, account: access.roomAccount, memo: RoomCallReads.memo,
                                      warm: { await access.warm() })
    }

    // MARK: Ahead of the join

    /// The meeting\u{2019}s settings, what is running and the host key, asked side by side. Reads only.
    func readRoomCallAhead() async {
        loadSecretsIfNeeded()
        guard !Task.isCancelled, let access = zoomAccess, let keeper = roomLinks, let id = keeper.openRoom(),
              let room = keeper.room(id) else { return }
        let stored = personalInForce(id) ?? room.link
        // Another account\u{2019}s link is replaced, not read.
        await remembering(access).readAhead(stored.flatMap { $0.account == access.roomAccount ? $0 : nil },
                                            hostKey: { try await access.fetchZAK() })
    }

    func forgetRoomCallReads(cancel: Bool) {
        RoomCallReads.memo.forget({ $0.hasPrefix(RoomRememberingService.reads) }, cancel: cancel)
        RoomCallReads.memo.forgetUnanswered()
    }

    func forgetRoomHostKey() {
        RoomCallReads.memo.forget { $0.hasPrefix("key ") }
    }

    /// "Record to computer files", which the participants\u{2019} sound needs: asked at most every ten minutes.
    /// Never holds the call up for more than 4 s.
    func ensureRoomLocalRecording() async {
        guard roomIsOpen, let access = zoomAccess else { return }
        await access.warm()
        let began = Date()
        _ = try? await RoomCallReads.memo.once("recording \(access.roomAccount)", "recording setting",
                                               life: RoomCallPrepRules.recordingLife) { [weak self] () -> Bool in
            let answer = try await withStartTimeout(4, step: "Checking the recording setting",
                                                    advice: "Carrying on.") { [weak self] in
                await self?.zoomRecordingSettings.ensureLocalRecording()
            }
            guard let answer, answer else { throw CancellationError() }   // not heard, or off: asked again next time
            return answer
        }
        log(RoomCallTiming.took("recording setting settled", Date().timeIntervalSince(began)))
    }

    /// As `ensureHostVideoBeforeStart`, on what the link\u{2019}s own checks have just read.
    func ensureRoomHostVideo(meetingNumber: String) async {
        guard let id = HostVideoRules.meetingID(meetingNumber), let meetings = roomMeetings else { return }
        do {
            try await withStartTimeout(4, step: "Turning your video on", advice: "Carrying on.") { [weak self] in
                guard HostVideoRules.needsTurningOn(try await meetings.service.meetingDetails(id: id)) else {
                    self?.log(HostVideoRules.alreadyOnLine)
                    return
                }
                try await meetings.service.patchMeeting(id: id, body: HostVideoRules.patchBody)
                self?.log(HostVideoRules.turnedOnLine)
            }
        } catch {
            log(HostVideoRules.failedLine(error.localizedDescription))
        }
    }

    // MARK: The personal meeting link (day 26). Read, hosted and shown: never renamed, changed or deleted.

    private func personalInForce(_ id: UUID) -> RoomGuestLink? {
        let link = roomLinks?.personal(id)
        if let link { RoomPersonalState.numbers.insert(link.meetingID) }
        return link
    }

    /// Somebody is in the open room\u{2019}s call or on their way: its link does not change under them.
    var roomLinkInUse: Bool { roomIsCall || roomIsAddingCall || !roomPeopleHere.isEmpty }

    var openRoomPersonalLink: RoomGuestLink? {
        roomIsOpen ? roomLinks.flatMap { $0.openRoom() }.flatMap(personalInForce) : nil
    }

    func isRoomPersonalMeeting(_ number: String) -> Bool {
        Int64(number).map(RoomPersonalState.numbers.contains) == true
    }

    /// The connected account\u{2019}s, once it has been read. Nil with no account, none on it, or not read yet.
    var roomPersonalLink: RoomGuestLink? {
        guard let found = RoomPersonalState.found, roomMeetings?.account == found.account else { return nil }
        return found
    }

    /// Room settings came up, or a room that uses it: the account is asked.
    func lookUpPersonalLink(for id: UUID?) {
        let meetings = roomMeetings
        // No account, or another one: the room that uses it goes back to its own.
        if let id, let stored = personalInForce(id), meetings?.account != stored.account { losePersonalLink(id) }
        guard let meetings, let access = zoomAccess, !RoomPersonalState.looking else { return }
        RoomPersonalState.looking = true
        Task { @MainActor [weak self] in
            let answer = await meetings.service.personalRoom()
            // Its waiting room is read before anything is shown, so the warning comes before the link goes out.
            var link: RoomGuestLink?
            if case .room(let room, _) = answer { link = await meetings.personalFound(room) }
            RoomPersonalState.looking = false
            guard let self else { return }
            switch answer {
            case .room:
                guard let link else { break }
                RoomPersonalState.found = link
                RoomPersonalState.numbers.insert(link.meetingID)
                if let id, let stored = self.personalInForce(id) {
                    if stored.meetingID != link.meetingID { self.losePersonalLink(id) }
                    else {
                        let now = RoomMeetings.kept(stored, now: link)
                        if now != stored { self.roomLinks?.savePersonal(id, now) }
                    }
                }
            // No number in the answer is no answer: Zoom sends none at times. The room keeps its choice.
            case .noRoom, .missingScope, .failed: break
            }
            self.objectWillChange.send()
        }
    }

    private func losePersonalLink(_ id: UUID) {
        roomLinks?.dropPersonal(id)
        roomLinkSay = RoomMeetings.personalGoneWords
    }

    /// Once: why the call was not started on the personal meeting.
    func takePersonalLinkBlock() -> RoomPersonalBlock? {
        defer { RoomPersonalState.block = nil }
        return RoomPersonalState.block
    }

    // MARK: Whose meeting it is

    /// A room is being opened: nothing of the one before is this one\u{2019}s.
    func forgetPersonalMeeting() {
        endRoomCallPrep(cancel: false)   // a start that failed left it standing
        _ = takePersonalLinkBlock()
        RoomPersonalState.opening.ended()
        RoomPersonalState.inCall = nil
    }

    func joiningRoomMeeting(_ number: String) {
        RoomPersonalState.inCall = Int64(number).flatMap { RoomPersonalState.numbers.contains($0) ? $0 : nil }
    }

    func gotIntoRoomMeeting() {
        if let number = RoomPersonalState.inCall { RoomPersonalState.opening.joined(number) }
    }

    /// The meeting in hand is the personal one and this Mac did not start it: it is left, never ended.
    var roomMayOnlyLeaveTheMeeting: Bool {
        RoomPersonalState.inCall.map { !RoomPersonalState.opening.mayEnd($0) } ?? false
    }

    /// The call is let go of. `ended`: on purpose, so what was ours is nobody\u{2019}s now.
    func letGoOfRoomMeeting(ended: Bool) {
        if ended && RoomPersonalState.inCall != nil { RoomPersonalState.opening.ended() }
        RoomPersonalState.inCall = nil
    }

    /// The room\u{2019}s call on the personal meeting. Nil when the account no longer has it: the room\u{2019}s own is used.
    /// Nothing is made, patched or ended.
    private func personalMeeting(_ id: UUID, _ stored: RoomGuestLink, _ meetings: RoomMeetings)
        async throws -> RoomGuestLink? {
        let now = try await withStartTimeout(30, step: "Getting your personal meeting link",
                                             advice: "Check your internet connection, then try again.") {
            await meetings.personalNow(stored)
        }
        guard var link = now else {
            losePersonalLink(id)
            return nil
        }
        RoomPersonalState.numbers.insert(link.meetingID)
        let state = try await withStartTimeout(20, step: "Checking your personal meeting link",
                                               advice: "Check your internet connection, then try again.") {
            try await meetings.personalState(link)
        }
        switch RoomPersonalState.opening.verdict(link.meetingID, running: state.running) {
        case .join: break
        case .inUse:
            RoomPersonalState.block = .inUse
            throw RoomMeetingError.personalInUse
        case .unknown:
            RoomPersonalState.block = .unknown
            throw RoomMeetingError.personalUnknown
        }
        if state.letsStraightIn == true && link.toldOpen != true {
            link.toldOpen = true
            roomLinkSay = RoomMeetings.personalOpenWords
        } else if state.letsStraightIn == false {
            link.toldOpen = false
        }
        if link != stored { roomLinks?.savePersonal(id, link) }
        return link
    }

    private func noZoomError() -> NSError {
        NSError(domain: "Greenroom", code: 26, userInfo: [NSLocalizedDescriptionKey: zoomRouteMissingText])
    }

    /// The open room's meeting, found or made and saved with the room, with a fresh host key. Throws
    /// `RoomMeetingError.anotherMeetingRunning` rather than ending somebody's meeting.
    func meetingForRoom() async throws -> ZoomServerToServerClient.CreatedMeeting {
        guard let meetings = roomMeetings, let access = zoomAccess else { throw noZoomError() }
        guard let keeper = roomLinks, let id = keeper.openRoom(), keeper.room(id) != nil else { throw noZoomError() }
        if let stored = personalInForce(id), let personal = try await personalMeeting(id, stored, meetings) {
            return try await hostable(personal, meetings, access)
        }
        let (link, replaced) = try await withStartTimeout(30, step: "Getting the room\u{2019}s link",
                                                          advice: "Check your internet connection, then try again.") {
            try await self.findRoomLink(id, meetings)
        }
        if replaced { roomLinkReplaced = true }
        var checked = link
        // Not waited for longer than this: the room opens either way.
        let open = (try? await withStartTimeout(10, step: "Checking the waiting room", advice: "Carrying on.") {
            await meetings.isLeftOpen(&checked)
        }) ?? false
        if checked != link { keeper.save(id, checked) }
        if open && checked.toldOpen != true { roomLinkOpen = true }
        return try await hostable(checked, meetings, access)
    }

    /// The meeting with a fresh host key, unless some other meeting is running.
    private func hostable(_ link: RoomGuestLink, _ meetings: RoomMeetings, _ access: ZoomRESTAccess)
        async throws -> ZoomServerToServerClient.CreatedMeeting {
        if await meetings.anotherIsRunning(than: link.meetingID) { throw RoomMeetingError.anotherMeetingRunning }
        let remembered = remembering(access)
        let zak = try await withStartTimeout(20, step: "Getting your host key",
                                             advice: "Check your account in Settings \u{2192} Connections, then try again.") {
            try await remembered.hostKey { try await access.fetchZAK() }
        }
        guard let url = URL(string: link.joinURL) else { throw ZoomServerToServerError.unexpectedResponse }
        return .init(number: String(link.meetingID), password: link.passcode, startURL: url, zak: zak)
    }

    /// Whether deleting this room's meeting is ours to do, so its link can stop working.
    func roomLinkIsOurs(_ link: RoomGuestLink) -> Bool {
        loadSecretsIfNeeded()
        return zoomAccess?.roomAccount == link.account
    }

    /// The room's guest link, for a room that is not open: the stored one, else one made now.
    func guestLink(for id: UUID) async throws -> String {
        guard let keeper = roomLinks, let room = keeper.room(id) else { throw noZoomError() }
        if let stored = personalInForce(id) {
            if let meetings = roomMeetings, let now = await meetings.personalNow(stored) {
                if now != stored { keeper.savePersonal(id, now) }
                return now.joinURL
            }
            losePersonalLink(id)
        }
        if let link = room.link, !link.account.isEmpty, roomMeetings.map({ $0.account == link.account }) ?? true {
            return link.joinURL
        }
        guard let meetings = roomMeetings else { throw noZoomError() }
        var (link, _) = try await findRoomLink(id, meetings)
        _ = await meetings.isLeftOpen(&link)   // the host is told when the room opens
        keeper.save(id, link)
        return link.joinURL
    }

    /// Why a link could not be made, in plain words that name no service.
    func roomLinkProblem(_ error: Error) -> String {
        loadSecretsIfNeeded()
        if zoomAccess == nil { return "Connect your Zoom account in Settings to make a room link." }
        if error is URLError || !NetworkPathWatch.shared.isOnline {
            return "No network. The room link can\u{2019}t be made right now."
        }
        return "The room link couldn\u{2019}t be made. Try again in a moment."
    }

    /// Zoom would not start the stored meeting because it is gone: the next `meetingForRoom` makes another.
    func markRoomLinkRefused() {
        forgetRoomCallReads(cancel: false)   // what was read of it is not true
        guard let keeper = roomLinks, let id = keeper.openRoom() else { return }
        // Never "gone, so make another" for the personal meeting: the room\u{2019}s own is used for this visit.
        if personalInForce(id) != nil {
            keeper.holdOwn(id)
            roomLinkSay = RoomMeetings.personalFailedWords
            return
        }
        guard var link = keeper.room(id)?.link else { return }
        link.account = ""
        keeper.save(id, link)
    }

    /// Room settings, "Make a new link": the old one stops working. False when the old meeting could not be deleted
    /// (no permission, or another account's) and so still opens.
    @discardableResult
    func makeNewRoomLink(_ id: UUID) async throws -> Bool {
        guard let meetings = roomMeetings, let keeper = roomLinks, keeper.room(id) != nil else { throw noZoomError() }
        // In the same turn as any other: a room opening meanwhile finds the new one, never saves the old one over it.
        let old: RoomGuestLink? = try await Self.roomLinkTurns.take(id.uuidString) {
            guard let room = keeper.room(id) else { return nil }
            var link = try await meetings.make(room.name)
            _ = await meetings.isLeftOpen(&link)
            keeper.save(id, link)
            return room.link
        }
        guard let old else { return true }
        let gone = await meetings.delete(old)
        if !gone { log("The room\u{2019}s old meeting could not be deleted, so it was kept.") }
        return gone
    }

    func renameRoomMeeting(_ link: RoomGuestLink, to name: String) {
        guard let meetings = roomMeetings else { return }
        Task { await meetings.rename(link, to: name) }
    }

    func deleteRoomMeeting(_ link: RoomGuestLink) {
        guard let meetings = roomMeetings else { return }
        Task { @MainActor [weak self] in
            if await !meetings.delete(link) {
                self?.log("The deleted room\u{2019}s meeting could not be deleted, so it was kept.")
                self?.roomLinkSay = RoomMeetings.oldLinkStaysWords
            }
        }
    }
}
