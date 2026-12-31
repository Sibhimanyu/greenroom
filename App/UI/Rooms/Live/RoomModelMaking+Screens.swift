//
//  RoomModelMaking+Screens.swift
//  Greenroom Rooms
//
//  The bar, the take, Add people, questions, the door, what is only drawn when there is something, and the sheet.
//

import Foundation

extension RoomGuestMailPage {
    init(_ state: RoomGuestMailState) {
        self.init(draft: state.draft, draftVersion: state.draftVersion, problem: state.problem,
                  rows: RoomGuestMailRules.rows(state), taken: state.invites.map(\.email))
    }
}

extension RoomModel {
    /// What Room settings shows of one room, open or not.
    static func setupPage(_ room: SavedRoom, cameras: [RoomDeviceChoice], microphones: [RoomDeviceChoice],
                          macMic: String = "", macExtras: [String] = [], systemMic: String? = nil,
                          awayPhones: [RoomDeviceChoice] = [], main: String? = nil,
                          herePhones: [RoomDeviceChoice] = [], speakers: [RoomDeviceChoice] = []) -> RoomSetupPage {
        var page = RoomSetupPage(room: room)
        page.secondCamera = secondCamera(room, cameras: cameras + herePhones, away: awayPhones, main: main)
        page.awayPhones = awayPhones
        page.cameras = cameras.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == room.cameraUID) }
        page.mics = microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == room.micUID) }
        page.speakers = speakers.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == room.speakerUID) }
        let main = room.micUID ?? macMic
        let extras = room.setup?.extraMics ?? macExtras
        page.extraMics = microphones.filter { $0.id != (main.isEmpty ? systemMic : main) }.map {
            RoomDeviceChoice(id: $0.id, name: "Also \(shortDevice($0.name))", isChosen: extras.contains($0.id))
        }
        return page
    }

    /// The first camera is the one on air, else the room\u{2019}s own choice.
    static func secondCamera(_ room: SavedRoom, cameras: [RoomDeviceChoice], away: [RoomDeviceChoice],
                             main: String?) -> RoomSecondCamera {
        RoomSecondCameraRules.state(kept: room.setup?.secondCamera, keptName: room.setup?.secondCameraName,
                                    callKept: room.setup?.callCameras, cameras: cameras, away: away,
                                    first: main ?? room.cameraUID)
    }

    /// Add people's presenter page: the code, or why there is none yet.
    static func laptopInvite(signedIn: Bool, asked: Bool, problem: String?, code: String?,
                             presentersIn: Bool = false) -> RoomInvite {
        guard signedIn else { return .signedOut(RoomPeopleRules.laptopSignedOut) }
        guard asked else { return .preparing }
        // With somebody in, the code stays and the trouble is said beside it.
        if let problem, !(presentersIn && code != nil) { return .failed(problem) }
        guard let code else { return .preparing }
        return .code(code: code, address: QuestionsRules.shortAddress)
    }

    mutating func writeBar(_ facts: RoomScreenFacts, visit: RoomVisitState) {
        cameraOn = !facts.cameraIsOff
        iAmSharing = facts.sharing
        micBlocked = facts.micBlocked
        micOn = facts.micIsOn && !micBlocked
        if let you = people.firstIndex(where: \.isYou) { people[you].micOn = micOn }
        micTurningOff = facts.micOff != .settled
        cameraTurningOff = facts.cameraOff != .settled
        if facts.isRecording { recording = RoomTake(seconds: visit.lastSeconds, paused: facts.paused) }
        countdown = facts.countdown
        countdownIsOn = facts.countdownSeconds > 0
        countdownSeconds = facts.countdownSeconds
        onCall = facts.isCall
        // Not while you are alone: nobody would see it.
        if facts.isCall || facts.directCount > 0 {
            let setup = room.setup ?? RoomSetup()
            peopleSee = RoomPeopleSeeShown(onePicture: setup.onePicture, layout: setup.pictureLayout, own: setup.ownLayouts,
                                           blurry: facts.callVideoSmall,
                                           recording: setup.separateRecording ? setup.recordingLayout : nil)
        }
        isBusy = RoomPeopleRules.busy(up: facts.isUp, waitingForTheLastRoom: facts.lastRoomBusy,
                                      saving: facts.saving, takeBusy: facts.takeBusy, notice: visit.notice?.kind)

        let uid = facts.chosenMicUID
        micName = Self.shortDevice(facts.microphones.first { $0.id == uid }?.name ?? facts.systemMicName ?? "Mac")
        micChoices = [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: uid.isEmpty)]
            + facts.microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == uid) }
        let speaker = facts.chosenSpeakerUID
        speakerChoices = facts.speakers.count < 2 && facts.speakers.contains { $0.id == speaker } == !speaker.isEmpty ? []
            : [RoomDeviceChoice(id: "", name: "Same as the Mac", isChosen: speaker.isEmpty)]
            + facts.speakers.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == speaker) }
        let main = facts.mainCameraID
        cameraName = Self.shortDevice(facts.cameras.first { $0.id == main }?.name ?? "No camera")
        cameraChoices = facts.cameras.map { RoomDeviceChoice(id: $0.id, name: $0.name, isChosen: $0.id == main) }
        secondCamera = Self.secondCamera(room, cameras: facts.cameras + facts.herePhones, away: facts.phones.filter { !$0.connected }
            .map { RoomDeviceChoice(id: $0.uid, name: $0.name) }, main: main)
        secondCamera.isBusy = facts.secondPicture == .unusable && !facts.cameraIsOff
        secondCamera.isReturning = secondCamera.chosen.map(facts.phonesWaited.contains) ?? false
    }

    mutating func writeTake(_ facts: RoomScreenFacts, visit: RoomVisitState) {
        callVideo = visit.usesCallVideo
        someoneShares = facts.someoneShares
        guard isRecording else { return }
        recordingCardOpen = visit.recordingCardOpen
        var info = Self.recordingInfo(facts, callVideo: callVideo)
        // Levels move all the time: they are in the model only while the card that draws them is up.
        if recordingCardOpen {
            info.sounds += facts.extraSounds
        } else {
            info.sounds = info.sounds.map { var line = $0; line.level = nil; return line }
        }
        info.keepsSeparately = facts.keepsSeparately
        recordingInfo = info
    }

    mutating func writeAdd(_ facts: RoomScreenFacts, visit: RoomVisitState, link: String?) {
        guard let panel = visit.add else { return }
        var state = RoomAddState(panel: panel)
        state.guest = RoomPeopleRules.guestPage(isCall: facts.isCall, accountReady: facts.isCall || facts.accountReady,
                                                failed: visit.guests == .failed || visit.guests == .notBack,
                                                why: visit.guestsWhy, link: link, copied: visit.linkCopied)
        state.guestNeedsSignIn = !facts.signedIn
        state.guestWasSignedIn = facts.signedInBefore
        state.guestAccountRanOut = facts.accountNeedsPermission || visit.guestsWhy == RoomGuestLink.accountRanOut
        state.helper = facts.helperPage
        state.helper.code = facts.helperCode
        state.helper.codeMissing = facts.helperCodeMissing
        state.guestMail = RoomGuestMailPage(visit.guestMail)
        state.presenter = Self.laptopInvite(signedIn: facts.signedIn, asked: facts.laptopAsked,
                                            problem: facts.presenterProblem, code: facts.presenterCode,
                                            presentersIn: !facts.laptops.isEmpty)
        if case .code = state.presenter { state.presenterWarning = facts.presenterProblem }
        state.presenterMail = RoomGuestMailPage(visit.presenterMail)
        let guest = RoomPeopleRules.guest(isCall: facts.isCall, accountReady: facts.accountReady,
                                          recording: facts.isRecording || facts.countdown != nil || facts.saving,
                                          addsWhileRecording: facts.addsGuestWhileRecording)
        if case .blocked(let why) = guest { state.guestBlocked = why }
        add = state
    }

    mutating func writeQuestions(_ facts: RoomScreenFacts) {
        let service = facts.questions
        questionsAnytime = service.takesAnytime || service.serviceTakesAnytime == true
        // Signed out is said first: with questions off too, turning them on would not let anyone ask.
        guard facts.signedIn else {
            questionsSignIn = RoomPeopleRules.questionsSignedOut
            return
        }
        guard room.questionsOn else { return }
        questionsTaken = service.takesAnytime && service.sessionStarted
        if isRecording || questionsTaken, let code = service.code {
            self.code = code
            questionsNote = RoomPeopleRules.askLine(address: service.joinAddress ?? "", code: code)
            questionsLink = service.joinLink
        }
        if service.servicesUp { questionsProblem = service.problem }
        // Only an older service leaves a way to ask behind: one that takes questions any time is told when they are off.
        if !service.takesAnytime && RoomPeopleRules.audienceCanStillAsk(
            hadTheCode: service.audienceHadCode, sessionOpen: service.sessionStarted,
            recording: facts.isRecording, questionsOn: room.questionsOn) {
            questionsNote = RoomPeopleRules.questionsStayOpen
        }
        guard service.sessionStarted else { return }
        questionsClash = service.slotNote
        // A removed question is off every list, the audience screen's too.
        questions = service.list.filter { $0.status != .answered && $0.status != .hidden }.map {
            RoomQuestionLine(id: $0.id, text: $0.text, asker: RoomTeamQuestionRules.asker($0), votes: $0.votes,
                             isOnScreen: $0.id == service.shownID, addedBy: RoomTeamQuestionRules.addedBy($0))
        }
    }

    /// Only what is there (day 19): a control is drawn once there is something for it, and held a moment after.
    mutating func writeShown(_ facts: RoomScreenFacts, hold: inout RoomShownHold) {
        noRecordings = facts.recordings.isEmpty
        guestsCanWork = facts.directInUse ? facts.signedIn || facts.accountReady : facts.accountReady
        switch facts.shareKind {
        case .display where iAmSharing: sharedKind = .screen
        case .window where iAmSharing, .app where iAmSharing: sharedKind = .window
        case .whiteboard where iAmSharing: sharedKind = .whiteboard
        default: sharedKind = nil
        }
        var there: Set<RoomShownFact> = []
        if people.contains(where: { $0.isRemote && !$0.isYou }) { there.insert(.somebody) }
        if !cameraChoices.isEmpty { there.insert(.camera) }
        for slot in facts.picturedSlots { there.insert(.laptopScreen(slot)) }
        lingering = hold.step(there, at: facts.now)
    }

    mutating func writeDoor(_ facts: RoomScreenFacts, visit: RoomVisitState) {
        knocks = Self.knocks(facts)
        invited = facts.helperRows
            + RoomGuestMailRules.rows(visit.guestMail, link: joinLink ?? room.ownLink ?? visit.linkInForce(room)?.joinURL)
            + RoomGuestMailRules.rows(visit.presenterMail)
        feedback = (facts.crewAsked ? Self.feedback(facts.crewNotes) : []) + visit.keptNotes
        seenFeedback = visit.seenFeedback
        recordedThisVisit = visit.hasRecorded
        if facts.isCall {
            callIsOpen = facts.isUp
            linkCopied = visit.linkCopied
            knocks += facts.callWaiting.map {
                RoomKnock(id: "zoom:\($0.id)", name: $0.name, detail: "Waiting to come in")
            }
        }
        disconnectsNames = facts.peopleHere.names
        disconnectsRemote = !facts.peopleHere.isEmpty
        meetingOpen = facts.meetingOpen || visit.guests.inFlight
        linkKept = facts.directInUse || room.linkGiven != nil
        linkSent = visit.sentALink
        unsaved = visit.unsaved
    }

    private static func feedback(_ notes: [CrewRules.Note]) -> [RoomFeedbackLine] {
        notes.filter { !$0.deleted }.sorted { $0.at < $1.at }.map {
            let mine = $0.by.id == CrewRules.hostId
            return RoomFeedbackLine(id: $0.id, text: $0.text, byline: RoomFeedbackLine.byline(
                mine ? "You" : $0.by.name, take: $0.take, at: Date(timeIntervalSince1970: Double($0.at) / 1000)),
                mine: mine, canChange: true, author: mine ? "You" : $0.by.name, authorID: mine ? "you" : "crew:\($0.by.id)")
        }
    }

    mutating func writeSheet(_ facts: RoomScreenFacts, closeAsked: Bool) {
        if closeAsked {
            sheet = unsaved ? .closeInRoom : .close
        } else if facts.exitAsk == .end {
            let names = facts.peopleHere.names
            sheet = .endCall(title: "End the call?",
                             text: (facts.isRecording ? "The recording is saved first. " : "")
                                 + (names.isEmpty ? "Participants are disconnected."
                                    : "\(RoomRecordingRules.names(names)) will be disconnected."))
        } else if let ask = facts.exitAsk, [.stopStageTake, .stopTake, .stopRecording].contains(ask), let recording {
            sheet = .stopRecording(title: RoomSheet.stopTitle, text: RoomSheet.stopWords(seconds: recording.seconds))
        }
    }
}
