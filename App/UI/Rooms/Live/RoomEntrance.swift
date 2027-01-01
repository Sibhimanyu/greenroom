//
//  RoomEntrance.swift
//  Greenroom Rooms
//
//  The door of the open room: who is let in, the guests who are added in place, and what a press on a person does.
//  What it remembers is the visit's (`RoomVisitState`: door, guests, guestsWhy). Foundation only, so the tests drive
//  it with a fake (`RoomEntranceEngine.swift`).
//

import Foundation

@MainActor final class RoomEntrance {
    let engine: RoomEntranceEngine
    let visit: RoomVisit

    var redraw: () -> Void = {}
    /// `redraw` once this long has gone by, whether or not anything else changes.
    var lookAgain: (TimeInterval) -> Void = { _ in }
    /// The room, with the phone's pairing sheet over it.
    var showPairing: () -> Void = {}
    /// The link a presenter's laptop is given, once there is a code.
    var presentLink: () -> String? = { nil }
    /// The room as it was last drawn.
    var shown: () -> RoomModel? = { nil }
    var accountReady: () -> Bool = { false }
    var online: () -> Bool = { true }
    var copy: (String) -> Void = { _ in }
    /// The page to the room, its other cards put away.
    var showAddPage: () -> Void = {}
    var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
    /// The call's people, read again.
    var readCall: () -> Void = {}
    var writeTo: (String) -> Void = { _ in }
    /// A private message in the call\u{2019}s chat to one row; false when it did not go.
    var tell: (_ person: String, _ text: String) -> Bool = { _, _ in false }
    /// A private message on a helper\u{2019}s page, by their seat.
    var tellPage: (_ crew: String, _ text: String) -> Void = { _, _ in }
    /// A line that goes by itself.
    var sayBriefly: ((String) -> Void)?
    /// Roles asked to be changed, said on the page once the change is in: seat to role, for one opening.
    private var roleChanges: (room: UUID?, wanted: [String: RoomRole]) = (nil, [:])
    var openChat: () -> Void = {}
    var laptop: (Int, RoomPersonMenu) -> Void = { _, _ in }
    var showOnly: (UInt32) -> Void = { _ in }
    /// The last presenter refused because every place is taken: said in place of "Couldn\u{2019}t let them in".
    private var presentersFull = false

    init(engine: RoomEntranceEngine, visit: RoomVisit) {
        self.engine = engine
        self.visit = visit
    }

    var canAct: Bool { visit.openID != nil && engine.roomFacts.isUp }

    func toast(_ words: String) { visit.state.toast = RoomToast(text: words, button: "OK") }

    // MARK: Guests

    var guest: RoomPeopleRules.Guest {
        RoomPeopleRules.guest(isCall: engine.roomFacts.isCall, accountReady: accountReady(),
                              recording: engine.roomTakeUnderWay,
                              addsWhileRecording: RoomPeopleRules.addsGuestWhileRecording(.standard))
    }

    /// A guest was chosen. Going back from the page does not undo it: what is missing is waited for.
    func addGuest() {
        if !visit.state.guests.canTry && !visit.state.guests.inFlight { visit.state.guests = .wanted(thenRecord: false) }
        joinGuests()
    }

    /// The room's own meeting is hosted into the open room: the first guest, Try again, or Bring guests back.
    func joinGuests() {
        guard canAct, !visit.state.guests.inFlight, !engine.roomIsAddingCall, engine.attachStillWanted,
              let id = visit.openID else { return }
        switch RoomPeopleRules.join(visit.state.guests, guest) {
        case .nothing:
            break   // waited for quietly
        case .say(let why):
            toast(why)
        case .showGuestPage:
            // A press on a line says what is missing.
            showAddPage()
            visit.state.add = .participant
            visit.state.linkCopied = false
        case .linked:
            visit.state.guests = .none
        case .add:
            visit.state.guestsWhy = nil
            let trying = visit.state.guests.attempting
            visit.state.guests = trying
            engine.addCallToRoom { [weak self] why in
                guard let self, self.visit.isStillOpen(id) else { return }
                self.visit.state.guests = trying.ended(joined: why == nil)
                if why != nil { self.engine.oneLinkCallFailed() }   // step 20 L: nobody is moved
                if why == nil { RoomChanger.press(.guests(true), in: id, of: self.visit) }
                // The same call again: whoever was in it has to open the link once more.
                if why == nil && trying == .comingBack { (self.visit.state.callAgain, self.visit.state.linkCopied) = (true, false) }
                // Another meeting is live on the account is said as it is, and that meeting is left alone.
                self.visit.state.guestsWhy = why.map {
                    let plain = RoomPeopleRules.whyNoGuests($0, online: self.online(), accountReady: self.accountReady(),
                                                            plain: self.engine.roomPlainGuestWords)
                    return trying == .comingBack ? RoomCallWords.whyNotRestarted($0, plain: plain) : plain
                }
                if trying.thenRecord && !self.engine.roomFacts.isRecording { self.engine.recordTake() }
                self.redraw()
            }
        }
    }

