import Foundation

// MeetingStart: a meeting's Start sequence and its unwinding (docs/specs/session-phase.md, follow-up).
//
// One click starts a whole session, in dependency order: the apps the workspace opens, the picture (screen + camera)
// up and installed as the meeting's video BEFORE the meeting opens, the meeting (hosted or joined), Zoom's word that
// we are in it, the surfaces changing over, Cues, the tape, the tiling. The steps and their order are
// `MeetingStartRules`' (a pure plan); this module runs them and owns what the coordinator used to spell out inline:
// the start task, the one place a failed or cancelled start is unwound, and `stop`, the teardown a live meeting, a
// cancelled start and a failed start all share. Callers cross a small interface:
//
//     begin()           Home's Start, the shortcut, the menu bar, a join by link
//     stop(failure:)    End, Cancel, quit, or a failed start unwinding itself
//
// What it cannot own comes through `MeetingStartHost`: each named step is one call into the coordinator's windows,
// Zoom client, layout engine, Cues and recorder. Foundation only: the tests drive it with a fake host, the real plan
// and the real SessionPhase.

/// The steps of a start the island counts, in the order they finish. Camera and meeting overlap in reality (the REST
/// call and the SDK auth run beside the picture), but they are reported in sequence: the meeting cannot COMPLETE
/// before the picture is live, and that dependency is the one the person is waiting on.
enum StartStep: Int, CaseIterable {
    case workspace, camera, creating, meeting, recording, tiling

    var label: String {
        switch self {
        case .workspace: return "Workspace"
        case .camera: return "Picture"
        case .creating: return "Creating meeting"
        case .meeting: return "Meeting"
        case .recording: return "Recording"
        case .tiling: return "Tiling windows"
        }
    }
}

enum StartStepState { case pending, active, done, failed, skipped }

@MainActor
protocol MeetingStartHost: AnyObject {
    /// A meeting the REST call created (instant start), ready to host.
    associatedtype Meeting
    /// What the failure card's button does when it is not Try again.
    associatedtype Fix

    var phase: SessionPhase { get }
    func apply(_ event: SessionPhase.Event)
    func log(_ line: String)

    // Before any step runs
    var startMode: MeetingStartRules.Mode { get }
    var refusalFacts: MeetingStartRules.Facts { get }
    var planInputs: (arranges: Bool, autoRecord: Bool) { get }
    func loadSecretsIfNeeded()
    /// Record mode is a session with no meeting: its own flow.
    func startRecordingFlow()
    /// Said on the island with Try again, not only in the log.
    func refuseStart(_ refusal: MeetingStartRules.Refusal)
    /// The route this start takes, named in the log and under any failure.
    func announceRoute()
    func surfaceOwnerStartBegan()
    /// Layout, share, the for-this-meeting changes dropped, whether the Meeting window is wanted, view windows.
    func chooseLayout()
    /// Named now, created later (the folder only exists once the tape rolls).
    func nameSessionFolder()
    /// The click: Home steps aside, the island takes the steps; a reference display's panel opens early.
    func showStartOnIsland()

    // Steps
    func markStep(_ step: StartStep, _ state: StartStepState)
    /// Opens the workspace's apps if it has any (and marks the step done or skipped).
    func openWorkspaceApps()
    func runMeetingPipeline() async throws
    func prepareMeeting() async throws -> Meeting?
    func prefetchSDKAuth() async
    /// Outputs go in the session's own folder, and the clip buffer is armed from the first minute.
    func installPictureOutputs()
    func ensureZoomLocalRecording() async
    func ensureHostVideo(for meeting: Meeting) async
    func hostMeeting(_ meeting: Meeting) async throws
    var guestJoinPresent: Bool { get }
    func joinByLink() async throws
    func joinByNumber() async throws
    /// Zoom's own status: InMeeting right now.
    var isInMeeting: Bool { get }
    func noteHostedStartOutcome()
    func wentLive()
    func startCuesIfEnabled()
    var isRecording: Bool { get }
    func startAutoRecording()
    /// Seen by the Recording step's proof: the take began, and the encoder took a frame.
    var recordingProof: (rolling: Bool, firstFrameWritten: Bool) { get }
    func showRecordingProofFailure(_ words: String)
    var placementFinished: Bool { get }
    func finishReadiness(liveConfirmed: Bool)
    func takeDisplayChangedDuringStart() -> Bool
    func openMissingWindowsAfterDisplayChange()

