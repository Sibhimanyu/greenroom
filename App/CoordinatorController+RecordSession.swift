//
//  CoordinatorController+RecordSession.swift
//  Greenroom
//
//  The coordinator as `RecordSessionHost` (Record mode's life, `App/Recording/RecordSession.swift`): the island's two
//  steps, the microphone checks, the take's folder and metadata, and the windows. Each method is a call to what was
//  already in the coordinator; the order of the steps is `RecordSession`'s.
//

import Foundation

extension CoordinatorController: RecordSessionHost {

    func beginGetReady() {
        enterRecordGetReady(stepLabels: startsWithTake ? RecordStartFlow.stepLabels : RecordStartFlow.sessionStepLabels)
        recordPrompt.flowBegan()
    }

    func arrangeWorkspace() { arrangeRecordWorkspace() }
    func closeWorkspace() async { await closeRecordWorkspace() }

    // Stage (S14): Start Session builds the picture and stops; the console's Record starts each take.
    var startsWithTake: Bool { sessionMode != .stage }

    /// The session is up: the audience's questions open now (S14.7), not when Stage was entered.
    func sessionIsUp() {
        // A room makes its folder at Record and opens no questions.
        guard RoomSessionRules.opensSessionWhenUp(stage: sessionMode == .stage, roomIsOpen: roomIsOpen) else { return }
        // The folder is made now, not at the first recording, so the crew's notes and chat before it have somewhere to go.
        if sessionFolder == nil {
            let startedAt = Date()
            let folder = SessionFolders.uniqueSessionFolder(named: SessionFolders.sessionFolderName(className: className, started: startedAt, fallback: "Stage"), in: SessionFolders.recordingsDirectory)
            holdSessionFolder(folder, startedAt: startedAt)
            SessionLibrary.shared.sessionBegan(folder: folder, mode: .stage, typedTitle: SessionFolders.sanitizedClassName(className), startedAt: startedAt, makesRow: false)
        }
        QuestionsService.shared.openSession()
    }

    /// A Stage start has ended with the session up: the main window becomes the console page (S14.3).
    func startSettled() {
        if StageSessionRules.opensConsolePage(session: sessionMode, sessionUp: stageSessionUp,
                                              startInFlight: phase.isRunning) {
            openStageConsole()
        }
        recordingChrome.refreshSurface(coordinator: self)
        if roomIsOpen { scheduleRoomRestore() }   // a start that failed or was cancelled
    }

    /// End session: the questions room closes (the audience page goes back to waiting), then the presenter's run starts
    /// over, because closing the room also ended the presenter's stage room on the server.
    func sessionEnded() {
        guard sessionMode == .stage else { return }
        closeStageConsole()
        clearEveryShare()
        // A room made no presenter's room and opened no questions, so there is nothing to close on the server.
        if roomIsOpen {
            closeRoomServices()   // the take is saved by now
            scheduleRoomRestore()
            return
        }
        Task { @MainActor in
            // Final snapshot, rec.stop and the ledger outbox reach the service first, then the crew's notes and messages are pulled to
            // this Mac (crew-catalyst-sync K7.3), and only then is the room closed (live-truth A).
            await CoHostService.shared.finishForEnd()
            await CoHostService.shared.finishCrewRecords()
            QuestionsService.shared.recordingFacts = self.recordingFactsForLibrary()
            await QuestionsService.shared.closeSession()
            PresenterRTC.shared.restart()
        }
    }

    /// The one session-end path for everything that can sit in the screen slot: the presenter's picture, still, status card and
    /// deck, and the host's own slide on air. Done at once, not after the questions room closes (that left no credentials, so
    /// `PresenterRTC.restart()` returned early and the last frame stayed on Home's preview). The local screen capture is let go
    /// by `stopStage`.
    private func clearEveryShare() {
        OwnSlides.shared.clearOnAir()
        HostSlideMirror.shared.set(id: nil, image: nil)
        PresentationFeed.shared.setOwnSlide(nil)
        PresentationFeed.shared.presenterCleared()
    }