    /// What a page or a take was waiting for has arrived (the room came up, an account, the sign-in): carry on.
    func carryOnWaiting(_ room: SavedRoom) {
        prepareEarly(room)
        guard canAct else { return }
        sayRoleChanges()
        if case .wanted = visit.state.guests { joinGuests() }
        guard engine.roomSignedIn else { return }
        // Asked for, but stopped since (27 Dec: "Getting the code." for ever): asked again.
        if visit.state.add == .presenter && !(engine.roomLaptopAsked && engine.roomLaptopServed) { engine.askForRoomLaptop() }
        if RoomPeopleRules.opensQuestionsLate(recording: engine.roomFacts.isRecording, questionsOn: room.questionsOn,
                                              signedIn: true, openedAlready: engine.roomAudienceHadCode,
                                              serviceTakesAnytime: engine.roomQuestionsTakeAnytime) {
            engine.openRoomQuestionsIfWanted(rolling: false)
        }
    }

    /// Before the room is up: a call it will start is got ready beside its picture. Participants turned off before
    /// then, or the room closing: what was read is dropped.
    private func prepareEarly(_ room: SavedRoom) {
        let facts = engine.roomFacts
        guard !facts.isUp else { return }
        let participants = room.remotePeople != .nobody
        if !participants || visit.openID == nil { return engine.forgetRoomCallPrep() }
        if RoomCallPrepRules.prepares(isOpen: facts.isOpen, isUp: facts.isUp, closing: visit.openID == nil,
                                      participants: participants, oneLink: engine.oneLinkIsInUse,
                                      accountReady: accountReady(), online: online()) {
            engine.prepareRoomCall()
        }
    }

    // MARK: The door

    /// Lets someone in, or refuses them ("Turn away"). "Not now" does neither.
    @discardableResult
    func answer(_ knock: String, allow: Bool) -> Bool {
        // Someone who came with the helper code: a role is chosen on the card, or it is Not now.
        if knock.hasPrefix(RoomHelperCodeRules.knockStart) {
            if !allow { answerHelper(knock, nil) }
            return !allow
        }
        if allow && visit.state.lettingIn.has(knock) { return true }
        let atTheDoor = (shown()?.knocks ?? []) + (shown()?.waiting ?? [])
        let name = atTheDoor.first(where: { $0.id == knock })?.name
        if allow, let name { _ = startLettingIn(knock, name) } else if !allow { visit.state.lettingIn.forget(knock) }
        // Let in from Waiting, they stay there until they arrive or it fails (`lettingIn`).
        if !allow || shown()?.waiting.contains(where: { $0.id == knock }) != true { visit.state.door.answered(knock) }
        if let name {
            if allow { visit.state.door.welcomed(name); visit.state.trouble.letIn(name); visit.state.straightIn.welcomed(knock, name) } else { visit.state.door.refused(name) }
        }
        var done = true
        func failed(_ words: String?) { visit.state.lettingIn.refused(knock, words: words ?? RoomHelperCodeRules.couldNotLetIn) }
        switch engine.answerDirectKnock(knock, allow: allow) {   // step 20 L
        case .done:
            redraw()
            return true
        case .needsCall:
            addGuest()
            if case .add = guest {} else if !engine.roomFacts.isCall { engine.oneLinkCallFailed() }
            redraw()
            return true
        case .notOurs: break
        }
        switch RoomDoor.way(knock) {
        case (.call, let key)?:
            guard let id = UInt32(key) else { done = false; break }
            if allow { done = engine.admitToCall(id) } else { engine.turnAwayFromCall(id) }
            if !done { failed(name.flatMap { RoomLetAll.said(failed: [$0]) }) }
            readCall()
        case (.laptop, let key)?:
            engine.answerRoomLaptop(key, allow: allow) { [weak self] full in
                done = false
                guard let self else { return }
                self.presentersFull = full
                if let words = full ? RoomLetAll.presentersFull : RoomLetAll.said(failed: name.map { [$0] } ?? []) {
                    failed(words)
                    self.toast(words)
                    self.redraw()
                }
            }
        case (.helper, let key)?: engine.admitRoomCrew(key, allow: allow)   // what they can do is changed in People
        case (.direct, _)?, nil:
            break   // the one link has answered for its own
        }
        redraw()
        return done
    }

