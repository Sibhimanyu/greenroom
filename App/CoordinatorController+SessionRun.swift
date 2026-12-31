//
//  CoordinatorController+SessionRun.swift
//  Greenroom
//
//  The coordinator as `SessionRun`'s host: its phase, folder and log, and the effects a take triggers that live
//  elsewhere in the coordinator (sound routes, layer events, Zoom's audio, the clip store, the upload hand-off).
//  Thin on purpose: each method is a call to what was already here.
//

import AppKit
import Foundation

extension CoordinatorController: SessionRunHost {

    func notify(title: String, body: String) { Notifier.post(title: title, body: body) }

    /// A room never says saved of a file that plays nothing: it looks first, then says which.
    func notifySaved(title: String, body: String, file: URL) {
        guard RoomsSurface.isOn else { return notify(title: title, body: body) }
        Task { @MainActor in await postRoomSaved(title: title, body: body, file: file) }
    }

    func postRoomSaved(title: String, body: String, file: URL) async {
        var said = (title: title, body: body)
        if RoomsSurface.isOn {
            said = RoomTakeRules.savedNotice(seconds: await Self.playableSeconds(file), title: title, body: body)
        }
        Notifier.post(title: said.title, body: said.body)
    }

    func announceTakeStarted() {
        if roomIsOpen, let sessionFolder { roomTakeFolder = sessionFolder }
        Notifier.post(title: "Recording started",
                      body: "Greenroom is recording the composite. \(ShortcutStore.phrase(.toggleRecording)) stops it.")
    }

    /// Warn about space BEFORE the tape rolls, and warn rather than refuse: running out mid-class loses the tail of a
    /// recording, but blocking the button loses the whole thing, and only the teacher knows whether this class is worth
    /// the risk. Auto-record comes through here too.
    func checkFreeSpace() {
        // A room asks about the folder this recording will really go into.
        let room = roomIsOpen ? roomPlace().folder : nil
        guard let free = room.flatMap({ RoomsFolderRules.Probe.real.freeBytes($0) }) ?? SessionFolders.recordingsFreeBytes
        else { return }
        let readable = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        switch SessionFolders.spaceLevel(freeBytes: free) {
        case .critical:
            log("Only \(readable) free \u{2014} that may not last a full class. Recordings live in Documents/Greenroom.")
            Notifier.post(title: "Low disk space for recording",
                          body: "Only \(readable) free, which may not fit a full meeting.")
        case .low:
            log("\(readable) free \u{2014} room for roughly two more classes.")
        case .ok:
            break
        }
    }

    func prepareTake() -> TakeSettings {
        var settings = TakeSettings()
        settings.microphoneUID = micDeviceUID
        // One decision for what the take keeps (SoundRoutes.takePlan); the router routes from the same facts.
        let guestsComing = roomIsOpen && !roomIsCall && (roomIsAddingCall || oneLinkGuestCount > 0)
        let plan = freezeTakeSounds(expectingGuests: guestsComing)
        settings.recordsSystemAudio = recordsMacSound
        settings.recordsMeetingAudio = plan.meetingAudio
        // The owner's own shared sound (meeting-audio R11): with the same setting, in a meeting and in Record mode.
        settings.recordsShareSound = plan.shareSoundMix
        // Separate voices and the chat (docs/specs/recording-voices-and-chat.md).
        // A room keeps every voice from the first second, yours too, whether or not anybody else comes.
        settings.recordsVoices = plan.voices || roomIsOpen
        settings.ownerVoiceFromStart = roomIsOpen
        settings.recordsOwnShareTrack = plan.ownShareTrackAlone
        // R122. In a room a phone may pair and be turned on mid-take, so it always has somewhere to go.
        settings.recordsPhoneMic = roomIsOpen || PhoneMicRules.takeWantsPhoneMic(pairedPhones: wifiCamera.pairedCount)
        settings.extraMics = extraMicPicks()   // docs/specs/multiple-mics.md
        settings.voiceOwnerName = zoomChatClient.myName
            ?? (roomIsOpen ? (userDisplayName.isEmpty ? NSFullUserName() : userDisplayName) : "")
        settings.voiceOwnerUserID = zoomChatClient.myUserID ?? 0
        settings.voiceNameLookup = { [weak self] id, done in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(self?.oneLinkName(id) ?? self?.zoomChatClient.participantName(userID: id)) } }
        }
        settings.recordsChat = saveChatWithRecording && (guestsComing || phase.stageLive && !recordOnlyActive)
        // R63.3: kept like the chat. A room keeps its reactions whatever is chosen about chat.
        settings.recordsReactions = settings.recordsChat || (RoomsSurface.isOn && roomIsOpen)
        settings.questionSeed = QuestionsService.shared.beginTakeLog(room: roomIsOpen)   // stage-questions Q2.3
        // A screen file, a camera file and the layout (docs/specs/recording-layers.md), in every mode (studio-recording
        // R64.1); a meeting take also saves each other person and the screen someone else shares (R148).
        settings.recordsLayers = saveLayersForEditing
            && TakeLayerPolicy.wantsLayers(mode: sessionMode, layerSource: true)
        // R78: the first frame waits for what the picture is going to show: the screen while sharing one, the first
        // camera when it is in the picture, the second when two are drawn.
        let picture = makeStageConfiguration()
        let layout = picture.normalizedLayout
        settings.firstFramePieces.screen = layout.showsContent && picture.share.kind.capturesScreen
            && StageCompositor.screenRecordingGranted
        settings.firstFramePieces.camera = layout.showsCamera && !picture.cameraUIDs.isEmpty
        settings.firstFramePieces.camera2 = settings.firstFramePieces.camera && program?.drawsTwoCameras == true
        meetingAudioRefusalShown = false
        roomGuestSoundRefused = false
        recorder?.mixesExtraMics = roomIsOpen
        recorder?.mixesPhones = roomIsOpen && (!roomPhoneMics.isEmpty || !settings.extraMics.isEmpty)
        recorder?.keepsSoundTrack = roomIsOpen
        recorder?.holdsSecondCameraVoice = roomHoldsSecondCameraVoice
        return settings
    }

    func takeIsRolling(wantsMeetingAudio: Bool) {
        SessionLibrary.shared.takeClock = { [weak self] in self?.recorder?.elapsedMilliseconds }
        SessionLibrary.shared.takeBegan()
        logChatAtTakeStart()
        refreshSoundRoutes()
        if let recorder { startLayerEvents(recorder) }
        // A room not yet in its call has no meeting sound to start: the call starts it when it is up.
        if wantsMeetingAudio, !(roomIsOpen && !roomIsCall), let recorder { startMeetingAudio(for: recorder) }
    }
}

