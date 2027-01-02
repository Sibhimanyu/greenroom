//
//  CoordinatorController+Room.swift
//  Greenroom Rooms
//
//  The one way in to a room with nobody else (plans/rooms/PLAN.md, "How the live store maps to the engine").
//  It is a Stage session brought up with `roomIsOpen` set: no presenter's room, no questions, no session folder
//  until Record, and Share is this Mac's screen. Recording is the Stage's own take (`startStageTake`).
//  Today's Stage path is unchanged; every difference is behind `roomIsOpen`.
//
import AppKit

extension CoordinatorController {

    /// What the room before this one had to say is not this one's. What `roomIsOpen` itself clears is not here.
    private func forgetLastRoomsWords() {
        roomQuestionsKept = RoomQuestionsKept()
        roomTakeFailure = nil
        roomTakeFolder = nil
        roomLinkReplaced = false
        roomLinkOpen = false
        forgetPersonalMeeting()
        roomSpaceDismissed = false
        roomReading = RoomReading()
        roomShowReturn = nil
    }

    /// Opens the picture for a room. False when something else is already starting, running or stopping.
    func openSoloRoom(_ opening: RoomOpening) -> Bool {
        guard !roomIsOpen, !roomServicesClosing, !roomIsAddingCall, phase.canStart else { return false }
        RoomSettingsSnapshot.hold(in: defaults)
        forgetLastRoomsWords()
        roomIsOpen = true
        followShapeMask()   // not looked for until a recording
        roomStartFailure = nil
        roomTakeFile = nil
        roomIsCall = false   // guests are added once the room is up (`addCallToRoom`)
        meetingMode = .stage
        className = opening.name
        markRoomSettings(["meetingMode", "className"])
        if let uid = opening.micToUse(present: LocalDeviceResolver.availableMicrophones().map(\.id)) {
            micDeviceUID = uid
            markRoomSettings(["micDeviceUID"])
        }
        // Kept even while it is unplugged: `RoomSpeaker` plays on the Mac\u{2019}s own until it is back.
        if let uid = opening.speakerUID {
            speakerDeviceUID = uid
            markRoomSettings(["speakerDeviceUID"])
        }
        followSpeaker()
        RoomWhoMayShare.onlyYou = opening.onlyYouShare
        if let uids = opening.extraMicUIDs {
            extraMicUIDs = uids
            markRoomSettings(["extraMicUIDs"])
        }
        if let seconds = opening.countdown { chooseRoomCountdown(seconds) }
        if let background = opening.background { chooseRoomBackground(background) }
        // Nothing is shared until Share is pressed, so the layouts are the camera's own.
        var layout = stageLayoutState
        layout.screenOn = false
        if let id = opening.layoutID { layout.chosen = id }
        stageLayoutState = layout
        markRoomSettings(["stageLayoutState"])
        startRecordingFlow()
        guard phase.isSessionUp else {
            restoreRoomSettings()
            return false
        }
        if let stage { applyRoomFace(stage) }
        if !wifiCamera.paired.isEmpty { roomDevicesAsked = true }   // a remembered phone comes back by itself
        // The session is up, so this is for this session only and is never saved. The picture is built on a
        // later turn of the main thread and sees it, so macOS is not asked for Screen Recording here.
        stopRoomDrawing()
        drawing.forgetRoomBoard()
        setRoomShare(.nothing)
        // Here too, so that turning the camera on for it is never saved.
        if let uid = opening.cameraUID { chooseRoomCamera(uid) }
        // Off before the picture is built, so no camera is opened; the person's own choice comes back at Close.
        if opening.withoutCamera {
            setLiveCameraState(.off)
            markRoomSettings([MeetingSetupStore.cameraStateKey])
        }
        startRoomAsk()
        if RoomsSurface.isOn { openRoomLeftover(opening.roomID) }
        if RoomsSurface.isOn { RoomWebBeside.opened(self) }
        startRoomLastFive()
        return true
    }

