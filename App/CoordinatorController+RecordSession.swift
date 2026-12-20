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
        guard sessionMode == .stage else { return }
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
    }

    /// End session: the questions room closes (the audience page goes back to waiting), then the presenter's run starts
    /// over, because closing the room also ended the presenter's stage room on the server.
    func sessionEnded() {
        guard sessionMode == .stage else { return }
        closeStageConsole()
        clearEveryShare()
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

    func letTheIslandOpen() async { await ReadinessHUDController.letItOpen() }

    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress) {
        setReadinessStep(step.rawValue, progress == .active ? .active : .done)
    }

    func buildPicture() async throws { try await buildScene() }

    func pictureIsUp() { bringInExtraCameras(); syncSelfView() }

    func askForMicrophone() async { await askForMicrophoneIfNeeded() }

    func countdown(announceGo: Bool) async -> Bool { await recordCountdown.run(announceGo: announceGo) }

    func countdownGo() { NotchStatusController.shared.countdownGo() }

    func checkSound(since probeStart: Date) async -> RecordSoundGate {
        switch await preCheckRecordSound(since: probeStart) {
        case .ok, .recordAnyway:
            return .proceed
        case .fix(let verdict):
            fixMicrophone(for: verdict)
            log("Recording not started: the microphone sends no sound.")
            return .stopped
        case .cancelled:
            return .cancelled
        }
    }

    func setTakeBusy(_ busy: Bool) { setTakeBusyFlag(busy) }

    func prepareTakeFolder() -> URL {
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
        metadata.kind = (sessionMode == .stage ? SessionMetadata.Kind.stage : SessionMetadata.Kind.recording).rawValue
        metadata.mode = sessionMode == .stage ? "stage" : "record"
        let typed = SessionFolders.sanitizedClassName(className)
        metadata.title = typed.isEmpty ? nil : typed
        metadata.save(in: folder)
        log("Recording into \u{201C}\(folder.lastPathComponent)\u{201D} in Documents/Greenroom.")
    }

    func discardTakeFolder() { releaseSessionFolder() }

    func micProbeOff() { recorder?.setMicProbe(false) }

    func finishReadiness(liveConfirmed: Bool) { finishStartReadiness(liveConfirmed: liveConfirmed) }

    func failReadiness(_ message: String) { failStartReadiness(message) }

    func notifyStartFailed(_ message: String) {
        Notifier.post(title: "Greenroom couldn\u{2019}t start recording", body: message)
    }

    func flowAbandoned() { recordPrompt.flowAbandoned() }

    func cancelCountdown() { cancelRecordingCountdown() }

    func revivePreview() { revivePreviewIfStalled() }

    func reconcileWindow() { reconcileMainWindow() }
}