extension CoordinatorController {

    /// The recorder of a session, made with its picture: it films the program (else the stage), tells the coordinator
    /// when it stops by itself or the microphone changes, and every sound reaches it through the one router.
    func attachNewRecorder(to stage: StageCompositor) {
        let recorder = SessionRecorder(source: program ?? stage, microphoneUID: micDeviceUID, log: { [weak self] line in
            Task { @MainActor in self?.log(line) }
        })
        recorder.ownerMuted = roomMicMuted
        recorder.onUnexpectedStop = { [weak self] message in
            Task { @MainActor in self?.recorderStoppedItself(message) }
        }
        recorder.onLayersStopped = { [weak self] message in
            Task { @MainActor in self?.notify(title: "Editing layers stopped", body: message) }
        }
        recorder.onExtraMicLost = { [weak self] name in
            Task { @MainActor in
                if RoomsSurface.isOn, self?.roomIsOpen == true, self?.isRecording != true { return }
                self?.notify(title: "Microphone disconnected", body: "\(name) stopped. The recording goes on, and it joins again when it is back.")
            }
        }
        if RoomsSurface.isOn {
            recorder.asksFreeSpace = RoomsFolderRules.Probe.real.freeBytes
            recorder.onMicLost = { [weak self] name in
                Task { @MainActor in self?.noteRoomMicLost(name) }
            }
        }
        recorder.onMicState = { [weak self] state in
            MainActor.assumeIsolated { self?.micState = state }
        }
        recorder.recordsSystemAudio = recordsMacSound
        // R63.6: the take's picture has no chat or reactions; the program tells the recorder what it would have drawn and where.
        program?.onLayout = { [weak recorder] layout in recorder?.noteProgramLayout(layout) }
        // Every sound goes through one router (docs/specs/meeting-audio.md): the Mac's, the owner's shared sound (R11, R69.5), the meeting's.
        sessionRun.attach(recorder)
        let router = makeSoundRouter(for: recorder)
        soundRouter = router
        stage.onSound = { [weak router] source, buffer in
            router?.deliver(source, capture: buffer)
            // Guests who came by link hear the sound you share, apart from what your microphone picks up of it.
            if source == .ownShare, RoomsSurface.isOn, let block = AudioMixer.floats(from: buffer) {
                GuestShareFeed.shared.push(block.samples)
            }
        }
        wireInputEvents(recorder, stage: stage)
    }

    /// Clicks and keystrokes beside each recording (`<video>.events.json`), for
    /// the editor's click ripples, key chips and auto-zoom. Meeting and
    /// Record-mode recordings both come through `buildScene`, so one hook
    /// covers both. Only while a screen is shared and Accessibility is on;
    /// otherwise the tracker does nothing (no prompt from here).
    /// `t` is the recorder's own clock (seconds since the file's first frame),
    /// and positions come from where the stage drew the screen.
    func wireInputEvents(_ recorder: SessionRecorder, stage: StageCompositor) {
        recorder.onRecordingStarted = { [weak self, weak recorder, weak stage] in
            guard let self, let recorder, let stage, self.shareTarget.kind.capturesScreen else { return }
            self.inputEvents.start(
                // Seconds into the file on the paused-adjusted clock; nil
                // while paused, so nothing done during a pause is logged.
                elapsed: { [weak recorder] in
                    guard let recorder, !recorder.isPaused else { return nil }
                    return recorder.elapsedMilliseconds.map { Double($0) / 1000 }
                },
                locate: { [weak stage] point in stage?.videoPosition(ofGlobalPoint: point) },
                videoURL: { [weak recorder] in recorder?.recordingURL })
        }
        recorder.onRecordingEnded = { [weak self] url in
            self?.inputEvents.stopAndSave(nextTo: url)
            if RoomsSurface.isOn { RoomsEditorDoor.shared.stillWriting = nil }
            if RoomsSurface.isOn, url == nil, self?.roomIsOpen == true { self?.roomNothingRecorded = true }
        }
        // A room says "Saved" as soon as its file is safe. Editing waits until everything beside it is written.
        recorder.onMainFileSaved = { [weak self] url in
            // The main queue keeps its order, so this runs before the end of the same stop clears `stillWriting`.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, RoomsSurface.isOn, self.roomIsOpen else { return }
                    RoomsEditorDoor.shared.stillWriting = url
                    self.roomTakeFile = url
                }
            }
        }
    }
}