    /// One "Let in". Refused by the call, it says what "Let all in" says; the card stays.
    private func letIn(_ knock: String) {
        let name = ((shown()?.knocks ?? []) + (shown()?.waiting ?? [])).first { $0.id == knock }?.name
        // A presenter\u{2019}s laptop has said why itself.
        guard !answer(knock, allow: true), !knock.hasPrefix(RoomHelperCodeRules.knockStart), !knock.hasPrefix("laptop:"),
              let words = RoomLetAll.said(failed: name.map { [$0] } ?? []) else { return }
        toast(words)
        redraw()
    }

    private func answerHelper(_ knock: String, _ role: RoomRole?) {
        guard let parts = RoomHelperCodeRules.parts(of: knock) else { return }
        engine.roomHelperCode?.answer(person: parts.person, ask: parts.ask, role: role)
        redraw()
    }

    private func newHelperCode() {
        ask(RoomAskFirst.newHelperCode) { [weak self] in
            self?.engine.roomHelperCode?.newCode()
            self?.redraw()
        }
        redraw()
    }

    /// "Let all in": only those listed when it was pressed. One that fails is named and the rest still come.
    private func letAll(_ listed: [String]) {
        var failed: [String] = []
        presentersFull = false
        // More than may come directly is the line's to sort out: the rest keep their place and come by the call.
        for knock in RoomLetAll.asked(listed, of: shown()?.knocks ?? []) where !answer(knock.id, allow: true) {
            failed.append(knock.name)
        }
        if let words = presentersFull ? RoomLetAll.presentersFull : RoomLetAll.said(failed: failed) { toast(words) }
        redraw()
    }

    // MARK: A person

    private func press(on person: String, _ entry: RoomPersonMenu) {
        if let why = shown()?.people.first(where: { $0.id == person })?.unavailable(entry) {
            toast(why)
            return redraw()
        }
        let kinds = ["zoom:", "direct:", "laptop:", "crew:", "joining:", "away:", "moving:"]
        let name = shown()?.people.first { $0.id == person }?.name
        if entry == .remove, let name {
            // Without one of these in front, it is your own phone: it goes only with a yes too.
            // Or one that came by the room's page as your second camera.
            let device = !kinds.contains(where: person.hasPrefix)
                || (person.hasPrefix("direct:") && shown()?.people.first { $0.id == person }?.isYourDevice == true)
            ask(RoomAskFirst.remove(name, device: device)) { [weak self] in
                // The box stays up while people come and go, and a laptop\u{2019}s place is given to the next one.
                guard self?.shown()?.people.contains(where: { $0.id == person && $0.name == name }) == true else {
                    self?.redraw()
                    return
                }
                self?.visit.state.person = nil
                self?.remove(person, name: name, device: device)
            }
            return redraw()
        }
        if helperPress(person, entry) { return redraw() }
        if entry == .showOnly {
            let id = person.hasPrefix("zoom:") ? UInt32(person.dropFirst("zoom:".count))
                : engine.oneLinkID(String(person.dropFirst("direct:".count)))
            if let id { showOnly(id) }
            return redraw()
        }
        act(on: person, entry)
    }

    /// The yes has been given.
    private func remove(_ person: String, name: String, device: Bool) {
        if !device {
            visit.state.door.refused(name)
            visit.state.trouble.removed(name)
        }
        // Somebody with a link or a seat loses that too: the service ends the seat with the link.
        if let presence = shown()?.people.first(where: { $0.id == person })?.presence, presence.picked {
            engine.roomHelperCode?.unpick(presence.ref)
            if person.hasPrefix("crew:") { return redraw() }
        }
        act(on: person, .remove)
    }

    // MARK: Somebody in the call made a Moderator or an Operator

