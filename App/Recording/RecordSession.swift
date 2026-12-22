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
//     startTake() / endTake()      Stage (docs/specs/stage-mode.md S14): a take inside a session that is already up, and
//                                  its end with the session kept (Stop recording on the console)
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
    /// After the island opens and before the picture: the workspace's apps open and its windows are placed (Record only;
    /// a workspace that moves no windows, and Stage, do nothing).
    func arrangeWorkspace()
    /// The session's end (or an abandoned start): the workspace's "close when I stop" apps close, as after a meeting.
    func closeWorkspace() async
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
    func finishTake(endsSession: Bool) async -> String?
    /// A take that is already closing its file (the console's Stop recording pressed a moment before End session) is waited
    /// for, so the picture is never put away under a writer that is still finishing. Returns at once when no file is closing.
    func waitForTakeFileToClose() async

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

    // Stage (S14): a session that is brought up without a take
    /// Whether Get ready ends in a take (Record) or stops once the picture is up (Stage).
    var startsWithTake: Bool { get }
    /// A start that takes no recording has finished: the session is up (Stage opens its audience questions here).
    func sessionIsUp()
    /// The session is over (End session): Stage closes its audience questions here.
    func sessionEnded()
    /// The start task has finished and the phase says so: a surface that waited for it (Stage's console) may open.
    func startSettled()
}

extension RecordSessionHost {
    // Record mode: every start takes, and has nothing to open or close.
    var startsWithTake: Bool { true }
    func sessionIsUp() {}
    func sessionEnded() {}
    func startSettled() {}
    func arrangeWorkspace() {}
    func closeWorkspace() async {}
    func waitForTakeFileToClose() async {}
}

@MainActor
final class RecordSession {
    /// Weak: a host that is gone makes every entry a quiet no-op.
    private weak var host: RecordSessionHost?
    /// Get ready, while it is in flight.
    private(set) var startTask: Task<Void, Never>?
    /// A take started from inside the session (Stage), from its countdown to the tape rolling.
    private(set) var takeTask: Task<Void, Never>?
    /// A take is being finished and saved (Stop recording): a second press does nothing.
    private var endingTake = false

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
            self.host?.startSettled()
        }
    }

    private func runFlow() async {
        guard let host else { return }
        var flow = RecordStartFlow(takes: host.startsWithTake)
        var action = flow.handle(.begin)
        do {
            run: while true {
                switch action {
                case .buildPicture:
                    await host.letTheIslandOpen()
                    try Task.checkCancellation()
                    host.arrangeWorkspace()
                    host.markRecordStep(.picture, .active)
                    try await host.buildPicture()
                    try Task.checkCancellation()
                    host.apply(.recordPictureUp)
                    host.pictureIsUp()
                    host.markRecordStep(.picture, .done)
                    action = flow.handle(.pictureReady)
                case .countdown:
                    let proceed = try await countdownStep()
                    action = flow.handle(proceed ? .countdownFinished : .cancelled)
                case .beginTake:
                    host.markRecordStep(.recording, .active)
                    try await beginTake()
                    host.micProbeOff()
                    host.markRecordStep(.recording, .done)
                    action = flow.handle(.takeStarted)
                case .finish:
                    // Every step settled: the island's "Live" beat, then it folds.
                    host.finishReadiness(liveConfirmed: host.phase.isRecording)
                    if !flow.takes { host.sessionIsUp() }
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

    /// The steps between the picture and the tape: the microphone ask, the sound probe, the countdown on the island and
    /// the sound check. True when the countdown ran out and the sound is fine (or chosen anyway); false when it was
    /// cancelled or the person chose to fix the microphone. Throws `CancellationError` when the start itself was cancelled.
    private func countdownStep() async throws -> Bool {
        guard let host else { throw CancellationError() }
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
                return false
            case .cancelled:
                throw CancellationError()
            }
        }
        if finished, host.countdownSeconds > 0 { host.countdownGo() }
        return finished
    }

    /// Puts the half-started picture away exactly as Stop would, so the next try begins clean and no camera stays open
    /// behind an abandoned attempt.
    private func abandon() async {
        guard let host else { return }
        host.flowAbandoned()
        host.micProbeOff()
        host.discardTakeFolder()
        await host.closeWorkspace()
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

    // MARK: A take inside a session (Stage, S14.4)

    /// The console's Record: the same steps a Record start runs after its picture (microphone ask, sound probe, the
    /// countdown on the island, the sound check, the tape), with the session and its picture kept whatever happens. A
    /// cancelled countdown or a failed take leaves the session up with no take. Refused unless a take may begin now.
    func startTake() {
        guard let host, takeTask == nil, !endingTake, !host.phase.isRunning else { return }
        let p = host.phase
        guard SessionRunRules.mayBeginRecordTake(recordSessionUp: p.recordOnlyActive, rolling: p.isRecording,
                                                 saving: p.isSavingRecording, stopping: p.isStopping) else { return }
        takeTask = Task { @MainActor [weak self] in
            await self?.runTake()
            self?.takeTask = nil
        }
    }

    private func runTake() async {
        guard let host else { return }
        do {
            let proceed = try await countdownStep()
            guard proceed else {
                host.log("Recording cancelled.")
                host.micProbeOff()
                return
            }
            try await beginTake()
            host.micProbeOff()
        } catch {
            host.micProbeOff()
            if error is CancellationError {
                host.log("Recording start cancelled.")
            } else {
                host.log("Couldn\u{2019}t start recording: \(error.localizedDescription)")
                host.notifyStartFailed(error.localizedDescription)
            }
        }
    }

    /// The console's Stop recording: the take is finished and saved, the session and its picture stay up, and the
    /// after-recording step runs for this take (S14.6). `stopSession()` is the End session path.
    func endTake() {
        guard let host, !endingTake, host.phase.isRecording, !host.phase.isStopping else { return }
        endingTake = true
        host.disarmExit()
        Task { @MainActor [weak self] in
            guard let self, let host = self.host else { return }
            host.log("Stopping the recording\u{2026}")
            let saved = await host.finishTake(endsSession: false)
            self.endingTake = false
            host.reconcileWindow()
            if let saved { host.recordingFinished(path: saved) }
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
        // A take still counting down or starting (Stage) is waited for the same way.
        let pendingTake = takeTask
        pendingTake?.cancel()
        Task { @MainActor [weak self] in
            await pending?.value
            await pendingTake?.value
            guard let self, let host = self.host else { return }
            // The order, whatever was in flight: any start waited for, then a file already closing waited for, then the take
            // finished (writer closed, sidecars final), and only then the picture and the capture sources put away.
            await host.waitForTakeFileToClose()
            host.log("Stopping\u{2026}")
            let saved = await host.finishTake(endsSession: true)
            // A start that failed has already torn down (and closed the workspace); this one has not.
            if host.phase.recordOnlyActive { await host.closeWorkspace() }
            if host.phase.recordOnlyActive { await host.tearDownRecordingScene() }
            host.apply(.recordPictureDown)
            host.sessionEnded()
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