// MARK: The stage's lifetime (SessionStage)

extension CoordinatorController: SessionStageHost {

    func makeStage() -> StageCompositor? { StageCompositor() }

    /// The camera seen, the green screen, the last error, the following app and the cameras' liveness, as the stage
    /// publishes them. Replaces the previous binding.
    func bindStageObservers(to made: StageCompositor) {
        stageObservers.removeAll()
        made.status.$personInView.removeDuplicates()
            .sink { [weak self] in self?.cameraSeesYou = $0 }
            .store(in: &stageObservers)
        made.status.$greenScreenFound.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.greenScreenFound = $0 }
            .store(in: &stageObservers)
        made.status.$lastError.compactMap { $0 }.removeDuplicates()
            .sink { [weak self] in self?.reportStageError($0) }
            .store(in: &stageObservers)
        made.status.$followingApp.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.followingSlideShowApp = $0 }
            .store(in: &stageObservers)
        made.status.$camerasLive.removeDuplicates()
            .sink { [weak self] in self?.camerasLiveChanged($0) }
            .store(in: &stageObservers)
        made.status.$cameraStandIn.removeDuplicates().dropFirst()
            .sink { [weak self] in
                self?.log($0 ?? "The camera you chose is back.")
            }
            .store(in: &stageObservers)
    }

    func releaseStageSidecars() {
        cancelScreenPermissionWatch()
        endDrawingTools()
        cameraDirector.stop()
    }

    func releaseStageUsers() {
        preview.stageStopped()
        tearDownProgram()
    }

    func stop(_ stage: StageCompositor) { stage.stop() }

    func resetStageState() {
        applySetupEvent(.meetingEnded)
        stageObservers.removeAll()
        followingSlideShowApp = nil
        cameraSeesYou = true
        greenScreenFound = []
    }
}

// MARK: The countdown (RecordCountdown)

extension CoordinatorController: RecordCountdownHost {
    var countdownSeconds: Int { recordingCountdownSeconds }
    func showCountdown(_ remaining: Int?) { recordingCountdown = remaining }
    func announceGo() { NotchStatusController.shared.countdownGo() }
    func waitOneSecond() async { try? await Task.sleep(nanoseconds: 1_000_000_000) }
}

// MARK: Asking before End and Stop (ExitAsker)

extension CoordinatorController: ExitAskHost {

    func exitAskChanged(_ state: ExitAskState?) { showExitAsk(state) }

    func exitAskNow() -> Date { Date() }

    func scheduleExitAsk(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> () -> Void {
        if stopQuestionWaits { return {} }
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }

    /// Esc keeps going: heard while Greenroom is in front, and while another app is when Accessibility is granted (as the
    /// countdown's Esc). A click anywhere but Confirm puts End back: in another app at once; in Greenroom checked just
    /// after the click is handled, so pressing Confirm (which answers and disarms first) is never mistaken for a click
    /// elsewhere. AppKit buttons swallow their mouse-up while tracking, hence the mouse-down check as well.
    func watchForExitDismissal(_ dismiss: @escaping @MainActor () -> Void) -> () -> Void {
        var monitors: [Any] = []
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53, let self, self.exitAsk != nil,
                  !EndAskRules.escapeIsTheDialogs(stopWaits: self.stopQuestionWaits, dialogUp: NSApp.modalWindow != nil)
            else { return event }
            dismiss()
            return nil
        }) { monitors.append(local) }
        if AXIsProcessTrusted(),
           let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
               guard event.keyCode == 53 else { return }
               MainActor.assumeIsolated {
                   if !EndAskRules.escapeIsTheDialogs(stopWaits: self?.stopQuestionWaits == true,
                                                      dialogUp: NSApp.modalWindow != nil) { dismiss() }
               }
           }) { monitors.append(global) }
        // A room's Stop question is a sheet with its own two buttons: only they and Esc answer it.
        if stopQuestionWaits { return { for m in monitors { NSEvent.removeMonitor(m) } } }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp], handler: { event in
            if event.type == .leftMouseUp {
                // A beat later: SwiftUI may run a button's action after the event.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { dismiss() } }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { dismiss() } }
            }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { dismiss() }
        }) { monitors.append(global) }
        return { for m in monitors { NSEvent.removeMonitor(m) } }
    }
}
