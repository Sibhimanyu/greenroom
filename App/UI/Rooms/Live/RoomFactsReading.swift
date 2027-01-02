//
//  RoomFactsReading.swift
//  Greenroom Rooms
//
//  The one read of the engine and the services for the open room's screen.
//

import AppKit
import AVFoundation

extension RoomScreenFacts {
    /// `guests` and `waiting` are the call's, as last read on the room's beat.
    @MainActor static func read(_ coordinator: CoordinatorController, guests: [ZoomMeetingSDKClient.RosterEntry],
                                waiting: [(id: UInt32, name: String)], cameras: [LocalDeviceResolver.Camera],
                                microphones: [LocalDeviceResolver.Microphone],
                                engineCameraNeeded: Bool, micBlocked: Bool) -> RoomScreenFacts {
        var f = RoomScreenFacts()
        f.isCall = coordinator.roomIsCall
        // Read each time: what ended a call can be said a moment after the room has carried on.
        f.callEnd = RoomCallEnd(coordinator.zoomChatClient.lastEnd)
        f.callChatOff = f.isCall && !coordinator.zoomChatClient.roomFlags().chatAllowed
        f.callEndsAt = coordinator.roomCallEndsAt
        if f.isCall, case .signedIn(let user)? = coordinator.zoomAccess { f.callAccount = user.profile?.email }
        f.someoneShares = coordinator.zoomChatClient.shareViewer.current != nil
        f.cameraIsOff = coordinator.cameraIsOff
        f.secondPicture = coordinator.roomSecond.watch.picture
        f.herePhones = coordinator.roomHerePhoneChoices
        f.shareKind = coordinator.shareTarget.kind
        f.sharing = coordinator.roomIsOpen && (f.shareKind.capturesScreen || f.shareKind == .whiteboard)
        f.micIsOn = coordinator.roomMicIsOn
        f.micBlocked = micBlocked

        f.devicesAsked = coordinator.roomDevicesAsked
        let used = f.devicesAsked ? coordinator.stageCameraIDs : []
        f.phones = coordinator.wifiCamera.state.devices.map {
            Phone(uid: $0.uid, name: $0.name, connected: $0.link != .notConnected, onStage: used.contains($0.uid),
                  micTurnedOn: coordinator.roomPhoneMicIsOn($0.uid))
        }
        let sending = coordinator.wifiCamera.phoneMic()
        f.phoneVoice = sending?.name
        f.phonesWaited = coordinator.wifiCamera.waitedFor
        f.laptopAsked = coordinator.roomLaptopAsked
        if f.laptopAsked {
            f.laptops = PresenterRTC.shared.presenters
            f.laptopsAway = PresenterRTC.shared.away
            f.laptopKnocks = PresenterRTC.shared.knocks
        }
        f.picturedSlots = PresenterRTC.shared.picturedSlots
        f.chatSlots = PresenterRTC.shared.chatSlots
        f.laptopSound = PresenterSoundCore.shared.shown.mapValues { RoomPersonSound(muted: $0.muted, volume: $0.volume, echo: $0.echo) }
        f.echoedPresenter = PresenterSoundCore.shared.echoed
        f.onAirSlot = PresenterRTC.shared.onAirSlot

        f.callGuests = guests.map {
            Guest(id: $0.id, name: $0.name, isMuted: $0.isMuted, hasJoinedAudio: $0.hasJoinedAudio, videoOn: $0.videoOn,
                  persistentID: $0.persistentID, handUp: $0.isRaisingHand)
        }
        f.canMuteCall = f.isCall && !guests.isEmpty && coordinator.zoomChatClient.roomFlags().iAmHostOrCoHost
        f.hostsCall = f.isCall && coordinator.zoomChatClient.roomFlags().iAmHostOrCoHost
        f.callLocked = f.isCall && coordinator.zoomChatClient.meetingIsLocked
        f.callOnlyHostShares = f.hostsCall && coordinator.zoomChatClient.shareRule()?.who == .hostOnly
        f.callWaiting = waiting.map { Waiting(id: $0.id, name: $0.name) }
        f.helperCode = coordinator.roomHelperCode?.page
        f.helperCodeMissing = coordinator.roomHelperCode?.missing
        f.crewAsked = coordinator.roomCrewAsked
        if f.crewAsked {
            f.crew = CoHostService.shared.panel.people
            f.crewRequests = CoHostService.shared.panel.requests
        }
        f.shots = Set(coordinator.directorState.tiles.map(\.id))
        f.peopleHere = coordinator.roomPeopleHere

        f.isOpen = coordinator.roomIsOpen
        f.isUp = coordinator.roomFacts.isUp
        f.isRecording = coordinator.isRecording
        f.keepsClips = coordinator.roomKeepsLastFive
        f.onCallAndJoined = f.isCall && coordinator.zoomChatClient.isJoined
        f.directNames = coordinator.oneLinkGuestNames
        f.directMovingNames = coordinator.oneLinkMovingNames
        f.directCount = coordinator.oneLinkGuestCount
        f.guestStoppedWords = GuestArriving.words(coordinator.oneLinkStoppedArriving)
        f.online = NetworkPathWatch.shared.isOnline
        f.reconnecting = coordinator.reconnectingMeeting
        f.now = ProcessInfo.processInfo.systemUptime
        if f.isRecording {
            f.sound = coordinator.soundFacts()
            f.othersShareName = coordinator.zoomChatClient.shareViewer.current?.name
            f.recordingSentence = coordinator.roomRecordingSentence
        }
        f.soundVerdict = coordinator.soundVerdict
        f.micFlow = coordinator.recorder?.micFlow().map {
            MicFlow(secondsWithoutSamples: $0.secondsWithoutSamples, levelDB: $0.levelDB, gotSamples: $0.gotSamples)
        }
        f.phoneLevel = sending?.levelDB
        f.guestSoundRefused = coordinator.roomGuestSoundRefused
        f.sharedSoundOut = coordinator.roomSharedSoundOut
        f.sharedSoundStopped = coordinator.roomSharedSoundStopped
        f.guestsCannotHear = coordinator.roomGuestsCannotHear
        f.microphones = microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name) }
        f.chosenMicUID = coordinator.micDeviceUID
        f.speakers = LiveRoomDevices.shared.speakers
        f.chosenSpeakerUID = coordinator.speakerDeviceUID
        let systemMic = MicrophoneTap.shownDefault
        f.systemMicUID = systemMic.uid
        f.systemMicName = systemMic.name
        f.knownCameras = cameras.map { RoomDeviceChoice(id: $0.id, name: $0.name) }
        f.cameras = coordinator.recordCameraSources(from: cameras).map { RoomDeviceChoice(id: $0.id, name: $0.name) }
        f.engineCameraUID = engineCameraNeeded && f.isUp ? coordinator.mainCameraUID : nil

        f.micOff = coordinator.roomMicOff
        f.cameraOff = coordinator.roomCameraOff
        f.micReturn = coordinator.roomMicReturn
        f.takeFailure = coordinator.roomTakeFailure
        f.wakeWords = coordinator.roomWakeWords
        f.micLost = coordinator.roomMicLost
        if f.micLost != nil, case .running(let name) = coordinator.micState { f.micNow = name }
        f.stoppedWords = coordinator.roomStoppedWords
        f.stoppedForSpace = coordinator.roomStoppedForSpace
        f.stoppedOffersDocuments = coordinator.roomStoppedOffersDocuments
        f.folderWords = coordinator.roomFolderWords
        f.spaceMinutes = coordinator.roomSpaceMinutes
        f.micLostPutAway = coordinator.roomMicLostPutAway
        f.folderPutAway = coordinator.roomFolderPutAway
        f.spacePutAway = coordinator.roomSpaceDismissed
        if f.isRecording {
            f.onBattery = !AutoUploadConditions.onPower
            f.batteryPercent = AutoUploadConditions.batteryPercent
        }
        f.signedIn = AccountStore.shared.isSignedIn
        f.directGaveUp = coordinator.oneLinkGaveUp

        f.hasEditor = RoomsEditorDoor.shared.page != nil
        f.countdown = coordinator.recordingCountdown
        f.countdownSeconds = coordinator.recordingCountdownSeconds
        f.callVideoSmall = coordinator.roomCallVideoSmall
        f.paused = coordinator.isRecordingPaused
        f.saving = coordinator.isSavingRecording
        f.takeBusy = coordinator.takeBusy
        f.lastRoomBusy = coordinator.roomServicesClosing || coordinator.roomIsAddingCall
        f.keepsSeparately = coordinator.saveLayersForEditing
        // An away phone is in `cameras` and is not filmed: only what is there counts.
        let there = Set(f.cameras.map(\.id))
        f.mainCameraID = coordinator.cameraSetup.main(coordinator.cameraDevices(from: cameras.filter { there.contains($0.id) }))
        f.meetingLink = f.isCall && f.isUp ? coordinator.zoomChatClient.meetingInvite()?.joinURL : nil
        f.directInUse = coordinator.oneLinkIsInUse
        f.accountNeedsPermission = coordinator.zoomNeedsMorePermission
        f.signedInBefore = AccountStore.shared.lastOwner != nil
        f.addsGuestWhileRecording = RoomPeopleRules.addsGuestWhileRecording(.standard)
        f.presenterCode = PresenterRTC.shared.presenterCode
        f.presenterProblem = PresenterRTC.shared.problem
        f.reconnectingSlot = PresenterRTC.shared.drop.slot
        if f.crewAsked { f.crewNotes = CoHostService.shared.crewNotes }
        let service = QuestionsService.shared
        f.questions = Questions(takesAnytime: service.takesAnytime, serviceTakesAnytime: service.serviceTakesAnytime,
                                sessionStarted: service.sessionStarted, servicesUp: coordinator.stageServicesUp,
                                audienceHadCode: coordinator.roomAudienceHadCode, code: service.code,
                                joinAddress: service.joinAddress, joinLink: service.joinLink, problem: service.problem, shownID: service.shown?.id,
                                slotNote: service.slotNote,
                                list: service.questions)
        f.waitingQuestions = coordinator.roomQuestionsWords
        f.exitAsk = coordinator.exitAsk
        f.meetingOpen = coordinator.roomMeetingIsOpen
        return f
    }
}
