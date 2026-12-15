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

    // Stage (S14): Start Session builds the picture and stops; the console's Record starts each take.
    var startsWithTake: Bool { meetingMode != .stage }

    /// The session is up: the audience's questions open now (S14.7), not when Stage was entered.
    func sessionIsUp() {
        guard meetingMode == .stage else { return }
        QuestionsService.shared.openSession()
    }

    /// A Stage start has ended with the session up: the main window becomes the console page (S14.3).
    func startSettled() {
        if StageSessionRules.opensConsolePage(isStage: meetingMode == .stage, sessionUp: stageSessionUp,
                                              startInFlight: phase.isRunning) {
            openStageConsole()
        }
        recordingChrome.refreshSurface(coordinator: self)
    }

    /// End session: the questions room closes (the audience page goes back to waiting), then the presenter's run starts
    /// over, because closing the room also ended the presenter's stage room on the server.
    func sessionEnded() {
        guard meetingMode == .stage else { return }
        closeStageConsole()
        Task { @MainActor in
            await QuestionsService.shared.closeSession()
            PresenterRTC.shared.restart()
        }
    }

    func letTheIslandOpen() async { await ReadinessHUDController.letItOpen() }

    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress) {
        setReadinessStep(step.rawValue, progress == .active ? .active : .done)
    }

    func buildPicture() async throws { try await buildScene() }

    func pictureIsUp() { bringInExtraCameras() }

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
        let startedAt = Date()
        let folder = SessionFolders.uniqueSessionFolder(
            named: SessionFolders.sessionFolderName(className: className, started: startedAt, fallback: "Recording"),
            in: SessionFolders.recordingsDirectory)
        holdSessionFolder(folder, startedAt: startedAt)
        return folder
    }

    func rollTake() throws { try sessionRun.beginTake() }

    func takeIsRolling(in folder: URL) {
        var metadata = SessionMetadata()
        metadata.kind = SessionMetadata.Kind.recording.rawValue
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