    /// Greenroom Rooms show no island (`NotchStatusController.update`), so there is nothing to wait for.
    func letTheIslandOpen() async {
        if RoomsSurface.isOn { return }
        await ReadinessHUDController.letItOpen()
    }

    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress) {
        setReadinessStep(step.rawValue, progress == .active ? .active : .done)
    }

    func buildPicture() async throws { try await buildScene() }

    func pictureIsUp() { bringInExtraCameras(); syncSelfView() }

    func askForMicrophone() async { await askForMicrophoneIfNeeded() }

    func countdown(announceGo: Bool) async -> Bool {
        await armShapeMask()
        return await recordCountdown.run(announceGo: announceGo)
    }

    func countdownGo() { NotchStatusController.shared.countdownGo() }

    func checkSound(since probeStart: Date) async -> RecordSoundGate {
        switch await preCheckRecordSound(since: probeStart) {
        case .ok, .recordAnyway:
            return .proceed
        case .fix(let verdict):
            sayRoomTakeHasNoSound()
            fixMicrophone(for: verdict)
            log("Recording not started: the microphone sends no sound.")
            return .stopped
        case .cancelled:
            sayRoomTakeHasNoSound()   // the question also times out with nobody there
            return .cancelled
        }
    }

    /// A room's take held back by the microphone check says why on the picture, with Try again.
    private func sayRoomTakeHasNoSound() {
        if roomIsOpen { roomTakeFailure = "The microphone sends no sound." }
    }

    func setTakeBusy(_ busy: Bool) { setTakeBusyFlag(busy) }

    func prepareTakeFolder() -> URL {
        // A room: a folder for this recording alone.
        if roomIsOpen { return roomRecordingFolder() }
        // A Stage session's folder was made when the session came up (`sessionIsUp`): its takes go into it.
        if sessionMode == .stage, let held = sessionFolder { return held }
        let startedAt = Date()
        let folder = SessionFolders.uniqueSessionFolder(
            named: SessionFolders.sessionFolderName(className: className, started: startedAt, fallback: sessionMode == .stage ? "Stage" : "Recording"),
            in: SessionFolders.recordingsDirectory)
        holdSessionFolder(folder, startedAt: startedAt)
        SessionLibrary.shared.sessionBegan(folder: folder, mode: sessionMode == .stage ? .stage : .record,
                                           typedTitle: SessionFolders.sanitizedClassName(className), startedAt: startedAt, makesRow: sessionMode != .stage)
        return folder
    }

    func waitForTakeFileToClose() async {
        if phase.isSavingRecording { log("Waiting for the recording to finish saving\u{2026}") }
        await waitForFileToClose(seconds: 30)
    }

    func rollTake() throws { try sessionRun.beginTake() }

    func takeIsRolling(in folder: URL) {
        var metadata = SessionMetadata.load(in: folder)   // keeps the `library` link made at the session's start
        let stage = sessionMode == .stage && !roomIsOpen   // a room has recordings, nothing else
        metadata.kind = (stage ? SessionMetadata.Kind.stage : SessionMetadata.Kind.recording).rawValue
        metadata.mode = stage ? "stage" : "record"
        let typed = SessionFolders.sanitizedClassName(className)
        metadata.title = typed.isEmpty ? nil : typed
        metadata.save(in: folder)
        if roomIsOpen {
            roomTakeFolder = folder
            openRoomQuestionsIfWanted(rolling: true)
        }
        log("Recording into \u{201C}\(folder.lastPathComponent)\u{201D} in Documents/Greenroom.")
    }

    func discardTakeFolder() { releaseSessionFolder() }

    func micProbeOff() {
        recorder?.setMicProbe(false)
        // Every way a start ends comes through here: taken, cancelled or failed.
        disarmShapeMask()
    }

    func finishReadiness(liveConfirmed: Bool) { finishStartReadiness(liveConfirmed: liveConfirmed) }

    func failReadiness(_ message: String) {
        // The island's Try again would start with the person's own settings, not the room's: the room says it instead.
        if roomIsOpen {
            roomStartFailure = RoomQuiet.names(message) ? "Something went wrong. Try again in a moment." : message
            finishStartReadiness(liveConfirmed: false)
            return
        }
        failStartReadiness(message)
    }

    func notifyStartFailed(_ message: String) {
        // A take inside a room that is up: the room says it on the picture.
        if roomIsOpen && stageSessionUp { roomTakeFailure = message }
        Notifier.post(title: "Greenroom couldn\u{2019}t start recording", body: message)
    }

    func flowAbandoned() { recordPrompt.flowAbandoned() }

    func cancelCountdown() { cancelRecordingCountdown() }

    func revivePreview() { revivePreviewIfStalled() }

    func reconcileWindow() { reconcileMainWindow() }
}