    // Ending
    func explainFailure(_ error: Error) -> (message: String, fix: Fix?)
    func failReadiness(_ message: String, fix: Fix?)
    func notifyStartFailed(_ message: String)
    func mainWindowStartFailed()

    // Stop
    func stopRecordingSession()
    /// True while the island carries a start (the bar's text is set).
    var isStartInBar: Bool { get }
    func clearStartBar(restoringHome: Bool)
    func disarmExit()
    func forgetSessionFolder()
    func cancelCountdown()
    func releaseSurfaceOwner()
    func abandonPendingZoomCallbacks()
    func stopCuesAtEnd()
    func closeMeetingChrome(fade: Bool)
    func closeWorkspaceApps() async
    func stopFollowLoop()
    func clearIsland()
    func letGoOfTheMeetingPicture(closingMeetingWindow: Bool)
    /// A beat between the window-follow loops stopping and the SDK tearing its windows down.
    func pauseBeforeLeaving() async
    func leaveAndEndMeeting()
    func finishTapeInBackground()
    func tearDownThePicture() async
    func resetForNextStart(keepingJoin: Bool)
    func resumePreview()
    func showMainWindowAgain()
    func presentOutcome()
}

@MainActor
final class MeetingStart<Host: MeetingStartHost> {
    private weak var host: Host?
    /// The start, while it is in flight.
    private(set) var startTask: Task<Void, Never>?
    /// The last stop's teardown, for tests and for waiting on it.
    private(set) var stopTask: Task<Void, Never>?

    init(host: Host) { self.host = host }

    // MARK: Start

