//
//  RoomBeat.swift
//  Greenroom Rooms
//
//  The open room's beat: what happens each time the engine or the clock says something, in this order. It drives the
//  visit, the laptops and the door; what needs AppKit or a real service is the store's, behind a closure. Foundation
//  only, so the tests and the random walks run the same beat.
//

import Foundation

/// What the beat needs of the engine (`CoordinatorController+RoomEngine.swift`).
@MainActor protocol RoomBeatEngine: RoomPersonalLooking, RoomPhoneEngine {
    var roomFacts: RoomEngineFacts { get }
    var roomLinkSay: String? { get set }
    /// The one line about a phone that has left.
    var roomPhoneSay: String? { get set }
    var roomLinkReplaced: Bool { get set }
    var roomLinkOpen: Bool { get set }
    var roomQuestionsOn: Bool { get set }
    var roomZoomReady: Bool { get }
    var roomLaptopAsked: Bool { get }
    var roomLaptopKnocking: Bool { get }
    var roomCrewKnocks: Int { get }
    var roomHelperCode: RoomHelperCodeLink? { get }
    var oneLinkIsInUse: Bool { get }
    var oneLinkGaveUp: Bool { get }
    func askForRoomDevices()
    func recordTake()
    func takeRoomCallEnded() -> Bool
    func followOneLink(roomID: UUID, name: String, meetingURL: String?)
    func roomAudienceCanStillAsk(questionsOn: Bool) -> Bool
    func takePersonalLinkBlock() -> RoomPersonalBlock?
    func followRoomSecondCamera(_ uid: String?, call: RoomCallCameras)
    func followRoomPeopleSee(_ wanted: RoomPeopleSee)
    /// One picture is on and the call takes your video small.
    var roomPictureBlurry: Bool { get }
    /// When the call software says the call\u{2019}s time runs out; nil while it has given no limit.
    var roomCallEndsAt: Date? { get }
}

extension RoomBeatEngine {
    var roomPhoneSay: String? { get { nil } set {} }
    func takePersonalLinkBlock() -> RoomPersonalBlock? { nil }
    func followRoomSecondCamera(_ uid: String?, call: RoomCallCameras) {}
    func followRoomPeopleSee(_ wanted: RoomPeopleSee) {}
    var roomPictureBlurry: Bool { false }
    var roomCallEndsAt: Date? { nil }
}

@MainActor final class RoomBeat {
    private let engine: RoomBeatEngine
    private let visit: RoomVisit
    private let laptops: RoomLaptops
    private let entrance: RoomEntrance

    var access: () -> (ask: RoomAccessAsk, undetermined: Bool) = { (.none, false) }
    /// No room is open: the list is what there is to show.
    var noRoom: () -> Void = {}
    /// The engine has let the room go, or has begun to.
    var gone: () -> Void = {}
    /// The room can be asked for now.
    var start: () -> Void = {}
    var say: (String) -> Void = { _ in }
    /// One line that goes by itself.
    var sayBriefly: (String) -> Void = { _ in }
    /// The call's people, read again.
    var readCall: () -> Void = {}
    var ask: (RoomDeleteQuestion, @escaping () -> Void) -> Void = { _, _ in }
    /// How many of them there are, in or waiting.
    var inCall: () -> Int = { 0 }
    var callEnded: () -> Void = {}
    var helpersWaiting: () -> Bool = { false }
    var followHelpers: (_ pageIsUp: Bool) -> Void = { _ in }
    var page: () -> RoomsPage = { .room }
    var turnToRoom: () -> Void = {}
    /// The room's screen, as it is now.
    /// Asked once as a room comes up. True: "Share your screen?" has its recording.
    var offersShare: (SavedRoom) -> Bool = { _ in false }
    var now: () -> Date = { Date() }
    var draw: (SavedRoom) -> RoomModel = { RoomModel(room: $0) }
    var publish: (RoomModel) -> Void = { _ in }

    init(engine: RoomBeatEngine, visit: RoomVisit, laptops: RoomLaptops, entrance: RoomEntrance) {
        self.engine = engine
        self.visit = visit
        self.laptops = laptops
        self.entrance = entrance
    }

    private var isUp: Bool { engine.roomFacts.isUp }

    private func toast(_ words: String) { visit.state.toast = RoomToast(text: words, button: "OK") }