    /// True when the press was about somebody\u{2019}s role and has been seen to.
    private func helperPress(_ person: String, _ entry: RoomPersonMenu) -> Bool {
        let row = shown()?.people.first { $0.id == person }
        let presence = row?.presence
        switch entry {
        case .makeOperator, .makeModerator:
            let role: RoomRole = entry == .makeOperator ? .operatorRole : .moderator
            if person.hasPrefix("crew:") {
                changeRole(String(person.dropFirst("crew:".count)), to: role)
            } else if presence?.role != nil, let seat = presence?.crewID {
                changeRole(seat, to: role)
            } else {
                pick(row, role)
            }
        case .sendLinkAgain:
            if let role = presence?.sent { pick(row, role) }
        case .takeBack, .makeParticipant:
            if let presence { engine.roomHelperCode?.unpick(presence.ref) }
        default:
            return false
        }
        return true
    }

    private func changeRole(_ seat: String, to role: RoomRole) {
        if roleChanges.room != visit.openID { roleChanges = (visit.openID, [:]) }
        roleChanges.wanted[seat] = role
        engine.setRoomCrew(seat, operator: role == .operatorRole)
    }

    private func sayRoleChanges() {
        guard roleChanges.room == visit.openID, !roleChanges.wanted.isEmpty else { return }
        for person in shown()?.people ?? [] {
            let seat = person.presence?.crewID
                ?? (person.id.hasPrefix("crew:") ? String(person.id.dropFirst("crew:".count)) : nil)
            guard let seat, let role = person.helperRole, roleChanges.wanted[seat] == role else { continue }
            roleChanges.wanted[seat] = nil
            tellPage(seat, RoomPickRules.roleNote(role))
        }
    }

    private func pick(_ row: RoomPerson?, _ role: RoomRole) {
        guard canAct, let row, let ref = row.presence?.ref, let room = shown()?.room.name, let id = visit.openID else { return }
        let made: (String?, String?) -> Void = { [weak self] link, why in
            guard let self, self.visit.isStillOpen(id) else { return }
            guard let link else {
                self.toast(why ?? RoomPickRules.notMade)
                return self.redraw()
            }
            // Found again by who they are: a rejoin gives them another row.
            let now = self.shown()?.people.first { $0.presence?.ref == ref }?.presence?.callID
            if now.map({ self.tell($0, RoomPickRules.message(role: role, room: room, link: link)) }) != true {
                self.copy(link)
                self.toast(RoomPickRules.notSent)
            }
            self.redraw()
        }
        if engine.roomHelperCode?.pick(ref: ref, name: row.name, role: role, done: made) != true {
            toast(RoomPickRules.notMade)
        }
    }

    /// Confirmed on the web page: the same removal, with no question here.
    private func removeConfirmed(_ person: String) {
        guard let name = shown()?.people.first(where: { $0.id == person && $0.menu?.contains(.remove) == true })?.name
        else { return }
        if visit.state.person == person { visit.state.person = nil }
        remove(person, name: name, device: false)
    }

    private func act(on person: String, _ entry: RoomPersonMenu) {
        if entry == .message, person.hasPrefix("direct:") || person.hasPrefix("laptop:") {
            openChat()
            writeTo(person)
            return redraw()
        }
        // A guest\u{2019}s screen is shown as a laptop\u{2019}s is, by the same hand.
        if entry == .showScreen, person.hasPrefix("direct:"), let id = engine.oneLinkID(String(person.dropFirst("direct:".count))) {
            laptop(Int(id), entry)
            return redraw()
        }
        if engine.actOnOneLink(person, entry) {   // step 20 L
            if person.hasPrefix("direct:"), entry == .askUnmute || entry == .askVideo { sayAsked(person, entry, done: true) }
            return redraw()
        }
        if person.hasPrefix("zoom:"), let id = UInt32(person.dropFirst("zoom:".count)) {
            switch entry {
            case .mute: engine.muteInCall(id)
            case .askUnmute, .stopVideo, .askVideo: ask(id, person, entry)
            case .message:
                openChat()
                writeTo(person)
            case .remove: engine.removeFromCall(id)
            case .lowerHand: if !engine.lowerHandInCall(id) { sayAsked(person, entry, done: false) }
            default: break
            }
            readCall()
        } else if person.hasPrefix("laptop:"), let slot = Int(person.dropFirst("laptop:".count)) {
            laptop(slot, entry)
        } else if person.hasPrefix("joining:") || person.hasPrefix("away:") {
            if entry == .remove, let who = person.split(separator: ":", maxSplits: 1).last { engine.roomHelperCode?.cancel(String(who)) }
        } else if person.hasPrefix("crew:") {
            let id = String(person.dropFirst("crew:".count))
            switch entry {
            case .remove: engine.removeRoomCrew(id)
            case .message:
                openChat()
                writeTo(person)
            default: break
            }
        } else {
            switch entry {
            case .useCamera, .stopCamera:
                if let note = engine.toggleRoomCamera(person) { toast(note) }
            case .turnMicOn: engine.setRoomPhoneMic(person, on: true)
            case .turnMicOff: engine.setRoomPhoneMic(person, on: false)
            case .remove: engine.removeWifiDevice(uid: person)
            default: break
            }
        }
        redraw()
    }