    /// Ends the room. A take still rolling, or starting, is finished and saved first. It ends through
    /// `requestEnd` like every End; the room's own Close sheet was the question, so the armed one is confirmed
    /// at once. While a take is just starting, End is refused: the caller asks again (LiveRoomStore.sync).
    func closeSoloRoom() {
        guard roomIsOpen, !isStopping else { return }
        abandonAddingCall()
        if phase.isSessionUp {
            // Closing was asked about once, take and all: a Stop question still up goes with it.
            disarmExit()
            requestEnd(.endSession, from: .stageConsole)
            if exitAsk == .stopTake || exitAsk == .end { confirmExitAsk() }
        } else {
            restoreRoomSettings()
        }
    }

    /// Settings the room has just changed: those go back when it closes, unless changed again by hand.
    private func markRoomSettings(_ keys: [String]) { RoomSettingsSnapshot.mark(keys, in: defaults) }

    /// A camera picked for the open room: it becomes the main camera, as a pick on Home does. With no room up
    /// it is only the room's choice (LiveRoomStore saves it), never the person's own main camera.
    func chooseRoomCamera(_ uid: String) {
        guard roomIsOpen, phase.isSessionUp,
              RoomEngineRules.takesCamera(uid, listed: LocalDeviceResolver.availableCamerasWithPaired().map(\.id) + wifiCamera.waitedFor)
        else { return }
        // A paired phone is listened for, or it could never connect.
        if Camera2Rules.isWifiPhone(uid) { roomDevicesAsked = true }
        guard RoomEngineRules.changesCamera(uid, filmed: mainCameraUID, saved: cameraSetup.director.cameraUIDs.first,
                                            off: cameraIsOff) else { return }
        applyCameraChange(CameraModeRules.pick(uid, slot: 0, mode: cameraMode, state: cameraModeState))
        markRoomSettings(["cameraDirectorSettings", "camera2UID", "cameraArrangement"])
    }

    func chooseRoomMic(_ uid: String) {
        guard roomIsOpen, phase.isSessionUp else { return }
        micDeviceUID = uid
        markRoomSettings(["micDeviceUID"])
    }

    /// "Same as in Settings" in an open room: what the person\u{2019}s own settings say, put back now. Nothing to do
    /// while the room never changed them.
    func useSettingsMic() {
        guard roomIsOpen, phase.isSessionUp, putBackForRoom(["micDeviceUID"]) else { return }
        micDeviceUID = SavedSettings.micDeviceUID.load(from: defaults)
        markRoomSettings(["micDeviceUID"])
    }

    func chooseRoomSpeaker(_ uid: String) {
        guard roomIsOpen, phase.isSessionUp else { return }
        speakerDeviceUID = uid
        markRoomSettings(["speakerDeviceUID"])
    }

    /// "Same as in Settings" in an open room.
    func useSettingsSpeaker() {
        guard roomIsOpen, phase.isSessionUp, putBackForRoom(["speakerDeviceUID"]) else { return }
        speakerDeviceUID = SavedSettings.speakerDeviceUID.load(from: defaults)
        markRoomSettings(["speakerDeviceUID"])
    }

    func useSettingsCamera() {
        let keys = ["cameraDirectorSettings", "camera2UID", "cameraArrangement"]
        guard roomIsOpen, phase.isSessionUp, putBackForRoom(keys) else { return }
        let main = mainCameraUID
        cameraSetup = CameraSetup.load(from: defaults, oldMeetingCameraID: SavedSettings.meetingCameraDesignID.load(from: defaults))
        markRoomSettings(keys)
        if mainCameraUID != main { applyMainCameraLive() }
        turnCameraOnFromHome()
        previewCamerasChanged()
    }

    private func putBackForRoom(_ keys: [String]) -> Bool {
        let due = RoomSettingsSnapshot.due(in: defaults).filter { keys.contains($0.key) }
        RoomSettingsSnapshot.write(due, to: defaults)
        return !due.isEmpty
    }

