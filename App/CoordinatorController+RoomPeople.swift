//
//  CoordinatorController+RoomPeople.swift
//  Greenroom Rooms
//
//  Other people in a room, from the parts the Stage already has: a phone as a camera, a presenter's laptop,
//  questions and crew. Each starts only when asked for (RoomPeopleRules) and all stop when the room closes,
//  after its take is saved.
//
import Foundation

extension CoordinatorController {

    var roomSignedIn: Bool { AccountStore.shared.isSignedIn }
    var roomQuestionsReason: String? { roomSignedIn ? nil : RoomPeopleRules.questionsSignedOut }
    /// As Room settings says it (`RoomModel.writeShown`).
    var roomGuestsCanWork: Bool { oneLinkIsInUse ? roomSignedIn || roomZoomReady : roomZoomReady }

    /// An open room of either kind, fully up: with or without guests it takes a phone, a laptop, help and questions.
    private var roomIsUp: Bool { roomIsOpen && roomIsLive }

    /// Whether the helpers' service may run: today's Stage session, or a room with guests in it.
    var sessionHostsPeople: Bool {
        RoomPeopleRules.hostsPeople(stageSessionUp: stageSessionUp, roomIsOpen: roomIsOpen, roomIsCall: roomIsCall,
                                    callIsLive: phase.isMeetingFullyLive)
    }

    /// "In this room" was pressed: a paired phone can come back, and a new one can pair.
    func askForRoomDevices() {
        // While the room is still opening it is remembered: the phone is listed once the room is up.
        guard roomIsOpen else { return }
        roomDevicesAsked = true
    }

    /// A phone as a camera in the layouts, or out of them.
    /// The note to show when two cameras are already on.
    func toggleRoomCamera(_ uid: String) -> String? {
        guard roomIsLive else { return nil }
        followRoomPhones()
        if case .full(let note) = tapRecordCamera(uid) { return note }
        followRoomPhones()   // stopping a phone's camera stops its microphone too
        RoomSettingsSnapshot.mark(["cameraDirectorSettings", "camera2UID", "cameraArrangement"], in: defaults)
        return nil
    }

    var roomLaptopServed: Bool { stageServicesUp && QuestionsService.shared.wanted }

    /// The presenter's code is made. Needs a Greenroom sign-in.
    func askForRoomLaptop() {
        guard roomIsUp, roomSignedIn, !roomServicesClosing else { return }
        roomLaptopAsked = true
        RoomLeftovers.shared.asked(laptop: true)
        startStageServices()
        // The presenter's page knows a room by its open session, so it opens with Questions off too: nobody can ask then.
        QuestionsService.shared.setAsking(roomQuestionsOn)
        QuestionsService.shared.openSession()
    }

    /// The crew's service runs beside an open questions session, so asking for crew opens one. Its audience
    /// code is shown only while recording.
    func askForRoomCrew() {
        guard roomIsUp, roomSignedIn, !roomServicesClosing else { return }
        roomCrewAsked = true
        RoomLeftovers.shared.asked(crew: true)
        startStageServices()
        QuestionsService.shared.openSession()
    }

    /// Questions open with the room, and stay open through Record and Stop (day 16). Called when the room comes up,
    /// when Questions is switched on and when a take rolls. A service that only takes questions while something
    /// records (known once it has answered) is asked at Record, as before.
    func openRoomQuestionsIfWanted(rolling: Bool = false) {
        let recording = rolling || isRecording
        guard roomIsUp, !roomServicesClosing,
              RoomPeopleRules.opensQuestionsNow(questionsOn: roomQuestionsOn, signedIn: roomSignedIn, recording: recording,
                                                serviceTakesAnytime: QuestionsService.shared.serviceTakesAnytime) else { return }
        startStageServices()
        QuestionsService.shared.setAsking(true)
        QuestionsService.shared.openSession()
        // Before a take, an older service takes nothing, so nobody has had a way to ask.
        if recording || QuestionsService.shared.takesAnytime { roomAudienceHadCode = true }
    }

    /// Waiting questions that switching them off now takes away: only where that ends the questions session.
    var roomQuestionsLostIfOff: Int {
        let service = QuestionsService.shared
        guard !service.takesAnytime, service.serviceTakesAnytime != true,
              RoomPeopleRules.questionsAtStop(laptopAsked: roomLaptopAsked, crewAsked: roomCrewAsked,
                                              isCall: roomIsCall) == .end else { return 0 }
        return roomQuestionsWaiting
    }

    /// Questions switched off. A service that takes them any time is told, and nothing else in the room changes.
    func switchRoomQuestionsOff() {
        let service = QuestionsService.shared
        service.setAsking(false)
        guard service.takesAnytime || service.serviceTakesAnytime == true else { return closeRoomQuestions() }
        service.clear()
        service.showJoinCard = false
    }