    /// The Start sequence for either a host start or a join by link.
    func begin() {
        guard let host else { return }
        // Full lifecycle guard, not just the transition: the UI disables the button mid-session, but the global
        // hotkey has no disabled state, so without the extra checks it could stack a second meeting onto a live one.
        guard host.phase.canStart else { return }
        if host.startMode == .record {
            host.startRecordingFlow()
            return
        }
        host.loadSecretsIfNeeded()
        if let refusal = MeetingStartRules.refusal(host.refusalFacts) {
            host.refuseStart(refusal)
            return
        }

        host.apply(.meetingStartRequested)
        host.announceRoute()
        host.surfaceOwnerStartBegan()
        // This start's number: its task reports back with it, so a late end of an older, cancelled start cannot
        // clear this one.
        let startID = host.phase.startID
        host.chooseLayout()
        host.nameSessionFolder()
        host.showStartOnIsland()

        let inputs = host.planInputs
        let plan = MeetingStartRules.plan(mode: host.startMode, isGuestJoin: host.guestJoinPresent,
                                          arranges: inputs.arranges, autoRecord: inputs.autoRecord)
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.run(plan, startID: startID)
        }
    }

    private func run(_ plan: MeetingStartRules.Plan, startID: Int) async {
        // The meeting's preparation and the SDK auth overlap with the picture; held here so they are let go (and
        // waited for) before a failure is handled, as the structured form of them used to do.
        var preparing: Task<Host.Meeting?, Error>?
        var prefetching: Task<Void, Never>?
        do {
            for step in plan.steps {
                guard let host else { return }
                try await perform(step, in: plan, preparing: &preparing, prefetching: &prefetching, host: host)
            }
            // A join has nothing to prepare, but the structured form waited for it all the same.
            _ = try? await preparing?.value
            await prefetching?.value
        } catch {
            preparing?.cancel(); prefetching?.cancel()
            _ = try? await preparing?.value
            await prefetching?.value
            guard let host else { return }
            end(with: error, host: host)
        }
        host?.apply(.meetingStartTaskFinished(startID: startID))
    }

    private func perform(_ step: MeetingStartRules.Step, in plan: MeetingStartRules.Plan,
                         preparing: inout Task<Host.Meeting?, Error>?, prefetching: inout Task<Void, Never>?,
                         host: Host) async throws {
        switch step {
        case .workspace:
            host.openWorkspaceApps()

        case .picture:
            // Overlap everything that doesn't need the picture with the picture coming up: the REST meeting
            // creation and the Zoom SDK auth are pure network/SDK time.
            host.markStep(.camera, .active)
            preparing = Task { @MainActor in try await host.prepareMeeting() }
            prefetching = Task { @MainActor in await host.prefetchSDKAuth() }
            try await host.runMeetingPipeline()
            host.markStep(.camera, .done)
            host.installPictureOutputs()
            await prefetching?.value
            // Checkpoints between the big phases let Stop abandon a start cleanly (its teardown otherwise races the
            // meeting setup still running here). The steps themselves aren't cancellation-aware; between-steps is enough.
            try Task.checkCancellation()

        case .localRecording:
            await host.ensureZoomLocalRecording()
            try Task.checkCancellation()

        case .meeting:
            if plan.mode == .create { host.markStep(.creating, .active) }
            switch plan.mode {
            case .create:
                // The SDK IS the meeting client: one participant (you), hosting directly, sending Greenroom's own
                // picture, chat sent as you.
                guard let meeting = try await preparing?.value else {
                    throw NSError(domain: "Greenroom", code: 30, userInfo: [
                        NSLocalizedDescriptionKey: "Internal: the meeting wasn't prepared."
                    ])
                }
                host.markStep(.creating, .done)
                await host.ensureHostVideo(for: meeting)
                try Task.checkCancellation()
                host.markStep(.meeting, .active)
                try await host.hostMeeting(meeting)
            case .join:
                if host.guestJoinPresent { try await host.joinByLink() } else { try await host.joinByNumber() }
            case .record:
                break // routed to startRecordingFlow before any of this
            }
            try Task.checkCancellation()

        case .confirmMeeting:
            // Done only on Zoom's word: InMeeting, and still in it. A meeting Zoom ended while the last steps ran
            // is this start's failure, in words.
            if case .failed(let reason) = StartChoreography.islandEnd(.live(inMeeting: host.isInMeeting)) {
                throw NSError(domain: "Greenroom", code: 31, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            host.markStep(.meeting, .done)
            // A join says nothing about whether the owner's account can host (the Home warning).
            if !plan.isGuestJoin { host.noteHostedStartOutcome() }

        case .goLive:
            host.wentLive()

        case .cues:
            // Only now, with the meeting live: Cues never listens outside a class.
            host.startCuesIfEnabled()

        case .autoRecord:
            let wanted = !host.isRecording
            host.markStep(.recording, wanted ? .active : .skipped)
            if wanted {
                host.startAutoRecording()
                try await proveRecording(host)
            }

        case .tiling:
            if plan.arranges {
                switch StartChoreography.tilingStep(placementFinished: host.placementFinished) {
                case .done: host.markStep(.tiling, .done)
                case .failed(let words):
                    host.markStep(.tiling, .failed)
                    host.log(words)
                case .waiting: break
                }
            } else {
                host.markStep(.tiling, .skipped)
            }

        case .settle:
            // Clearing the steps is what makes Readiness.isLive true, which hands the panel back to its ordinary
            // behaviour.
            host.finishReadiness(liveConfirmed: host.isInMeeting)
            // A display was plugged or pulled while this was starting: anything placed before that settled is placed
            // against a screen arrangement that no longer exists.
            if host.takeDisplayChangedDuringStart(),
               DisplayChange.openMissingAfterStart(changedDuringStart: true, arranges: plan.arranges) {
                host.openMissingWindowsAfterDisplayChange()
            }
        }
    }

    /// Done once a frame is in the file, not when Record was asked for.
    private func proveRecording(_ host: Host) async throws {
        let asked = Date()
        while true {
            let proof = host.recordingProof
            switch StartChoreography.recordingStep(rolling: proof.rolling, firstFrameWritten: proof.firstFrameWritten,
                                                   waited: Date().timeIntervalSince(asked)) {
            case .done:
                host.markStep(.recording, .done)
                return
            case .waiting:
                try await Task.sleep(nanoseconds: 100_000_000)
            case .failed(let words):
                // The meeting is live and stays live; the take is what failed.
                host.markStep(.recording, .failed)
                host.log(words)
                host.showRecordingProofFailure(words)
                return
            }
        }
    }

    /// The one place a start that did not go live is unwound.
    private func end(with error: Error, host: Host) {
        let action = MeetingStartRules.endAction(isCancellation: error is CancellationError,
                                                 stopping: host.phase.isStopping)
        let unwind = MeetingStartRules.unwind(action)
        guard unwind.tearsDown else {
            // Stop abandoned the start on purpose. It closes the panel itself, so there is nothing to report on a
            // surface that is already going away.
            host.log("Start cancelled.")
            host.finishReadiness(liveConfirmed: false)
            return
        }
        let failure = host.explainFailure(error)
        host.log("Failed: \(failure.message)")
        // Left on screen rather than cleared: the island is the surface the person has been watching, so it is where
        // the failure belongs, named against the step it happened on, with Try again and Close on it.
        if unwind.showsFailureOnIsland { host.failReadiness(failure.message, fix: failure.fix) }
        if unwind.notifies { host.notifyStartFailed(failure.message) }
        // And the unwind: a failed start used to leave the cameras, the recorder and the half-started meeting running
        // behind the card. Same teardown as End Session, minus closing the failure card.
        if unwind.restoresHome { host.mainWindowStartFailed() }
        stop(failure: failure.message)
    }

    // MARK: Stop

    /// Fully tears down: finishes the recording, lets go of the meeting's video, and stops the cameras and the screen
    /// capture, so nothing carries over into the next Start.
    ///
    /// `failure` is set only when a Start failed and is being unwound: the teardown is the same, but the failure card
    /// (and the loop that draws it) is left on screen for the person to read, with Try again and Close.
    func stop(failure: String? = nil) {
        guard let host else { return }
        switch SessionRunRules.stopRoute(alreadyStopping: host.phase.isStopping, failed: failure != nil,
                                         recordMode: host.phase.isRecordMode) {
        case .ignore: return
        case .recordSession:
            host.stopRecordingSession()
            return
        case .meeting: break
        }
        host.apply(.stopRequested)
        // A start that never went live: the bar goes (fading) and Home comes back as it was. A failed start has
        // already brought Home back itself.
        let wasStarting = host.isStartInBar
        host.clearStartBar(restoringHome: wasStarting && failure == nil)
        // Ending some other way (the menu, Zoom, a failure) answers the End question too.
        host.disarmExit()
        host.forgetSessionFolder()
        // A start still in flight gets abandoned at its next checkpoint; without this its meeting setup raced the
        // teardown below.
        startTask?.cancel()
        host.cancelCountdown()
        host.releaseSurfaceOwner()
        // Whoever is waiting on the Zoom SDK is let go now, not when a watchdog fires.
        host.abandonPendingZoomCallbacks()
        // The microphone tap goes first: the class is over, so is listening.
        host.stopCuesAtEnd()
        stopTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.tearDown(failure: failure, wasStarting: wasStarting)
        }
    }

    private func tearDown(failure: String?, wasStarting: Bool) async {
        guard let host else { return }
        host.log("Stopping\u{2026}")
        // Chat teardown first: close the window before leave() flips isJoined, so the meeting-ended observer sees it
        // already closed and doesn't double-log.
        host.closeMeetingChrome(fade: wasStarting)
        // The apps are the teacher's, not the meeting's, so by default they stay open; an App piece can ask to close.
        await host.closeWorkspaceApps()
        // A failed start takes its window and loop down too (the island, not the window, carries the failure).
        let teardown = StartChoreography.teardown(failure.map { .failed($0) } ?? .cancelled)
        if teardown.stopsFollowLoop { host.stopFollowLoop() }
        if !teardown.keepsIslandFailure { host.clearIsland() }
        host.letGoOfTheMeetingPicture(closingMeetingWindow: teardown.closesMeetingWindow)
        await host.pauseBeforeLeaving()
        host.leaveAndEndMeeting()
        // Stop the tape now, finish the file in the background; the cameras can go away at once.
        host.finishTapeInBackground()
        await host.tearDownThePicture()
        host.log("Session ended \u{2014} the camera and screen capture are off.")
        host.apply(.meetingTornDown)
        // A failed start keeps its join for Try again; start() clears it for anything new.
        host.resetForNextStart(keepingJoin: failure != nil)
        host.resumePreview()
        // The session pushed Greenroom to the back so the main app could take the stage: bring it home.
        host.showMainWindowAgain()
        // Everything is over now - the meeting, the recording, the picture - so the upload question is the last
        // thing, and nothing waits on it.
        host.presentOutcome()
    }
}
