import Foundation

// RecordSession: Record mode's life, from Get ready to the last take put away (docs/specs/session-phase.md, follow-up).
//
// Record mode is a session with no meeting: the picture comes up, a countdown, a take, and (when the person ends it)
// the file saved and the picture put away. The steps and their order are `RecordStartFlow`'s (a pure state machine); this
// module runs them and owns what the coordinator used to spell out inline: the start task, the one place a failed or
// cancelled start is unwound, how a take gets its folder, and how the session stops (waiting for a start still in
// flight, because its steps are not cancellation-aware). Callers cross a small interface:
//
//     getReady()                   Home's Start Recording, the shortcut, the menu bar: one flow, no screen of its own
//     stopSession()                finish the take, put the picture away, wait for a start still in flight
//
// What it cannot own comes through `RecordSessionHost`: the picture (`buildScene`), the island's steps, the microphone
// checks, the countdown, the take's folder and recorder, and the windows. Foundation only: the tests drive it with a fake
// host and the real `RecordStartFlow`.

/// The island's two steps for a Record start (`RecordStartFlow.stepLabels`).
enum RecordStep: Int { case picture = 0, recording = 1 }
enum RecordProgress { case active, done }

/// What the pre-check of the microphone decided, once the countdown ran.
enum RecordSoundGate: Equatable {
    /// Sound is fine (or the person chose to record anyway).
    case proceed
    /// No sound and the person chose to fix it: the start is put away (the host has already said why).
    case stopped
    /// The start was cancelled while it asked.
    case cancelled
}

@MainActor
protocol RecordSessionHost: AnyObject {
    var phase: SessionPhase { get }
    func apply(_ event: SessionPhase.Event)
    func log(_ line: String)

    // Getting ready
    /// Holds the layout, opens the island with its two steps, forgets an earlier prompt.
    func beginGetReady()
    /// The island grows before the picture work takes the main thread.
    func letTheIslandOpen() async
    func markRecordStep(_ step: RecordStep, _ progress: RecordProgress)
    func buildPicture() async throws
    /// A second camera, if switching is on, and the director to cut to it (the same as a meeting).
    func pictureIsUp()
    func askForMicrophone() async
    /// The microphone opens now, so sound is checked during the countdown. Nil when there is nothing to check.
    func startSoundProbe() -> Date?
    func countdown(announceGo: Bool) async -> Bool
    var countdownSeconds: Int { get }
    func countdownGo()
    func checkSound(since probeStart: Date) async -> RecordSoundGate

    // The take
    func setTakeBusy(_ busy: Bool)
    /// A folder of its own for this take, named by the name on Home now; sets the session folder and start time.
    func prepareTakeFolder() -> URL
    func rollTake() throws
    /// Only once the tape is rolling: the take's metadata and the "Recording into ..." line.
    func takeIsRolling(in folder: URL)
    func discardTakeFolder()
    /// The take holds the microphone now.
    func micProbeOff()
    func finishTake() async -> String?

    // Finishing, failing, putting away
    func finishReadiness(liveConfirmed: Bool)
    func failReadiness(_ message: String)
    func notifyStartFailed(_ message: String)
    func mainWindowStartFailed()
    func flowAbandoned()
    func tearDownRecordingScene() async
    func revivePreview()
    func disarmExit()
    func cancelCountdown()
    func recordingFinished(path: String)
    func reconcileWindow()
}

@MainActor
final class RecordSession {
    /// Weak: a host that is gone makes every entry a quiet no-op.
    private weak var host: RecordSessionHost?
    /// Get ready, while it is in flight.
    private(set) var startTask: Task<Void, Never>?

    init(host: RecordSessionHost) { self.host = host }

    // MARK: Get ready