    func setRoomCamera(on: Bool) {
        guard roomIsOpen, phase.isSessionUp, !(on && roomIsHushed) else { return }
        if on { turnCameraOnFromHome() } else { setLiveCameraState(.off) }
        refreshRoomSecondCamera()
    }

    /// The room's name, used for the next session folder.
    func nameRoomSession(_ name: String) {
        guard roomIsOpen else { return }
        className = name
        markRoomSettings(["className"])
    }

    /// Share in a room: this Mac's screen. False, after asking macOS, when Screen Recording is not allowed.
    var roomIsLive: Bool { roomIsOpen && (roomIsCall ? phase.isMeetingFullyLive : stageSessionUp) }

    /// Everyone closing the room would put out: in the call, on the direct line, at the door, a laptop, a helper.
    var roomPeopleHere: RoomPeopleHere {
        var here = RoomPeopleHere()
        guard roomIsOpen else { return here }
        // Read once: it asks the SDK about every person, on every beat.
        let roster = roomIsCall && zoomChatClient.isJoined ? zoomChatClient.meetingRoster() : []
        if roomIsCall && zoomChatClient.isJoined {
            here.guests = roster.filter { !$0.isMyself }.map(\.name)
            here.waiting = zoomChatClient.waitingRoomNames().map(\.name)
        }
        here.guests += oneLinkGuestNames
        here.waiting += oneLinkWaitingNames
        if roomLaptopAsked {
            here.laptops = PresenterRTC.shared.presenters.map { $0.name.isEmpty ? "the presenter" : $0.name }
            here.waiting += PresenterRTC.shared.knocks.filter { !$0.isHop }.map(\.label)
        }
        if roomCrewAsked {
            // Somebody in the call with their page open is named once, with the call.
            let twice = RoomPickRules.alsoInCall(roomHelperCode?.page?.picks ?? [], refs: Set(roster.map {
                RoomPickRules.ref(persistentID: $0.persistentID, userID: $0.id)
            }))
            here.helpers = RoomPeopleHere.helpers(CoHostService.shared.panel.people.filter { !twice.contains($0.id) })
            here.waiting += CoHostService.shared.panel.requests.map { $0.name.isEmpty ? $0.label : $0.name }
        }
        here.waiting += roomHelperCode?.page?.asks.map { $0.name.isEmpty ? $0.email : $0.name } ?? []
        here.waiting += roomHelperCode?.page?.joining.map(\.who) ?? []
        return here
    }

    var roomHasRemotePeople: Bool { !roomPeopleHere.isEmpty }

    /// Audience questions nobody has shown or answered.
    var roomQuestionsWaiting: Int { waitingQuestionIDs.count }

    private var waitingQuestionIDs: [String] {
        let service = QuestionsService.shared
        guard roomIsOpen, service.sessionStarted else { return [] }
        return service.questions.filter { $0.status == .new }.map(\.id)
    }

    var roomQuestionsWords: String {
        let waiting = waitingQuestionIDs
        return RoomSessionRules.waitingWords(waiting.count, go: QuestionsService.shared.takesAnytime
                                             && roomQuestionsKept.loses(waiting))
    }

    /// Quit with a room open: the rooms dialog, which waits as long as it takes. True goes ahead.
    func askToQuitRoom(unsaved: Bool = false, work: String? = nil) -> Bool {
        let words = RoomSessionRules.quitQuestion(recording: isRecording, disconnects: roomPeopleHere.names,
                                                  uploading: isUploadingToYouTube,
                                                  waiting: roomQuestionsWords, meeting: roomMeetingIsOpen,
                                                  linkSent: LiveRoomStore.shared(self).current?.linkSent == true,
                                                  unsaved: unsaved, work: work)
        return words.run() == 0
    }

    private var onCallAudio: Bool {
        roomIsCall && zoomChatClient.isJoined && zoomChatClient.myUserID != nil && zoomChatClient.iHaveJoinedAudio
    }