    func run() {
        if let words = engine.roomLinkSay {
            engine.roomLinkSay = nil
            say(words)
        }
        if let words = engine.roomPhoneSay {
            engine.roomPhoneSay = nil
            sayBriefly(words)
        }
        visit.followPhoneForSecond(engine)   // before the room is read
        if visit.openID != nil { visit.followGonePhones(engine) }
        guard let id = visit.openID, let room = visit.library.room(id) else {
            // A room that has gone may still be finishing: an engine change moves it on.
            visit.life.follow()
            return noRoom()
        }
        let access = access()
        switch visit.engineChanged(access: access.ask, undetermined: access.undetermined) {
        case .gone: return gone()
        case .start: return start()
        case .carryOn: break
        }
        if visit.state.phone.take(roomIsOpen: engine.roomFacts.isOpen) { engine.askForRoomDevices() }
        engine.roomHelperCode?.waits = visit.waits
        cameUp(room)
        engine.followRoomSecondCamera(room.setup?.secondCamera, call: RoomCallCameras(kept: room.setup?.callCameras))
        followPeopleSee(room.setup ?? RoomSetup())
        sayOfTheLink(id)
        // Step 9: the call ended under the room; it carries on.
        if engine.takeRoomCallEnded() {
            callEnded()
            visit.state.guests = .dropped
        }
        if engine.roomFacts.isCall { visit.state.guests = .none }
        visit.state.callSeen.follow(isCall: engine.roomFacts.isCall, now: now())
        visit.state.callWarning.follow(isCall: engine.roomFacts.isCall, endsAt: engine.roomCallEndsAt, now: now())
        entrance.carryOnWaiting(room)
        // Step 20 L: the room's one link, behind `rooms.oneLink`.
        if isUp {
            engine.followOneLink(roomID: id, name: room.name, meetingURL: room.guestLink?.joinURL)
        }
        if isUp && RoomPeopleRules.fallsBackToTheCall(addingGuest: visit.state.add == .participant,
                                                      oneLink: engine.oneLinkIsInUse, gaveUp: engine.oneLinkGaveUp,
                                                      isCall: engine.roomFacts.isCall, guests: visit.state.guests) {
            entrance.addGuest()
        }
        laptops.follow()
        bringPeopleForward()
        sayQuestionsStayOpen()
        visit.settle()
        // While someone may still arrive, their row has to leave Invited by itself.
        followHelpers((visit.state.add?.role?.runsIt == true || helpersWaiting()) && page() == .room)
        laptops.stepCable()
        // The sounds card is of a take: none rolling, none up.
        if !engine.roomFacts.isRecording { visit.state.recordingCardOpen = false }
        let next = draw(room)
        if !next.callOnAgain { visit.state.callAgain = false }
        laptops.tell(next)
        // A person who has gone takes their card with them: a place is given to whoever comes next.
        if next.openPerson == nil { visit.state.person = nil }
        publish(next)
        // Put away before its code came: the next press starts its own time.
        if next.add?.panel != .presenter { visit.waits.drop(.presenterCode) }
        else if case .code = next.add?.presenter { visit.waits.end(.presenterCode) }
        // The question is drawn on the room's page.
        switch next.sheet {
        case .stopRecording, .endCall:
            if page() != .room { turnToRoom() }
        default: break
        }
    }

    /// "Participants see", and the one line when One picture is switched on into a small video.
    private func followPeopleSee(_ setup: RoomSetup) {
        engine.followRoomPeopleSee(RoomPeopleSee(onePicture: setup.onePicture, layout: setup.pictureLayout, own: setup.ownLayouts))
        if !setup.onePicture {
            visit.state.saidBlurry = false
        } else if engine.roomPictureBlurry && !visit.state.saidBlurry {
            visit.state.saidBlurry = true
            toast(RoomPictureLayout.blurry)
        }
    }

    private func cameUp(_ room: SavedRoom) {
        guard isUp && !visit.life.isUp else { return }
        visit.life.cameUp()
        visit.waits.end(.open)
        engine.roomQuestionsOn = room.questionsOn   // step 9: with guests too
        readCall()
        if room.personalLink != nil { engine.lookUpPersonalLink(for: room.id) }
        var chosen = false
        if case .wanted = visit.state.guests { chosen = true }
        // With the one link, guests connect directly: no call is started until someone needs it.
        let direct = engine.oneLinkIsInUse
        let asked = offersShare(room)
        let start = RoomGuests.onOpen(keepsLink: !direct && room.remotePeople != .nobody, chosen: !direct && chosen,
                                      recordOnOpen: room.recordOnOpen && !asked, accountReady: engine.roomZoomReady,
                                      addsWhileRecording: RoomPeopleRules.addsGuestWhileRecording(.standard))
        visit.state.guests = start.guests
        if start.recordNow && !engine.roomFacts.isRecording { engine.recordTake() }
    }

    private func sayOfTheLink(_ id: UUID) {
        if let why = engine.takePersonalLinkBlock() { offerOwnLink(id, why) }
        if isUp && engine.roomLinkReplaced {
            engine.roomLinkReplaced = false
            toast(RoomMeetings.newLinkWords)
        }
        if isUp && engine.roomLinkOpen && visit.state.toast == nil {
            engine.roomLinkOpen = false
            toast(RoomMeetings.openWords)
            visit.library.update(id) { $0.guestLink?.toldOpen = true }
        }
    }

    /// The personal meeting is running already, or that could not be read: the room's own link, for this visit only.
    private func offerOwnLink(_ id: UUID, _ why: RoomPersonalBlock) {
        ask(RoomAskFirst.personalBlocked(why)) { [weak self] in
            guard let self, self.visit.isStillOpen(id) else { return }
            self.visit.state.linkHeld = RoomLinkHeld(personal: nil, fellBack: true)
        }
    }

    /// Someone arriving is what the Add page was waiting for: People comes back, with them at the door.
    private func bringPeopleForward() {
        if visit.state.add == .presenter && engine.roomLaptopAsked && engine.roomLaptopKnocking {
            visit.state.add = nil
            visit.state.tab = .people
        }
        let knocking = inCall() + engine.roomCrewKnocks + RoomHelperCodeRules.knocks(engine.roomHelperCode?.page, runTaken: nil).count
        defer { visit.state.peopleWaitedFor = knocking }
        guard knocking > visit.state.peopleWaitedFor else { return }
        if let open = visit.state.add, open != .choose, open != .presenter {
            visit.state.add = nil
            visit.state.tab = .people
        }
    }

    private func sayQuestionsStayOpen() {
        guard isUp else { return }
        let asking = engine.roomAudienceCanStillAsk(
            questionsOn: visit.openID.flatMap { visit.library.room($0) }?.questionsOn == true)
        guard asking != visit.state.saidStillAsking else { return }
        visit.state.saidStillAsking = asking
        if asking { toast(RoomPeopleRules.questionsStayOpen) }
    }
}