    private func ask(_ id: UInt32, _ person: String, _ entry: RoomPersonMenu) {
        sayAsked(person, entry, done: engine.askInCall(id, entry))
    }

    /// News that goes by itself; a refusal stays, which is also how a press from the web reads as failed.
    private func sayAsked(_ person: String, _ entry: RoomPersonMenu, done: Bool) {
        guard let name = shown()?.people.first(where: { $0.id == person })?.name,
              let words = entry.said(name, done: done) else { return }
        guard done else { return toast(words) }
        if let sayBriefly { sayBriefly(words) } else { visit.state.toast = RoomToast(text: words, button: "OK", passes: true) }
    }

    /// The call\u{2019}s people with one order, those who came by the link one by one. Your own microphone is not touched.
    private func muteEveryone() {
        let heard = shown()?.mutable ?? []
        if heard.contains(where: { $0.hasPrefix("zoom:") }) {
            if !engine.muteEveryoneInCall() { toast("Everyone couldn\u{2019}t be muted.") }
            readCall()
        }
        for person in heard where person.hasPrefix("direct:") { _ = engine.actOnOneLink(person, .mute) }
        redraw()
    }

    // MARK: The presses

    func wire(_ a: inout RoomActions) {
        a.addPhone = { [weak self] in
            self?.visit.state.phone.want()
            self?.showPairing()
        }
        a.copyLaptopCode = { [weak self] in
            guard let self, let link = self.presentLink() else { return }
            self.copy(link)
            self.visit.handedOutLink(self.visit.openID)
        }
        a.letIn = { [weak self] in self?.letIn($0) }
        a.letAllIn = { [weak self] in self?.letAll($0) }
        a.notNow = { [weak self] knock in
            // For a helper it is the answer they are told; anyone else waits quietly.
            if knock.hasPrefix(RoomHelperCodeRules.knockStart) { self?.answerHelper(knock, nil); return }
            // Being let in: it is too late for "Not now".
            if self?.visit.state.lettingIn.has(knock) == true { return }
            self?.visit.state.lettingIn.forget(knock)
            self?.visit.state.door.notNow(knock)
            self?.redraw()
        }
        a.helperAdmit = { [weak self] in self?.answerHelper($0, $1) }
        a.helperCodeWanted = { [weak self] in self?.engine.roomHelperCode?.want() }
        a.helperCodeRetry = { [weak self] in self?.engine.roomHelperCode?.askAgain() }
        a.helperCodeCopy = { [weak self] in self?.copy($0) }
        a.helperNewCode = { [weak self] in self?.newHelperCode() }
        a.helperLetBack = { [weak self] in
            self?.engine.roomHelperCode?.letBack($0)
            self?.redraw()
        }
        a.turnAway = { [weak self] in self?.answer($0, allow: false) }
        a.personMenu = { [weak self] in self?.press(on: $0, $1) }
        a.removeConfirmed = { [weak self] in self?.removeConfirmed($0) }
        a.muteEveryone = { [weak self] in self?.muteEveryone() }
        a.setLocked = { [weak self] in self?.setLocked($0) }
        a.setOnlyYouShare = { [weak self] in self?.setOnlyYouShare($0) }
        a.retryGuest = { [weak self] in self?.joinGuests(); self?.redraw() }
        a.copyQuestionsLink = { [weak self] in
            if let link = self?.shown()?.questionsLink { self?.copy(link) }
        }
        a.copyLink = { [weak self] in
            guard let self, let link = self.shown()?.joinLink else { return }
            self.copy(link)
            self.visit.handedOutLink(self.visit.openID)
            (self.visit.state.linkCopied, self.visit.state.callIDCopied) = (true, false)
            self.redraw()
        }
        a.copyMeetingID = { [weak self] in
            guard let self, let id = self.shown()?.callStatus?.meetingID else { return }
            self.copy(id.filter(\.isNumber))
            (self.visit.state.linkCopied, self.visit.state.callIDCopied) = (false, true)
            self.redraw()
        }
    }
}