    /// Your mic as the room's button shows it.
    var roomMicIsOn: Bool { !roomMicMuted && !(onCallAudio && zoomChatClient.iAmMuted) }

    /// The room's Mute, from the room, the bar or the shortcut.
    func setRoomMic(on: Bool) {
        guard roomIsOpen, !(on && roomIsHushed) else { return }
        roomMicMuted = !on
        guard on else {
            followRoomCallMute()   // asked, held back and shown from the same press
            objectWillChange.send()
            return
        }
        if roomIsCall { zoomChatClient.holdMyMicrophone(false) }
        if onCallAudio {
            // What the call said before this press: its late answer is not read as a new mute.
            roomMic.seen = zoomChatClient.iAmMuted
            // Refused while muted there (the host keeps you muted): the recording stays silent too. Unmuted there
            // already (the shared sound rides), a refusal means nothing.
            let wasMuted = zoomChatClient.iAmMuted
            if zoomChatClient.setMyMute(false) {
                zoomChatClient.soundMute.lifted(at: Date())
            } else if wasMuted {
                roomMicMuted = true
            }
        } else if roomIsCall {
            toggleRoomCallMute()   // joins the call's audio
        }
        followRoomCallMute()
        objectWillChange.send()
    }

    /// Asked twice a second while a room is open, and on every press: the mute, and the camera, until the call agrees.
    func followRoomCallMute(now: Date = Date()) {
        guard roomIsOpen else { return }
        // Kept read while there is a call, so the meter keeps the microphone open for `RoomTalking`. Never while muted.
        if roomIsCall, RoomsSurface.isOn, !roomMicMuted { _ = liveMicLevelDB() }
        let inCall = roomIsCall && zoomChatClient.isJoined && zoomChatClient.myUserID != nil
        let firstLook = roomMic.seen == nil
        let callMuted = onCallAudio && zoomChatClient.soundMute.trusted(callMuted: zoomChatClient.iAmMuted,
                                                                        hostMuted: zoomChatClient.iAmMutedByHost, now: now)
        let step = roomMic.look(roomMuted: roomMicMuted, inCall: inCall, onAudio: onCallAudio, callMuted: callMuted,
                                silentIn: !zoomChatClient.myMicrophoneIsBack,
                                riding: zoomChatClient.soundRiding, doubtful: zoomChatClient.soundMute.doubtful, now: now)
        if step.muted != roomMicMuted { roomMicMuted = step.muted }
        zoomChatClient.muteMicOnJoin(step.muted)   // before any join: the button is what the call starts with
        zoomChatClient.holdMyMicrophone(step.hold)
        zoomChatClient.followRoomSound(muted: step.muted, onAudio: onCallAudio, firstLook: firstLook, now: now)
        if step.ask {
            zoomChatClient.soundMute.asked()
            _ = zoomChatClient.setMyMute(true)
        }
        if step.state != roomMicOff { roomMicOff = step.state }
        if step.back != roomMicReturn { roomMicReturn = step.back }
        followRoomSharedSound(onAudio: onCallAudio, now: now)
        noteSharedSoundOut()
        // Not confirmed yet: looked at again as soon as the swap is due, not on the next half second.
        if step.ask && !step.hold {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((RoomMicKeeper.swapAfter + 0.05) * 1_000_000_000))
                self?.followRoomCallMute()
            }
        }
        // The call shows Greenroom's own picture, which a camera turned off is already out of. Only when the call
        // is using your camera itself (our picture couldn't be put in) does the call have to agree.
        let seen = inCall && cameraIsOff && !zoomChatClient.stageVideoActive && zoomChatClient.myVideoIsOn
        let camera = roomCameraWatch.look(due: seen, now: now)
        if seen { stopMyVideoAgain() }
        if camera != roomCameraOff { roomCameraOff = camera }
    }

    /// "Try again" on the line that says they may still hear or see you, or can't hear you.
    func retryRoomOff() {
        roomMic.retry()
        // The SDK is given your microphone again, in case taking the silent one out was not enough.
        if roomMicReturn != .settled {
            _ = zoomChatClient.selectMicrophone(uid: micDeviceUID, name: nil)
        }
        roomCameraWatch.retry()
        followRoomCallMute()
    }

    /// A room opened or closed.
    func resetRoomOff() {
        roomTakeComing = false
        roomViewChoice = RoomViewChoice()   // a layout picked by hand is that room's alone
        roomViewReport = RoomViewReport()
        roomMic = RoomMicKeeper()
        roomCameraWatch = RoomOffWatch()
        roomMicOff = .settled
        roomCameraOff = .settled
        roomMicReturn = .settled
        roomVideoHeldOff = false
        zoomChatClient.muteMicOnJoin(nil)
        zoomChatClient.holdMyMicrophone(false)
        zoomChatClient.roomSoundClosed()
        roomSoundRetryTask?.cancel()
        roomSoundRetryTask = nil
        roomSoundRetry = RoomRetry()
        roomSoundTries = RoomSoundTries()
        roomSoundReport = SharedSoundReport()
        _ = zoomChatClient.ownSound.meter.take()
        roomSharedSoundOut = false
        roomSharedSoundStopped = false
        roomGuestsCannotHear = false
        // However the room closed, its second camera closes with it.
        let secondWasShown = roomSecond.shown != nil
        roomSecond = RoomSecondState()
        // Nor is anybody cut out for its layout any more.
        let cutMe = roomCutouts.me
        roomCutouts = RoomCutouts()
        if cutMe { requestShapeApply() }
        if secondWasShown { cameraSetupChanged() }
        // Its background, and its "Participants see", are its own.
        roomLook = nil
        roomPeopleSee = RoomPeopleSee()
        roomPictureLingers = false
        roomPictureTurn = RoomPictureTurn()
    }

    /// The meeting's own Mute: it joins the audio first when this Mac is not on it.
    func toggleRoomCallMute() {
        guard roomIsCall, roomIsLive else { return }
        ensureMeetingControls()
        meetingControls?.toggleMute()
        objectWillChange.send()
    }

    func startRoomShare() -> Bool {
        guard roomIsLive, !roomIsHushed else { return false }
        guard StageCompositor.screenRecordingGranted else {
            StageCompositor.requestScreenRecordingAccess()
            return false
        }
        // The screen it starts on is fixed for the room, so a screen plugged in later never moves it.
        let facts = RoomShareFacts(displays: LocalDeviceResolver.activeDisplays().map {
            RoomShareDisplay(id: $0.id, name: "", isMain: $0.isMain)
        }, taken: LiveRoomAudience.screensInUse)
        if let screen = facts.screen(screenCaptureDisplayUUID) {
            chooseRoomDisplay(screen.id)
        } else if !facts.displays.isEmpty {
            LiveRoomAudience.tell(RoomShareAsk.noFreeScreen)
            return false
        }
        if shareTarget.kind != .display { stopRoomDrawing() }
        setRoomShare(.display)
        if !roomIsCall {
            setStageScreenOn(true)
            markRoomSettings(["stageLayoutState"])
        }
        return true
    }

    func stopRoomShare() {
        guard roomIsOpen else { return }
        stopRoomDrawing()
        setRoomShare(.nothing)
        if !roomIsCall {
            setStageScreenOn(false)
            markRoomSettings(["stageLayoutState"])
        }
    }

    /// macOS's own Stop sharing: in a room it is Stop. False elsewhere, where the capture is started again.
    func screenStoppedBySystem() -> Bool {
        guard roomIsOpen, shareTarget.kind.capturesScreen else { return false }
        NotificationCenter.default.post(name: .roomShareStoppedBySystem, object: nil)   // said first: you stopped it
        stopRoomShare()
        return true
    }

    private func setRoomShare(_ kind: ShareTarget.Kind) {
        var target = shareTarget
        target.kind = kind
        if target != shareTarget { shareTarget = target }
    }

    // MARK: The room's session folder

    /// Whether the folder the room holds is being written.
    var roomSessionIsBusy: Bool { isRecording || isSavingRecording || takeBusy || recordingCountdown != nil }

    /// The room's session is about to be deleted: the room lets go of it, so the next Record makes a new
    /// folder. Nothing is announced or sent for it.
    func letGoOfRoomSession(_ folder: URL) {
        guard roomIsOpen, !roomSessionIsBusy else { return }
        if lastFinishedRecording?.deletingLastPathComponent().path == folder.path { lastFinishedRecording = nil }
        guard sessionFolder?.path == folder.path else { return }
        dropHeldSessionFolder()
    }

    /// Quit with a room still holding a session: its row gets its end, as a Record take's does.
    func endRoomSessionForQuit() {
        // A normal quit closes as End does, codes taken after a crash and not yet used too.
        if RoomsSurface.isOn { RoomLeftovers.shared.roomClosed() }
        guard roomIsOpen, let folder = sessionFolder, FileManager.default.fileExists(atPath: folder.path),
              !SessionFolderRules.isEffectivelyEmpty(folder) else { return }
        SessionLibrary.shared.sessionEnded(folder: folder, closesRow: true)
    }

    // MARK: Starts from outside a room

    /// True when a start must not go ahead: the Rooms window has been brought forward instead
    /// (RoomSessionRules.sendsStartToRooms). The room's own starts do not ask this.
    func sendStartToRooms() -> Bool {
        guard RoomSessionRules.sendsStartToRooms(roomsInterface: RoomsSurface.isOn) else { return false }
        showRooms()
        return true
    }

    func showRooms() {
        mainPage = stageSessionUp ? .stageConsole : .home
        NSApp.activate(ignoringOtherApps: true)
        mainWindowOpenedOnPurpose()
        SwiftUIActions.openWindow?(id: "main")
        showMainWindow()
    }

    /// After the session is down (or never came up): the person's own settings again. Deferred a turn, so it
    /// runs after the rest of the stop.
    func scheduleRoomRestore() {
        Task { @MainActor [weak self] in
            guard let self, self.roomIsOpen, !self.phase.isSessionUp, !self.phase.isStopping else { return }
            self.restoreRoomSettings()
        }
    }

    private func restoreRoomSettings() {
        let due = RoomSettingsSnapshot.due(in: defaults)
        RoomSettingsSnapshot.write(due, to: defaults)
        micDeviceUID = SavedSettings.micDeviceUID.load(from: defaults)
        speakerDeviceUID = SavedSettings.speakerDeviceUID.load(from: defaults)
        extraMicUIDs = SavedSettings.extraMicUIDs.load(from: defaults)
        recordingCountdownSeconds = SavedSettings.recordingCountdownSeconds.load(from: defaults)
        look = CameraLook.load(from: defaults)
        className = SavedSettings.className.load(from: defaults)
        screenCaptureDisplayUUID = SavedSettings.screenCaptureDisplayUUID.load(from: defaults)
        stageLayoutState = SavedSettings.stageLayoutState.load(from: defaults)
        cameraSetup = CameraSetup.load(from: defaults,
                                       oldMeetingCameraID: SavedSettings.meetingCameraDesignID.load(from: defaults))
        meetingMode = SavedSettings.meetingMode.load(from: defaults)
        // Setting the properties saved them again, so a key that had no value is taken away once more.
        RoomSettingsSnapshot.write(due, to: defaults)
        RoomSettingsSnapshot.release(in: defaults)
        stopRoomAsk()
        stopOneLink()
        if RoomsSurface.isOn { RoomLeftovers.shared.roomClosed() }
        endRoomLastFive()
        forgetRoomPeople()
        roomIsOpen = false
        followShapeMask()
        roomIsCall = false
        syncWifiCamera()
    }
}