    func getReady() {
        guard let host, host.phase.canStart else { return }
        host.apply(.recordStartRequested)
        let startID = host.phase.startID
        host.beginGetReady()
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await runFlow()
            self.host?.apply(.recordStartTaskFinished(startID: startID))
        }
    }

    private func runFlow() async {
        guard let host else { return }
        var flow = RecordStartFlow()
        var action = flow.handle(.begin)
        do {
            run: while true {
                switch action {
                case .buildPicture:
                    await host.letTheIslandOpen()
                    try Task.checkCancellation()
                    host.markRecordStep(.picture, .active)
                    try await host.buildPicture()
                    try Task.checkCancellation()
                    host.apply(.recordPictureUp)
                    host.pictureIsUp()
                    host.markRecordStep(.picture, .done)
                    action = flow.handle(.pictureReady)
                case .countdown:
                    // The one place the recorder flow asks for the microphone (before the take, so it has an audio track).
                    await host.askForMicrophone()
                    try Task.checkCancellation()
                    let probeStart = host.startSoundProbe()
                    let finished = await host.countdown(announceGo: false)
                    try Task.checkCancellation()
                    if finished, let probeStart {
                        switch await host.checkSound(since: probeStart) {
                        case .proceed:
                            break
                        case .stopped:
                            action = flow.handle(.cancelled)
                            continue run
                        case .cancelled:
                            throw CancellationError()
                        }
                    }
                    if finished, host.countdownSeconds > 0 { host.countdownGo() }
                    action = flow.handle(finished ? .countdownFinished : .cancelled)
                case .beginTake:
                    host.markRecordStep(.recording, .active)
                    try await beginTake()
                    host.micProbeOff()
                    host.markRecordStep(.recording, .done)
                    action = flow.handle(.takeStarted)
                case .finish:
                    // Every step settled: the island's "Live" beat, then it folds.
                    host.finishReadiness(liveConfirmed: host.phase.isRecording)
                    break run
                case .putAway:
                    host.log("Recording cancelled.")
                    await abandon()
                    host.finishReadiness(liveConfirmed: false)
                    break run
                case .showFailure, .idle:
                    break run
                }
            }
        } catch {
            if error is CancellationError {
                host.log("Recording start cancelled.")
                await abandon()
                host.finishReadiness(liveConfirmed: false)
            } else {
                let message = error.localizedDescription
                host.log("Couldn\u{2019}t start recording: \(message)")
                await abandon()
                // The island keeps the failure, with Try again and Close.
                host.failReadiness(message)
                host.notifyStartFailed(message)
                host.mainWindowStartFailed()
            }
        }
    }

    /// Puts the half-started picture away exactly as Stop would, so the next try begins clean and no camera stays open
    /// behind an abandoned attempt.
    private func abandon() async {
        guard let host else { return }
        host.flowAbandoned()
        host.micProbeOff()
        host.discardTakeFolder()
        await host.tearDownRecordingScene()
        host.apply(.recordPictureDown)
        host.revivePreview()
    }

    // MARK: The tape

    /// A take, into a session folder of its own. Each take is a session in Sessions (kind "recording"). Throws when the
    /// recorder cannot start; a take that fails before the tape rolls leaves an empty folder, which is then removed.
    private func beginTake() async throws {
        guard let host else { throw CancellationError() }
        let p = host.phase
        guard SessionRunRules.mayBeginRecordTake(recordSessionUp: p.recordOnlyActive, rolling: p.isRecording,
                                                 saving: p.isSavingRecording, stopping: p.isStopping) else {
            throw CancellationError()
        }
        host.setTakeBusy(true)
        defer { host.setTakeBusy(false) }
        let folder = host.prepareTakeFolder()
        do {
            try host.rollTake()
            host.takeIsRolling(in: folder)
        } catch {
            host.discardTakeFolder()
            throw error
        }
    }

    // MARK: Stop

    /// Ends a Record-mode session: any take finished and saved first, then the picture torn down exactly as End Session
    /// leaves it, so the camera light goes off.
    ///
    /// A Get Ready still in flight is cancelled and then WAITED for, unlike a meeting's. Its steps are not
    /// cancellation-aware, so without the wait a take could start after this had already decided there was none to stop.
    func stopSession() {
        guard let host, !host.phase.isStopping else { return }
        // Stopping some other way answers the Stop question too.
        host.disarmExit()
        host.cancelCountdown()
        host.apply(.stopRequested)
        let pending = startTask
        pending?.cancel()
        Task { @MainActor [weak self] in
            await pending?.value
            guard let self, let host = self.host else { return }
            host.log("Stopping\u{2026}")
            let saved = await host.finishTake()
            // A start that failed has already torn down; this one has not.
            if host.phase.recordOnlyActive { await host.tearDownRecordingScene() }
            host.apply(.recordPictureDown)
            // The teardown tried to bring the preview back while the take still counted as running, so it could not
            // start the camera.
            host.revivePreview()
            host.apply(.recordStopFinished)
            host.reconcileWindow()
            // Last, as after a class: the upload question waits for everything else to have finished.
            if let saved { host.recordingFinished(path: saved) }
        }
    }
}
