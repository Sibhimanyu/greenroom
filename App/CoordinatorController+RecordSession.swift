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
        // A Record session holds the active layout the way Start does (meeting-setup R6.1), so Home's
        // layout tile and every `layoutChoiceLocked` read name it. It arranges nothing: Record places no
        // windows, so `sessionArranges` is false and every placing gate stays shut.
        sessionTemplate = layoutLibrary.active
        sessionArranges = false
        studioPreviewOn = true
        lastStartWasRecordFlow = true
        recordFlowHUD = true
        statusLines = []
        startReadiness = .init(steps: RecordStartFlow.stepLabels.map { .init(label: $0, state: .pending) })
        recordPrompt.flowBegan()
    }

    func letTheIslandOpen() async { await ReadinessHUDController.letItOpen() }

    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress) {
        startReadiness.steps[step.rawValue].state = progress == .active ? .active : .done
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

    func setTakeBusy(_ busy: Bool) { takeBusy = busy }

    func prepareTakeFolder() -> URL {
        let startedAt = Date()
        let folder = SessionFolders.uniqueSessionFolder(
            named: SessionFolders.sessionFolderName(className: className, started: startedAt, fallback: "Recording"),
            in: SessionFolders.recordingsDirectory)
        sessionFolder = folder
        sessionStartedAt = startedAt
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

    func discardTakeFolder() {
        discardEmptySessionFolder()
        sessionFolder = nil
        sessionStartedAt = nil
    }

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