    /// Try again on a failure the services reported. With nobody in, they start afresh; with someone in,
    /// only the laptop's link does, so nobody is put out.
    func retryRoomServices() {
        guard roomIsUp, !roomServicesClosing else { return }
        let retry = RoomPeopleRules.retry(
            // Someone invited by email holds this session too: it is not started afresh under them.
            peopleHere: !(PresenterRTC.shared.presenters.isEmpty && CoHostService.shared.panel.people.isEmpty
                          && QuestionsService.shared.libraryRowID == nil),
            crewAsked: roomCrewAsked, hadCode: roomAudienceHadCode, questionsOn: roomQuestionsOn, recording: isRecording)
        // A restart would end a session that takes questions any time, and delete what was asked before a take.
        if retry.restart && !QuestionsService.shared.takesAnytime {
            log("The room\u{2019}s web services are started again.")
            stopStageServices()
            startStageServices()
            if retry.openQuestions { QuestionsService.shared.openSession() }
            openRoomQuestionsIfWanted()
        } else {
            if RoomPeopleRules.restartsPresenters(presentersIn: PresenterRTC.shared.presenters.count) { PresenterRTC.shared.restart() }
            // Questions too, without ending the codes the people in the room hold.
            if retry.openQuestions { QuestionsService.shared.retryNow() }
        }
    }

    /// A take stopped, or Questions was switched off with an older service: the questions session ends, unless
    /// someone in the room depends on its codes. One that takes questions any time stays open, as the room does.
    func closeRoomQuestions() {
        guard roomIsOpen, stageServicesUp, !QuestionsService.shared.takesAnytime,
              !(roomQuestionsOn && QuestionsService.shared.serviceTakesAnytime == true) else { return }
        switch RoomPeopleRules.questionsAtStop(laptopAsked: roomLaptopAsked, crewAsked: roomCrewAsked, isCall: roomIsCall) {
        case .keepOpen:
            // Kept for them: the question and the join card come off the picture.
            QuestionsService.shared.clear()
            QuestionsService.shared.showJoinCard = false
        case .pause:
            // Guests have the link: it stays theirs for the next take.
            QuestionsService.shared.showJoinCard = false
            Task { await QuestionsService.shared.pauseSession() }
        case .end:
            closeRoomServices()
        }
    }

    /// Everything the room started on the service, saved as End session saves it, then stopped.
    func closeRoomServices(reason: String? = nil) {
        guard stageServicesUp, !roomServicesClosing else { return }
        roomServicesClosing = true
        log("The room\u{2019}s web services are stopping (\(reason ?? "end")).")
        let facts = recordingFactsForLibrary()
        Task { @MainActor in
            // On a dead network the next room must not wait: what is left is let go, and the service is told later
            // (`QuestionsService.stop` keeps the close until it lands).
            var letGo = false
            let inTime = await RoomDeadline.finish(within: 4) {
                await CoHostService.shared.finishForEnd()
                guard !letGo else { return }
                await CoHostService.shared.finishCrewRecords()
                guard !letGo else { return }
                QuestionsService.shared.recordingFacts = facts
                await QuestionsService.shared.closeSession(reason: reason)
            }
            if !inTime {
                letGo = true
                self.log("The questions service didn\u{2019}t answer in time. It is told when the network is back.")
            }
            self.stopStageServices()
            self.roomServicesClosing = false
            self.roomAudienceHadCode = false
            // Record, or Questions on, while this was closing.
            self.openRoomQuestionsIfWanted()
        }
    }

    /// Who is sharing in the room besides you and the laptops: a guest, in a call or on the one link.
    var roomGuestSharing: String? {
        if roomIsCall, let theirs = zoomChatClient.shareViewer.current { return theirs.name }
        guard let share = oneLinkShare else { return nil }
        return oneLinkMembers.first { $0.id == share.userID }?.name ?? "A participant"
    }

    /// The name the picture\u{2019}s words use for the laptop on the stage, kept up to date.
    func nameRoomLaptop(overGuest: Bool? = nil) {
        let rtc = PresenterRTC.shared
        guard shareTarget.kind == .presentation, let laptop = rtc.presenters.first(where: { $0.slot == rtc.onAirSlot }) else {
            return setRoomLaptop(nil)
        }
        setRoomLaptop(laptop.name.isEmpty ? "Presenter" : laptop.name, overGuest: overGuest)
    }

    /// A laptop's screen as the shared screen. One share at a time: it takes this Mac's place.
    func shareRoomLaptop(_ slot: Int) {
        guard roomIsUp else { return log("A laptop\u{2019}s screen didn\u{2019}t go up: the room isn\u{2019}t open yet.") }
        let overGuest = roomGuestSharing != nil
        PresenterRTC.shared.putOnAir(slot)
        guard let next = SharePopoutRules.applying(.presentation, to: shareTarget) else { return }
        shareTarget = next
        nameRoomLaptop(overGuest: overGuest)
        let name = PresenterRTC.shared.presenters.first { $0.slot == slot }?.name ?? ""
        log("Showing \(name.isEmpty ? "the presenter" : name)\u{2019}s screen\(roomIsCall ? ", in the call" : "").")
        // In a call the laptop goes to the guests as a share, and the call's own scenes show it.
        guard !roomIsCall else { return }
        setStageScreenOn(true)
        RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
    }

    func forgetRoomPeople() {
        roomDevicesAsked = false
        roomLaptopAsked = false
        roomCrewAsked = false
        roomQuestionsOn = false
        roomAudienceHadCode = false
    }
}
