//
//  CoordinatorController.swift
//  Greenroom
//
//  Orchestrates the whole flow: start the in-process picture (StageCompositor:
//  screen + camera) -> install it as the meeting's video -> join or host in the
//  built-in Zoom client, recording with SessionRecorder. This is the only thing
//  the UI talks to.
//
import Foundation
import Combine
import AppKit
import Heresay
import UniformTypeIdentifiers

@MainActor
final class CoordinatorController: ObservableObject {

    /// For the app delegate's termination hook, which has no other path
    /// to the SwiftUI-owned instance. Set in init; there is exactly one
    /// coordinator per app.
    static weak var shared: CoordinatorController?

    /// Called on quit, BEFORE AppKit's termination machinery runs: leaves
    /// any live meeting and cancels the window tasks. Without this, the
    /// Zoom SDK could throw a leave-confirmation modal during quit,
    /// deadlocking the app into
    /// force-quit territory.
    func prepareForTermination() {
        // Before leave(): the meeting dropping is quit's own doing, and `windDownForQuit` is its one teardown (R101.3).
        quitting = true
        // A deliberate quit: the main window is not shown again on the way out.
        applyMainWindow(mainWindowVisibility.handle(.quitting))
        stopCues()
        for viewer in preview.viewers { stopShapePreview(for: viewer) }
        ChatWindowController.close()
        PeoplePopOutController.close()
        PoppedPanels.shared.closeForMeetingEnd()
        customUIGridTask?.cancel()
        customUIGridTask = nil
        MeetingControlBarController.close()
        ParticipantGridWindowController.close()
        MeetingViewWindows.closeAll()
        RoomScreen.close()
        zoomChatClient.releaseCustomUIVideo()
        if roomMayOnlyLeaveTheMeeting {
            zoomChatClient.leaveWithoutEnding()   // a room\u{2019}s personal meeting that was not started here
        } else {
            zoomChatClient.leave() // ends the meeting if we're hosting it
        }
    }

    /// Graceful infrastructure teardown for app quit, awaited via
    /// applicationShouldTerminate's terminateLater. Every step is BOUNDED so a
    /// wedged component can never hang the quit:
    ///  1. finish any live recording (the file must be whole before we go),
    ///  2. let go of the meeting's video, stop the cameras and the screen
    ///     capture,
    ///  3. wait for the SDK meeting to actually CLOSE - the leave/end
    ///     posted by prepareForTermination must reach Zoom before
    ///     unInitSDK/_exit tears the SDK down mid-send, or a hosted
    ///     meeting lingers for the whole class.
    func windDownForQuit() async {
        stopCues()
        // Perceived-instant quit: our windows vanish NOW; the teardown
        // below finishes headless. Cmd-Q sitting on a visible frozen
        // window for 4-10s read as a hang (reported live).
        for window in NSApp.windows { window.orderOut(nil) }

        // Quit-cost breakdown, one line per quit to
        // ~/Library/Logs/Greenroom Rooms/quit.log (written at the end of this
        // function). scripts/measure-quit.sh drives the whole thing.
        let quitStarted = Date()
        var phases: [String] = []
        func mark(_ label: String, from start: Date) {
            phases.append("\(label)=\(Int(Date().timeIntervalSince(start) * 1000))ms")
        }

        // prepareForTermination already POSTED the leave/end and Zoom
        // confirms it on its own clock, so it rides ALONGSIDE the recorder
        // and stage teardown rather than after it.
        let meetingClosed = Task { () -> Double in
            let started = Date()
            await self.zoomChatClient.awaitMeetingClosed(timeout: 5)
            return Date().timeIntervalSince(started)
        }

        // The room goes from the screen now; its take, its guests and its services are finished below.
        if RoomsSurface.isOn { RoomVisit.live?.life.close(.quit) }
        // The recorder is the authority on whether a recording is live.
        let recordStart = Date()
        if LiveExit.quitTakeStep(isRecording: isRecording, fileClosing: phase.isSavingRecording) == .stopNow, let recorder {
            zoomChatClient.audioFeed.stop()
            if let url = await Self.boundedStop(recorder, seconds: 8) {
                _ = adoptPendingClips(recordedAt: url.path)
                await postRoomSaved(title: "Recording saved",
                                    body: savedBody(SessionRunRules.plainSavedBody(fileName: url.lastPathComponent,
                                                                                   folder: SessionRunRules.folderWords(url))),
                                    file: url)
            }
            apply(.takeDroppedAtQuit)
        } else if LiveExit.quitTakeStep(isRecording: false, fileClosing: phase.isSavingRecording) == .waitForFile {
            // A take stopped earlier, from End Session or Record mode's stop, is still closing its file: Quit gives
            // it the same bounded wait, whichever mode it was (R101.2).
            log("Saving\u{2026}")
            await waitForFileToClose(seconds: 8)
        }
        endRoomSessionForQuit()
        mark("record", from: recordStart)

        // A normal quit counts as End session (live-truth A): the take is whole now, so the final snapshot, rec.stop and the ledger outbox go
        // first, then the room is closed with `end`. At most `LiveTruthRules.quitWait` seconds for all of it, then the quit goes on anyway.
        let cloudStart = Date()
        let cloudClosed = Task { @MainActor in
            // Rooms: the open room leaves the web app. Nothing to do where no room was ever told.
            async let gone: Void? = webBeside?.quit()
            // The open room's guests and phones are told before their lines are cut.
            async let direct: Void = farewellOneLink()
            if RoomsSurface.isOn && roomIsOpen {
                wifiCamera.stop(clearing: secondCamera)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            await CoHostService.shared.finishForEnd()
            await QuestionsService.shared.closeForQuit(timeout: LiveTruthRules.closeTimeout(spent: Date().timeIntervalSince(cloudStart)))
            _ = await gone
            await direct
        }
        // Waited for here, before the stage is taken down: tearing the stage down ends the co-host run these calls belong to.
        _ = await Self.boundedWait(seconds: LiveTruthRules.quitWait) { await cloudClosed.value }
        mark("cloud", from: cloudStart)

        let stageStart = Date()
        cameraDirector.stop()
        zoomChatClient.useStageVideo(nil)
        recorder?.disarmClipBuffer()
        sessionRun.detach()
        soundRouter = nil
        stopStage()
        mark("stage", from: stageStart)

        phases.append("meeting-close=\(Int(await meetingClosed.value * 1000))ms")

        // Appended to a file rather than NSLog'd: applicationWillTerminate
        // ends in _exit(0), which skips the unified log's flush - verified
        // live, an NSLog here produced nothing at all in `log show`. A
        // synchronous write survives.
        let line = "\(Self.quitLogStamp.string(from: quitStarted)) "
            + phases.joined(separator: " ")
            + " total=\(Int(Date().timeIntervalSince(quitStarted) * 1000))ms\n"
        let logURL = AppIdentity.logURL("quit.log")
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }

    /// Timestamp format for the quit-cost log. Held statically because
    /// building a formatter is not free and quit is latency-sensitive.
    private static let quitLogStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    /// A recording stop that never waits longer than `seconds`. If the writer
    /// is slow, the file so far is what is on disk (it is written in
    /// fragments, so it plays) and its path is still returned.
    private static func boundedStop(_ recorder: SessionRecorder, seconds: Double) async -> URL? {
        await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            let once = OnceFlag()
            Task.detached {
                let url = await recorder.stop()
                if once.take() { cont.resume(returning: url) }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.take() { cont.resume(returning: recorder.recordingURL) }
            }
        }
    }

    /// Waits (up to `seconds`) while a stopped take's file is still closing: the one fact is the phase's saving take,
    /// which End Session's background close and Record mode's stop both hold until the file is whole.
    func waitForFileToClose(seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while phase.isSavingRecording, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Quit has begun (`prepareForTermination`): the meeting dropping is not Zoom ending it.
    private var quitting = false

    /// Waits for `op` at most `seconds` (Stage's question session at quit, stage-mode S9); nil when it ran out.
    private static func boundedWait<T: Sendable>(seconds: Double, _ op: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let once = OnceFlag()
            Task.detached {
                let value = await op()
                if once.take() { cont.resume(returning: value) }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.take() { cont.resume(returning: nil) }
            }
        }
    }

    @Published private(set) var statusLines: [String] = []

    /// How far the start has got, in steps a teacher can name.
    ///
    /// `statusLines` already carried all of this and carried it well, but as
    /// prose in a log that is collapsed by default, in the main window, usually
    /// on a different display from the one being watched. This is the same
    /// information shaped so a panel can draw it.
    @Published private(set) var startReadiness = ParticipantGridWindowController.Readiness() {
        didSet { syncReadinessHUD() }
    }

    /// The HUD carries the start only when the participant panel cannot.
    ///
    /// With a reference display the panel owns a whole screen and nothing can
    /// cover it, so it does the job and the HUD would just be a second copy of
    /// the same list. Without one the panel is either off - it is opt-in on a
    /// single display and off by default - or it is an ordinary window that the
    /// tiling step is about to bury. Either way, nothing on that screen is
    /// telling the teacher what is happening, which is what the HUD is for.
    private func syncReadinessHUD() {
        // Greenroom's own windows replace Zoom's, so there is nothing on screen
        // during a start unless the card shows it.
        // A failed start is the exception to both guards below: it always needs
        // a card with a way out, wherever the panel is or is not.
        let failed = startReadiness.failure != nil
        // A meeting start: the island is the one status surface, with Cancel,
        // until the meeting is live (StartChoreography.surfaces). A failure falls
        // through to the cases below, as it always has. Cleared steps (live, or
        // abandoned) fold the island without a "Live" beat: the bar takes over.
        if !recordFlowHUD, !failed, startInBar {
            guard !startReadiness.steps.isEmpty,
                  let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main else {
                ReadinessHUDController.close()
                return
            }
            ReadinessHUDController.show(
                startReadiness, on: screen,
                cancellable: StartChoreography.islandShowsCancel(.starting, recordStart: false),
                onCancel: { [weak self] in self?.cancelStart() })
            return
        }
        // A Record start has no panel and no meeting: the island carries it,
        // its failure and its Try again, always.
        if recordFlowHUD, let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main {
            ReadinessHUDController.show(startReadiness, on: screen)
            return
        }
        // Arranged: a panel on the reference display carries the card, so the
        // HUD is only for a start with none. Nothing arranged: the panel opens
        // on demand, so the HUD carries the card until the teacher opens it.
        // The Meeting window has no readiness card any more, so the island never
        // steps aside for it: a failure it dropped was shown nowhere.
        guard StartChoreography.islandCarriesReading(
            failed: failed, arranged: sessionArranges,
            layoutHasMeetingDisplay: sessionArranges && peopleViewTargetScreen() != nil,
            meetingWindowOpen: ParticipantGridWindowController.isOpen) else {
            ReadinessHUDController.close()
            return
        }
        guard let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main else { return }
        ReadinessHUDController.show(startReadiness, on: screen)
    }

    /// The island carries a Record start (no meeting panel exists for it).
    private(set) var recordFlowHUD = false

    private func resetStartReadiness() {
        recordFlowHUD = false
        lastStartWasRecordFlow = false
        // Steps this start will skip are marked now, so the island counts only
        // what it will really do ("1/2", not "2/5").
        let plan = startPlan   // R115.1: the same plan MeetingStart runs
        startReadiness = .init(steps: StartStep.allCases.map { step in
            let label = step.label
            // Creating meeting is the one network wait before the SDK connects: the
            // REST create (instant start) or the host-key fetch (scheduled start).
            // A scheduled start with a warm host key has nothing to wait for.
            let skipped = (step == .tiling && !plan.arranges) || (step == .recording && !plan.steps.contains(.autoRecord))
                || (step == .creating && (guestJoin != nil || (meetingMode == .join && meetingsDirectory.freshZAK(for: meetingNumberDigits) != nil)))
            return .init(label: label, state: skipped ? .skipped : .pending)
        })
    }

    func mark(_ step: StartStep, _ state: ParticipantGridWindowController.Readiness.State) {
        guard startReadiness.steps.indices.contains(step.rawValue) else { return }
        startReadiness.steps[step.rawValue].state = state
        if step == .meeting, state == .active, startBarText != nil {
            startBarText = StartChoreography.barText(.joining)
        }
    }

    /// Ends the progress display. Clearing the steps makes `isLive` true, which
    /// is what returns the panel to its ordinary behaviour.
    func finishStartReadiness(liveConfirmed: Bool = false) {
        startBarText = nil
        // Still "in the bar" while the steps clear, so the island does not
        // flash its Live beat for a start it never showed. Live is claimed only
        // on the caller's confirmation (StartChoreography.islandEnd).
        startReadiness = .init()
        startReadiness.liveConfirmed = liveConfirmed
        startInBar = false
    }

    /// Set while a meeting starts, nil otherwise: the "starting" flag Cancel
    /// keys off. The words themselves are the island's (NotchStatusRules).
    @Published private(set) var startBarText: String?
    /// This start opened apps, which is what waiting for quiet screens guards.
    private var startOpenedApps = false
    /// The island carries this meeting start (steps and Cancel, then a failure
    /// if one comes). Cleared when the steps clear.
    private var startInBar = false

    /// The click: Home steps aside and the island takes the start's status. The
    /// floating bar waits for the meeting to be live. Before resetStartReadiness,
    /// so the island's first reading already has its steps.
    private func beginStartChoreography() {
        startBarText = StartChoreography.barText(.starting)
        startInBar = true
        ensureMeetingControls()
        // Home only steps aside if it was on screen; a start from the hotkey or
        // the menu bar leaves it alone.
        if MainWindow.current?.isVisible == true, !roomIsOpen {
            applyMainWindow(mainWindowVisibility.handle(.startBegan))
        }
    }

    /// Where Home steps aside toward and comes back from: the bar once it is up,
    /// else the island's spot under the menu bar (no notch needed).
    private var startSurfaceFrame: NSRect? {
        if let bar = MeetingControlBarController.currentFrame { return bar }
        guard let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main else { return nil }
        let size = NotchGeometry.bodySize(for: .none)
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 6,
                      width: size.width, height: size.height)
    }

    /// The island's Cancel: abandons a start in flight. Home comes back as it was.
    func cancelStart() {
        guard startBarText != nil, !isStopping else { return }
        log("Start cancelled.")
        stop()
    }

    func failStartReadiness(_ message: String, fix: StartFailureFix? = nil) {
        if let active = startReadiness.steps.firstIndex(where: { $0.state == .active }) {
            startReadiness.steps[active].state = .failed
        }
        startFailureFix = fix
        startReadiness.failureActionTitle = fix?.title
        startReadiness.failure = message
    }
    /// What the failure card's button does when it is not Try again.
    private var startFailureFix: StartFailureFix?
    /// True only during the Start transition (pipeline + meeting setup).
    /// `stageLive` is the "session is live" flag the buttons key
    /// off once starting completes.
    @Published private(set) var isRunning = false
    /// The class picture is up and (in a meeting) is being sent. Was
    @Published private(set) var stageLive = false

    /// Cuts between a camera on each monitor while a class runs. Owned here
    /// because it lives exactly as long as the session does - see start()
    /// and stop().
    let cameraDirector = CameraDirector()

    /// Looks through one camera directly, for aiming it in Settings. Never
    /// running at the same time as a session - see aimCamera.
    let cameraProbe = CameraProbe()

    /// R74: the ONE saved value of which cameras are in use (the switch list and auto-switch with the director's tuning,
    /// the second camera, the arrangement of two cameras). Written only by `applyCameraSetup`
    /// (CoordinatorController+Camera2.swift); persisted here under the three keys it always had.
    @Published var cameraSetup: CameraSetup = CameraSetup.load(
        from: .standard, oldMeetingCameraID: SavedSettings.meetingCameraDesignID.load(from: .standard)) {
        didSet {
            guard cameraSetup != oldValue else { return }
            cameraSetup.save(to: defaults, since: oldValue)
            cameraSetupChanged()   // R34.1: a camera that joined the switch list can no longer be Camera 2
            guard cameraSetup.director != oldValue.director else { return }
            // Applied live: a teacher who turns it on mid-class should not
            // have to end the session to get it.
            if sceneInUse, stage != nil {
                applyCameraDirectorLive(from: oldValue.director)
            } else if !isRunning {
                // The idle preview follows the same settings.
                syncIdleDirector(restart: sessionCameraUIDs(oldValue.director) != sessionCameraUIDs(cameraSetup.director))
            }
        }
    }
    /// The director's settings. Reads are the setup's; a write changes the tuning only (dwell, aim, transition): the
    /// camera list and auto-switch change through `applyCameraSetup`, so the slot rule always holds.
    var cameraDirectorSettings: CameraDirectorSettings {
        get { cameraSetup.director }
        set { applyCameraSetup(.tune(newValue)) }
    }
    /// The saved second camera ("" is None). What counts now is `effectiveCamera2UID`.
    var camera2UID: String { cameraSetup.second }
    /// R49.1: how two cameras sit in the picture; nil means the picture is not Two.
    var cameraArrangement: CameraArrangement? { cameraSetup.arrangement }
    @Published private(set) var isStopping = false
    private(set) lazy var meetingStart = MeetingStart(host: self)

    /// The single source of truth for the eight session and take flags below
    /// (SessionPhase.swift). Events go in through `apply`; the flags are only
    /// ever assigned by `syncFlags`, so they cannot disagree with each other.
    private(set) var phase = SessionPhase()

    /// Holds the power assertion while a take is open (StayAwakeRules, crash-safe-recording R14); fed from `apply`.
    private lazy var stayAwake = StayAwake(log: { CoordinatorController.sessionLog($0) })

    /// Reports what happened. Each flag is assigned only when it changes, in
    /// the order the old hand-written assignments used.
    func apply(_ event: SessionPhase.Event) {
        let tookBefore = phase.isRecording
        phase.apply(event)
        stayAwake.update(phase: phase)
        // End Session's teardown sets "recording" off before "saving" on, and
        // every other take ending the other way round.
        syncFlags(recordingFirst: event == .takeFinishingAtMeetingEnd)
        syncSessionMode()
        syncProgramInputs()   // R123: the mode, the meeting live and my screen reach the director before a take starts
        if !tookBefore, phase.isRecording { direct(.takeStarted) }   // R65.3: a Record take begins on the arrangement
        syncWhiteboardWindow(.sessionCameLive)   // R70.3: the meeting came up (or ended) with the whiteboard shared
    }

    private func syncFlags(recordingFirst: Bool) {
        if stageLive != phase.stageLive { stageLive = phase.stageLive }
        if isRunning != phase.isRunning { isRunning = phase.isRunning }
        if isStopping != phase.isStopping { isStopping = phase.isStopping }
        if recordOnlyActive != phase.recordOnlyActive { recordOnlyActive = phase.recordOnlyActive }
        if startingRecordOnly != phase.startingRecordOnly { startingRecordOnly = phase.startingRecordOnly }
        if isRecordingPaused != phase.isRecordingPaused { isRecordingPaused = phase.isRecordingPaused }
        if recordingFirst, isRecording != phase.isRecording { isRecording = phase.isRecording }
        if isSavingRecording != phase.isSavingRecording { isSavingRecording = phase.isSavingRecording }
        if isRecording != phase.isRecording { isRecording = phase.isRecording }
        // The preview drops to its meeting rate while the meeting encodes.
        preview.meetingLive = phase.isInMeeting
        applyProgramConfiguration()   // R62.3: the phase is an input (record mode, the take, sample chat)
    }

    /// The cameras the scene should hold for these settings: the director's
    /// list when it can run, otherwise none, which ensureConfigured reads as
    /// "the one webcam it would have picked anyway".
    private func sessionCameraUIDs(_ settings: CameraDirectorSettings) -> [String] {
        let available = settings.availableOnly()
        return available.isUsable ? available.cameraUIDs : []
    }

    /// Opens the cameras past the first and starts the director, once the
    /// meeting is live.
    ///
    /// Not at Start, on purpose. The first camera is what the class sees
    /// first, so it comes up with the picture and the start waits for nothing
    /// else. The others are only there to be cut to, and until there is a
    /// class there is nobody to cut for - while opening one early is not free:
    /// an iPhone used as a camera wakes into Continuity Camera the moment
    /// anything opens it, which is how this was found.
    func bringInExtraCameras() {
        let uids = sessionCameraUIDs(cameraDirectorSettings)
        guard uids.count > 1, let stage else { return }
        stageCameraUIDs = uids
        stage.update(makeStageConfiguration())
        guard sceneInUse, !cameraDirector.isRunning else { return }
        cameraDirector.start(stage: stage, settings: cameraDirectorSettings)
        log("Watching for which camera you're facing \u{2014} \(uids.count) cameras, all open, switching after \(String(format: "%.1f", cameraDirectorSettings.dwellSeconds))s facing another.")
    }

    /// A change to the camera settings, mid-class.
    ///
    /// Only a change of CAMERAS reopens anything. The dwell slider and the
    /// cut-or-crossfade choice are retuned in place: restarting the director
    /// for them would put it back on the first camera while the class was
    /// seeing another.
    private func applyCameraDirectorLive(from old: CameraDirectorSettings) {
        let before = sessionCameraUIDs(old)
        let after = sessionCameraUIDs(cameraDirectorSettings)
        guard before != after else {
            cameraDirector.retune(cameraDirectorSettings)
            return
        }
        cameraDirector.stop()
        guard let stage else { return }
        // R113: with nothing to cut between, the Stage films the main camera (Settings' pick), not the built-in one.
        let fallback = mainCameraUID.map { [$0] } ?? []
        stageCameraUIDs = after.isEmpty ? fallback : after
        stage.update(makeStageConfiguration())
        stage.cut(toSlot: 0, fade: 0)
        // Only if the cameras did not change again meanwhile.
        guard sceneInUse, sessionCameraUIDs(cameraDirectorSettings) == after else { return }
        cameraDirector.start(stage: stage, settings: cameraDirectorSettings)
    }

    /// The Settings/Home preview, with switching on and two cameras chosen,
    /// is a small class of its own: the stage holds every chosen camera and the
    /// director cuts between them, so the preview is where switching is tested.
    /// The stage is the only opener of those cameras (the probe never opens one
    /// the stage holds; Aim then reads the director's sights). Nothing here
    /// runs while a session owns the picture; a session starts and stops the
    /// director itself.
    private func syncIdleDirector(restart: Bool) {
        guard !phase.isCameraBusy else { return }
        let uids = sessionCameraUIDs(cameraDirectorSettings)
        guard let stage, previewAttached, uids.count > 1 else {
            if cameraDirector.isRunning {
                cameraDirector.stop()
                if let stage, previewAttached {
                    stage.update(makeStageConfiguration())
                    stage.cut(toSlot: 0, fade: 0)
                }
            }
            return
        }
        stage.update(makeStageConfiguration())
        if restart || !cameraDirector.isRunning {
            stage.cut(toSlot: 0, fade: 0)
            cameraDirector.start(stage: stage, settings: cameraDirectorSettings)
        } else {
            cameraDirector.retune(cameraDirectorSettings)
        }
    }

    /// Aim ended on the camera it was measuring: hand the director's reading of
    /// that camera to the probe's meter.
    private func feedAim(from sights: [CameraSight]) {
        guard cameraProbe.isExternal, let uid = cameraProbe.cameraUID,
              let slot = sessionCameraUIDs(cameraDirectorSettings).firstIndex(of: uid),
              sights.indices.contains(slot) else { return }
        cameraProbe.feed(sights[slot])
    }

    @Published var meetingNumber = ""
    @Published var meetingPassword = ""
    /// `meetingNumber` with readability spaces/dashes stripped. The field
    /// keeps whatever the user pasted (e.g. "465 230 8563"); everything
    /// that acts on the number — guards, comparisons, joins — uses this.
    var meetingNumberDigits: String { ZoomMeetingLinkParser.digits(meetingNumber) }
    @Published var meetingMode: MeetingMode = SavedSettings.meetingMode.load(from: .standard) {
        didSet {
            if meetingMode.tab == .meeting { lastMeetingMode = meetingMode }
            syncSessionMode()   // R65.1: Home's switch is the session mode while nothing runs
            // A room that is up keeps its Stage services through a call starting inside it (step 9).
            if oldValue == .stage, meetingMode != .stage, !(roomIsOpen && phase.isSessionUp) { leaveStage() }
            if oldValue != .stage, meetingMode == .stage { enterStage() }
            syncWifiCamera()   // the presenter page's server listens for as long as the mode is Stage (stage-mode S8)
        }
    }

    /// R107: the meeting kind the Meeting tab returns to after Record.
    private var lastMeetingMode: MeetingMode = HomeTab.meeting.mode(lastMeeting: SavedSettings.meetingMode.load(from: .standard))

    /// R107: Home's top switch (Meeting, Record, Stage), read from `meetingMode`.
    var homeTab: HomeTab {
        get { meetingMode.tab }
        set {
            // R115.5: held still while a session is up (the switch is dimmed too), so Home cannot flip to Record under a meeting.
            guard HomeTab.isPickable(newValue, current: meetingMode.tab, sessionUp: phase.isSessionUp) else { return }
            if newValue != meetingMode.tab { meetingMode = newValue.mode(lastMeeting: lastMeetingMode) }
        }
    }

    /// R107: the Meeting picker's first row: Start makes a fresh meeting.
    func selectNewMeeting() {
        meetingMode = .create
    }

    /// Entering Stage mode: the presenter link is a new one (stage-mode S8), so an old tab or a photographed QR is of no use.
    /// Stage has no screen choices: the presenter is the one source of the screen slot (stage-mode S2.1).
    private func enterStage() {
        // A room with nobody else starts none of this (RoomSessionRules).
        guard RoomSessionRules.entersStageServices(roomIsOpen: roomIsOpen) else { return }
        if let next = SharePopoutRules.applying(.presentation, to: shareTarget), next != shareTarget { shareTarget = next }
        // S2.4: back within the keep-alive, the presenter, the room and the questions are still up: nothing is re-made.
        stageTeardown?.cancel(); stageTeardown = nil
        startStageServices()
    }

    /// The presenter's link, the questions room, the crew's service and sections: Stage mode starts all of them,
    /// a room only when asked for one (CoordinatorController+RoomPeople.swift).
    func startStageServices() {
        guard !stageServicesUp else { return }
        stageServicesUp = true
        wifiCamera.newPresenterLink()
        QuestionsService.shared.savesVisit = !roomIsOpen
        if roomIsOpen { QuestionsService.shared.setAsking(roomQuestionsOn) }
        QuestionsService.shared.logEvents = { [weak self] events in self?.recorder?.appendQuestionEvents(events) ?? false }   // stage-questions Q2: the take's question log
        QuestionsService.shared.takeClock = { [weak self] in self?.recorder?.questionClock() }   // Q4.6: "Answered 12:48" in recording time
        QuestionsService.shared.start(title: roomIsOpen ? className : nil)   // S9/S14.7: the room is made sure of, not opened; Start Session opens it
        PresenterRTC.shared.start()       // S11: the presenter code and the WebRTC link follow that session
        CoHostService.shared.attach(feed: stageConsoleFeed)   // stage-cohost: it runs while a session and an invite exist
        SectionWatch.shared.start()       // sections SC5: a new presenter on air starts a section
    }

    /// "New code" (stage-webrtc.md S12.1): the Mac's room is replaced by a new one, which also starts the presenter's
    /// stage session over (the presenter run follows the questions code), so the old code stops working for both and
    /// waiting knocks are cleared.
    func renewStageCode() {
        QuestionsService.shared.newCode()
    }

    /// The "New code\u{2026}" button: an alert first (the old code stops working for the presenter and the audience).
    func confirmRenewStageCode() {
        let alert = NSAlert()
        alert.messageText = StageKnockRules.renewTitle
        alert.informativeText = StageKnockRules.renewMessage
        alert.addButton(withTitle: StageKnockRules.renewConfirm).roomsKind = .destructive
        alert.addButton(withTitle: StageKnockRules.renewCancel)
        if alert.runRoomsModal() == .alertFirstButtonReturn { renewStageCode() }
    }

    /// Presentation is a Stage-only source (docs/specs/stage-mode.md S2): leaving Stage puts the share back on what it was
    /// before (also what a share turned off would have come back to), empties the slides, and (S8) throws away
    /// everything the presenter brought: the PDF deck, the unpacked deck folder, the mirrored site, the overlay card, the
    /// temp files; the presenter's socket is closed.
    private func leaveStage() {
        var target = shareTarget
        if target.kind == .presentation {
            let before = target.kindBeforePresentation
            target.kind = (before == .window && !target.appBundleID.isEmpty) ? .window : .display
        }
        if target.kindBeforeOff == .presentation { target.kindBeforeOff = nil }
        target.kindBeforePresentation = nil
        if target != shareTarget { shareTarget = target }
        // S2.4 (owner, 2026-12-15): a look at another tab must not throw the presenter out or re-make the room. The
        // services stay up for `StageSessionRules.keepAliveAfterLeaving`; coming back cancels this. Quitting closes
        // the questions room on its own (`closeForQuit`).
        stageTeardown?.cancel()
        stageTeardown = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(StageSessionRules.keepAliveAfterLeaving * 1e9))
            guard let self, !Task.isCancelled, self.meetingMode != .stage else { return }
            self.stageTeardown = nil
            self.stopStageServices()
        }
    }

    /// The Stage services were started on entering Stage (S2.4): whether they are up now.
    private(set) var stageServicesUp = false
    private var stageTeardown: Task<Void, Never>?

    /// S8: throws away everything the presenter brought and closes the questions room.
    func stopStageServices() {
        guard stageServicesUp else { return }
        stageServicesUp = false
        wifiCamera.endPresenterSession()
        HostSlideMirror.shared.set(id: nil, image: nil)   // S15.10: the presenter's page is told before it is let go
        PresenterRTC.shared.stop()
        SectionWatch.shared.stop()
        CoHostService.shared.detach()
        PresentationFeed.shared.clearDeck()
        PresentationFeed.shared.reset()
        PresentationFeed.shared.hideOverlay()
        OwnSlides.shared.clearOnAir()
        QuestionsService.shared.stop()   // S9: closes the session and takes the cards down
        syncWifiCamera()
    }

    /// Saved Join Existing shortcuts (name + number + passcode) - one
    /// click to fill the fields for a meeting you join regularly.
    /// Persisted as JSON and carried in the settings-transfer file.
    @Published var meetingPresets: [MeetingPreset] = SavedSettings.meetingPresets.load(from: .standard)

    // MARK: First-run onboarding - shown once automatically, reopenable
    // from the main window's ? button.

    @Published var showOnboarding: Bool

    func presentOnboarding() {
        showOnboarding = true
    }

    /// Where a check's "Show me where" asked the setup guide to open; the
    /// guide jumps there and clears it.
    @Published var zoomGuideSpot: ZoomGuideSpot?
    /// Where Settings -> Connections -> YouTube's "Set up… / Edit setup…" asked the guide to open; cleared once used.
    @Published var youtubeGuideSpot: YouTubeGuideSpot?
    /// The permission step a fix (Home's "Finish setup", a Mic / Camera / Screen pill, the island) asked the
    /// guide to open on; the guide jumps there and clears it. Also set at launch when the guide was closed by a
    /// relaunch for Screen Recording (SetupStepRules.resumeKey).
    @Published var setupGuideSpot: SetupPermission?

    func completeOnboarding() {
        showOnboarding = false
        defaults.set(true, forKey: "hasCompletedOnboarding")
    }

    // MARK: Meeting SDK chat (separate window, second participant - see
    // Vendor/ZoomSDK/README.md). The Client ID is in UserDefaults, the
    // Secret in the Keychain via SecretStore; the secret is loaded lazily.

    @Published var sdkClientID: String = SavedSettings.sdkClientID.load(from: .standard)
    @Published var sdkClientSecret: String {
        didSet {
            guard !isRestoringSecret else { return }
            SecretStore.set(sdkClientSecret, forKey: "zoomSDKClientSecret")
        }
    }
    private var secretsLoaded = false
    private var isRestoringSecret = false

    /// Copies the secrets into the published properties on first use.
    /// SecretStore reads the Keychain once per launch and serves from
    /// memory after that (see that file).
    func loadSecretsIfNeeded() {
        guard !secretsLoaded else { return }
        secretsLoaded = true
        isRestoringSecret = true
        sdkClientSecret = SecretStore.get("zoomSDKClientSecret") ?? ""
        s2sClientSecret = SecretStore.get("zoomS2SClientSecret") ?? ""
        youtubeClientSecret = SecretStore.get("youtubeClientSecret") ?? ""
        isRestoringSecret = false
    }

    let zoomChatClient = ZoomMeetingSDKClient()

    // MARK: Where Zoom credentials come from. THE one place that decides.
    // `ZoomRouteRules.route` picks ONE route and Start takes both halves from
    // it: signed in with Zoom (REST as the person, the JWT from the signing
    // function) or your own Zoom apps (the pasted S2S app and SDK keys).
    // `zoomPrefersSignIn` is Settings' choice between them, and the choice IS
    // the route (owner, 2026-11-26): a chosen way that is not ready makes Start
    // say what is missing, never fall back to the other. Settings, Home, Start
    // and the session log all read `zoomRoute`, so none of them can disagree with Start.

    let zoomUser = ZoomUserAuth()
    /// The "Zoom recording" group in Settings, Devices (docs/specs/zoom-recording-settings.md).
    lazy var zoomRecordingSettings = ZoomRecordingSettingsStore(
        access: { [unowned self] in loadSecretsIfNeeded(); return zoomAccess },
        includeMeetingAudio: { [unowned self] in roomIsOpen || includeMeetingAudio },
        log: { [unowned self] in log($0) })

    /// R8: as Start is pressed, before the meeting begins, make sure the account lets the raw
    /// recording run (the meeting's audio needs it). Waits at most 4 s so Start is never held up.
    func ensureZoomLocalRecordingBeforeStart() async {
        guard roomIsOpen || includeMeetingAudio else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor [weak self] in _ = await self?.zoomRecordingSettings.ensureLocalRecording() }
            group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
            await group.next()
            group.cancelAll()
        }
    }

    /// meeting-video-size R6: as a meeting is started from Greenroom, make sure it starts with the host's video
    /// on (Greenroom always sends its picture; a meeting that starts with video off makes Zoom skip the size
    /// change). Reads the meeting, patches only when `host_video` is not true. Waits at most 4 s and never
    /// blocks the start: any failure is logged and the start goes on.
    func ensureHostVideoBeforeStart(meetingNumber: String) async {
        guard let id = HostVideoRules.meetingID(meetingNumber) else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self, let access = self.zoomAccess else { return }
                do {
                    guard HostVideoRules.needsTurningOn(try await access.meetingDetails(id: id)) else {
                        self.log(HostVideoRules.alreadyOnLine)
                        return
                    }
                    try await access.patchMeeting(id: id, body: HostVideoRules.patchBody)
                    self.log(HostVideoRules.turnedOnLine)
                } catch {
                    self.log(HostVideoRules.failedLine(error.localizedDescription))
                }
            }
            group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Settings' choice: true = Sign in with Zoom, false = your own Zoom apps. Set at launch by
    /// `ZoomRouteChoiceRules.initialPrefersSignIn` (a saved choice carries over).
    @Published var zoomPrefersSignIn: Bool = false {
        didSet {
            guard zoomPrefersSignIn != oldValue else { return }
            defaults.set(zoomPrefersSignIn, forKey: Self.zoomPrefersSignInKey)
            // The list and a warmed host key belong to the other account.
            meetingsDirectory.forgetList()
        }
    }
    static let zoomPrefersSignInKey = "zoomPrefersSignIn"

    private var ownKeys: ZoomOwnKeys {
        ZoomOwnKeys(sdkClientID: sdkClientID, sdkClientSecret: sdkClientSecret,
                    s2sAccountID: s2sAccountID, s2sClientID: s2sClientID, s2sClientSecret: s2sClientSecret,
                    secretsLoaded: secretsLoaded,
                    storedSecretPresent: { !(SecretStore.get($0) ?? "").isEmpty })
    }
    private var ownS2SComplete: Bool { ownKeys.s2sComplete }
    private var ownAppsComplete: Bool { ownKeys.complete }

    /// Where the credentials come from and which route Start takes: App/Zoom/ZoomCredentials.swift.
    /// The properties below forward to it; the typed keys and Settings' choice stay here.
    lazy var zoomCredentials = ZoomCredentials(user: zoomUser, keys: { [unowned self] in ownKeys },
                                               prefersSignIn: { [unowned self] in zoomPrefersSignIn })
    var zoomRouteFacts: ZoomRouteFacts { zoomCredentials.routeFacts }
    /// The route Start will use right now.
    var zoomRoute: ZoomRoute { zoomCredentials.route }
    /// What Settings -> Connections -> Zoom shows for the chosen way (`ZoomRouteChoiceRules`).
    var zoomRouteChoice: ZoomRouteChoice { zoomCredentials.routeChoice }
    /// What the last try of the own Zoom app keys said (CM31): set by `ensureZoomSDKReady`, cleared when the keys change.
    var zoomOwnAppHealth: ZoomPresenceRules.Health = .unknown
    var zoomRESTSource: ZoomCredentialRules.RESTSource { zoomCredentials.restSource }
    /// nil when neither a Zoom sign-in nor pasted S2S credentials exist.
    var zoomAccess: ZoomRESTAccess? { zoomCredentials.access }
    /// Can Greenroom create, list and host meetings right now?
    var zoomHostingReady: Bool { zoomCredentials.hostingReady }
    /// The SDK's JWT follows the same route as REST.
    var zoomSDKAuthChoice: ZoomCredentialRules.SDKAuth { zoomCredentials.sdkAuthChoice }
    /// Can the Meeting SDK be authorised right now?
    var zoomSDKReady: Bool { zoomCredentials.sdkReady }
    /// How the SDK gets its JWT, or the plain-words reason it can't.
    func zoomSDKSigner() throws -> ZoomMeetingSDKClient.Signer { try zoomCredentials.sdkSigner() }
    /// Why Start can't run, in the route's words.
    var zoomRouteMissingText: String { zoomCredentials.missingText }

    /// Home's Zoom pill and the menu bar: where their Zoom problem opens
    /// (the setup guide for someone who used Sign in with Zoom while it is coming soon).
    func openZoomFix() {
        switch ZoomRouteWords.homeFix(zoomRoute) {
        case .setupGuide: openZoomSetupGuide(at: .zoomStep)
        case .settings: openZoomSettings()
        case .zoomWindow: openZoomSetupWindow()
        }
    }

    /// The guide's "Set up Zoom" / "Continue setup" in one click from Home or the menu bar:
    /// the guide's Zoom step comes up, then the Zoom window over it at the first unfinished app.
    func openZoomSetupWindow() {
        openZoomSetupGuide(at: .zoomStep)
        let facts = zoomGuideFacts
        guard let part = ZoomConnect.nextPart(facts) else { return }
        let filled = part == .meetingApp ? facts.sdkFilled : facts.s2sFilled
        let page = ZoomConnect.entryPage(part, ids: zoomAssist.state.ids, filled: filled)
        let url = ZoomMarketplacePages.url(for: page) ?? ZoomMarketplaceGuide.builderURL
        // After the guide window exists, so the Zoom window centres on its screen and sits above it.
        DispatchQueue.main.async { [weak self] in self?.zoomAssist.open(url, part: part) }
    }

    /// Where the guide's flow stands, from the keys and the last check.
    var zoomGuideFacts: ZoomGuideFlowFacts {
        ZoomGuideFlowRules.facts(sdkFields: [sdkClientID, ownKeys.sdkSecretPresent ? "x" : ""],
                                 s2sFields: [s2sAccountID, s2sClientID,
                                             ownKeys.s2sSecretPresent ? "x" : ""],
                                 lines: zoomSetupChecker.lines, running: zoomSetupChecker.isRunning)
    }
    /// Settings' one button into the guide: "Set up…" or "Edit setup…", and where it lands.
    var zoomSetupEntry: ZoomSetupEntry { ZoomGuideFlowRules.setupEntry(zoomGuideFacts) }

    /// The setup guide's Zoom step, at a spot (by default the first part that isn't done).
    func openZoomSetupGuide(at spot: ZoomGuideSpot? = nil) {
        let spot = spot ?? zoomSetupEntry.spot
        NSApp.activate(ignoringOtherApps: true)
        zoomGuideSpot = spot
        presentOnboarding()
    }

    func openZoomSettings() { openSettings(tab: "zoom") }

    /// Settings on a tab (`SettingsTabs`), e.g. "studio".
    func openSettings(tab: String) {
        if RoomsSurface.isOn { return RoomsSettingsDoor.open(tab: tab) }
        NSApp.activate(ignoringOtherApps: true)
        if let open = SwiftUIActions.openSettings { open() }
        else { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .showSettingsTab, object: tab)
        }
    }

    #if DEBUG
    /// Settings -> Debug: Sign in with Zoom on for testing while it is coming soon.
    var zoomSignInOnForTesting: Bool {
        get { UserDefaults.standard.bool(forKey: ZoomSignInAvailability.debugSignInOnKey) }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: ZoomSignInAvailability.debugSignInOnKey)
            meetingsDirectory.forgetList()
        }
    }
    #endif

    /// The route the running (or last) start took.
    private(set) var startRoute: ZoomRoute?

    /// Plain-values sign-in state for views (they observe the coordinator).
    var zoomSignedInAs: (name: String, email: String)? {
        guard zoomUser.isSignedIn else { return nil }
        let p = zoomUser.profile
        return (p?.name ?? "", p?.email ?? "")
    }
    var zoomSigningIn: Bool { zoomUser.phase == .signingIn }
    /// Signed in, but the app now needs a scope the sign-in does not carry.
    var zoomNeedsMorePermission: Bool { zoomUser.needsSignInAgain }
    var zoomAttentionTitle: String { zoomUser.attentionTitle }
    /// What Home's Zoom pill and the menu bar say when Start can run but
    /// something about its route needs a look; nil when nothing does.
    var zoomRouteAttention: String? {
        let route = zoomRoute
        if route.usesGreenroomApp && zoomNeedsMorePermission { return zoomAttentionTitle }
        return ZoomRefusalRules.homeWarning(route: route, accountID: zoomAccountID, refused: zoomRefusedAccounts)
    }
    /// Settings' note under the sign-in's status when Zoom refused this account before.
    var zoomRouteNote: String? {
        ZoomRefusalRules.settingsNote(route: zoomRoute, accountID: zoomAccountID, refused: zoomRefusedAccounts)
    }
    private var zoomAccountID: String { zoomUser.profile?.accountID ?? "" }

    /// Signed-in accounts Zoom refused to start a meeting for through
    /// Greenroom's Zoom app (error 63). Cleared by the next Start that works.
    @Published private(set) var zoomRefusedAccounts: Set<String> =
        ZoomRefusalRules.decode(UserDefaults.standard.string(forKey: CoordinatorController.zoomRefusedAccountsKey))
    static let zoomRefusedAccountsKey = "zoomRefusedAccountIDs"

    func noteStartOutcome(route: ZoomRoute, crossAccountRefusal: Bool) {
        let next = ZoomRefusalRules.afterStart(zoomRefusedAccounts, accountID: zoomAccountID, route: route,
                                               crossAccountRefusal: crossAccountRefusal)
        guard next != zoomRefusedAccounts else { return }
        zoomRefusedAccounts = next
        defaults.set(ZoomRefusalRules.encode(next), forKey: Self.zoomRefusedAccountsKey)
    }

    /// "Check sign-in": what Start needs from Sign in with Zoom, step by step.
    let zoomSignInChecker = ZoomSignInChecker()
    /// "Check Zoom setup": your own Zoom apps. One checker for the setup guide and Settings.
    let zoomSetupChecker = ZoomSetupChecker()
    /// The Zoom window and what it fills into the setup guide.
    lazy var zoomAssist = ZoomSetupAssist(coordinator: self)
    var zoomSetupCredentials: ZoomSetupChecker.Credentials {
        [sdkClientID, sdkClientSecret, s2sAccountID, s2sClientID, s2sClientSecret]
    }
    func checkZoomSetup() {
        guard !phase.isInMeeting else { return }
        loadSecretsIfNeeded()
        zoomSetupChecker.run(client: zoomChatClient) { [weak self] in self?.zoomSetupCredentials ?? [] }
        refreshZoomAccount()
    }
    func checkZoomSignIn() {
        zoomSignInChecker.run(user: zoomUser, endpoint: ZoomOAuth.sdkSignatureEndpoint, refused: zoomRefusedAccounts)
    }

    /// The failure card's Open Settings (error 63): Settings -> Connections -> Zoom with your own Zoom apps chosen.
    func openZoomOwnApps() {
        zoomPrefersSignIn = false
        if RoomsSurface.isOn { return RoomsSettingsDoor.open(tab: "zoom") }
        NSApp.activate(ignoringOtherApps: true)
        if let open = SwiftUIActions.openSettings { open() }
        else { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .showSettingsTab, object: "zoom")
        }
    }
    var zoomAttentionDetail: String { zoomUser.attentionDetail }
    var zoomSignInError: String? { zoomUser.lastError }

    func signInWithZoom() {
        Task {
            try? await zoomUser.signIn()
            // Signing in is choosing it, unless your own Zoom apps already work.
            if zoomUser.isSignedIn {
                zoomPrefersSignIn = ZoomRouteChoiceRules.prefersSignInAfterSigningIn(
                    current: zoomPrefersSignIn, ownAppsComplete: ownAppsComplete)
            }
        }
    }
    func cancelZoomSignIn() { zoomUser.cancelSignIn() }

    /// A greenroom://zoom/... address reached the app: Zoom's sign-in coming
    /// back through the website page, or the website's "Connect Greenroom to
    /// Zoom" button.
    func handleZoomURL(_ url: URL) {
        switch ZoomDeepLink.route(url) {
        case .callback:
            zoomUser.handleCallback(url)
        case .connect:
            bringMainWindowForward()
            // While the sign-in is "coming soon" the button only brings Greenroom forward.
            if !ZoomSignInAvailability.isComingSoon, zoomUser.phase == .signedOut { signInWithZoom() }
        case .unknown:
            Self.sessionLog("Zoom: ignored an address Greenroom does not know")
        }
    }
    /// Returns true when Zoom confirmed the revoke, false when only the local copy was deleted.
    func signOutOfZoom() async -> Bool {
        let revoked = await zoomUser.signOut()
        meetingsDirectory.forgetEverything()
        return revoked
    }
    let zoomChatBridge = ZoomChatBridge()
    @Published private(set) var isConnectingChat = false

    // MARK: Start-a-meeting (Server-to-Server OAuth app - a SECOND
    // Marketplace app, separate from the Meeting SDK one above; see
    // Vendor/README.md, including why a one-app OAuth consolidation was
    // built and then abandoned). Account ID and Client ID are in
    // UserDefaults, the Secret in the Keychain via SecretStore, loaded
    // lazily like the SDK secret.

    @Published var s2sAccountID: String = SavedSettings.s2sAccountID.load(from: .standard) {
        didSet {
            if s2sAccountID != oldValue { meetingsDirectory.forgetAccount() }
        }
    }
    @Published var s2sClientID: String = SavedSettings.s2sClientID.load(from: .standard) {
        didSet {
            if s2sClientID != oldValue { meetingsDirectory.forgetAccount() }
        }
    }
    @Published var s2sClientSecret: String {
        didSet {
            guard !isRestoringSecret else { return }
            SecretStore.set(s2sClientSecret, forKey: "zoomS2SClientSecret")
            if s2sClientSecret != oldValue { meetingsDirectory.forgetAccount() }
        }
    }

    @Published var userDisplayName: String = SavedSettings.userDisplayName.load(from: .standard)
    /// Zoom's "Hide Self View" for the built-in client. ON (default): the
    /// speaker tile and participant view show only the others. OFF: your
    /// own tile appears among them like anyone else's. Local rendering
    /// only - the class receives your video either way. Applies live.
    /// The old app-wide "Show my camera on my screen" key. Import-only now (meeting-setup R1.3,
    /// R6.1): each layout carries its camera state, and this is read once at launch and by a
    /// settings import. With no layout active it is also where a saved camera state lands.
    @Published var cameraShownOnMyScreen: Bool

    // MARK: Meeting setup (docs/specs/meeting-setup.md)

    /// The one owner of the camera state and what's shared: each one's saved value and any
    /// for-this-meeting change (App/Layout/MeetingSetup.swift). The only stored copy: `cameraState`
    /// and `shareTarget` below are reads from it (their setters are
    /// `changeSetup`, the Home / bar / menu door), and `MeetingSetupStore` is the saved value it writes back
    /// to. No workspace carries any of them (layouts-builder R50). Published so views refresh; written only
    /// by `changeSetup`, `savedEditSetup` and `applySetupEvent`.
    @Published private(set) var meetingSetup = MeetingSetup(
        saved: .init(cameraState: .everyoneAndMe, share: ShareTarget()))

    /// A meeting or a Record session is up (starting, live or between takes): a change from Home, the
    /// bar, the toolbar or the present menu is then for this meeting (R4.1). `SessionPhase.isSessionUp`
    /// is the question: it is true from the moment Start is pressed until the picture is torn down,
    /// and it covers a Record session, whose bar and Stage take the same changes.
    private var setupMeetingLive: Bool { phase.isSessionUp }

    /// What the app's own values are where nothing is saved: the old camera-state keys (read, never written).
    private var setupFallback: MeetingSetup.Values {
        .init(cameraState: CameraState.migrated(noCamera: CameraDirectorSettings.load().noCamera,
                                                shownOnMyScreen: SavedSettings.cameraShownOnMyScreen.stored(in: defaults)).simplified,
              share: LayoutCamera.globalShare(from: defaults))
    }

    /// The camera state in use: the for-this-meeting one if there is one, else the saved one.
    var cameraState: CameraState { meetingSetup.cameraState }
    /// The saved camera state.
    var savedCameraState: CameraState { meetingSetup.saved.cameraState }

    /// Stop video (R49): Zoom's own video is off, so nothing goes to the meeting, not even the screen.
    /// Not a camera state. Written only from Zoom's video-status callback (`noteOwnVideoStatus`) and at
    /// Start and the end (`applySetupEvent`): CoordinatorController+StopVideo.swift.
    @Published var videoStopped = false {
        didSet { if videoStopped != oldValue { noteLayerVideoStopped() } }
    }

    // MARK: One call

    /// Every fact about the one call (App/CallFacts.swift). Only `callBegins` and `callEnded` replace it.
    private(set) var callFacts = CallFacts()

    /// A call starts: nothing is known about it yet. `startMode`: the old Start\u{2019}s, taken before this is reached.
    func callBegins(startMode: MeetingMode? = nil) {
        #if DEBUG
        shadowBegin(.meetingStarted); defer { shadowEnd() }
        #endif
        callFacts = CallFacts(sessionStartMode: startMode)
        videoStopped = StopVideoRules.videoStopped(after: .start, was: videoStopped)
    }

    /// The call is over, however it went: the next one starts from no facts about this one.
    func callEnded() {
        #if DEBUG
        shadowBegin(.meetingEnded); defer { shadowEnd() }
        #endif
        callFacts = CallFacts()
        videoStopped = StopVideoRules.videoStopped(after: .end, was: videoStopped)
    }

    var ownerStoppedVideoThisMeeting: Bool {
        get { callFacts.ownerStoppedVideoThisMeeting }
        set { callFacts.ownerStoppedVideoThisMeeting = newValue }
    }
    var autoStartedVideoThisMeeting: Bool {
        get { callFacts.autoStartedVideoThisMeeting }
        set { callFacts.autoStartedVideoThisMeeting = newValue }
    }
    var videoStoppedByHost: Bool {
        get { callFacts.videoStoppedByHost }
        set { callFacts.videoStoppedByHost = newValue }
    }
    /// R30.1: the camera state is moving because Zoom's video did, so it must not ask Zoom again.
    var syncingCameraFromVideo = false
    #if DEBUG
    /// Meeting output R8: the silent comparison (CoordinatorController+MeetingOutputShadow.swift).
    var shadowMeetingOutput = MeetingOutputShadow()
    #endif

    /// A change from Home, the bar, the toolbar, the present menu or a shortcut: saved before a meeting,
    /// for this meeting during one (R3.1, R4.1). The Stage hears of it (R2.5).
    private func changeSetup(_ change: MeetingSetup.Change) {
        let before = meetingSetup
        let effect = meetingSetup.change(change, meetingLive: setupMeetingLive)
        applySetupEffect(effect, before: before)
    }

    /// A change from a settings import: always saved; a live meeting gets it unless that setting has a
    /// for-this-meeting change (R4.2).
    func savedEditSetup(_ change: MeetingSetup.Change) {
        let before = meetingSetup
        let effect = meetingSetup.savedEdit(change, meetingLive: setupMeetingLive)
        applySetupEffect(effect, before: before)
    }

    /// Start and the meeting ending. Also what Stop video and the camera bubble's hidden
    /// flag do at the same moments (R49, R6.3). A workspace switch is none of these: it changes no
    /// setup value (layouts-builder R50).
    func applySetupEvent(_ event: MeetingSetup.Event) {
        let before = meetingSetup
        let effect = meetingSetup.apply(event)
        applySetupEffect(effect, before: before)
        switch event {
        case .start: noteSetupMoment(.start)
        case .meetingEnded: noteSetupMoment(.end)
        case .keep, .reset: break
        }
    }

    /// What goes with the setup at these moments: Stop video is not part of the camera state, so only
    /// Start and the end clear it (R49); the bubble's hidden flag follows the camera state in use (R6.3).
    private func noteSetupMoment(_ moment: CameraStateSession.Moment) {
        if moment == .start { callBegins(startMode: sessionStartMode) }
        if moment == .end { callEnded() }
        if moment == .start { meetingShareDelivery = ShareDeliveryRules.forNewMeeting(sharesNothing: shareTarget.sharesNothing) }   // R147
        if moment == .end { meetingShareDelivery = nil }
    }

    /// Home's one quiet line under a control: where that setting's value lives (R3.2, R4.3).
    func homeSetupLine(_ setting: MeetingSetup.Setting) -> String {
        MeetingSetupLine.home(sessionUp: phase.isSessionUp, forThisMeeting: meetingSetup.isForThisMeeting(setting),
                              recording: phase.recordOnlyActive)
    }

    /// Picking another workspace moves windows, nothing else: the camera state, the camera piece and the
    /// share are not the workspace's (layouts-builder R50). The take's timeline still notes the switch.
    private func followLibraryChange(oldActiveID: UUID?) {
        if layoutLibrary.activeID != oldActiveID { noteLayerLayoutSwitch() }
    }

    /// Writes what the module says was saved to the app-wide store (`MeetingSetupStore`), then tells the
    /// Stage what is in use now (R2.5). Nobody calls `requestShapeApply()` for these three settings.
    private func applySetupEffect(_ effect: MeetingSetup.Effect, before: MeetingSetup) {
        #if DEBUG
        let shadowing = !effect.inUse.isEmpty
        if shadowing { shadowBegin(.setupChanged(shareDeliveryState, cameraChanged: effect.inUse.contains(.cameraState))) }
        defer { if shadowing { shadowEnd() } }
        #endif
        if !effect.saved.isEmpty { writeSavedSetup(effect.saved) }
        guard !effect.inUse.isEmpty else { return }
        defer { noteLayerSetup(effect.inUse) }
        if effect.inUse.contains(.share) {
            let old = before.share, new = meetingSetup.share
            targetBeforeWhiteboard = WhiteboardOpenRules.remembered(
                targetBeforeWhiteboard, replaced: old,
                oldIsWhiteboard: old.kind == .whiteboard, newIsWhiteboard: new.kind == .whiteboard)
            // Choosing a screen-based tile is asking for the screen: the permission pane opens once (requestShapeApply).
            requestShapeApply(rebuild: new.kind != old.kind)
            refreshCaptureDisplay()
            syncShareSurface()
            applyShareNothingSurface(old: old, new: new)
            shareChangedForChannels(old: old, new: new)
            refreshSoundRoutes()   // the share's kind decides whether its sound has a route
        }
        if effect.inUse.contains(.cameraState) {
            // You turned your camera on: a stop held from the call before is let go.
            if !syncingCameraFromVideo, !cameraIsOff { roomVideoHeldOff = false }
            applyCameraStateLive()
            syncVideoToCameraState()   // R30.1: Off asks Zoom for a real video stop, On starts it again
        }
    }

    /// Writes what the module says was saved to the app-wide store (`MeetingSetupStore`): a workspace is not
    /// involved, so a switch of workspace never reads or writes it.
    private func writeSavedSetup(_ settings: Set<MeetingSetup.Setting>) {
        MeetingSetupStore.save(meetingSetup.saved, settings: settings, to: defaults)
    }

    /// The bar and Home: for this meeting once one is live, else saved.
    func setLiveCameraState(_ state: CameraState) { changeSetup(.cameraState(state)) }
    /// Puts the camera state in use on the stage and the bubble: whether everyone sees
    /// the camera (`cameraIsOff`) and whether it shows on this screen.
    func applyCameraStateLive() {
        defer { refreshRoomSecondCamera() }   // your camera off stops a room's second one too
        if stage != nil, sceneInUse || isRunning {
            if cameraRuns {
                stageCameraUIDs = sceneCameraUIDs(limit: sessionCameraUIDs(cameraDirectorSettings).count > 1 ? nil : 1)
            }
            stage?.update(makeStageConfiguration())
        } else {
            previewCamerasChanged()
        }
    }
    @Published var hideSelfView: Bool = SavedSettings.hideSelfView.load(from: .standard) {
        didSet {
            zoomChatClient.setHideSelfView(hideSelfView)
        }
    }
    /// The old "Quick-hide mode" setting. The Settings row is gone (a layout's
    /// Meeting piece has its own "Starts hidden", and \u{2325}\u{2318}Z is now one
    /// of the rebindable shortcuts), and nothing writes this any more: it is
    /// IMPORT-ONLY. A settings file from before layouts still carries it, and
    /// importing it stores the value where "Your previous layout" reads it
    /// (LegacyLayoutSettings), so that migration keeps its old behaviour. Exports
    /// no longer include it.
    var speakerTileShortcutEnabled: Bool {
        didSet { SavedSettings.speakerTileShortcutEnabled.save(speakerTileShortcutEnabled, to: defaults) }
    }

    /// The placed Meeting piece is hidden and the neighbour that joins it has
    /// grown into its gap. Starts as the piece's "Starts hidden" at each session
    /// start and after Snap Windows Back; \u{2325}\u{2318}Z flips it. Published
    /// (read-only) so the menu bar can label its toggle with the ACTUAL next
    /// action ("Show/Hide Speaker Tile").
    @Published private(set) var speakerTileQuickHidden = false

    /// A Meeting piece in a rectangle, or a view window, is in the layout right
    /// now, so \u{2325}\u{2318}Z has something to hide. The menu item reads this.
    var canToggleMeeting: Bool {
        guard stageLive, let template = sessionTemplate else { return false }
        return layoutEngine.hasPlacedSurface(template)
    }

    /// \u{2325}\u{2318}Z: hides the placed Meeting piece or shows it again (R45:
    /// no neighbour moves; a gap is accepted). Only a Meeting in a rectangle toggles; one that fills a display or
    /// a layout with none has nothing to hide.
    func toggleSpeakerTile() {
        guard layoutToolsAvailable else {
            log("Speaker tile skipped \u{2014} this session arranges no windows.")
            return
        }
        guard let template = sessionTemplate, layoutEngine.hasPlacedSurface(template) else {
            log("No meeting window or view in the workspace to hide \u{2014} it has none, or it fills a display.")
            return
        }
        let meeting = layoutEngine.placedMeeting(template)
        let hide = !speakerTileQuickHidden
        // The meeting window is ours, so hiding it is just ordering it out.
        speakerTileQuickHidden = hide
        // The Meeting window and every view go together.
        MeetingViewWindows.setHiddenTogether(hide)
        MeetingSurfaceOwner.send(hide ? .tileHidden : .tileShown)
        if hide {
            ParticipantGridWindowController.hide()
        } else if meeting != nil {
            openMeetingWindow()
        } else {
            // The views come back where they were (setHiddenTogether above); one
            // that never opened opens at its rectangle (R45).
            placeCustomSurfaces(trigger: .meetingShown)
        }
        log(hide ? "Meeting hidden \u{2014} \(ShortcutStore.phrase(.toggleMeeting)) shows it."
                 : "Meeting shown \u{2014} \(ShortcutStore.phrase(.toggleMeeting)) hides it again.")
    }

    // MARK: Defaults - persisted so Start reproduces the whole setup every time

    /// What the compositor is told: the camera has no placement of its own (R54), so only what is shown.
    var stageLayout: StageLayout {
        StageLayout(// The whiteboard is content too (a page behind the camera).
                    showsContent: !shareTarget.sharesNothing,
                    showsCamera: !cameraIsOff,
                    mirrorsCamera: cameraIsMirrorOnly)
    }

    /// Only me: a mirror for the owner's bubble. The camera runs, the picture leaves it out.
    var cameraIsMirrorOnly: Bool {
        Visibility.cameraMirrorOnly(state: cameraState, target: Visibility.Target(shareTarget))
    }
    /// Off is the only state that closes the camera (`Visibility.cameraRuns`).
    var cameraRuns: Bool {
        Visibility.cameraRuns(state: cameraState, target: Visibility.Target(shareTarget))
    }

    /// The camera is not in everyone's picture: Off or Only me, whatever else is set
    /// (camera switching included). Not with Just my camera: the picture would be an
    /// empty backdrop, so the camera stays (`Visibility.cameraEveryoneSees` says so).
    /// Every "does everyone see my camera" decision goes through that one rule.
    var cameraIsOff: Bool {
        !Visibility.cameraEveryoneSees(state: cameraState, target: Visibility.Target(shareTarget)).isOn
    }

    /// The owner's own row in People and the view windows (SelfViewRules): struck when the camera is
    /// out of the meeting's picture, or Zoom sends no video at all.
    func ownCameraOff(zoomVideoOn: Bool) -> Bool {
        SelfViewRules.ownRowCameraOff(cameraInPicture: !cameraIsOff, zoomVideoOn: zoomVideoOn)
    }

    /// How the owner's own video is drawn wherever it shows (the Meeting window's "You" tile, the
    /// Self view window): the corner mark while the camera is out of the picture, and the name
    /// while video is stopped (R6.9, R49.7).
    var selfViewLook: SelfViewRules.Look {
        SelfViewRules.look(state: cameraState, cameraInPicture: !cameraIsOff, videoStopped: videoStopped)
    }

    /// The preview's picture is in use by a session - a meeting, or a
    /// recording made from Home's Record mode. The Settings preview then
    /// mirrors that session's picture instead of starting one of its own.
    var sceneInUse: Bool { phase.sceneInUse }

    /// This Mac\u{2019}s own camera look, the one stored copy (docs/specs/camera-look.md R5.1). Every change is persisted
    /// under the old keys. What is wanted now is `wantedLook`.
    @Published var look: CameraLook {
        didSet {
            guard look != oldValue else { return }
            look.save(to: defaults)
            if CameraLook.reachesStage(from: oldValue.wanted(room: roomLook), to: wantedLook) { requestShapeApply() }
        }
    }

    /// The open room\u{2019}s choice of what is behind you (Greenroom Rooms). Held here only: the Mac\u{2019}s own stays as it is.
    @Published var roomLook: CameraLook.RoomChoice? {
        didSet {
            if CameraLook.reachesStage(from: look.wanted(room: oldValue), to: wantedLook) { requestShapeApply() }
        }
    }

    /// Which look is wanted: the room\u{2019}s own choice over the Mac\u{2019}s. Every reader reads this, or the two below.
    var wantedLook: CameraLook { look.wanted(room: roomLook) }

    /// Blur or a picture behind you, as wanted now. Setting it is the person\u{2019}s own choice (Settings -> Devices ->
    /// Camera): the Mac\u{2019}s, and the open room\u{2019}s picture at once.
    var cameraBackground: CameraBackground {
        get { wantedLook.background }
        set { look.background = newValue; roomLook?.background = newValue }
    }

    /// The picture for `.image`: a preset's name, or `custom-<stamp>`.
    var cameraBackgroundImage: String {
        get { wantedLook.backgroundImage }
        set { look.backgroundImage = newValue; roomLook?.picture = newValue }
    }

    /// Mirror my camera: flips only the owner's own view of it .
    var cameraMirror: Bool {
        get { look.mirror }
        set { look.mirror = newValue }
    }

    /// Asks for a picture of the user's own and keeps a copy of it. False when nothing was chosen.
    @discardableResult
    func chooseCameraBackgroundImage() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose a picture to put behind you"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        guard let key = CameraBackgroundLibrary.importCustom(from: url) else {
            log("Couldn\u{2019}t use \u{201C}\(url.lastPathComponent)\u{201D} as a background. Pick a JPEG or PNG.")
            return false
        }
        Collapse.animate { cameraBackground = .image }
        cameraBackgroundImage = key
        return true
    }

    /// False while background removal finds nobody in the camera, so the
    /// Webcam page can say why its picture is empty.
    @Published var cameraSeesYou = true
    /// Per camera slot: its green screen is found now (R67.4). Empty while the picture is not running.
    @Published var greenScreenFound: [Bool] = []

    /// The camera list a scene build will use, for opening them ahead of it.
    ///
    /// With switching on, the cameras in cut order. With it off, the camera
    /// picked on the Webcam page - the first in the same list, so one choice
    /// serves both - if it is plugged in; otherwise whatever the resolver
    /// likes best, as before there was a choice.
    func sceneCameraUIDs(limit: Int? = nil) -> [String] {
        // Off means none opened. Only me opens it: the bubble mirrors it.
        let uids = cameraSetup.stageCameras(cameraDevices(), cameraRuns: cameraRuns)
        return withoutRoomSecond(limit.map { Array(uids.prefix($0)) } ?? uids)
    }

    /// Microphones turned on besides Main (docs/specs/multiple-mics.md): each is recorded on its own track in a take.
    /// Changes apply to the next take; a take freezes its list when it starts.
    @Published var extraMicUIDs: [String] = SavedSettings.extraMicUIDs.load(from: .standard) {
        didSet { if extraMicUIDs != oldValue { SavedSettings.extraMicUIDs.save(extraMicUIDs, to: .standard) } }
    }

    /// The extra microphones a take starting now would read: enabled, connected, and not the Main device.
    func extraMicPicks() -> [ExtraMicRules.Pick] {
        ExtraMicRules.picks(enabled: extraMicUIDs, main: micDeviceUID, systemDefaultUID: MicrophoneTap.systemDefaultUID,
                            available: LocalDeviceResolver.availableMicrophones().map { .init(uid: $0.id, name: $0.name) })
    }

    /// The microphone the meeting and the recording take. Empty means the
    /// system's input.
    @Published var micDeviceUID: String = SavedSettings.micDeviceUID.load(from: .standard) {
        didSet {
            // The meeting can switch microphones mid-class, and the recorder's
            // own microphone follows it right away.
            recorder?.microphoneUID = micDeviceUID
            // R98.1: told to Zoom while the Start runs and while the meeting is live (`isRunning` alone is only the Start).
            if MeetingMicRules.appliesToMeeting(starting: isRunning, live: stageLive, clientReady: zoomChatClient.didInit) {
                applyMeetingMicrophone()
            }
        }
    }

    /// The speaker the call plays through; empty is the Mac's own (CoordinatorController+RoomSpeaker).
    @Published var speakerDeviceUID: String = SavedSettings.speakerDeviceUID.load(from: .standard) {
        didSet { followSpeaker() }
    }

    /// The meeting toolbar's microphone menu picked a device from Zoom's list (R98.1). The microphone is one choice, so a
    /// device the Mac knows becomes `micDeviceUID` (the recorder and the shared-sound route follow, and Zoom is told by
    /// the same path); one it does not know is only Zoom's, as before. Returns whether Zoom took it.
    @discardableResult
    func pickMeetingMicrophone(id: String, name: String) -> Bool {
        let local = LocalDeviceResolver.availableMicrophones().map { (id: $0.id, name: $0.name) }
        if let uid = MeetingMicRules.localUID(forPickedID: id, name: name, among: local) {
            micDeviceUID = uid
            return true
        }
        return zoomChatClient.selectMicrophone(id: id, name: name)
    }

    /// Points the built-in meeting client at the picked microphone. Only the
    /// built-in client: the separate Zoom app keeps its own audio settings.
    private func applyMeetingMicrophone() {
        let name = LocalDeviceResolver.availableMicrophones().first { $0.id == micDeviceUID }?.name
        if zoomChatClient.selectMicrophone(uid: micDeviceUID, name: name) {
            log("Microphone: \(name ?? "same as the system").")
            // "Same as the system" takes the speaker back too.
            tellCallTheSpeaker()
            remakeSharedSoundMicrophone()
        } else if !micDeviceUID.isEmpty {
            log("Couldn\u{2019}t switch the meeting to \u{201C}\(name ?? "that microphone")\u{201D} \u{2014} pick it from the meeting\u{2019}s audio menu.")
        }
    }

    /// The camera or microphone picked on the Webcam page changed: reopen the
    /// preview's camera for it. During a class it waits for the next Start,
    /// like everything else that would change a source.
    func previewCamerasChanged() {
        // The Record view applies a camera change at once, like the idle
        // preview: the picture is the thing being set up. With switching on
        // (two or more cameras) the director's own path reopens them.
        if phase.isRecordSessionSettled {
            if sessionCameraUIDs(cameraDirectorSettings).count < 2 {
                stageCameraUIDs = sceneCameraUIDs(limit: 1)
                requestShapeApply()
            }
            return
        }
        guard !phase.isCameraBusy, shapePreviewOn else { return }
        requestShapeApply()
    }

    /// The layout library (Settings -> Layout): named templates, and which one a
    /// class start uses (nil = None). Saved as one JSON blob under `layoutLibrary`.
    ///
    /// Start captures `layoutLibrary.active` as `sessionTemplate`. The old
    /// workspaceLayout / mainApp* / peopleView* keys are no longer written; they are
    /// read once, to build "Your previous layout", and by a settings import.
    @Published var layoutLibrary: LayoutLibrary {
        didSet {
            guard layoutLibrary != oldValue else { return }
            layoutLibrary.save(to: defaults)
            // Only an edit to the layout THIS class is running re-tiles it. Picking
            // another card does not rearrange a class in progress (Settings offers
            // "Apply now" for that), and editing a layout the class is not using
            // touches nothing.
            // A workspace switch changes no camera or share value (layouts-builder R50).
            followLibraryChange(oldActiveID: oldValue.activeID)
            // R45: the edit is kept for the next Snap Back; no window moves now.
            if let running = sessionTemplate, let edited = layoutLibrary.template(id: running.id), edited != running {
                sessionTemplate = edited
                noteLiveLayoutEdit()
            }
            refreshCaptureDisplay()
        }
    }

    /// The layout this class runs, captured at Start. nil when the class
    /// arranges nothing (None) and outside a class. Read by every gate, never the
    /// live choice, so the card picked in Settings mid-class changes nothing.
    @Published private(set) var sessionTemplate: LayoutTemplate?

    /// The Start layout cannot be changed from Home or the menu bar while a class
    /// is live: the class keeps the layout it started with (see sessionTemplate).
    var layoutChoiceLocked: Bool { phase.isInMeeting }

    /// The name the layout lines show: the class's own layout while it is live,
    /// otherwise the Start choice. "None" when nothing is arranged.
    var layoutChoiceName: String {
        workspaceInUse?.name ?? "None"
    }

    /// R116: THE workspace in use: while a session is up, the one it started with (nil when it arranges nothing);
    /// before (Start has captured it), that one; otherwise the Start choice. Home's chip, the menu bar, Cues' browser,
    /// opening apps, Snap Back and the setup guide all read this one (they had three rules and could name different ones).
    var workspaceInUse: LayoutTemplate? {
        phase.isSessionUp ? sessionTemplate : (sessionTemplate ?? layoutLibrary.active)
    }

    /// The class is live and arranged, so another layout can be applied now.
    var liveSessionLayoutID: UUID? { phase.isInMeeting && sessionMode == .meeting ? sessionTemplate?.id : nil }

    lazy var layoutEngine: LayoutEngine = {
        let engine = LayoutEngine(chat: zoomChatBridge, log: { [weak self] in self?.log($0) })
        engine.onSelfViewPlaced = { [weak self] in self?.placeSelfViewFromWorkspace(frame: $0) }
        return engine
    }()

    /// The running layout has an edit no Snap Back has placed yet. Only for the log.
    private var liveEditWaitingForSnap = false

    /// A layout edit made mid-meeting (dragging a piece in Settings) moves no
    /// window (R45, owner 2026-11-26: "it should only snap back into place when I
    /// tell it to"). It used to re-tile everything 400ms after the drag, which
    /// raised the meeting windows over Settings and pulled back windows the owner
    /// had moved. The edit is in `sessionTemplate`; Snap Back places it. Said once
    /// per run of edits.
    private func noteLiveLayoutEdit() {
        guard sessionArranges, phase.isInMeeting, !liveEditWaitingForSnap else { return }
        liveEditWaitingForSnap = true
        log("Workspace edited. Your windows stay where they are; \(ShortcutStore.phrase(.snapBack)) or Snap Windows Back places the new workspace.")
    }

    /// Settings' "Apply now": make this layout the one the live class runs and
    /// place it. Only an arranged class can switch (a class that arranges nothing
    /// has no follow loops, pill or Zoom mode set up for one); the apps the new
    /// layout opens at start are opened.
    func applyLayoutNow(_ id: UUID) {
        guard sessionArranges, sessionTemplate != nil, phase.isInMeeting,
              let template = layoutLibrary.template(id: id) else { return }
        sessionTemplate = template
        speakerTileQuickHidden = layoutEngine.startsHidden(template)
        // The workspace applied is the active one (a no-op when a card pick already made it so). It moves
        // windows only: the camera and the share stay exactly as they are (layouts-builder R50).
        if layoutLibrary.activeID != template.id { layoutLibrary.select(template.id) }
        refreshCaptureDisplay()
        log("Applying \u{201C}\(template.name)\u{201D} now\u{2026}")
        reapplyLayout(userInitiated: false, openApps: true, trigger: .switchedLayout)
    }

    /// A "Use layout" shortcut (Settings -> Shortcuts). While an arranged class is
    /// live it is Settings' "Apply now": the live class re-tiles to that layout.
    /// Otherwise it sets the Start layout, like the Layout menu. nil is None, which
    /// a live class cannot switch to (it only sets what the next Start does).
    func useLayout(_ id: UUID?) {
        if phase.isInMeeting {
            guard let id, layoutLibrary.template(id: id) != nil else {
                layoutLibrary.select(nil)
                log("A live class keeps its workspace. The next Start will arrange nothing.")
                return
            }
            guard sessionArranges, sessionTemplate != nil else {
                layoutLibrary.select(id)
                log("This class arranges no windows, so the workspace is set for the next Start.")
                return
            }
            applyLayoutNow(id)
        } else {
            layoutLibrary.select(id)
            let name = id.flatMap { layoutLibrary.template(id: $0)?.name }
            ToastController.show(name.map { "Workspace: \($0)" } ?? "Workspace: Off", kind: .success)
        }
    }

    /// Built-in browser only: whether Start brings back the tabs that were
    /// open when Greenroom last quit, alongside the configured page.
    @Published var browserRestoresTabs: Bool {
        didSet {
            BrowserWindowController.restoresTabs = browserRestoresTabs
        }
    }
    /// Built-in browser only: whether the address bar asks Google for
    /// completions as you type. The one network call the browser makes on
    /// its own account, so it is a switch.
    @Published var browserSearchSuggestions: Bool {
        didSet {
            BrowserWindowController.searchSuggestions = browserSearchSuggestions
        }
    }
    // MARK: Cues - see App/Cues/. Off by default. Listens to the
    // teacher's microphone during a class, on this Mac, and offers link cards;
    // the only thing that leaves is the search phrase, and each one is logged.
    @Published var cuesEnabled: Bool = SavedSettings.cuesEnabled.load(from: .standard)
    /// Whether video mentions may use the YouTube Data API (when a Google
    /// account is connected). Off means every video card is a search link.
    @Published var cuesVideoSearch: Bool = SavedSettings.cuesVideoSearch.load(from: .standard)
    /// Whether Apple's on-device model finds mentions instead of the word
    /// patterns. Off by default: it finds more and interrupts more - measured
    /// at 264 lookups a class against the patterns' 16.
    @Published var cuesUseModel: Bool = SavedSettings.cuesUseModel.load(from: .standard)
    /// Whether the class transcript is written to the session folder beside
    /// the recording. On by default: a teacher who turned Cues on wants
    /// the record of what was said. Off keeps it in memory only.
    @Published var cuesSaveTranscript: Bool = SavedSettings.cuesSaveTranscript.load(from: .standard)
    /// Transcription language, as a locale identifier. Empty = the system's.
    /// Listen through whisper instead of Apple's recogniser.
    ///
    /// Off by default: Apple's is faster and needs nothing installed, and it
    /// is what every measurement in the bench and the plan was taken against.
    /// whisper hears names properly - which is the difference between a card
    /// and no card for a book title - and costs about a second more before a
    /// word is settled. Which matters more is a judgement about the class.
    @Published var cuesUseWhisper: Bool = SavedSettings.cuesUseWhisper.load(from: .standard)

    @Published var cuesLocaleIdentifier: String = SavedSettings.cuesLocaleIdentifier.load(from: .standard)
    /// Mirrors for the macOS 14+ UI (menu bar, main window): the engine
    /// itself is macOS 26-only and lives behind `cuesEngine`.
    @Published var cuesListening = false
    @Published var cuesPaused = false
    /// Links Cues has offered this class. Mirrored for the 14+ menu bar, which
    /// cannot see the engine type.
    @Published var cuesLinkCount = 0
    /// True while the participants panel is the surface (the menu-bar label
    /// carries the waveform then); false when the status item is.
    @Published var cuesOnRail = false
    /// The CuesController, held untyped so this class compiles on macOS
    /// 14. See CoordinatorController+Cues.swift.
    var cuesEngine: AnyObject?
    var cuesTickTask: Task<Void, Never>?
    let cuesMenuBar = CuesMenuBar()
    var cuesSurfaceReported = false

    // MARK: YouTube upload - see CoordinatorController+YouTube.swift. Off by
    // default; the one place class content can leave the Mac.
    @Published var youtubeUploadMode: YouTubeUploadMode = SavedSettings.youtubeUploadMode.load(from: .standard)
    /// "unlisted" (anyone with the link) or "private" (the channel's account only).
    @Published var youtubePrivacy: String = SavedSettings.youtubePrivacy.load(from: .standard)
    @Published var youtubeClientID: String = SavedSettings.youtubeClientID.load(from: .standard)
    @Published var youtubeClientSecret: String {
        didSet {
            guard !isRestoringSecret else { return }
            SecretStore.set(youtubeClientSecret, forKey: "youtubeClientSecret")
        }
    }
    /// The Made for Kids answer, nil until the person first gives one (the
    /// upload sheet preselects it; automatic uploads need it).
    @Published var youtubeMadeForKids: Bool? = SavedSettings.youtubeMadeForKids.load(from: .standard)
    /// The channel uploads start on and automatic uploads use; the last one an upload went to. Empty: the first.
    @Published var youtubeDefaultChannelID: String = SavedSettings.youtubeDefaultChannelID.load(from: .standard)
    /// The account's one YouTube connection, held by the server (YouTubeConnectionStore). Its changes redraw whatever reads
    /// the coordinator's YouTube properties.
    let youtubeStore = YouTubeConnectionStore.shared
    var youtubeBag = Set<AnyCancellable>()
    /// The upload sheet, when it is up (main window).
    @Published var youtubeUploadDraft: YouTubeUploadDraft?
    /// The last upload that failed, with its plain words and buttons.
    @Published var youtubeFailure: YouTubeUploadFailure?
    /// Which failed uploads were already tried again after a connect (CM20).
    var youtubeAutoRetry = ConnectRetryRules.Gate()
    @Published var isUploadingToYouTube = false
    /// The running YouTube uploads by job id, so that one can be stopped.
    var youtubeTasks: [String: Task<Void, Never>] = [:]
    /// 0...1 while an upload runs, for the menu bar; nil otherwise.
    @Published var youtubeUploadProgress: Double?
    /// Which display the screen capture shares. Empty means "the main one",
    /// which is what almost everyone wants and what this always did. Stored by
    /// display UUID so the choice survives unplugging and reconnecting.
    @Published var screenCaptureDisplayUUID: String = SavedSettings.screenCaptureDisplayUUID.load(from: .standard)

    /// The whole display, one app or one window. Changes apply live: the
    /// compositor starts the new share beside the old one and swaps when its
    /// first frame arrives.
    /// What was shared before Share \u{2192} Whiteboard was chosen, for "Back to screen".
    private var targetBeforeWhiteboard: ShareTarget?
    /// The low-quality picture warning went out in this meeting (meeting-video-size R8).
    private var warnedMeetingVideoLow: Bool {
        get { callFacts.warnedMeetingVideoLow }
        set { callFacts.warnedMeetingVideoLow = newValue }
    }

    /// What is shared, in use: the for-this-meeting one if there is one, else the active layout's
    /// (meeting-setup R2.2). The setter is the Home / bar / present-menu door (`changeSetup`).
    var shareTarget: ShareTarget {
        get { meetingSetup.share }
        set { changeSetup(.share(newValue)) }
    }

    /// Recording starts by itself once the meeting is up (the Record
    /// button and \u{2325}\u{2318}R stay available as the manual
    /// trigger either way).
    @Published var autoRecordOnStart: Bool
    /// Seconds counted down, on screen, before a recording a person starts
    /// begins: 0 (off), 3, 5 or 10. Not used when a meeting starts the
    /// recording by itself (auto-record).
    @Published var recordingCountdownSeconds: Int = SavedSettings.recordingCountdownSeconds.load(from: .standard)
    /// Also record the Mac's own sound (what is playing from the shared
    /// screen or app), mixed with the microphone into the one audio track.
    /// Off by default. Greenroom's and the meeting's own sound is left out.
    /// SHELVED 2026-11-27 (see `Shelved`): Release ignores it via `recordsMacSound`.
    @Published var recordSystemAudio: Bool = SavedSettings.recordSystemAudio.load(from: .standard) {
        didSet {
            recorder?.recordsSystemAudio = recordsMacSound
            // The sound comes through the screen capture, which is built with
            // or without it, so a running picture rebuilds its capture.
            if sceneInUse, let stage { stage.update(makeStageConfiguration()) }
        }
    }
    /// Also record everyone else's voices from Zoom (its raw mixed audio), mixed with
    /// the microphone, when a recording runs in a meeting. On by default. Zoom tells the
    /// meeting it is being recorded; docs/specs/meeting-audio.md. Read when a recording starts.
    @Published var includeMeetingAudio: Bool = SavedSettings.includeMeetingAudio.load(from: .standard)
    /// Also save one audio file per person beside the recording (needs `includeMeetingAudio`;
    /// docs/specs/recording-voices-and-chat.md). Read when a recording starts.
    @Published var saveEachVoice: Bool = SavedSettings.saveEachVoice.load(from: .standard)
    /// Layers (screen and camera files beside the recording) are saved without a setting, about 3 GB an hour
    /// (studio-recording R64.1 supersedes R37.1's "always off"), in every mode (`TakeLayerPolicy`, R148). The old
    /// `saveLayersForEditing` key is ignored, not deleted. The recorder's `recordsLayers` takes this value and the policy.
    var saveLayersForEditing: Bool { true }
    /// R21: chat and reactions drawn on the recording. Changes at any time, mid-take (CoordinatorController+Overlays.swift).
    @Published var overlaySettings = OverlaySettings() {
        didSet { if oldValue != overlaySettings { overlaySettingsChanged(from: oldValue) } }
    }
    /// R72: the scene a recording starts on, ONE saved id (it travels in the settings file; an id the library lacks reads as
    /// Me through `startingScene`). Applied when the program is made; while no meeting runs, the live program follows it at
    /// once (so Home's pick shows in the Studio panel); during one it only changes the next.
    @Published var startingSceneID: String = StartingScene.load(from: .standard)
    /// The id every surface shows and goes on air with: `startingSceneID`, or Me when that scene is gone.
    var startingScene: String { StartingScene.resolve(startingSceneID, library: shotLibrary) }
    /// R60.1: how your camera is drawn where it sits over something in the recording (Rounded, Circle, Cutout). Zoom's
    /// picture is never shaped. Applies live: the program draws with it, and a Cutout asks the cameras for the person mask.
    @Published var recordingCameraShape: RecordingCameraShape = SavedSettings.recordingCameraShape.load(from: .standard) {
        didSet {
            guard oldValue != recordingCameraShape else { return }
            applyRecordingCameraShape()
        }
    }
    /// R69.1: how the screen reaches the meeting: as a Zoom share (default) or inside the video channel's picture. The
    /// meeting feed follows it (`applyMeetingFeed`) through the change pipeline, so it applies live, mid-meeting.
    /// R114.3: a refusal or an end belongs to the Zoom share, so a change of delivery tries the share again.
    @Published var shareDelivery: ShareDelivery = SavedSettings.shareDelivery.load(from: .standard) {
        didSet {
            guard shareDelivery != oldValue else { return }
            if case .refused = shareChannelState { shareChannelState = .idle }
        }
    }
    /// R147: this meeting's own answer; nil: the saved one. Never saved, gone when the meeting ends.
    @Published var meetingShareDelivery: ShareDelivery? {
        didSet {
            guard (meetingShareDelivery ?? shareDelivery) != (oldValue ?? shareDelivery) else { return }
            if case .refused = shareChannelState { shareChannelState = .idle }
        }
    }
    /// The answer in use: everything but Settings reads this one.
    var shareDeliveryInUse: ShareDelivery { meetingShareDelivery ?? shareDelivery }

    /// A pick on Home or in the Share menu: before a meeting it is saved; during one it is for this meeting.
    func chooseShareDelivery(_ delivery: ShareDelivery) {
        if setupMeetingLive { meetingShareDelivery = delivery } else { shareDelivery = delivery }
    }
    /// R41.2: Settings > Studio's switch. Off: no studio; the recording is My stage for the whole take and the Studio panel
    /// has nothing to switch. Read by the director (R65).
    @Published var studioOn: Bool = SavedSettings.studioOn.load(from: .standard)
    /// R66: the one owner of the second camera: consumers (the meeting channel, the program, Home's preview) `want` and
    /// `letGo`; it opens, routes and closes (CoordinatorController+Camera2.swift).
    lazy var secondCamera: SecondCamera = {
        let camera = SecondCamera(opener: DeviceSecondCameraOpener(), isBlack: FrameBlackness.isBlack, log: { [weak self] in self?.log($0) })
        camera.setWantsPersonMask(CameraShapeRules.wantsPersonMask(recordingCameraShape))   // R60.3
        camera.onChange = { [weak self] in self?.secondCameraOpenChanged() }
        return camera
    }()
    /// R49.1: what the camera picture counts as right now (what Zoom gets, what "My camera" draws), and the one line
    /// when Two fell back to One.
    @Published var cameraPicture = CameraPictureRules.Resolved(plan: .one, fallback: nil)
    /// Greenroom Rooms: the open room's second camera, and the one last acted on (`+RoomSecondCamera`).
    var roomSecond = RoomSecondState()
    /// The open room\u{2019}s "Participants see" (`CoordinatorController+RoomPicture`).
    @Published var roomPeopleSee = RoomPeopleSee()
    /// Just turned back to a share: the video keeps the picture while the share comes up.
    @Published var roomPictureLingers = false
    var roomPictureTurn = RoomPictureTurn()
    /// R61.4: where each Record-mode piece sits, per combination (saved; CoordinatorController+RecordArrangement.swift).
    @Published var recordArrangement = SavedSettings.recordArrangement.load(from: .standard)
    /// stage-mode S17: the Screen switch, the chosen layout and the hand-made changes (CoordinatorController+StageLayout.swift).
    @Published var stageLayoutState = SavedSettings.stageLayoutState.load(from: .standard)
    /// R36.1: the line after a pick changed the other slot ("... Camera 2 is now None"); shown by the pop-out, cleared on the next pick.
    @Published var cameraSlotNotice: String?
    /// R39: Camera 2 as a phone over wifi (CoordinatorController+WifiCamera.swift).
    let wifiCamera = WifiCameraModel()
    /// R33: the shots made or edited in the shot editor (saved; the scenes travel in the settings file, their order stays here).
    /// R75: read-only outside this class. Every surface sends its edit to `replaceShotLibrary` / `editShotLibrary`
    /// (CoordinatorController+SceneLibrary.swift), which commit it here, with undo.
    @Published private(set) var shotLibrary = ShotLibrary() {
        didSet {
            if oldValue != shotLibrary {
                SceneLibraryStore.save(shotLibrary, replacing: oldValue, to: defaults)
            }
        }
    }
    /// R75.3: undo and redo of the library, shared by every surface that edits it.
    var sceneHistory = SceneLibraryHistory()
    /// The one writer of `shotLibrary` (called by CoordinatorController+SceneLibrary.swift).
    func commitShotLibrary(_ library: ShotLibrary) { shotLibrary = library }
    /// R33.6: the shot the Studio panel's "Edit shots..." link asks Settings > Studio > Shots to select (taken once).
    @Published var shotEditorRequest: String?
    /// The chat messages on the recording's chat overlay (admitted ones, newest last). Main actor.
    var overlayChat: [OverlayMessage] = []
    /// The meeting's chat is always saved beside the recording: fixed ON, no setting (studio-recording R37).
    /// The old `saveChatWithRecording` key is ignored, not deleted.
    var saveChatWithRecording: Bool { true }
    /// What recordings use: the stored switch, forced off while the feature
    /// is shelved (Release builds), whatever an old default or an imported
    /// settings file says.
    var recordsMacSound: Bool {
        Shelved.effectiveMacSound(stored: recordSystemAudio, macSoundAvailable: Shelved.macSound)
    }
    /// The app whose slide show the screen capture has moved to, while it has
    /// (phase 6); drives the quiet "Following Keynote's slide show" line.
    @Published var followingSlideShowApp: String?
    let defaults = UserDefaults.standard

    init() {
        StartSteps.shared.reach("engine begins")
        defer {
            StartSteps.shared.reach("engine")
            savedSettingSubscriptions = Self.boundSettings.map { $0.observe(self, defaults) }   // after every load above: loading is not a change
            preview.connect(self)
            Self.shared = self
            ConnectionsStore.shared.attach(self)   // own-app credentials follow the Greenroom account (connections.md)
            installStopVideoHooks()
            observeDisplays()
            installProjectorTracking()
            syncSessionMode()   // the saved tab decides the mode from the first frame (no didSet runs for the loaded value)
            startProgramConfigurationPipeline()
            // Opened straight into Stage (the saved mode): the same entry as switching to it, after launch settles.
            if meetingMode == .stage, !RoomsSurface.isOn { DispatchQueue.main.async { [weak self] in self?.enterStage() } }
        }
        look = CameraLook.load(from: defaults)
        // First launch with this key migrates today's settings into "Your previous
        // layout" (see LayoutLibrary.loadOrMigrate); the old keys stay as they were.
        // Workspaces only tile windows (layouts-builder R50): the camera piece, share and camera state an older
        // build kept inside them move to the app-wide store once, before the library is read (it drops them).
        MeetingSetupStore.migrateFromWorkspaces(defaults: defaults)
        var library = LayoutLibrary.loadOrMigrate(from: defaults, defaultSiteURL: AppLinks.site)
        // studio-recording R23.7: every launch starts with no workspace (Leave my windows alone). The library is
        // kept; only which workspace is active changes. A failed save is logged by `save`.
        library = LaunchDefaults.applying(to: library)
        _ = library.save(to: defaults)
        layoutLibrary = library
        // meeting-setup R2.4: the one owner is built from the saved values (`MeetingSetupStore`). R23.8: every launch
        // starts with share off and the camera on. Locals only: `self` is not whole yet, and `didSet` does not run in init.
        let fallbackSetup = MeetingSetup.Values(
            cameraState: CameraState.migrated(noCamera: CameraDirectorSettings.load().noCamera,
                                              shownOnMyScreen: SavedSettings.cameraShownOnMyScreen.stored(in: defaults)).simplified,
            share: FreshInstallDefaults.share(cameraAvailable: !LocalDeviceResolver.availableCameras().isEmpty))
        let launchSetup = LaunchDefaults.applying(to: MeetingSetupStore.load(from: defaults, fallback: fallbackSetup),
                                                  cameraAvailable: !LocalDeviceResolver.availableCameras().isEmpty)
        MeetingSetupStore.save(launchSetup, settings: Set(MeetingSetup.Setting.allCases), to: defaults)
        MeetingSetupStore.dropOldBubbleKeys(from: defaults)   // R54: the camera bubble's saved shape and spot are gone
        let initialSetup = MeetingSetup(saved: launchSetup)
        meetingSetup = initialSetup
        // R49.1: the old meeting camera (a scene id) becomes the arrangement when the setup loads; save that, then clear the old key.
        let launchCameraSetup = CameraSetup.load(from: defaults, oldMeetingCameraID: SavedSettings.meetingCameraDesignID.load(from: defaults))
        cameraSetup = launchCameraSetup
        if SavedSettings.meetingCameraDesignID.load(from: defaults) != "" {
            launchCameraSetup.save(to: defaults)
            SavedSettings.meetingCameraDesignID.save("", to: defaults)
        }
        shotLibrary = SceneLibraryStore.load(from: defaults)
        let savedChatOn = OverlaySettings.migratedChatOn(savedStyle: SavedSettings.overlayChatStyle.load(from: defaults))
        overlaySettings = OverlaySettings(savedChatOn: savedChatOn,
                                          reactionsChosen: OverlaySettings.migratedReactions(saved: SavedSettings.overlayReactions.load(from: defaults),
                                                                                             chatOn: savedChatOn))
        // ON by default: the point of the built-in browser is that the
        // morning's tabs are where they were left. didSet does not run in
        // init, so the controller's flag is set by hand here.
        let restoresTabs = SavedSettings.browserRestoresTabs.load(from: defaults)
        browserRestoresTabs = restoresTabs
        BrowserWindowController.restoresTabs = restoresTabs
        let searchSuggestions = SavedSettings.browserSearchSuggestions.load(from: defaults)
        browserSearchSuggestions = searchSuggestions
        BrowserWindowController.searchSuggestions = searchSuggestions
        youtubeClientSecret = "" // loaded lazily via loadSecretsIfNeeded()
        // On unless the teacher turned it off; Macs that stored the old default
        // (off) are flipped once, so the new default actually reaches them.
        // R23.9: auto-record starts off at every launch; a change this run is saved as usual.
        autoRecordOnStart = LaunchDefaults.autoRecord
        SavedSettings.autoRecordOnStart.save(LaunchDefaults.autoRecord, to: defaults)
        // The second: somebody updating, who is owed the rooms first-run pages (GreenroomApp.init).
        showOnboarding = !defaults.bool(forKey: "hasCompletedOnboarding") || RoomsSetupProgress.load(defaults)?.update == true
        // Screen Recording applies after a relaunch: the guide comes back on that step, once.
        if let resume = SetupStepRules.resume(defaults.string(forKey: SetupStepRules.resumeKey)) {
            setupGuideSpot = resume
            showOnboarding = true
            defaults.removeObject(forKey: SetupStepRules.resumeKey)   // once: a refusal does not reopen the guide every launch
        }
        sdkClientSecret = "" // loaded lazily via loadSecretsIfNeeded() - never at launch
        s2sClientSecret = "" // loaded lazily via loadSecretsIfNeeded() - never at launch
        // The choice between the two ways is explicit; with none saved (a fresh
        // install, or the first launch after it became explicit), pick and save one.
        // Read from storage: this runs before init finishes (the secrets load lazily later).
        let savedChoice = defaults.object(forKey: Self.zoomPrefersSignInKey) as? Bool
        let store = defaults
        let storedOwnAppsComplete = [SavedSettings.sdkClientID, SavedSettings.s2sAccountID, SavedSettings.s2sClientID]
            .allSatisfy { !$0.load(from: store).isEmpty }
            && !(SecretStore.get("zoomSDKClientSecret") ?? "").isEmpty
            && !(SecretStore.get("zoomS2SClientSecret") ?? "").isEmpty
        let initialChoice = ZoomRouteChoiceRules.initialPrefersSignIn(
            saved: savedChoice, signedIn: zoomUser.isSignedIn, ownAppsComplete: storedOwnAppsComplete)
        zoomPrefersSignIn = initialChoice
        if savedChoice == nil { defaults.set(initialChoice, forKey: Self.zoomPrefersSignInKey) }
        // Default OFF (show self): the teacher's own tile belongs in the
        // extended display's participant grid alongside the students
        // (explicit request); the speaker tile stays clean regardless
        // because spotlight-my-video and the thumbnail strip are disabled.
        let shownOnMyScreen = SavedSettings.cameraShownOnMyScreen.load(from: defaults)
        cameraShownOnMyScreen = shownOnMyScreen
        speakerTileShortcutEnabled = SavedSettings.speakerTileShortcutEnabled.load(from: defaults)
        // didSet doesn't fire during init, and the SDK isn't up yet anyway
        // - sync just the stored preference; connect-time reads it.
        zoomChatClient.hideSelfViewPreference = hideSelfView

        // The chat window's lifetime is tied to the meeting's: when the SDK
        // reports the meeting over (host ended it, connection dropped, or
        // our own leave()), the window closes itself instead of lingering
        // with a dead session's messages.
        // Zoom holding the picture under HD: say so once per meeting (meeting-video-size R8).
        zoomChatClient.$isJoined.removeDuplicates()
            .combineLatest(zoomChatClient.$meetingVideoTallestOffered.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] joined, tallest in
                MainActor.assumeIsolated { self?.noteMeetingVideoOffer(joined: joined, tallest: tallest) }
            }
            .store(in: &cancellables)

        zoomChatClient.$isJoined
            .dropFirst()
            .removeDuplicates()
            .filter { !$0 }
            .sink { [weak self] _ in
                Task { @MainActor in self?.chatSessionDidEnd() }
            }
            .store(in: &cancellables)

        // Studio recording R16: the host's answer, and our role, reach the rules through the one record delegate.
        zoomChatClient.recordingEvents.onPrivilege = { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.recordPermissionEvent(event) } }
        }
        zoomChatClient.$isJoined
            .removeDuplicates()
            .sink { [weak self] _ in Task { @MainActor in self?.refreshRecordPermission() } }
            .store(in: &cancellables)

        // The meeting's chat, kept with a recording (docs/specs/recording-voices-and-chat.md R8).
        zoomChatBridge.log = { [weak self] in self?.log($0) }
        zoomChatBridge.$messages
            .sink { [weak self] messages in self?.forwardChat(messages) }
            .store(in: &cancellables)

        cameraDirector.$slotSights
            .sink { [weak self] sights in
                Task { @MainActor in self?.feedAim(from: sights) }
            }
            .store(in: &cancellables)

        startSoundCheck()

        // Sign in with Zoom changes (signing in, signed in, out) redraw whatever shows the coordinator.
        zoomUser.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // So does "Check Zoom setup" (the setup guide reads it through the coordinator).
        zoomSetupChecker.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // The own-apps identity stored at the last /users/me answer, kept only while the
        // own-apps credentials are still complete; reports are named from launch, not from Home.
        meetingsDirectory.restoreStoredAccount(keep: ownS2SComplete)
        meetingsDirectory.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Heresay reports say who sent them: the Sign in with Zoom profile when signed in
        // (fires once at launch for a restored sign-in), else the own-apps account from
        // GET /users/me (stored, so it holds from launch), else nobody.
        // Heresay knows the reporter from the Greenroom sign-in (accounts.md A3), not from Zoom (owner, 2026-12-18).
        // Signed out (or signing in): anonymous.
        AccountStore.shared.$state
            .removeDuplicates()
            .sink { state in
                guard AppIdentity.heresayEnabled else { return }
                if case .signedIn(let profile) = state {
                    let name = profile.name.trimmingCharacters(in: .whitespaces), email = profile.email.trimmingCharacters(in: .whitespaces)
                    Heresay.identify(label: name.isEmpty ? nil : name, email: email.isEmpty ? nil : email)
                } else {
                    Heresay.identify()
                }
            }
            .store(in: &cancellables)

        // Countdown, control bar and border follow the recording's state. The
        // values come from the publishers (they fire before the property
        // changes), so they are handed on rather than re-read.
        Publishers.CombineLatest4($isRecording, $isRecordingPaused, $recordOnlyActive, $recordingCountdown)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] recording, paused, recordOnly, countdown in
                guard let self else { return }
                self.recordingChrome.update(coordinator: self, recording: recording, paused: paused,
                                            recordOnly: recordOnly, countdownValue: countdown,
                                            session: self.sessionMode)
            }
            .store(in: &cancellables)

        // Record's self view follows the session, the camera and the mirror.
        Publishers.CombineLatest3($meetingSetup, $look, $sessionMode)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.syncSelfView() }
            .store(in: &cancellables)

        // A Stage take's pill stands in only while another page than the console is up.
        $mainPage
            .map { $0 == .stageConsole }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.recordingChrome.refreshSurface(coordinator: self)
            }
            .store(in: &cancellables)

        // The main window steps aside while a class or recording is live. Read
        // one hop later, so the values are the new ones.
        objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcileMainWindow() }
            .store(in: &cancellables)
        // Anything that brings the main window forward while it is hidden for a
        // session (a SwiftUI openWindow, a hotkey) is the person opening it on purpose.
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    guard let self, MainWindow.matches(window) else { return }
                    self.mainWindowOpenedOnPurpose()
                }
            }
            .store(in: &cancellables)

        cameraDirector.log = { [weak self] line in self?.log(line) }
        wireDrawing()
        observeCameraDevices()   // R36: a camera that goes or comes back is seen at once
        // R39.1: a phone that connects is one more camera; one that goes while it is the second camera says so once.
        wifiCamera.onAvailabilityChange = { [weak self] was, now in self?.phoneAvailabilityChanged(was: was, now: now) }
        wifiCamera.onMerge = { [weak self] merge in self?.wifiDeviceMerged(merge) }   // R57.1
        wifiCamera.onPhoneLeft = { [weak self] uid, device in self?.roomPhoneLeft(uid: uid, device: device) }
        // R122: the phone's microphone goes to the take's own voice file. In a room, a phone the host turned on is in
        // the recording's sound too.
        wifiCamera.onMicBlock = { [weak self] samples, time, id, name in
            MainActor.assumeIsolated {
                // In a room, only a phone the host turned on; nothing of another is saved.
                self?.followRoomPhones()
                guard let self, RoomMute.hearsPhone(roomIsOpen: self.roomIsOpen, turnedOn: self.roomPhoneMics, id: id) else { return }
                self.recorder?.appendTrack(.phoneMic(id: id, name: self.roomPhoneTrackName(id) ?? name), samples, at: time, mono: true)
                if self.roomIsOpen { self.recorder?.appendPhoneMix(id, samples, at: time) }
            }
        }
        mergeDuplicateWifiDevicesOnce()   // R57.1
        startYouTube()
        // Own-apps credentials are in but no identity is stored yet: ask once, in the background.
        if zoomAccount == nil && ownS2SComplete && !zoomUser.isSignedIn {
            Task { @MainActor [weak self] in self?.refreshZoomAccount() }
        }
    }

    private var cancellables = Set<AnyCancellable>()
    /// One per bound setting: saves its property under its declared key when it changes (`boundSettings`).
    var savedSettingSubscriptions: [AnyCancellable] = []
    /// The take's layer timeline listens to the stage's share label while a take with layers runs.
    var layerEventCancellables = Set<AnyCancellable>()

    // MARK: The main window steps aside while live

    private var mainWindowVisibility = MainWindowVisibility()
    private var rememberedMainFrame: NSRect?

    /// True once a session is actually live: a meeting joined with the readiness
    /// card done, or a Record take running. nil while it is being torn down, so
    /// the window comes back when the teardown ends, not when it begins.
    private var mainWindowLiveSignal: Bool? {
        // The rooms window is the call's surface: it never steps aside.
        if roomIsOpen { return nil }
        if isStopping { return nil }
        if recordOnlyActive {
            // Stage (S14.3): the main window never steps aside; it becomes the console page (`openStageConsole`).
            if sessionMode == .stage { return nil }
            return isRecording
        }
        return phase.isMeetingFullyLive && startReadiness.failure == nil && startReadiness.steps.isEmpty
    }

    /// Applies the state machine to the current session state. True when it
    /// brought the main window forward itself.
    @discardableResult
    func reconcileMainWindow() -> Bool {
        guard let live = mainWindowLiveSignal else { return false }
        return applyMainWindow(mainWindowVisibility.handle(.liveChanged(live)))
    }

    /// A start failed at some step: the main window must be visible.
    func mainWindowStartFailed() {
        applyMainWindow(mainWindowVisibility.handle(.startFailed))
    }

    /// The person asked for the main window (Sessions, Last, Open Greenroom
    /// Window). It stays until the next session starts.
    func mainWindowOpenedOnPurpose() {
        _ = mainWindowVisibility.handle(.openedOnPurpose)
    }

    /// True when the main window is hidden because a session is live.
    var mainWindowHiddenForSession: Bool { mainWindowVisibility.hiddenByUs }

    @discardableResult
    private func applyMainWindow(_ actions: [MainWindowVisibility.Action]) -> Bool {
        var showed = false
        for action in actions {
            switch action {
            case .rememberFrame:
                rememberedMainFrame = MainWindow.current?.frame
            case .hide:
                MainWindow.current?.orderOut(nil)
            case .hideForStart:
                if let window = MainWindow.current {
                    MainWindowTransition.hide(window, toward: startSurfaceFrame)
                }
            case .showAfterStart:
                if let window = MainWindow.current {
                    var frame = window.frame
                    if let remembered = rememberedMainFrame,
                       NSScreen.screens.contains(where: { $0.visibleFrame.intersects(remembered) }) {
                        frame = remembered
                    }
                    MainWindowTransition.show(window, from: startSurfaceFrame, to: frame)
                    showed = true
                }
            case .restoreFrame:
                if let window = MainWindow.current, let frame = rememberedMainFrame,
                   NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }),
                   window.frame != frame, !window.styleMask.contains(.fullScreen) {
                    window.setFrame(frame, display: false)
                }
            case .goHome:
                mainPage = .home
            case .show:
                // orderFront, not activate: a full-screen app keeps the focus.
                MainWindow.current?.orderFront(nil)
                showed = true
            }
        }
        return showed
    }

    private func chatSessionDidEnd() {
        if roomIsOpen, reconnectingMeeting, !isStopping { return }   // a room waits for Zoom to come back
        resetOverlaysForMeeting()   // R22.7
        MeetingSurfaceOwner.reset()
        MeetingControlBarController.close()
        if !sessionArranges { closeMeetingWindow() }
        meetingControls?.stop()
        meetingControls = nil
        PeoplePopOutController.close()
        PoppedPanels.shared.closeForMeetingEnd()
        if ChatWindowController.isOpen {
            ChatWindowController.close()
        }
        // Unconditional: an on-demand chat the teacher closed by hand still
        // holds the meeting's messages.
        zoomChatBridge.reset()
        // The meeting is over no matter WHERE it was ended - Zoom's own
        // End button inside the meeting tile included - so wind the whole
        // session down. Without this, ending from the tile closed the
        // chat but left the camera and recording running invisibly,
        // making End-in-the-tile and End Session confusingly different.
        // (When stop() itself triggered this observer, isStopping blocks
        // the re-entry; quit's own leave() is handled the same way, R101.3.)
        let over = LiveExit.meetingOver(quitting: quitting, stopping: isStopping,
                                        startInFlight: StartChoreography.meetingEnded(startInFlight: startBarText != nil) == .startReportsIt,
                                        inMeeting: phase.isInMeeting)
        // A room outlives a call it did not close: it carries on without its guests (step 9).
        if over == .endSession, roomIsOpen { return roomCallDropped() }
        if let line = over.logLine { log(line) }
        switch over {
        case .ignore, .quitOwnsTeardown: return
        case .startReportsIt:
            // Still starting: the start sees Zoom's status itself and fails with words,
            // rather than this winding it down as a silent cancel.
            log("Zoom ended the meeting while it was starting.")
            return
        case .endSession:
            // Zoom ended it, not the owner (End and Leave set isStopping, quit sets
            // `quitting`, and both call leave() first): say why on the island, then wind
            // down as before. Zoom's Ended, with its reason, can land a moment
            // after the Disconnecting that dropped isJoined, so it is waited for.
            if !zoomChatClient.leaveRequested { tellWhyZoomEndedIt() }
            stop()
        case .chatClosed:
            break
        }
    }

    /// The island's one line for a meeting Zoom ended (MeetingEndWords), once
    /// Zoom's own end status has come (up to 2 s; without it, "reason 0").
    private func tellWhyZoomEndedIt() {
        Task { @MainActor [weak self] in
            var end: MeetingEnd?
            for _ in 0..<20 {
                guard let self else { return }
                if let seen = self.zoomChatClient.lastEnd { end = seen; break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let self else { return }
            // The owner's own leave() during the wind-down does not make it theirs.
            var said = end ?? MeetingEnd(failed: false, error: 0, reason: 0, byOwner: false)
            said.byOwner = false
            guard let line = MeetingEndWords.line(for: said) else { return }
            self.log("\(line) (status \(said.failed ? "Failed" : "Ended"), error \(said.error), end reason \(said.reason)).")
            ToastController.show(line, kind: .info)
        }
    }

    // MARK: The stage (the class picture, made in-process)

    /// The one compositor: the picture the meeting sees, the recorder films and
    /// Settings previews. Made when something needs it, dropped (and its
    /// cameras let go) when nothing does.
    var stage: StageCompositor? { sessionStage.stage }
    /// The stage's lifetime: made on first ask, stopped with its users let go in order (SessionStage.swift).
    private(set) lazy var sessionStage = SessionStage<CoordinatorController>(host: self)
    // Studio recording: the program and what the director panel sets (CoordinatorController+Director.swift).
    /// The picture the recording takes, and only the recording (R29.4). Made with the stage.
    var program: ProgramCompositor?
    /// R123: the snapshot the director and the program's configuration both read (built by `makeProgramInputs`), and what Zoom
    /// said at the last tick (a setting change rebuilds the snapshot from it without asking again). The pipeline below applies it.
    var programInputs = ProgramInputs()
    var roomReading = RoomReading()
    var programConfigObservers = Set<AnyCancellable>()
    /// R62.2: what shows the program now, and Home's Recording preview feed (R62.1).
    var programViewers: Set<ProgramViewer> = []
    let programPreview = ProgramPreviewController()
    /// The Stage console's own feed (S10.2): the same program, a bigger picture, attached only while the console is open.
    let consolePreview = ProgramPreviewController(width: ProgramPreviewController.consoleWidth,
                                                  framesPerSecond: ProgramPreviewController.consoleFramesPerSecond)
    /// A room's own view (`RoomViews`): the same size and rate, fed by the program's pictures for this Mac alone.
    let myViewPreview = ProgramPreviewController(width: ProgramPreviewController.consoleWidth,
                                                 framesPerSecond: ProgramPreviewController.consoleFramesPerSecond, myView: true,
                                                 roomWindow: true)
    /// The co-hosts' picture (stage-cohost C3.3): the same program, 640 px and two frames a second, attached only while a
    /// co-host's browser watches (`CoHostService`).
    let cohostPreview = ProgramPreviewController(width: CoHostRules.previewWidth, framesPerSecond: 2, myView: true)
    /// A Rooms room\u{2019}s operators see the recording\u{2019}s picture instead, never the host\u{2019}s own view.
    let cohostRecordingPreview = ProgramPreviewController(width: CoHostRules.previewWidth, framesPerSecond: 2)
    var cohostWantsRecording = true
    var programPreviewWanted = false
    /// R106.2: Home's program preview draws chat and reactions (Recording tab) or not (Meeting tab, In my video).
    var programPreviewChatAndReactions = true
    /// R65.2: the one module that decides the shot. Only `direct(_:)` (CoordinatorController+Director.swift) writes it.
    var director = ProgramDirector()
    /// R65.5: what the director decided and what the panel shows (tiles, Next, Back, notices), published when it changes.
    @Published var directorState = ProgramDirector.State()
    /// The live shot. My stage = today's recording passed through (R12.2).
    var shot: Shot { directorState.shot }
    /// R35: what is lined up in Next, Back's history, Auto and the notices; one meeting's, cleared with the program.
    var switcher: SwitcherState { directorState.switcher }
    /// R65.1: meeting or Record: one value for the session and its takes (CoordinatorController+Director.swift).
    @Published var sessionMode = SessionMode.meeting
    /// R65.5: ticks the director while a program exists, so automatic switching needs no open panel.
    var autoSwitchTimer: Timer?
    /// R30.8: the cut that follows a share ending says why in the take's timeline (cleared by any other cut).
    var pendingShotReason: (shot: Shot, reason: String)?
    /// R30.14: whether someone else was sharing a second ago.
    var lastRemoteShare = false
    /// What the shots that need a choice have chosen (R14.2).
    @Published var shotChoices = ShotChoices()
    /// R29: how the share channel stands, and the two pictures Zoom gets (CoordinatorController+Channels.swift).
    @Published var shareChannelState = ChannelRules.ShareChannelState.idle { didSet { syncOwnShareFeed() } }
    var cameraOnlyCompositor: ChannelCompositor?
    /// R69.4: what the video sender is attached to: the plain camera, or the program with "In my video".
    var meetingVideoSwitch: MeetingVideoSwitch?
    /// Between Zoom's Reconnecting and InMeeting (studio-recording R144).
    var reconnectingMeeting: Bool {
        get { callFacts.reconnectingMeeting }
        set { callFacts.reconnectingMeeting = newValue }
    }
    /// The delivery state `applyMeetingFeed` last saw (the pipeline reapplies only when it changes), and whether the
    /// size line was logged for this In my video stretch (R69.4).
    var lastShareDeliveryState: ShareDeliveryRules.State?
    /// R114.2: whether Zoom's video was last wanted on (`ShareDeliveryRules.zoomVideoShouldBeOn`); a request goes to Zoom only when it flips.
    var lastZoomVideoWanted: Bool? {
        get { callFacts.lastZoomVideoWanted }
        set { callFacts.lastZoomVideoWanted = newValue }
    }
    var loggedInMyVideoSize = false
    /// R57.3: Home's live preview's camera picture, while the preview is on screen. It draws two cameras exactly as
    /// Zoom's picture does, so the second camera opens for it. Set only by `previewWantsSecondCamera` and
    /// `previewReleasedSecondCamera` (R66.3); read for the picture's arrangement.
    weak var previewCameraCompositor: ChannelCompositor?
    var sharePlateCompositor: ChannelCompositor?
    /// R13.4: the 0.3 s cross-fade between shots.
    @Published var directorFades = true
    /// R141: left out of Everyone boxes, for this meeting only (cleared with the program; never saved).
    @Published var everyoneHidden: Set<UInt32> = []
    /// The recording panel (P7) is open; its previews need the people feed (R12.5).
    @Published var directorPanelOpen = false { didSet { if oldValue != directorPanelOpen { syncDirectorFeed() } } }
    /// The people feed is wanted (the live shot or the open panel needs it); `syncPeopleFeed` runs it on the 0.5 s clock.
    var directorFeedWanted = false
    /// The director's listener on Zoom's people feed (shared with the debug probe).
    var directorFeedToken: Int?
    /// R142: what the people feed holds, moved a tick at a time (reset whenever the feed lets go).
    var peopleFeedPlanner = PeopleFeedPlanner()
    /// Recording as a participant (studio-recording R16): the rules for asking the host.
    /// Nothing that needs Zoom's raw data starts until these say allowed.
    @Published var recordPermission = RecordPermissionRules()
    /// The island's "Waiting for the host" prompt, while one shows.
    var recordPermissionPrompt: UUID?
    /// The take wants Zoom's meeting audio and is waiting for permission (or lost it mid-take).
    var meetingAudioWaiting: Bool {
        get { callFacts.meetingAudioWaiting }
        set { callFacts.meetingAudioWaiting = newValue }
    }
    /// The one router of every sound (CoordinatorController+Sound.swift), built with the scene.
    var soundRouter: SoundRouter?
    var soundTake = SoundTakeSettings()
    /// Zoom's raw audio is running into the router; the take's separate voices were given up.
    var soundFeedFlowing = false
    var soundVoicesDropped = false
    /// Home's camera and Just me controls: camera on again (not "No camera"), then re-preview.
    /// Before a meeting it is saved into the active layout; during one it is for this meeting (R3.1, R4.1).
    /// From Off it brings back the last "on" state, like the bar's camera button (R6.6).
    func turnCameraOnFromHome() {
        guard let target = meetingSetup.cameraTurnOnTarget else { return }
        setLiveCameraState(target)
    }


    /// Films the stage. Made with a session; nil outside one.
    var recorder: SessionRecorder? { sessionRun.recorder as? SessionRecorder }
    /// The take half of the session: owns the recorder and every way a take begins, pauses and ends (SessionRun.swift).
    private(set) lazy var sessionRun = SessionRun(host: self)
    /// What the recorder's microphone is doing (running on which device, no permission, none found, failed, off).
    @Published var micState: MicState = .off
    /// The honest microphone status: permission, what the recorder's mic does, and whether sound arrives
    /// (SoundCheckRules). Set once a second by `soundTick` (CoordinatorController+SoundCheck.swift) and
    /// only when it changes. Home's and the menu bar's Mic pill read it.
    @Published var soundVerdict: SoundVerdict = .ready
    /// R130: a camera or screen that stopped sending during a take (CoordinatorController+PictureOutage.swift).
    var pictureOutages: [PictureSource: PictureOutageState] = [:]
    /// The microphone's recent level in 10 dB steps below full scale (0 = near full, 7 = under -70), nil when it is not running.
    /// Published only when the step changes, so it does not redraw views every second.
    @Published var micLevelBand: Int?
    /// Sound-check bookkeeping (the extension owns it).
    var soundTimer: Timer?
    /// The level probe lease (App/Recording/LiveLevelRules.swift): the microphone stays open while someone reads a meter.
    var levelLeaseUntil: TimeInterval?
    var levelProbeOpen = false
    var soundGate = SoundWarningGate()
    var soundToastID: UUID?
    var soundLiveSince: Date?
    /// Record mode told the person about a silent mic for this take; the general warnings stay quiet after that.
    var recordPrompt = PreCheckPromptState()
    /// Ends a Record-mode pre-check prompt that is waiting for an answer (the start was cancelled meanwhile).
    var soundPromptCancel: (() -> Void)?
    /// Clicks and keys of the running recording; see `wireInputEvents`.
    let inputEvents = InputEventTracker()
    /// The cameras the stage holds right now, while a session runs. Nil means
    /// "the first camera only", which is what Start and the idle preview open.
    private var stageCameraUIDs: [String]? {
        get { sessionStage.cameraUIDs }
        set { sessionStage.cameraUIDs = newValue }
    }
    var stageObservers = Set<AnyCancellable>()
    private var permissionWatcher: Task<Void, Never>?

    /// The display the picture is taken from: the Screen choice. A workspace has no say in it (layouts-builder R50);
    /// with two displays the person picks one in Home's Screen pop-out.
    var effectiveCaptureDisplayUUID: String { screenCaptureDisplayUUID }

    /// Tells a running picture when the layout (or the displays) changed which display it films.
    private func refreshCaptureDisplay() {
        if sceneInUse, let stage { stage.update(makeStageConfiguration()) }
    }

    /// The one window a room is sharing (`startRoomWindowShare`), 0 for none.
    var roomSharedWindow: CGWindowID = 0
    /// While a slide show is shown in its place (`showRoomSlides`): the window to go back to.
    var roomShowReturn: ShareTarget.Window?
    /// Tells a running picture that the choice above changed when nothing else did.
    func refreshStagePicture() { if sceneInUse, let stage { stage.update(makeStageConfiguration()) } }

    /// Everything the compositor is told, from the same settings the Layout
    /// and Webcam pages edit.
    func makeStageConfiguration() -> StageConfiguration {
        StageConfiguration(layout: stageLayout,
                           share: roomIsOpen ? shareTarget.pinned(to: roomSharedWindow) : shareTarget,
                           displayUUID: effectiveCaptureDisplayUUID,
                           cameraBackground: cameraBackground,
                           cameraBackgroundImage: cameraBackgroundImage,
                           wantsPersonMask: roomCutouts.me || shapeWantsPersonMask,
                           // nil is the idle preview: every chosen camera when
                           // switching is on (the director cuts between them),
                           // otherwise the one.
                           cameraUIDs: !RoomSessionRules.keepsCameraOpen(roomIsOpen: roomIsOpen, cameraRuns: cameraRuns)
                               ? []
                               : stageCameraUIDs.map(withoutRoomSecond) ?? sceneCameraUIDs(limit: phase.isCameraBusy ? 1 : nil),
                           captureSystemAudio: recordsMacSound,
                           captureShareSound: OwnSharedSoundRules.wantsCapture(for: shareTarget.kind.soundKind))
    }

    private func ensureStage() -> StageCompositor? { sessionStage.ensure() }

    /// Stops the picture and lets every camera and the screen capture go.
    private func stopStage() { sessionStage.stop() }

    /// Plain words for whatever the compositor could not do. Shown once per
    /// distinct message, in the status log and, mid-class, as a notification.
    func reportStageError(_ message: String) {
        guard sessionStage.shouldReport(message) else { return }
        log(message)
        if phase.isMeetingFullyLive {
            Notifier.post(title: "Greenroom picture problem", body: message)
        }
    }

    /// R57.2: the Stage's first camera has had no picture for `CameraPictureRules.silentCardAfter`: Home's live preview then
    /// shows the calm "no camera" card instead of black.
    @Published private(set) var firstCameraSilent = false
    private var firstCameraSilentSince: Date?
    /// The name of the camera the Stage films first (a phone's card name, else the Mac camera's).
    var firstStageCameraName: String? {
        guard let uid = makeStageConfiguration().cameraUIDs.first else { return nil }
        return wifiCamera.name(ofUID: uid) ?? LocalDeviceResolver.cameraName(uid: uid)
    }
    private func updateFirstCameraSilence(_ live: Bool?) {
        if live == false {
            if firstCameraSilentSince == nil {
                firstCameraSilentSince = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + CameraPictureRules.silentCardAfter) { [weak self] in
                    MainActor.assumeIsolated { self?.updateFirstCameraSilence(self?.firstCameraSilentSince == nil ? nil : false) }
                }
            }
            let silentFor = firstCameraSilentSince.map { Date().timeIntervalSince($0) } ?? 0
            if CameraPictureRules.previewShowsCard(firstCameraPicture: false, silentFor: silentFor), !firstCameraSilent {
                firstCameraSilent = true
                let name = firstStageCameraName ?? "the first camera"
                log("Home's preview: \(name) has sent no picture for \(Int(silentFor)) s, so the preview shows the camera card, not black. The picture uses the second camera alone while it has one.")
            }
        } else {
            firstCameraSilentSince = nil
            if firstCameraSilent {
                firstCameraSilent = false
                log("Home's preview: the first camera is sending a picture again.")
            }
        }
    }

    private var lastCameraLive: Bool?
    func camerasLiveChanged(_ live: [Bool]) {
        updateFirstCameraSilence(live.first)
        guard phase.isSceneFullyLive, let first = live.first else { return }
        defer { lastCameraLive = first }
        guard lastCameraLive != first else { return }
        log(first ? "The camera is sending a picture again."
                  : "The camera stopped sending a picture \u{2014} everyone sees the last one. Check it is plugged in and not in use by another app.")
    }

    /// The Screen Recording pane in System Settings is the only place a
    /// refusal changes. Until it does the picture is the camera alone; this
    /// asks the compositor to try the screen again once it is granted.
    func cancelScreenPermissionWatch() {
        permissionWatcher?.cancel()
        permissionWatcher = nil
    }

    private func watchForScreenPermission() {
        permissionWatcher?.cancel()
        permissionWatcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, let stage = self.stage else { return }
                if StageCompositor.screenRecordingGranted {
                    stage.update(self.makeStageConfiguration())
                    self.log("Screen Recording is on \u{2014} the meeting now sees your screen.")
                    self.permissionWatcher = nil
                    return
                }
            }
        }
    }

    /// The whole session in one click, in dependency order:
    ///  1. The picture (screen + camera) up and installed as the meeting's
    ///     video, BEFORE the meeting opens so the first frame the class sees
    ///     is the real picture, not a placeholder
    ///  2. The meeting - created fresh or joined by ID, per `meetingMode`
    ///  3. The main app's window tiled to its slice of the screen
    ///  4. The chat window tiled to the remaining slice
    /// Prerequisites are checked up front so a missing credential fails
    /// fast instead of after the cameras have already opened.
    /// A meeting joined by number and link from Home (studio-recording R17). Set by `joinMeeting`,
    /// held for the whole session (End reads Leave, the join steps differ), cleared when it ends.
    struct GuestJoin: Equatable { var number: String; var passcode: String }
    private(set) var guestJoin: GuestJoin?
    /// What this start does, whatever mode Home is in: a join by link is its own thing and never
    /// reads or changes the saved mode.
    var startMeetingMode: MeetingMode { guestJoin != nil ? .join : meetingMode }

    /// Join somebody else's meeting (R17.3): the Start sequence with a join in place of the host start.
    func joinMeeting(_ request: JoinRules.Request) {
        // Spec: studio-recording R17.3
        guard !sendStartToRooms(), phase.canStart else { return }
        guestJoin = GuestJoin(number: request.number, passcode: request.passcode)
        beginStart()
    }

    /// Home's Start, the menu bar's and the shortcut: always the mode Home is in, never a join.
    func start() {
        guard !sendStartToRooms(), phase.canStart else { return }
        guestJoin = nil
        beginStart()
    }

    /// The Start sequence for either: a host start (`start`) or a join by link (`joinMeeting`). `MeetingStart` runs
    /// it; `CoordinatorController+MeetingStart.swift` is the host it calls.
    private func beginStart() {
        sessionStartMode = startMeetingMode
        meetingStart.begin()
    }

    /// A display event that settled while a Start was still running.
    private var displayChangedDuringStart = false

    /// What `MeetingStart` asks of the Start's private state, as narrow steps (no raw setters).
    // Session state the host adapters set, as intent-named steps (the state itself stays private to this file).

    /// Record mode's Get ready: it holds the active workspace the way Start does (meeting-setup R6.1), so Home's workspace
    /// tile and every `layoutChoiceLocked` read name it. A plain Record session arranges like a meeting Start
    /// (layouts-builder R55): `sessionArranges` is whether the workspace moves windows, and `arrangeRecordWorkspace` then
    /// opens and places them. Stage holds the workspace but arranges nothing. Unlike `holdMeetingLayout` this applies no
    /// `.start` setup event: dropping for-this-meeting changes is a meeting's start, and Record's own flow owns its setup.
    /// The island carries the steps.
    func enterRecordGetReady(stepLabels: [String]) {
        sessionTemplate = layoutLibrary.active
        sessionArranges = LayoutPieceModeRules.recordArranges(isRecordMode: sessionMode == .record,
                                                              workspaceMovesWindows: sessionTemplate?.movesWindows ?? false)
        studioPreviewOn = true
        lastStartWasRecordFlow = true
        recordFlowHUD = true
        statusLines = []
        startReadiness = .init(steps: stepLabels.map { .init(label: $0, state: .pending) })
    }

    /// Record's Get ready, before the picture and countdown: opens the workspace's apps that open at start and places the
    /// app windows and the Recording panel (an explicit `.start` pass). Zoom-only pieces are skipped by
    /// `LayoutPieceModeRules`. Does nothing for Stage or for a workspace that moves no windows.
    func arrangeRecordWorkspace() {
        guard sessionArranges, let template = sessionTemplate else { return }
        log("Arranging the workspace \u{201C}\(template.name)\u{201D} for this recording.")
        // Only what this session opens is this session's to close (a Browser the person already had up stays).
        recordOpenedApps = Set(template.allPieces.compactMap { piece -> String? in
            guard let app = piece.kind.app, app.opensAtStart else { return nil }
            if AppCatalog.isBuiltInBrowser(app.bundleID), BrowserWindowController.isOpen { return nil }
            return app.bundleID
        })
        layoutEngine.openApps(template)
        layoutEngine.placeRecordWindows(template, trigger: .start)
    }

    /// End of a Record session: the same close a meeting End does (apps that say "close when I stop").
    func closeRecordWorkspace() async {
        let opened = recordOpenedApps
        recordOpenedApps = []
        if sessionArranges, let template = sessionTemplate, !opened.isEmpty { await layoutEngine.closeApps(template, only: opened) }
        // The session is over: nothing that waits for a window may move one, and what the owner closed is forgotten.
        layoutEngine.cancelPlacementRuns()
        OwnerClosed.ledger.reset()
        LayoutShareChoice.reset()
        clearSelfViewPlacement()
    }
    func setReadinessStep(_ index: Int, _ state: ParticipantGridWindowController.Readiness.State) {
        guard startReadiness.steps.indices.contains(index) else { return }
        startReadiness.steps[index].state = state
    }
    func setTakeBusyFlag(_ busy: Bool) { takeBusy = busy }
    /// The session's folder, named now and created when the tape rolls.
    func holdSessionFolder(_ folder: URL, startedAt: Date) {
        sessionFolder = folder
        sessionStartedAt = startedAt
    }
    /// The session holds no folder any more, and nothing is said or sent about the one it had.
    func dropHeldSessionFolder() {
        sessionFolder = nil
        sessionStartedAt = nil
    }
    /// The folder goes (an empty one is removed) and the session's clock stops.
    func releaseSessionFolder() {
        if holdRoomFolderUntilClosed() { return }
        sessionStartedAt = nil
        if let folder = sessionFolder, FileManager.default.fileExists(atPath: folder.path), !SessionFolderRules.isEffectivelyEmpty(folder) { SessionLibrary.shared.sessionEnded(folder: folder, closesRow: roomIsOpen) }
        discardEmptySessionFolder()
        announceFinished(sessionFolder)
        sessionFolder = nil
    }
    /// A session folder that kept something is done: "Save new sessions to the cloud automatically" listens (ShareController).
    func announceFinished(_ folder: URL?) {
        guard let folder, FileManager.default.fileExists(atPath: folder.path) else { return }
        NotificationCenter.default.post(name: .sessionFolderFinished, object: folder)
    }
    /// A meeting start's layout: the card chosen in Settings right now, held for the whole meeting.
    func holdMeetingLayout(_ template: LayoutTemplate?) {
        statusLines = []
        sessionTemplate = template
        // R5.1: Start drops every for-this-meeting change.
        applySetupEvent(.start)
        // Leave my windows alone places the camera only: it arranges nothing, as None did.
        sessionArranges = template?.movesWindows ?? false
    }
    func releaseSessionLayout() { sessionTemplate = nil }
    /// What the exit question shows (`ExitAsker`'s state), or nothing.
    func showExitAsk(_ state: ExitAskState?) {
        guard let state else {
            exitAskStartedAt = nil
            if exitAsk != nil { exitAsk = nil }
            if pendingEnd?.intent == .closeWindow, !closeAnswered { MeetingSurfaceOwner.send(.closeCancel) }
            pendingEnd = nil
            exitAskAlternative = nil
            exitAskFloating = false
            ExitAskPanelController.shared.hide()
            return
        }
        exitAskTitle = state.words.title
        exitAskDetail = state.words.detail
        exitAskKeep = state.words.keep
        exitAskConfirm = state.words.confirm
        exitAskTimeout = state.timeout
        exitAskStartedAt = state.startedAt
        exitAsk = state.ask
        if exitAskFloating { ExitAskPanelController.shared.show(coordinator: self) }
    }
    func rememberStartRoute(_ route: ZoomRoute) { startRoute = route }
    func forgetGuestJoin() { guestJoin = nil }
    func setMeetingWindowWanted(_ wanted: Bool) { meetingWindowWanted = wanted }
    func setSpeakerTileQuickHidden(_ hidden: Bool) { speakerTileQuickHidden = hidden }
    func dropMeetingControls() { meetingControls?.stop(); meetingControls = nil }
    func stopFollowLoopTask() { customUIGridTask?.cancel(); customUIGridTask = nil }
    /// The tape's file, finishing in the background after the meeting.
    func holdSavingTask(_ task: Task<String?, Never>) { savingTask = task }
    /// The saved take to present (and forget) once everything else is over.
    func takeSavingTask() -> Task<String?, Never>? { defer { savingTask = nil }; return savingTask }
    func takeDisplayChangeNote() -> Bool {
        defer { displayChangedDuringStart = false }
        return displayChangedDuringStart
    }
    var startPlacementWasFinished: Bool { startPlacementFinished }
    func noteStartOpenedApps(_ opened: Bool) { startOpenedApps = opened }
    func clearStartBarText() { startBarText = nil }
    /// A Start refused before any step ran: the island says why, with Try again.
    func showStartRefusal(_ reason: String) {
        recordFlowHUD = false
        lastStartWasRecordFlow = false
        startInBar = false
        var reading = ParticipantGridWindowController.Readiness()
        reading.failure = reason
        startReadiness = reading
    }
    /// The click: Home steps aside, the island takes the start's steps, a reference display's panel opens early.
    func beginStartOnIsland() {
        // A room's call starts silently: no steps, no island, no bar.
        if roomIsOpen { return }
        beginStartChoreography()
        resetStartReadiness()
        startPlacementFinished = false
        // Before anything else, so the reference display has something on it from the first frame. (Only the
        // reference-display panel opens this early: the Meeting window waits for the meeting to be live.)
        if StartChoreography.opensMeetingWindowWhileStarting(layoutFillsADisplay: sessionArranges && peopleViewWanted) {
            startCustomUIGridFollow()
        }
    }

    /// Fully tears down: finishes the recording, lets go of the meeting's video, and stops the cameras and the screen
    /// capture, so nothing carries over into the next Start. `failure` is set only when a Start failed and is being
    /// unwound (the failure card stays for the person to read). `MeetingStart.stop`.
    func stop(failure: String? = nil) { meetingStart.stop(failure: failure) }

    /// The meeting this session created, if it created one. Only a meeting
    /// Greenroom made is Greenroom's to end for everyone; one the teacher
    /// joined belongs to whoever scheduled it, and End only leaves it.
    private var meetingCreatedHere: String? {
        get { callFacts.meetingCreatedHere }
        set { callFacts.meetingCreatedHere = newValue }
    }

    /// The mode this session's Start began with, taken once when the Start begins (the Home Mode switch can move
    /// afterwards). Nil between sessions.
    private var sessionStartMode: MeetingMode? {
        get { callFacts.sessionStartMode }
        set { callFacts.sessionStartMode = newValue }
    }

    /// Whether Greenroom started this meeting: what End uses (`meetingCreatedHere`), and so what the End/Leave and
    /// quit prompts say. For the moment a Start is still creating the meeting the number is not there yet, so the
    /// mode the Start began with stands in (R101.1).
    var meetingStartedHere: Bool {
        LiveExit.createdHere(meetingCreated: meetingCreatedHere != nil,
                             startedInCreateMode: sessionStartMode == .create, startInFlight: phase.isRunning)
    }

    /// End session means the class is over for everyone.
    ///
    /// The SDK's "end for all" is tried first, from inside the meeting. It
    /// was the only attempt, and it cannot be checked - leaveMeeting returns
    /// nothing - so when Zoom did not honour it, reported live, End
    /// session left the meeting, Zoom handed host to a student, and the class
    /// carried on without its teacher. So a meeting this session created is
    /// also ended through the REST API - the same call the pre-flight uses on
    /// stale meetings - which does not depend on this connection still being
    /// host, or still being connected at all. Ending one that is already over
    /// is harmless; Zoom answers and nothing changes.
    func endMeetingForEveryone(askedSDKToEnd: Bool) {
        Self.sessionLog("End: asked the SDK to \(askedSDKToEnd ? "end the meeting for all" : "leave")")
        guard let number = meetingCreatedHere, let id = Int64(number) else { return }
        meetingCreatedHere = nil
        guard let access = zoomAccess else {
            if !askedSDKToEnd {
                log("Zoom may have kept the meeting running without you \u{2014} end it from zoom.us if students are still in it.")
            }
            return
        }
        Task {
            let answer = await access.endMeetingReporting(id: id)
            Self.sessionLog("End: REST end meeting \(id) HTTP \(answer.status) \(answer.ok ? "ended" : "not ended") \(answer.detail)")
            // Zoom's own codes, not the HTTP status: a 400 was read as "already
            // over" until one turned out to be code 4711, the app lacking the
            // scope to end meetings at all. 3000/3001 and 404 are the meeting
            // not running or not existing - the outcome wanted.
            let alreadyOver = answer.status == 404 || answer.code == 3000 || answer.code == 3001
            if answer.code == 4711 || answer.code == 4700 {
                log("Zoom won't let Greenroom end meetings from the web: add the meeting:update:status:admin scope to your Server-to-Server app (Zoom Marketplace \u{2192} your app \u{2192} Scopes). Until then only the in-meeting end is tried.")
            } else if !answer.ok, !alreadyOver {
                log("Couldn't confirm the meeting ended for everyone \u{2014} check zoom.us if students are still in it.")
            }
        }
    }

    /// What this class is called. Becomes the session folder's name.
    ///
    /// Remembered between runs and pre-filled rather than asked for. A daily
    /// class has the same name five mornings a week, and DESIGN.md's promise is
    /// a whole class in one click - a dialog on the most repeated action in the
    /// product would spend that click on an answer that is almost always
    /// yesterday's. Left empty it falls back to a timestamp, so nothing ever
    /// blocks on it.
    @Published var className: String = SavedSettings.className.load(from: .standard)

    /// Keeps the last few minutes clippable even when nothing is being recorded.
    ///
    /// Costs roughly 300MB of RAM for the length of a session and encodes the
    /// composite continuously, so it is a real cost on days you never clip -
    /// hence a setting rather than an assumption. Held in memory, never on disk:
    /// choosing not to record a class still ends with nothing written down.
    /// Fixed ON, no setting (studio-recording R37); the old `clipBufferEnabled` key is ignored, not deleted.
    var clipBufferEnabled: Bool { !roomIsOpen }   // an open room arms its own (`followRoomLastFive`)

    /// Where this session's recording and clips live.
    ///
    /// Decided once at Start so stopping and restarting the tape mid-class
    /// lands in the same folder, but only created on disk when the tape
    /// actually rolls - a session nobody recorded should not leave an empty
    /// folder behind every morning.
    private(set) var sessionFolder: URL?

    @Published private(set) var isRecording = false { didSet { if !isRecording { dropRoomStopQuestion() }; if roomIsOpen { followShapeMask() } } }
    /// The recording file is paused: it is not growing, and everything after
    /// resume is stitched on with no gap (SessionRecorder / PauseClock). The
    /// meeting, if there is one, carries on and still sees and hears you.
    @Published private(set) var isRecordingPaused = false { didSet { if isRecordingPaused { dropRoomStopQuestion() } } }
    /// The number on screen while a recording a person started counts down to
    /// its start; nil when no countdown is running.
    @Published var recordingCountdown: Int?
    private(set) lazy var recordCountdown = RecordCountdown(host: self)
    /// Draws the countdown, the control bar and the border (RecordingChrome.swift).
    let recordingChrome = RecordingChrome()
    /// Record mode's self view (CoordinatorController+SelfView.swift): the last choice, saved; the host draws it.
    @Published var selfViewChoice = RecordSelfViewRules.Choice.load(from: .standard) {
        didSet {
            guard selfViewChoice != oldValue else { return }
            selfViewChoice.save(to: .standard)
            syncSelfView()
        }
    }
    /// A workspace's Self view piece, for this session only: the window form at the piece's frame; nil otherwise.
    /// Cleared when the Record workspace closes. Never saved.
    @Published var selfViewSession: RecordSelfViewRules.Choice?
    var selfViewPlacedFrame: CGRect?
    /// The apps this Record session's Get ready opened (bundle IDs); its end closes only these.
    var recordOpenedApps = Set<String>()
    var selfViewPlacementSerial = 0
    let selfViewHost = RecordSelfViewHost()
    var selfViewPillUp = false
    /// The small pill's Console button (Stage only): the console window comes back (stage-mode S10.7).
    /// The console's one feed (model, polling, the phone sheet), shared by its sidebar, toolbar and page.
    private(set) lazy var stageConsoleFeed = StageConsoleFeed(coordinator: self)

    /// The main window becomes the Stage console page and fills the screen (the Sessions page's motion): Start Session's
    /// end, Home's Open console, the pill's Console button. The window is brought forward without taking focus.
    func openStageConsole() {
        guard StageSessionRules.consoleReachable(session: sessionMode, sessionUp: stageSessionUp) else { return }
        if MainWindow.current?.isVisible != true { MainWindow.current?.orderFront(nil) }
        if mainPage != .stageConsole { mainPage = .stageConsole }
    }
    func reopenStageConsole() { openStageConsole() }
    /// Drawing on the screen and the whiteboard (phase 5, drawing-port-log.md).
    let drawing = ScreenAnnotationController()
    /// A room\u{2019}s recording view (CoordinatorController+RoomRecordingView.swift).
    var roomViewChoice = RoomViewChoice()
    var roomViewReport = RoomViewReport()
    var roomCutouts = RoomCutouts()
    /// A recording is on its way (`armShapeMask`).
    var roomTakeComing = false
    let whiteboardModel = CameraWhiteboardModel()
    /// The whiteboard as the share target (Home's Screen panel).
    private let whiteboardWindow = WhiteboardWindowController()
    /// The display holding the presented whiteboard (where the camera bubble sits during it).
    var presentedWhiteboardScreen: NSScreen? { whiteboardWindow.screen }
    /// The whiteboard opened from the drawing tools: a plain window on the
    /// owner's screen; the share target and the Stage are never touched by it.
    private let localWhiteboardWindow = WhiteboardWindowController(mode: .local)
    /// The drawing tools are up (on the screen, or the whiteboard window).
    @Published private(set) var isDrawing = false
    /// The screen canvas was put away for the whiteboard and comes back after it.
    private var drawingSuspended = false
    private var lastShareKind: ShareTarget.Kind?
    private var whiteboardPushPending = false
    /// The owner closed the presented whiteboard's window with its own button; it stays closed while the same share
    /// and meeting stand (`ShareSurfaceRules.ownerClosedAfter`).
    private var whiteboardOwnerClosed = false
    /// A recording has been stopped and its file is still being closed. The
    /// Record control reads "Saving\u{2026}" and is disabled, and nothing may
    /// start a new recording until it is done.
    @Published private(set) var isSavingRecording = false
    /// The file being closed after End Session, so Quit can wait for it
    /// (bounded) and the upload question can follow it.
    private var savingTask: Task<String?, Never>?
    /// For the recording_end duration band, and read by the notes bar to time
    /// a note into the tape (SessionNotes). Never written anywhere.
    var recordingStartedAt: Date? { sessionRun.takeStartedAt }
    /// The refusal sentence for the meeting's audio was shown for this recording.
    var meetingAudioRefusalShown = false
    /// How many of the chat list's messages were already handed on (the list only grows within a meeting; the de-dup
    /// is the bridge's, `ChatIntakeRules.isRepeat`).
    var chatForwarded = 0
    /// R63.6: the overlay messages already kept in the take's layout timeline; a new meeting clears them.
    var loggedChatShown = Set<String>()
    /// R149.5, R149.6: the file messages already on the recording's chat, and those whose picture has been asked for.
    var overlayFilesShown = Set<String>()
    var overlayPicturesAsked = Set<String>()

    /// Records the composited picture (screen + webcam bubble/cutout) with
    /// SessionRecorder - the same picture the meeting gets, so what's
    /// recorded is exactly what participants saw. Note this captures YOUR
    /// composite, not other participants' video; recording the actual Zoom
    /// meeting is a separate capability (the SDK's record controller).
    ///
    /// Gets the session folder ready for this session's output.
    ///
    /// Nothing Greenroom produces belongs loose in ~/Documents/Greenroom. The
    /// folder is created here rather than lazily at first record, because the
    /// clip buffer can write a clip before any recording exists. `stop()`
    /// removes the folder again if the session left nothing in it, so an
    /// unused session still costs nothing.
    func pointOutputsAtSessionFolder() {
        guard let folder = sessionFolder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        recorder?.clipBufferFolder = folder
        // Accepted chat files belong with the class too, so a lesson's
        // recording, clips and whatever a pupil shared all end up together
        // rather than scattered between here and Downloads.
        zoomChatBridge.saveDirectory = folder
    }

    /// Arms the rolling buffer so the clip shortcuts work before anyone presses
    /// Record. Best-effort: a session that cannot buffer is still a session.
    func armClipBuffer() {
        guard clipBufferEnabled, let recorder else { return }
        recorder.armClipBuffer(seconds: SessionFolders.clipBufferSeconds)
        let minutes = SessionFolders.clipBufferSeconds / 60
        log("Clip buffer armed \u{2014} the last \(minutes) minutes stay clippable with the clip shortcuts, recording or not.")
    }

    // MARK: Pause, countdown, and where the recording is

    /// Pauses the recording file, or carries on. Only the file: the meeting is
    /// untouched. Bound to the Pause shortcut, the menu bar item, the meeting
    /// bar and the Record view's control bar.
    func togglePauseRecording() { sessionRun.togglePause() }

    /// Seconds of recording so far: wall time since Record, minus time paused.
    /// Frozen while paused. This (not `Date() - recordingStartedAt`) is what
    /// every timer and note position uses; it is the same clock as the file.
    func recordingElapsed(at now: Date = Date()) -> TimeInterval? { sessionRun.elapsed(at: now) }

    /// Counts down on screen (`RecordCountdown`): true when it reached zero or the countdown is Off.
    private func runRecordingCountdown(announceGo: Bool = true) async -> Bool {
        await recordCountdown.run(announceGo: announceGo)
    }

    /// Stops a countdown before it reaches zero. Nothing is recorded.
    func cancelRecordingCountdown() { recordCountdown.cancel() }

    /// What the live capture shows, in global CoreGraphics points. For the border.
    func capturedScreenFrame(onThisDesktop: Bool = false) -> CGRect? { stage?.capturedScreenFrame(onThisDesktop: onThisDesktop) }
    /// The window being captured, for the outline to sit just above; nil for a display.
    var capturedWindowID: CGWindowID? { stage?.capturedWindowID() }

    /// A recording just started: the app or window inside the outline comes to
    /// the front, so the person can work in it straight away (owner, 2026-11-16).
    /// A whole display has nothing to raise.
    func bringRecordedForward() {
        guard let front = stage?.capturedFrontTarget() else { return }
        let app: NSRunningApplication?
        if let pid = front.pid {
            app = NSRunningApplication(processIdentifier: pid)
        } else if let bundleID = front.bundleID {
            app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        } else {
            app = nil
        }
        guard let app else { return }
        AppWindowManager.bringForward(app, windowID: front.windowID)
    }

    /// The display being recorded, for the countdown and the control bar to appear on.
    var recordedScreen: NSScreen? {
        guard let frame = capturedScreenFrame() else { return nil }
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return false }
            return CGDisplayBounds(id).contains(centre)
        }
    }

    // MARK: Drawing and the whiteboard (phase 5)

    /// Drawing needs a picture to draw on: a session or the Record view is up
    /// and something is shared (a screen, or the whiteboard).
    var canDraw: Bool {
        ShareStopRules.canDraw(pictureUp: stage != nil && phase.isCameraBusy, sharing: ownShareStatus.isGreenroomShare)
            && shareTarget.kind != .presentation   // the slides are the presenter's picture: no marks over them
    }

    /// R92: Draw is offered (toolbar, bar, record-only bar) only when it can apply, or while the tools are open.
    var showsDraw: Bool { ShareStopRules.showsDraw(canDraw: canDraw, drawing: isDrawing) }

    private func wireDrawing() {
        drawing.onClose = { [weak self] in self?.stopDrawing() }
        drawing.onWhiteboard = { [weak self] in self?.whiteboardFromTools() }
        drawing.onBoardPage = { [weak self] in self?.pushWhiteboardPage() }
        drawing.onOverlay = { [weak self] overlay in self?.stage?.setMarksOverlay(overlay) }
        drawing.capturedFrame = { [weak self] in self?.capturedScreenFrame() }
        // The page is drawn again for the Stage whenever a stroke changes.
        whiteboardModel.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.scheduleWhiteboardPush() }
            }
            .store(in: &cancellables)
        // What is shared decides which tools make sense.
        $meetingSetup
            .map(\.share.kind)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] kind in
                ShareVisibleWindows.setKind(ShowOnShare.ShareKind(kind))
                self?.shareKindChanged(to: kind)
            }
            .store(in: &cancellables)
        whiteboardWindow.onClosed = { [weak self] in
            guard let self, self.shareTarget.kind == .whiteboard else { return }
            // R70.6: the owner put it away; it stays away until the share or the meeting changes.
            self.whiteboardOwnerClosed = true
            self.isDrawing = false
        }
        localWhiteboardWindow.onClosed = { [weak self] in self?.closeLocalWhiteboard() }
    }

    /// The Draw button, the pill's Draw, and the Draw shortcut.
    func toggleDrawing() {
        if roomIsOpen { toggleRoomDrawing(); return }
        if isDrawing { stopDrawing(); return }
        guard canDraw else {
            log("Drawing needs something shared. Pick a screen, app, window or the whiteboard under Behind you, then start the class or the Record view.")
            ToastController.show("Share a screen first, then draw", kind: .failure)
            return
        }
        startDrawing()
    }

    private func startDrawing() {
        switch shareTarget.kind {
        case .whiteboard:
            showWhiteboardWindow()
        case .display, .app, .window:
            guard let screen = recordedScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
            drawing.begin(on: screen, followsWindow: stage?.followsWindow() ?? false)
            isDrawing = true
        case .nothing, .presentation:
            break
        }
    }

    /// Done: the screen canvas goes and its marks are cleared; the whiteboard
    /// window closes (its page stays as drawn while it is the share).
    func stopDrawing() {
        if drawing.isActive || drawingSuspended { drawing.end() }
        drawingSuspended = false
        whiteboardWindow.hide()
        localWhiteboardWindow.hide()
        isDrawing = false
    }

    /// Room drawing (CoordinatorController+RoomDrawing.swift) keeps the same "tools are up" flag.
    func noteDrawingUp() { isDrawing = true }

    /// The session or the picture ended: nothing can be drawn on any more.
    func endDrawingTools() {
        stopDrawing()
    }

    /// The presented whiteboard's "Back to screen": the share goes back to what it was before.
    func leaveWhiteboardShare() {
        guard shareTarget.kind == .whiteboard else { return }
        shareTarget = WhiteboardOpenRules.returnTarget(remembered: targetBeforeWhiteboard, fallback: ShareTarget())
        requestShapeApply(rebuild: true)
    }

    /// W / the toolbar's Whiteboard button. Only OPENS a white window on the
    /// owner's screen; presenting the whiteboard is the Screen panel's choice
    /// (WhiteboardOpenRules says which).
    func whiteboardFromTools() {
        switch WhiteboardOpenRules.toolAction(shareIsWhiteboard: shareTarget.kind == .whiteboard,
                                              localIsOpen: localWhiteboardWindow.isVisible) {
        case .openLocal:
            // The screen canvas steps aside (marks kept) so the window can be drawn on.
            if drawing.isActive { drawingSuspended = true; drawing.suspend() }
            localWhiteboardWindow.show(board: whiteboardModel) { [weak self] in self?.closeLocalWhiteboard() }
            isDrawing = true
        case .closeLocal:
            closeLocalWhiteboard()
        case .raisePresented:
            showWhiteboardWindow()
        }
    }

    /// Done or the window's close button: the canvas comes back over the screen.
    private func closeLocalWhiteboard() {
        localWhiteboardWindow.hide()
        switch WhiteboardOpenRules.closeOutcome(wasSuspended: drawingSuspended,
                                                shareIsWhiteboard: shareTarget.kind == .whiteboard,
                                                shareIsNothing: shareTarget.sharesNothing) {
        case .untouched:
            break
        case .drawingOff:
            drawingSuspended = false
            isDrawing = false
        case .resumeCanvas:
            drawingSuspended = false
            if let screen = recordedScreen ?? NSScreen.main {
                drawing.begin(on: screen, followsWindow: stage?.followsWindow() ?? false)
                isDrawing = true
            } else {
                isDrawing = false
            }
        }
    }

    private func shareKindChanged(to kind: ShareTarget.Kind) {
        defer { lastShareKind = kind }
        guard lastShareKind != nil, lastShareKind != kind else { return }
        if roomIsOpen { pushWhiteboardPage(); return }   // a room ends its drawing when it changes the share
        switch kind {
        case .whiteboard:
            // The presented whiteboard replaces a locally opened one.
            localWhiteboardWindow.hide()
            pushWhiteboardPage()
            // R70.3: in a live meeting the page opens now; before one, only the preview follows it.
            syncWhiteboardWindow(.chosen)
        case .display, .app, .window, .presentation:
            let wasWhiteboard = whiteboardWindow.isVisible
            whiteboardWindow.hide()
            // A local whiteboard is still open: the canvas stays put away.
            if localWhiteboardWindow.isVisible { break }
            if drawingSuspended || drawing.isActive {
                drawingSuspended = false
                // A different screen or window may now be what is captured:
                // begin again on it. Marks stay.
                if let screen = recordedScreen ?? NSScreen.main {
                    drawing.begin(on: screen, followsWindow: stage?.followsWindow() ?? false)
                    isDrawing = true
                }
            } else if wasWhiteboard {
                isDrawing = false
            }
        case .nothing:
            stopDrawing()
        }
    }

    private func showWhiteboardWindow(frame: NSRect? = nil, activates: Bool = true) {
        whiteboardOwnerClosed = false
        whiteboardWindow.show(board: whiteboardModel, onDone: { [weak self] in self?.leaveWhiteboardShare() },
                              frame: frame, activates: activates)
        isDrawing = true
    }

    // MARK: One share, every reader (R70)

    /// Everything that depends on WHAT is shared, in one step, in dependency order: the whiteboard page first (so the
    /// Stage never has the mode without the page), then the Stage's configuration at once (the debounced apply of
    /// `requestShapeApply` still follows and finds nothing to change), then the whiteboard window. The Stage, the
    /// program, Home's two previews, the Zoom share plate and the layers all read the Stage's one picture, so one
    /// correct step here reaches all of them.
    func syncShareSurface() {
        if let stage {
            pushWhiteboardPage(to: stage)
            if stage.status.isRunning || phase.isCameraBusy { stage.update(makeStageConfiguration()) }
        }
        syncWhiteboardWindow(.chosen)
    }

    /// The whiteboard window is open exactly while the whiteboard is shared in a live meeting (or Record session).
    /// Called when the share changes and whenever the session's phase changes. `reason` decides focus: a window the
    /// start opens never takes it (the start hands focus over once, at its end).
    func syncWhiteboardWindow(_ reason: ShareSurfaceRules.OpenReason) {
        guard !roomIsOpen else { return }   // a room's whiteboard is its own (`startRoomWhiteboard`)
        let shareIsWhiteboard = shareTarget.kind == .whiteboard
        let live = phase.isSceneFullyLive && !phase.isStopping
        whiteboardOwnerClosed = ShareSurfaceRules.ownerClosedAfter(whiteboardOwnerClosed, shareIsWhiteboard: shareIsWhiteboard,
                                                                   sessionLive: live)
        let action = ShareSurfaceRules.windowAction(.init(shareIsWhiteboard: shareIsWhiteboard, sessionLive: live,
                                                          ownerClosed: whiteboardOwnerClosed, isOpen: whiteboardWindow.isVisible))
        switch action {
        case .open:
            // The screen canvas steps aside (its marks are kept) and the page opens.
            if drawing.isActive { drawingSuspended = true; drawing.suspend() }
            // Layouts have no whiteboard piece, so the default place on the main display is used (R70.5).
            let screen = DisplayResolver.mainDisplayScreen() ?? NSScreen.main ?? NSScreen.screens.first
            let frame = screen.map { ShareSurfaceRules.frame(layoutFrame: nil, visible: $0.visibleFrame) }
            showWhiteboardWindow(frame: frame, activates: ShareSurfaceRules.opensActive(reason))
            log("The whiteboard is open for everyone to see.")
        case .close:
            whiteboardWindow.hide()
            // Drawing is over unless the screen canvas (suspended or live) or the tools' own whiteboard still draws;
            // `shareKindChanged` puts the screen canvas back when the share moved to a screen.
            if !drawing.isActive, !drawingSuspended, !localWhiteboardWindow.isVisible { isDrawing = false }
        case .none:
            break
        }
    }

    /// Renders the page for the Stage, at most ~30 times a second.
    private func scheduleWhiteboardPush() {
        guard WhiteboardOpenRules.feedsStage(shareIsWhiteboard: shareTarget.kind == .whiteboard), !whiteboardPushPending else { return }
        whiteboardPushPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self else { return }
            self.whiteboardPushPending = false
            self.pushWhiteboardPage()
        }
    }

    private func pushWhiteboardPage() {
        guard let stage else { return }
        pushWhiteboardPage(to: stage)
    }

    func pushWhiteboardPage(to stage: StageCompositor) {
        guard shareTarget.kind == .whiteboard else { return }
        stage.setWhiteboardPage(roomIsOpen ? roomWhiteboardPage
                                           : whiteboardModel.renderPage(width: Int(stage.outputSize.width)))
    }

    /// Set by the rooms interface: with a room open, a marked clip is said there (the clip's length label) and not by a toast.
    var clipSaid: ((String) -> Void)?

    /// Marks the last `minutes` of the recording, ending now.
    ///
    /// A bookmark, not a cut. The recorder's own position in the file it is
    /// writing makes the range exact; nothing is encoded, buffered, or read
    /// back from a file being written to. The clip itself is cut later,
    /// losslessly, from the finished master.
    ///
    /// Ends AT the keypress rather than straddling it: "the last five minutes"
    /// should mean the last five minutes.
    func markClip(minutes: Int) {
        Task { _ = await clip(minutes: minutes) }
    }

    /// Whether a clip can be made now, and if not why (`ClipRules.availability`). The console's Clip control and the
    /// co-host page's Clip tile read it.
    var clipAvailability: ClipRules.Availability {
        if RoomsSurface.isOn && roomIsOpen { return roomClipAvailability }
        return ClipRules.availability(hasSession: sessionFolder != nil, recording: isRecording,
                               bufferArmed: recorder?.isClipBufferArmed ?? false)
    }

    /// `markClip`, saying how it went: the shortcuts ignore the answer, the console and the co-host page show its words
    /// (`ClipRules.sentence`). The toasts and log lines are the same as ever.
    @discardableResult
    func clip(minutes: Int) async -> ClipOutcome {
        if RoomsSurface.isOn, let outcome = await roomClip(minutes: minutes) { return outcome }
        guard let folder = sessionFolder else {
            log("Nothing to clip \u{2014} start a session first.")
            clipToast("No session running",
                                 detail: "Start the meeting first.", kind: .failure)
            return .noSession
        }
        // Recording wins when it is available: marking the master costs
        // nothing and cuts losslessly from the real file. The buffer is for
        // when there is no master to mark.
        guard isRecording else {
            return await clipFromBuffer(minutes: minutes, into: folder)
        }
        guard let position = recorder?.elapsedMilliseconds else {
            log("Couldn't clip \u{2014} the recording hasn't written a picture yet. Try again in a moment.")
            return .notReady
        }

        let end = position
        // Clamps at the start of the file: asking for the last five minutes
        // two minutes in gives you two minutes, which is what you meant.
        let start = max(0, end - minutes * 60_000)
        let clip = SessionClip(startMs: start, endMs: end, markedAt: Date())
        guard SessionClipStore.appendPending(clip, in: folder) else {
            log("Couldn't clip \u{2014} the mark could not be written to \(folder.lastPathComponent).")
            return .failed("The mark could not be saved.")
        }
        SessionLibrary.shared.clipMarked(id: clip.id, markedAt: clip.markedAt, startMs: start, endMs: end)

        let clipped = clip.durationLabel
        log("Clipped the last \(clipped) (\(Self.offsetLabel(start)) to \(Self.offsetLabel(end))).")
        // Confirmed out loud: the teacher is mid-class looking at the shared
        // screen, not at Greenroom, and a mark that gave no sign of landing
        // would be pressed again and again.
        if roomIsOpen, let clipSaid {
            clipSaid(clipped)
        } else {
            clipToast("Clipped the last \(clipped)",
                                 detail: "Marked in \(folder.lastPathComponent) \u{2014} in Recordings after the meeting.")
        }
        return .marked(clipped)
    }

    /// An open room says how a clip went itself (`clipSaid`, the clip press's words): a toast too says it twice.
    private func clipToast(_ title: String, detail: String? = nil, kind: ToastController.Kind = .success,
                           dismissAfter: TimeInterval? = ToastController.automatic) {
        guard !roomIsOpen else { return }
        ToastController.show(title, detail: detail, kind: kind, dismissAfter: dismissAfter)
    }

    /// Writes the rolling buffer out and trims it to the minutes asked for.
    ///
    /// Unlike marking, this produces a finished clip there and then - there is
    /// no master to cut from later, so the file has to exist now.
    private func clipFromBuffer(minutes: Int, into folder: URL) async -> ClipOutcome {
        guard clipBufferEnabled else {
            log("Nothing to clip \u{2014} the clip buffer is off and nothing is recording.")
            clipToast("Nothing to clip",
                                 detail: "Press Record to capture from here.", kind: .failure)
            return .bufferOff
        }
        guard let recorder, recorder.isClipBufferArmed else {
            log("Nothing to clip \u{2014} the clip buffer is not running. Press Record (\(ShortcutStore.phrase(.toggleRecording))) to capture from here.")
            clipToast("Clip buffer not running",
                                 detail: "Press Record to capture from here instead.", kind: .failure)
            return .bufferOff
        }

        clipToast("Saving the last \(minutes) min\u{2026}",
                             detail: "Writing the clip buffer out.",
                             kind: .working, dismissAfter: nil)
        let replay: URL
        do {
            replay = try await recorder.saveClipBuffer(lastSeconds: minutes * 60)
        } catch {
            log("Couldn't clip \u{2014} \(error.localizedDescription)")
            clipToast("Clip failed", detail: error.localizedDescription, kind: .failure)
            return .failed(error.localizedDescription)
        }

        do {
            let export = try await SessionClipExporter.exportTail(
                minutes: minutes, of: replay, markedAt: Date(), into: folder)
            log("Clipped the last \(export.requested.durationLabel) from the buffer \u{2014} \(export.url.lastPathComponent).")
            clipToast("Clipped the last \(export.requested.durationLabel)",
                                 detail: "Saved to \(folder.lastPathComponent)")
            return .cutFromBuffer(export.requested.durationLabel)
        } catch {
            // If the buffer file cannot be trimmed, keeping
            // the whole buffer under its own name beats losing the moment, and
            // saying so beats a clip that quietly is not the length it claims.
            let kept = SessionClipExporter.clipsFolder(for: replay)
                .appendingPathComponent(replay.lastPathComponent)
            try? FileManager.default.createDirectory(at: kept.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            if (try? FileManager.default.moveItem(at: replay, to: kept)) != nil {
                log("Clipped, but couldn't trim it to \(minutes) min (\(error.localizedDescription)) \u{2014} kept the whole buffer as \(kept.lastPathComponent).")
                clipToast("Clipped the whole buffer",
                                     detail: "Couldn't trim to \(minutes) min, so all of it was kept.",
                                     kind: .failure)
                return .keptWholeBuffer(minutes: minutes)
            } else {
                log("Couldn't clip \u{2014} \(error.localizedDescription)")
                clipToast("Clip failed", detail: error.localizedDescription, kind: .failure)
                return .failed(error.localizedDescription)
            }
        }
    }

    /// Removes this session's folder when the class left nothing behind.
    ///
    /// The folder is created at session start now, so that the recorder has somewhere to
    /// write. A session where nobody recorded and nobody clipped would otherwise
    /// leave a dated empty folder every single morning.
    func discardEmptySessionFolder() {
        guard let folder = sessionFolder else { return }
        // Also counts a folder holding only leftovers as empty (a lone events
        // sidecar, an empty notes.jsonl); see SessionFolderRules for the rule.
        guard SessionFolderRules.isEffectivelyEmpty(folder) else { return }
        // The session left nothing: its row (made at its start) goes too.
        SessionLibrary.shared.folderRemoved(path: folder.path, link: SessionMetadata.load(in: folder).library)
        try? FileManager.default.removeItem(at: folder)
        log("Removed empty session folder: \(folder.lastPathComponent)")
    }

    /// Marries this session's pending marks to the file the recorder just finished.
    /// Returns how many were adopted, for the log and the notification.
    @discardableResult
    func adoptPendingClips(recordedAt path: String) -> Int {
        let recording = URL(fileURLWithPath: path)
        // The recording's own folder, not sessionFolder: if the recording
        // went somewhere else, the marks should follow the file
        // rather than be filed next to a recording that is not there.
        let folder = recording.deletingLastPathComponent()
        let pending = SessionClipStore.loadPending(in: folder)
        guard !pending.isEmpty else { return 0 }
        SessionClipStore.adoptPending(in: folder, as: recording)
        return pending.count
    }

    /// mm:ss, or h:mm:ss once a class runs past the hour.
    private static func offsetLabel(_ milliseconds: Int) -> String {
        let total = milliseconds / 1000
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    /// `withCountdown: false` is for the meeting's own auto-record, which nobody pressed.
    func toggleRecording(withCountdown: Bool = true, from trigger: EndTrigger = .shortcut) {
        switch SessionRunRules.recordPress(countdownRunning: recordingCountdown != nil, saving: isSavingRecording,
                                           stopping: isStopping, anythingOnScreen: phase.hasSessionOrTakeOnScreen,
                                           recordMode: phase.isRecordMode, rolling: isRecording) {
        case .cancelCountdown:
            // The shortcut that starts a recording also cancels its countdown.
            cancelRecordingCountdown()
            return
        case .refuseStillSaving:
            // A press while the last file is still closing must never start a
            // second recording (it once did, and wrote one outside any session).
            log("Recording is still saving \u{2014} wait a moment.")
            return
        case .startRecordSession:
            // Nothing live and nothing starting: the shortcut records, through the
            // same one flow as Home's Start Recording.
            if sendStartToRooms() { return }
            startRecordingFlow()
            return
        case .confirmStopTake:
            // A Record-mode take: stopping it also puts the picture away. A Stage take (S14.4) only stops the take.
            requestEnd(.stopRecording, from: trigger)
            return
        case .nothing:
            // A Stage session between takes: the press records (Record mode's bar has its own Start).
            if stageSessionUp { startStageTake() }
            return
        case .confirmStopMeetingTake:
            // R99: every way of stopping (toolbar, bar, puck, menus, shortcut) asks first; the second press stops.
            requestEnd(.stopRecording, from: trigger)
            return
        case .beginMeetingTake:
            // One already on its way may still be waiting for its first mask, with no countdown to cancel yet.
            if roomTakeComing || roomRefusesTakeForSpace() { return }
        }
        Task {
            do {
                // A person pressing Record gets the countdown; the
                // meeting's auto-record calls beginTake directly.
                defer { disarmShapeMask() }
                await armShapeMask()
                if withCountdown { guard await runRecordingCountdown() else { return } }
                guard !isRecording, !isSavingRecording, !isStopping else { return }
                try sessionRun.beginTake()
            } catch {
                apply(.takeSaved)
                if roomIsOpen { roomTakeFailure = error.localizedDescription }
                log("Recording failed: \(error.localizedDescription) \u{2014} press Start first if the session isn't running.")
            }
        }
    }

    // MARK: The meeting's audio in a recording (docs/specs/meeting-audio.md)

    /// Starts Zoom's raw mixed audio and feeds it to the recorder. Main thread. If Zoom
    /// refuses at any step the recording carries on with the microphone only, and the
    /// person is told once, in one sentence, in the log and as a notification.
    func startMeetingAudio(for recorder: SessionRecorder) {
        // Studio recording R16.1: as a participant, the audio waits for the host's yes.
        meetingAudioWaiting = true
        refreshRecordPermission()
        if recordPermission.feedsMayRun { launchMeetingAudio(for: recorder) }
    }

    /// Permission is there (host, co-host or allowed): start Zoom's raw audio and feed the recorder.
    func launchMeetingAudio(for recorder: SessionRecorder) {
        meetingAudioWaiting = false
        let feed = zoomChatClient.audioFeed
        // Everything the feed hears goes into the sound router, which knows where it belongs (SoundRoutes).
        let router = soundRouter
        // A room also listens for who is talking (`RoomTalking`), whether or not it keeps the voices.
        let listener = RoomsSurface.isOn && roomIsOpen ? program : nil
        let keepsVoices = recorder.recordsVoices
        feed.onSamples = { samples, time in
            listener?.noteMixedSound(samples)
            if RoomsSurface.isOn { PresenterSoundCore.shared.heard(.call, samples, at: time) }
            router?.deliver(.meeting, SoundBlock(samples: samples, time: time))
        }
        feed.onVoiceSamples = keepsVoices || listener != nil ? { id, samples, time in
            listener?.noteVoiceSound(id, samples)
            if keepsVoices { router?.deliver(.voice, SoundBlock(samples: samples, time: time, speaker: id)) }
        } : nil
        // Shared sound (meeting-audio R10): handed on only here, where permission has allowed the feeds.
        feed.onShareSamples = { id, samples, time in router?.deliver(.othersShare, SoundBlock(samples: samples, time: time, speaker: id)) }
        feed.onUnusable = { [weak self] refusal in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reportMeetingAudioRefusal(refusal) } }
        }
        if let refusal = feed.start(isHost: zoomChatClient.endsForAll) {
            reportMeetingAudioRefusal(refusal)
        } else {
            soundFeedFlowing = true
            roomGuestSoundRefused = false
            refreshSoundRoutes()
        }
    }

    /// Lets Zoom's audio go: unsubscribes and stops the raw recording. Safe when nothing runs.
    func stopMeetingAudio() {
        // A room's buffer goes on hearing the call after a take.
        if roomKeepsLastFive { meetingAudioWaiting = false; return }
        haltMeetingAudio()
        meetingAudioWaiting = false
        // The need for Zoom's raw data may be over; the rules hear about it once the take has wound down.
        DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.refreshRecordPermission() } }
    }

    /// The feed off, whatever the reason; the take carries on.
    func haltMeetingAudio() {
        zoomChatClient.audioFeed.onVoiceSamples = nil
        zoomChatClient.audioFeed.onShareSamples = nil
        zoomChatClient.audioFeed.stop()
        soundFeedFlowing = false
        refreshSoundRoutes()
    }

    /// Hands a new chat message to the recording, which stamps its position in the take.
    private func forwardChat(_ messages: [ChatMessage]) {
        noteOverlayFiles(messages)   // every message: a file's state changes long after it arrived
        let fresh = ChatIntakeRules.newRange(total: messages.count, forwarded: chatForwarded)
        chatForwarded = messages.count
        for message in messages[fresh] {
            // A direct guest's line, passed on to the call as yours: kept and shown already, as theirs.
            guard !oneLinkEchoes(message.content, mine: message.isOutgoing) else { continue }
            // A room's "runs on Greenroom" line is kept nowhere: no overlay, chat log or library.
            guard !(roomIsOpen && message.isOutgoing && RoomRunsOn.isLine(message.content)) else { continue }
            if !message.isFile { noteOverlayChat(message) }
            SessionLibrary.shared.publicChat(id: message.id, from: message.isOutgoing ? "You" : message.senderName, text: message.content, at: message.timestamp, isPrivate: message.isPrivateForRecording)
            guard let recorder, recorder.isRecording, recorder.recordsChat,
                  RoomPrivateLines.mayKeep(isPrivate: message.isPrivateForRecording, inRoom: roomIsOpen) else { continue }
            recorder.appendChat(ChatLogEntry(
                id: message.id,
                sender: message.isOutgoing ? "You" : message.senderName,
                fromMe: message.isOutgoing,
                isPrivate: message.isPrivateForRecording,
                recipient: message.isOutgoing ? message.privateTo : nil,
                text: message.content,
                files: message.attachment.map { [$0.name] } ?? [],
                time: message.timestamp,
                positionMs: 0))
        }
    }

    private func reportMeetingAudioRefusal(_ refusal: MeetingAudioRefusal) {
        // After a refusal the feed is off, so the second report of one recording is a repeat.
        guard !meetingAudioRefusalShown else { return }
        meetingAudioRefusalShown = true
        zoomChatClient.audioFeed.onVoiceSamples = nil
        zoomChatClient.audioFeed.onShareSamples = nil
        zoomChatClient.audioFeed.stop()
        // Separate voices only run with the feed (R2.1): without it, none of them.
        recorder?.dropVoices()
        soundFeedFlowing = false
        soundVoicesDropped = true
        refreshSoundRoutes()
        log(refusal.sentence)
        if roomIsOpen { roomGuestSoundRefused = true; return }   // the room says it, in its own words
        Notifier.post(title: "Recording without the meeting\u{2019}s audio", body: refusal.sentence)
    }

    // MARK: Record mode - get ready, then record, as often as you like

    /// A Record-mode session: the picture is up (compositor, cameras, screen
    /// share) for a take that is about to roll or is rolling. No meeting, so neither
    /// `stageLive` nor anything keyed to the meeting is set. `isRecording` says
    /// whether a take is running.
    @Published private(set) var recordOnlyActive = false
    /// A Record start is in flight, so Stop knows which teardown the half-started
    /// picture needs.
    @Published private(set) var startingRecordOnly = false
    /// A take is starting or finishing, so the bar's Stop waits.
    @Published private(set) var takeBusy = false
    /// A Record start wants the live picture, whether or not Settings does.
    /// Held apart from `shapePreviewOn` so closing Settings -> Layouts does not
    /// blank the Record view, and the other way round.
    private var studioPreviewOn: Bool {
        get { preview.studioWants }
        set { preview.studioWants = newValue }
    }

    /// Which page the main window is on.
    ///
    /// Greenroom keeps a low profile: Sessions, a session's detail and its
    /// report are pages of the one window, not windows of their own. The page
    /// is only a view - leaving Home never touches Start, Record or the class.
    /// Detail and report carry the session's id (its folder path).
    enum MainPage: Equatable {
        case home
        case sessions
        case detail(String)
        case report(String)
        /// The video editor, in place of the session's page.
        case editor(String)
        /// The Stage console (stage-mode S10): a Stage session's surface, a page that fills the screen like Sessions.
        case stageConsole

        var isHome: Bool { self == .home }
    }

    @Published var mainPage: MainPage = .home

    /// One step back: report to its session, session to the grid, grid to Home.
    func goBack() {
        switch mainPage {
        case .report(let id), .editor(let id): mainPage = .detail(id)
        case .detail: mainPage = .sessions
        case .sessions, .stageConsole: mainPage = .home
        case .home: break
        }
    }

    /// The full report for the session being looked at.
    func openReport() {
        if case .detail(let id) = mainPage { mainPage = .report(id) }
    }

    /// A room with nobody else is open (CoordinatorController+Room.swift). Every difference it makes is behind this.
    @Published var roomIsOpen = false { didSet { RoomQuiet.roomIsOpen = roomIsOpen; roomMicMuted = false; resetRoomOff()
        roomPhoneMics = []; roomPhoneCameras = []; roomCameraBeforePhone = nil; roomPhoneSay = nil; roomStoppedForSpace = false; roomSpaceMinutes = nil
        roomStoppedWords = nil; roomStoppedFile = nil; roomGuestSoundRefused = false; roomWakeWords = nil
        roomMicLost = nil; roomNothingRecorded = false; roomSleptAt = nil; roomMicLostPutAway = false; roomFolderPutAway = false
        roomFolderWords = nil; roomStoppedOffersDocuments = false; roomNextInDocuments = false } }
    /// Phones whose microphone the host turned on in the open room: they start off.
    @Published var roomPhoneMics: Set<String> = []
    /// The phones that were cameras at the last look (`followRoomPhones`).
    var roomPhoneCameras: Set<String> = []
    /// The camera the open room filmed before a phone took its place, and the line for a phone that has left.
    var roomCameraBeforePhone: String?
    var roomPhoneSay: String?
    /// A recording stopped because this Mac is full: said until it is dismissed.
    @Published var roomStoppedForSpace = false
    /// Minutes before the rolling recording fills the disk, once that is near; nil otherwise or when dismissed.
    @Published var roomSpaceMinutes: Int?
    var roomQuestionsKept = RoomQuestionsKept()
    var roomSpaceWatch: Task<Void, Never>?
    var roomSpaceDismissed = false
    /// A recording stopped by itself: what the room says about it, until dismissed.
    @Published var roomStoppedWords: String?
    /// The file of the recording that is stopping by itself, looked at once it is closed.
    var roomStoppedFile: URL?
    /// The chosen folder can't take recordings, and this one is in Documents.
    @Published var roomFolderWords: String?
    /// Its line was put away; it is still so.
    var roomFolderPutAway = false
    /// The stopped recording's folder failed: its line offers to record again in Documents, once.
    var roomStoppedOffersDocuments = false
    var roomNextInDocuments = false
    var roomHereLooked = Date.distantPast
    /// The call would not give its sound: the guests are not in this recording.
    @Published var roomGuestSoundRefused = false
    /// The shared sound can't be put to the call just now (`sharedSoundWentOut`), and the next try.
    @Published var roomSharedSoundOut = false
    /// Its tries are used up: the line offers "Try again".
    @Published var roomSharedSoundStopped = false
    var roomSoundTries = RoomSoundTries()
    var roomSoundReport = SharedSoundReport()
    var roomSoundRetry = RoomRetry()
    var roomSoundRetryTask: Task<Void, Never>?
    /// No microphone could be read for the guests who came by link.
    @Published var roomGuestsCannotHear = false
    /// What did not come back after the Mac slept during a recording.
    @Published var roomWakeWords: String?
    var roomWakeObserver: NSObjectProtocol?
    var roomSleepObserver: NSObjectProtocol?
    var roomSleptAt: Date?
    /// The main microphone that went away during this recording, until its line is put away.
    @Published var roomMicLost: String?
    var roomMicLostPutAway = false
    /// The take that is closing kept nothing.
    var roomNothingRecorded = false
    /// Folders the room is done with whose recording is still being written.
    var roomClosingFolders: Set<URL> = []
    /// Muted in a room: the call, the recording and your voice file (RoomMute).
    @Published var roomMicMuted = false { didSet { recorder?.ownerMuted = roomMicMuted } }
    /// Off here and not yet confirmed off in the call (`followRoomCallMute`).
    @Published var roomMicOff = RoomOffState.settled
    @Published var roomCameraOff = RoomOffState.settled
    /// Unmuted, and the call has not taken your own microphone back.
    @Published var roomMicReturn = RoomOffState.settled
    /// Your video was stopped when the call dropped and your camera alone would not keep it off: the next call keeps
    /// it off until you start it (`CallFacts.holdsVideoOff`).
    var roomVideoHeldOff = false
    var roomMic = RoomMicKeeper()
    var roomCameraWatch = RoomOffWatch()
    /// What the call said about your mute when last looked at.
    /// Why the room's picture did not come up, for the room to say.
    @Published var roomStartFailure: String?
    /// The newest take saved, for the room's saved bar (rooms interface only).
    @Published var roomTakeFile: URL?
    /// The folder of the take that has just started in a room: the room keeps it from the start.
    @Published var roomTakeFolder: URL?
    /// Why a Record in the open room did not start.
    @Published var roomTakeFailure: String?
    /// The open room is a Zoom call (remote people), not a picture of its own.
    @Published var roomIsCall = false
    /// What the open room has been asked for (CoordinatorController+RoomPeople.swift).
    @Published var roomDevicesAsked = false { didSet { if oldValue != roomDevicesAsked { syncWifiCamera() } } }
    @Published var roomLaptopAsked = false
    @Published var roomCrewAsked = false
    /// The open room on the web app (CoordinatorController+RoomWeb.swift); made at the first room.
    var webBeside: RoomWebBeside?
    /// The open room's Questions switch.
    @Published var roomQuestionsOn = false
    /// The audience code has been up in this session.
    @Published var roomAudienceHadCode = false
    /// The room's questions, crew and laptop are being saved and closed.
    @Published var roomServicesClosing = false
    /// Each room's own meeting (CoordinatorController+RoomLink.swift); set by the live store.
    var roomLinks: RoomLinkKeeper?
    /// The open room's link was replaced, to be said once.
    @Published var roomLinkReplaced = false
    /// The open room's meeting has no waiting room, not yet said.
    @Published var roomLinkOpen = false
    /// Something about a room's link to say, wherever the person is.
    @Published var roomLinkSay: String?

    /// Which start the failure card's Try again repeats.
    private(set) lazy var recordSession = RecordSession(host: self)
    private(set) var lastStartWasRecordFlow = false

    /// Start Recording, from Home, the shortcut or the menu bar: one flow, no
    /// screen of its own. The steps and their order are `RecordStartFlow`'s.
    ///
    ///  1. The picture comes up (the island says "Opening your picture").
    ///  2. The countdown, on the island (Off, 3, 5 or 10 from Settings). Esc or
    ///     Cancel there puts everything away and Home is as it was.
    ///  3. The tape rolls and the main window steps aside (MainWindowVisibility
    ///     hides it once `isRecording`). The floating recording bar is the controller.
    ///
    /// If a step fails the picture is put away, the island keeps the failure
    /// with Try again and Close, and the main window comes back or stays.
    ///
    /// The picture is the same as a meeting's - same look, share, camera and
    /// microphone - because the Webcam page is the one description of it. No
    /// meeting, no chat window, no tiling. No folder is made until the tape is
    /// about to roll.
    func startRecordingFlow() { recordSession.getReady() }

    /// Record mode's confirmed stop: the file is finished and saved, the picture is put away and Home comes back.
    /// Only `requestEnd` calls it, after the question.
    private func stopTake() {
        guard recordOnlyActive, isRecording, !takeBusy else { return }
        stopRecordingSession()
    }

    // MARK: A Stage session (docs/specs/stage-mode.md S14)

    /// A Stage session is up: the picture is built and the console is its surface, whether or not a take rolls.
    var stageSessionUp: Bool { sessionMode == .stage && recordOnlyActive }

    /// The console's Record (and the record shortcut or menu while the session is up): the countdown, then a take. The
    /// session and its picture stay up whatever happens.
    func startStageTake() {
        guard stageSessionUp, !roomIsHushed, !roomRefusesTakeForSpace() else { return }
        recordSession.startTake()
    }

    /// The session is over: the console page has nothing to show, so the window goes back to Home (and its old size).
    func closeStageConsole() { if mainPage == .stageConsole { mainPage = .home } }

    // MARK: Every Stop and End (EndAskRules)

    /// THE entry point for ending a recording, a session or the app (owner, 2026-12-15): every surface calls this with
    /// what it wants (`intent`) and who is asking (`trigger`). `EndAskRules.resolve` says what the moment calls for: the
    /// countdown question (Keep / confirm, draining fill, Esc withdraws), an end with nothing to lose, or nothing. The
    /// first press arms the question, in place or as a floating glass card (`EndAskRules.placement`); the second press,
    /// from anywhere (the same button, the card, a co-host's confirm), ends. The only endings that skip it are the
    /// `EndTrigger` cases marked exempt.
    func requestEnd(_ intent: EndIntent, from trigger: EndTrigger) {
        assert(trigger.asks, "\(trigger) is exempt from the question and must not call requestEnd")
        if EndAskRules.roomClosesInstead(intent, from: trigger, roomOpen: roomIsOpen) {
            return askToCloseRoomFromOutside()
        }
        switch EndAskRules.resolve(intent, endAskFacts) {
        case .ignore:
            return
        case .endNow:
            performEnd(intent: intent, ask: nil)
        case .ask(let ask, let words):
            let roomAsks = EndAskRules.roomAsks(intent, roomOpen: roomIsOpen)
            if intent == .closeWindow, exitAsker.isArmed(.closeWindow) { closeAnswered = true }
            exitAskAlternative = EndAskRules.alternative(intent, endAskFacts)
            exitAskFloating = !roomAsks
                && EndAskRules.placement(ask: ask, trigger: trigger, surfaceVisible: endSurfaceVisible) == .floating
            // The room's own button confirms with what is kept here, so that is never a trigger that is no answer.
            pendingEnd = (intent, roomAsks ? .stageConsole : trigger)
            if exitAsker.isNoAnswer(ask, roomAsks: roomAsks, from: trigger) { return bringRoomStopForward() }
            if exitAsker.press(ask, words: words, roomAsks: roomAsks, from: trigger) { performEnd(intent: intent, ask: ask) }
        }
    }

    /// The floating card's confirm: the same press again, from the same trigger.
    func confirmExitAsk() {
        guard let pending = pendingEnd else { return }
        requestEnd(pending.intent, from: pending.trigger)
    }

    private var endAskFacts: EndAskRules.Facts {
        var f = EndAskRules.Facts()
        f.recordMode = phase.isRecordMode
        f.session = sessionMode
        f.recordOnlyActive = recordOnlyActive
        f.inMeeting = phase.isInMeeting
        f.rolling = isRecording
        f.saving = isSavingRecording
        f.takeBusy = takeBusy
        f.meetingKind = liveExitState.kind == .participant ? .participant : .host
        f.liveSession = hasLiveSession
        f.uploading = isUploadingToYouTube
        f.canShrink = liveExitState.canShrink
        f.roomOpen = roomIsOpen
        return f
    }

    /// Whether the session's own surface is up to draw the question: the console page (Stage), the Record bar, or a
    /// meeting's control bar or window.
    private var mainWindowFacts: EndAskRules.WindowFacts? {
        guard let w = MainWindow.current else { return nil }
        return .init(isVisible: w.isVisible, isMiniaturized: w.isMiniaturized, appHidden: NSApp.isHidden)
    }

    private var endSurfaceVisible: Bool {
        if phase.isRecordMode {
            return sessionMode == .stage ? EndAskRules.consoleVisible(onConsolePage: mainPage == .stageConsole, window: mainWindowFacts)
                                         : isRecording
        }
        // A room that is a call draws its own questions.
        if roomIsOpen { return EndAskRules.consoleVisible(onConsolePage: mainPage == .home, window: mainWindowFacts) }
        return MeetingControlBarController.currentFrame != nil || meetingWindowOpen
    }

    /// The one place an answered question (or a question-free end) acts.
    private func performEnd(intent: EndIntent, ask: ExitAsk?) {
        switch ask {
        case .end: stop()
        case .stopTake: if sessionMode == .stage { stopRecordingSession() } else { stopTake() }
        case .stopStageTake: recordSession.endTake()
        case .stopRecording: Task { await sessionRun.stopTake(.meetingButton) }
        case .closeWindow:
            MeetingSurfaceOwner.send(liveExitState.kind == .participant ? .closeLeave : .closeEnd)
            stop()
        case .quit:
            quitConfirmed = true
            NSApp.terminate(nil)
        case nil:
            // Nothing to lose: a Record view with no take (and its picture) is put away.
            if intent == .endSession { stopRecordingSession() }
        }
    }

    /// Set once the Quit question was answered, so the terminate it triggers does not ask again.
    private var quitConfirmed = false
    /// The close card's third answer ("Shrink to bar"), when the window can shrink.
    @Published private(set) var exitAskAlternative: String?
    /// The question is drawn as a floating card (`ExitAskPanel`) rather than on a surface.
    private var exitAskFloating = false
    /// What the armed question is for, so the card's confirm can press again.
    private var pendingEnd: (intent: EndIntent, trigger: EndTrigger)?

    // MARK: After a session

    /// The card over the main window once a session or a take has ended and
    /// its recording is saved: Watch, Edit, Upload to YouTube, Finder, Done.
    /// It replaces the island's upload question and Home's "Last session"
    /// line (owner, 2026-11-16).
    struct FinishedSession: Equatable, Identifiable {
        let id = UUID()
        /// The session's folder, which is also its page's id.
        let folder: URL
        let file: URL
        let title: String
    }
    @Published var finishedSession: FinishedSession?
    /// The newest recording saved while a session was live, shown on the
    /// card once it ends.
    var lastFinishedRecording: URL?

    func presentFinishedSession() {
        guard let file = lastFinishedRecording else { return }
        lastFinishedRecording = nil
        let folder = file.deletingLastPathComponent()
        let title = SessionMetadata.load(in: folder).title
            ?? { let n = className.trimmingCharacters(in: .whitespaces); return n.isEmpty ? file.deletingPathExtension().lastPathComponent : n }()
        finishedSession = FinishedSession(folder: folder, file: file, title: title)
    }

    // MARK: Asking before End and Stop

    /// What End or Stop is waiting to be pressed again for. Asked in place:
    /// the button that was pressed turns into Confirm, and the island only
    /// says what it means (owner, 2026-11-16: the island shows status, it
    /// has no buttons). The question sits in a callout right above the
    /// button, not in the island: "I should be asked in the same place I'm
    /// supposed to press" (owner, same day).
    @Published private(set) var exitAsk: ExitAsk?
    /// What the armed button's callout says, right above it.
    @Published private(set) var exitAskTitle = ""
    @Published private(set) var exitAskDetail = ""
    /// The armed buttons' words: cancel and confirm.
    @Published private(set) var exitAskKeep = ""
    @Published private(set) var exitAskConfirm = ""
    /// When the armed End started waiting (drives the button's countdown fill),
    /// and the same wait's length. Nil when nothing is armed.
    @Published private(set) var exitAskStartedAt: Date?
    private(set) var exitAskTimeout: TimeInterval = IslandRules.confirmTimeout
    /// The question's life: armed by a press, answered by the second, withdrawn by Esc, a click elsewhere or the timeout
    /// (`ExitAsker`). The published fields above are what it last said; `exitAskChanged` keeps them.
    private(set) lazy var exitAsker = ExitAsker(host: self)

    /// Takes the question away: answered, timed out, Esc, or ended some other way.
    func disarmExit() { exitAsker.disarm() }

    /// The take ended or paused by itself: its question goes with it, so no answer can stop a later take.
    private func dropRoomStopQuestion() {
        exitAsker.takeChanged(roomOpen: roomIsOpen)
    }

    /// A room's Stop question waits for its answer.
    var stopQuestionWaits: Bool { EndAskRules.roomStopWaits(exitAsker.state?.ask, roomOpen: roomIsOpen) }

    /// Finishes the tape, adopts the clip marks and closes the take's
    /// session. Returns the saved file's path.
    func finishTake(endsSession: Bool = true) async -> String? {
        let saved = await sessionRun.stopTake(.recordTake)
        // A Stage take that ends while the session goes on keeps the session's folder, clock and row.
        if !endsSession, sessionMode == .stage {
            if roomIsOpen { closeRoomQuestions() }
            return saved
        }
        if holdRoomFolderUntilClosed() { return saved }
        if let folder = sessionFolder, FileManager.default.fileExists(atPath: folder.path), !SessionFolderRules.isEffectivelyEmpty(folder) { SessionLibrary.shared.sessionEnded(folder: folder, closesRow: roomIsOpen) }
        discardEmptySessionFolder()
        announceFinished(sessionFolder)
        sessionFolder = nil
        sessionStartedAt = nil
        return saved
    }

    /// Ends a Record-mode session: any take finished and saved first, then the
    /// picture torn down exactly as End Session leaves it, so the camera light
    /// goes off.
    ///
    /// A Get Ready still in flight is cancelled and then WAITED for, unlike a
    /// meeting's. Its steps are not cancellation-aware, so without the wait a
    /// take could start after this had already decided there was none to stop.
    func stopRecordingSession() { recordSession.stopSession() }

    /// The picture half of End Session, and only that: the meeting's video
    /// let go, the clip buffer dropped, the cameras and the screen capture
    /// stopped. Also the Record-mode teardown.
    func tearDownStage() async {
        cameraDirector.stop()
        zoomChatClient.useStageVideo(nil)
        recorder?.disarmClipBuffer()
        sessionRun.detach()
        soundRouter = nil
        micState = .off
        lastCameraLive = nil
        applySetupEvent(.meetingEnded)
        stopStage()
    }

    func tearDownRecordingScene() async {
        studioPreviewOn = false
        sessionTemplate = nil
        await tearDownStage()
        publishPreviewFrame(nil)
        resumePreviewIfWanted()
    }

    /// The chosen main-pane app's user-facing name, for buttons and logs.
    // MARK: Live shape preview (Home, Settings -> Layouts)
    // The picture, its viewers and the idle compositor are owned by
    // `ShapePreviewController` (spec: docs/specs/shape-preview.md). The
    // coordinator reports events and keeps the names the views read.

    let preview = ShapePreviewController()
    /// The frames, on an object of their own (see `ShapePreviewController.feed`).
    var shapePreview: ShapePreviewFeed { preview.feed }
    /// The live picture's size, or nil while the schematic is showing.
    @Published private(set) var shapePreviewAspect: CGSize?
    /// Where the shared content sits on the canvas (canvas px), or nil. Published
    /// only when it CHANGES (never per frame) so Home's card re-crops, and the
    /// window re-sizes, the moment it arrives: `shapePreview` is not observed by Home.
    @Published private(set) var shapePreviewContent: CGRect?
    /// The last real picture shape Home sized its card from. Plain, not
    /// published: it only seeds a recreated window at the right width.
    var lastPictureAspect: CGFloat?
    typealias PreviewViewer = ShapePreviewViewer
    private var shapePreviewOn: Bool { preview.hasViewers }
    private var previewAttached: Bool { preview.isAttached }

    /// Whether this viewer's claim on the preview is held, for Home's check.
    func isShowingPreview(for viewer: PreviewViewer) -> Bool { preview.isShowing(for: viewer) }

    func startShapePreview(for viewer: PreviewViewer) { preview.start(for: viewer) }
    func stopShapePreview(for viewer: PreviewViewer) { preview.stop(for: viewer) }
    private func attachPreview() { preview.attach() }
    func resumePreviewIfWanted() { preview.sessionEnded() }
    func revivePreviewIfStalled(evenIfRunning: Bool = false) { preview.reviveIfStalled(evenIfRunning: evenIfRunning) }
    /// Shape-preview R10: restarts the preview when the chosen camera sends nothing. True when it did.
    @discardableResult func repairPreviewCameraIfStalled() -> Bool { preview.repairStalledCamera() }
    private func publishPreviewFrame(_ frame: NSImage?, mask: NSImage? = nil) { preview.publish(frame, mask: mask) }


    /// Looks through one camera so Settings can show the angle it reads you
    /// at while it is being aimed.
    ///
    /// CameraProbe opens the camera the same way the stage does (a plain
    /// capture session). Idle only: during a class the director reads the
    /// stage's own frames and this would be a second opener of the camera.
    func aimCamera(uid: String) {
        guard !sceneInUse else { return }
        // The preview's director already holds every chosen camera open: read
        // from it rather than open a second time.
        if cameraDirector.isRunning, sessionCameraUIDs(cameraDirectorSettings).contains(uid) {
            cameraProbe.startExternal(uid: uid)
        } else {
            cameraProbe.start(uid: uid)
        }
    }

    func stopAiming() { cameraProbe.stop() }

    /// Applies the current shape, placement, share and cameras to the picture,
    /// latest wins. Every camera control (Layouts, Home, the bubble) calls this.
    /// `rebuild` is kept for the callers that changed what is shared; the
    /// compositor swaps the share without blanking the picture either way.
    func requestShapeApply(rebuild: Bool = false) {
        // Choosing a screen-based tile is asking for the screen: if macOS has
        // not allowed it, say where, once.
        if ShapePreviewState.opensScreenPermission(rebuild: rebuild, capturesScreen: shareTarget.kind.capturesScreen,
                                                   granted: StageCompositor.screenRecordingGranted) {
            StageScreenSource.openPermissionPaneOnce()
        }
        preview.requestApply()
    }

    /// Hands the compositor the settings as they are now.
    func applyShapeForPreview() { preview.applyNow() }

    /// The app a Cues card opens in: the first App piece of the layout this class
    /// runs (or of the one chosen in Settings, before a class). nil when there is
    /// none, which means the system's default browser.
    var cueCardAppBundleID: String? {
        workspaceInUse?.firstAppBundleID
    }

    /// The Layout chip's "Open This Layout's Apps": opens the apps of the layout this class runs, or
    /// of the layout chosen in Settings when there is no class, each in its frame.
    /// Chrome-family browsers go through AppleScript; everything else launches
    /// and AX-tiles, which can take a few seconds for a cold-started app.
    func openMainAppWindow() {
        guard let template = workspaceInUse else {
            log("No workspace is chosen, so there are no apps to open. Pick one in Settings (\u{2318},) \u{2192} Workspaces.")
            return
        }
        // The owner's own open: these apps come to the front, as from the Dock.
        layoutEngine.openApps(template, all: true, activates: true)
    }

    /// The meeting window's Chat button when no panel carries the chat: the
    /// window opens at the layout's Chat piece in an arranged class, and where it
    /// lands otherwise.
    func revealChatWindow() {
        ChatWindowController.show(chat: zoomChatBridge,
                                  frame: sessionArranges
                                      ? sessionTemplate.flatMap { layoutEngine.chatFrame($0) }
                                      : nil)
    }

    /// Where a closed Greenroom Browser reopens (Cues opening a card): its piece
    /// in an arranged class; nil, so it is left to open centred, when nothing is
    /// arranged.
    var builtInBrowserLayoutFrame: NSRect? {
        guard sessionArranges, let template = sessionTemplate else { return nil }
        return layoutEngine.builtInBrowserFrame(template)
    }

    /// There is a layout with at least one App piece to open.
    var layoutHasApps: Bool {
        guard let template = workspaceInUse else { return false }
        return !layoutEngine.resolve(template).apps.isEmpty
    }

    /// The all-in-one path: Greenroom's built-in SDK client IS the meeting
    /// client - starts the meeting as the user (their name, host role),
    /// camera sending Greenroom's own picture, mic live, chat sent as
    /// them. Its meeting window is OURS, so it parks top-right natively
    /// with no Accessibility permission involved.
    func hostAllInOne(meeting: ZoomServerToServerClient.CreatedMeeting) async throws {
        guard let zak = meeting.zak else {
            throw NSError(domain: "Greenroom", code: 20, userInfo: [
                NSLocalizedDescriptionKey: "Zoom's create-meeting response had no host key (zak) - can't start the meeting."
            ])
        }
        let signer = try zoomSDKSigner()

        isConnectingChat = true
        defer { isConnectingChat = false }
        resetOverlaysForMeeting()   // R22.7: nothing of an earlier meeting

        log("Starting the meeting in Greenroom's built-in Zoom client\u{2026}")
        try await prepareMeetingClient(signer: signer)

        let name = userDisplayName.isEmpty ? NSFullUserName() : userDisplayName
        try await zoomChatClient.startAsHost(meetingNumber: meeting.number, zak: zak, displayName: name, enableMedia: true)

        if let controller = zoomChatClient.chatController() {
            zoomChatBridge.attach(to: controller)
        }
        if let template = sessionTemplate { layoutEngine.openChat(template) }
        log("Meeting is live \u{2014} you're hosting from Greenroom.")
        copyInviteWhenReady()

        if sessionArranges {
            presentMeetingSurfaces(trigger: .start)
            finalizeLayout()
            startPlacementFinished = true
        }
    }

    /// What every meeting needs before the SDK connects, hosted or joined: the SDK ready, the display
    /// quiet, Greenroom's picture installed as the camera, its size and the microphone told to Zoom.
    private func prepareMeetingClient(signer: ZoomMeetingSDKClient.Signer) async throws {
        try await ensureZoomSDKReady(signer: signer)
        await settleBeforeJoining()

        try await ensurePictureInstalled()
        reportMeetingVideo()
        applyMeetingMicrophone()
    }

    /// Studio recording R17: joins somebody else's meeting by number, as the owner (their Zoom
    /// display name, camera and microphone live). Same preparation as a host start; the host-only
    /// steps are not run: no host-video PATCH (`ensureHostVideoBeforeStart`), no personal-room
    /// settings, no invite-link copy, no local-recording account setting, and no remembered
    /// "your account was refused" (that is about hosting). The owner's ZAK goes with the join
    /// when there is one (R17.5); without one it is tried as is and Zoom's answer is the message.
    func joinByLink(_ guest: GuestJoin) async throws {
        // Spec: studio-recording R17.3, R17.5
        let signer = try zoomSDKSigner()
        isConnectingChat = true
        defer { isConnectingChat = false }

        log("Joining a meeting in Greenroom's built-in Zoom client\u{2026}")
        try await prepareMeetingClient(signer: signer)

        let name = userDisplayName.isEmpty ? NSFullUserName() : userDisplayName
        var zak: String?
        if let access = zoomAccess {
            zak = try? await withStartTimeout(10, step: "Getting your Zoom key",
                                              advice: "Check your Zoom account in Settings \u{2192} Connections \u{2192} Zoom.") {
                try await access.fetchZAK()
            }
            if zak == nil { log("No Zoom key for this account; joining without one.") }
        }
        try Task.checkCancellation()
        mark(.meeting, .active)
        try await zoomChatClient.join(meetingNumber: guest.number, password: guest.passcode,
                                      displayName: name, zak: zak, enableMedia: true)

        if let controller = zoomChatClient.chatController() {
            zoomChatBridge.attach(to: controller)
        }
        if let template = sessionTemplate { layoutEngine.openChat(template) }
        log("Joined the meeting \u{2014} you're a participant.")

        if sessionArranges {
            presentMeetingSurfaces(trigger: .start)
            finalizeLayout()
            startPlacementFinished = true
        }
    }

    /// This start's placement pass (presentMeetingSurfaces + finalizeLayout) ran
    /// to its end: the Tiling step's proof. Reset at each Start.
    private var startPlacementFinished = false

    /// Scheduled: starts one of the account's own scheduled meetings as host
    /// via the built-in client, camera/mic live, chat as yourself. Never joins
    /// as a guest (the name is kept from when this tab was "Join").
    func joinAllInOne() async throws {
        let signer = try zoomSDKSigner()
        isConnectingChat = true
        defer { isConnectingChat = false }
        resetOverlaysForMeeting()   // R22.7: nothing of an earlier meeting

        log("Starting meeting \(meetingNumber) in Greenroom's built-in Zoom client\u{2026}")
        try await prepareMeetingClient(signer: signer)

        let name = userDisplayName.isEmpty ? NSFullUserName() : userDisplayName

        // The My Meetings tab only starts the account's OWN meetings, as host.
        // The SDK authenticates the app, not the Zoom user, so a host start
        // needs a fresh ZAK. There is no guest fallback: Greenroom does not
        // join other people's meetings.
        guard let access = zoomAccess else {
            throw NSError(domain: "Greenroom", code: 23, userInfo: [
                NSLocalizedDescriptionKey: "Couldn't start this meeting as host. \(zoomRouteMissingText)"
            ])
        }
        do {
            // The personal room starts the same way: its PMI with a fresh ZAK.
            // The host needs no passcode and skips the waiting room.
            log(ScheduledListRules.startLine(digits: meetingNumberDigits, room: personalRoom))
            // meeting-video-size R6: scheduled meetings and the personal room start here, not through
            // the create path, so they need the host-video step too (the 13:17 personal room started with
            // video off because this was missing).
            await ensureHostVideoBeforeStart(meetingNumber: meetingNumberDigits)
            try Task.checkCancellation()
            let zak: String
            if let prefetched = meetingsDirectory.freshZAK(for: meetingNumberDigits) {
                // Warmed when the meeting was picked from the Scheduled
                // menu - saves the fetch's network time (step stays skipped).
                zak = prefetched
            } else {
                mark(.creating, .active)
                zak = try await withStartTimeout(20, step: "Getting your host key from Zoom",
                                                 advice: "Check your Zoom account in Settings \u{2192} Connections \u{2192} Zoom.") {
                    try await access.fetchZAK()
                }
                mark(.creating, .done)
            }
            mark(.meeting, .active)
            try await zoomChatClient.startAsHost(meetingNumber: meetingNumber, zak: zak, displayName: name, enableMedia: true)
        } catch {
            // Zoom's refusal of the account keeps its type, so Start can explain it.
            if (error as? ZoomMeetingSDKError)?.isCrossAccountRejection == true { throw error }
            throw NSError(domain: "Greenroom", code: 24, userInfo: [
                NSLocalizedDescriptionKey: "Couldn't start this meeting as host: \(error.localizedDescription)"
            ])
        }

        if let controller = zoomChatClient.chatController() {
            zoomChatBridge.attach(to: controller)
        }
        if let template = sessionTemplate { layoutEngine.openChat(template) }
        log("Meeting is live \u{2014} you're hosting from Greenroom.")
        copyInviteWhenReady()

        if sessionArranges {
            presentMeetingSurfaces(trigger: .start)
            finalizeLayout()
            startPlacementFinished = true
        }
    }


    /// Puts Greenroom's meeting window and the chat where the session wants them.
    /// The SDK renders into views we own, so there are no SDK windows to find.
    private func presentMeetingSurfaces(trigger: PlacementTrigger) {
        ensureMeetingControls()
        startCustomUIGridFollow()
        placeCustomSurfaces(trigger: trigger)
    }

    /// Puts Greenroom's meeting window and the chat where the layout wants them
    /// (LayoutEngine.placeMeetingAndChat). A Meeting piece in a rectangle takes
    /// that rectangle; one that fills a display is the full panel there; a layout
    /// without a Meeting piece leaves the window free. Hidden (\u{2325}\u{2318}Z or
    /// "Starts hidden"), the neighbour that joins it has grown into the gap.
    ///
    /// `trigger` (R45): Start, a switch, Snap Back and a display coming or going
    /// put every window back; the Meeting coming back (`.meetingShown`) moves
    /// nothing already up and only opens a view that never opened.
    private func placeCustomSurfaces(trigger: PlacementTrigger) {
        guard sessionArranges, let template = sessionTemplate else { return }
        if !layoutEngine.hasPlacedSurface(template) { speakerTileQuickHidden = false }
        // A Meeting in a rectangle that the layout hides (or shows) is the speaker tile's hide.
        if layoutEngine.placedMeeting(template) != nil {
            MeetingSurfaceOwner.send(speakerTileQuickHidden ? .tileHidden : .tileShown)
        }
        // The meeting window's loop takes the layout's form only after a pass like this.
        if LayoutPlacementRules.isExplicit(trigger) { ParticipantGridWindowController.pendingPlacement = trigger }
        layoutEngine.placeMeetingAndChat(template, hidden: speakerTileQuickHidden, trigger: trigger)
    }

    /// Where Greenroom's meeting window goes right now, and in which form.
    ///
    /// No layout: a window the teacher owns, filling the reference display the
    /// first time if there is one, else centred on the main display. Arranged: the
    /// layout's Meeting piece - a Meeting that fills a display is the meeting
    /// window filling it (`.placed(visibleFrame)`), one in a rectangle is `.placed(rect)` (Speaker view
    /// with the toolbar on hover when under 760x520, else the full meeting form),
    /// and a layout without one is the free window. Never borderless but for the
    /// full panel. Worked out every tick, so a display plugged in mid-class moves it.
    private func meetingSurfaceTarget() -> (screen: NSScreen, form: ParticipantGridWindowController.Form)? {
        if !sessionArranges {
            let reference = peopleViewTargetScreen()
            guard let screen = reference ?? DisplayResolver.mainDisplayScreen() else { return nil }
            return (screen, .meeting(fillsScreen: reference != nil))
        }
        if let template = sessionTemplate, let target = layoutEngine.meetingTarget(template) { return target }
        guard let screen = DisplayResolver.mainDisplayScreen() else { return nil }
        return (screen, .meeting(fillsScreen: false))
    }

    /// Keeps the custom-UI meeting window in step with who is actually in the
    /// meeting.
    ///
    /// Polled rather than driven by onUserJoin/onUserLeft because the video
    /// element for a brand-new participant is not necessarily renderable the
    /// instant the join callback fires, and a poll is idempotent - it converges
    /// whether or not any single event was missed. One second, because the
    /// roster carries live state - who is talking, whose hand is up.
    func startCustomUIGridFollow() {
        if roomIsOpen { return }
        // The panel's hooks go in every time: closing the meeting window clears
        // them (ParticipantGridWindowController.close), and the follow loop can
        // outlive it while a view window is open. A reopen with the loop still
        // running must still find the panel configured.
        installGridHooks()
        // Idempotent. It is called more than once: on the first frame of a start
        // so the reference panel can show progress, and again once the meeting
        // is live. Restarting would re-stamp the session clock.
        if customUIGridTask != nil { return }
        startGridFollowLoop()
    }

    /// A view window opened during a meeting: the follow loop feeds it, so it
    /// starts again if closing the Meeting window had stopped it. The Meeting
    /// window stays closed (`meetingWindowWanted` is untouched).
    private func followForViewWindows() {
        guard phase.isInMeeting, customUIGridTask == nil else { return }
        startCustomUIGridFollow()
    }

    /// Configures the meeting window's panel and sets the hooks it calls back
    /// into. Safe to run again and again; the window's close clears them all.
    private func installGridHooks() {
        // Surface subscription refusals. A black tile with no explanation was
        // exactly how this went unnoticed until a second person joined.
        zoomChatClient.onVideoSubscribeFailure = { [weak self] message in
            self?.log(message)
        }
        ParticipantGridWindowController.configure(
            client: zoomChatClient,
            chat: zoomChatBridge,
            controls: meetingControls,
            log: { [weak self] message in self?.log(message) })
        // The window the teacher closes by hand: stop feeding it, and let the pill
        // (or the slot) take over. After the close that triggered this has finished.
        ParticipantGridWindowController.onUserClosed = { [weak self] in
            Task { @MainActor in self?.meetingWindowClosedByUser() }
        }
        // The red light and Command-W: a sheet while live, never a silent close.
        ParticipantGridWindowController.confirmClose = { [weak self] window in
            self?.confirmCloseMeetingWindow(window) ?? true
        }
        // Minimise (the yellow light, Command-M) goes one size down while a meeting
        // is live: the control bar.
        // With no meeting live, the window minimises as any other does.
        ParticipantGridWindowController.shrinkInsteadOfMinimize = { [weak self] in
            guard let self else { return false }
            let live = self.phase.isInMeeting
            let canShrink = self.zoomChatClient.didInit && self.meetingWindowOpen
            guard MeetingMinimize.outcome(meetingLive: live, canShrink: canShrink) == .shrinkToControlBar else {
                // A real minimise while live: the bar has to be there to take over (R14).
                if live { self.ensureMeetingBar() }
                return false
            }
            self.collapseMeeting()
            return true
        }
    }

    /// The one-second follow loop that drives the meeting window and the view
    /// windows. Started once; `startCustomUIGridFollow` guards that.
    private func startGridFollowLoop() {
        // A join or a leave shows at once rather than at the next poll.
        zoomChatClient.onParticipantCountChanged = {
            ParticipantGridWindowController.refreshNow()
            MeetingViewWindows.tick()
        }
        // The view windows (Active speaker, Gallery, Hands up, ...): where the layout
        // puts each, and what a few of their buttons do.
        MeetingViewWindows.configure(
            client: zoomChatClient,
            log: { [weak self] message in self?.log(message) },
            frameFor: { [weak self] view in
                guard let self, self.sessionArranges, let template = self.sessionTemplate else { return nil }
                return self.layoutEngine.viewFrame(template, view)
            },
            copyInvite: { [weak self] in self?.meetingControls?.copyInviteLink() },
            openMeetingWindow: { [weak self] in self?.openMeetingWindow() },
            keepFollowing: { [weak self] in self?.followForViewWindows() })
        let startedAt = sessionStartedAt ?? Date()
        let tick: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            // Always refresh the open view windows; drive the Meeting window only
            // when it is wanted (a layout of views alone, or one the teacher closed,
            // has none).
            MeetingViewWindows.tick()
            self.ensureMeetingBar()
            self.meetingControls?.foldPopOutChatIntoWindow()
            guard self.meetingWindowWanted || ParticipantGridWindowController.isOpen else { return true }
            guard let target = self.meetingSurfaceTarget() else { return false }
            self.ensureMeetingControls()
            ParticipantGridWindowController.controls = self.meetingControls
            let digits = self.meetingNumberDigits
            let session = ParticipantGridWindowController.SessionInfo(
                meetingNumber: digits,
                startedAt: startedAt,
                isRecording: self.isRecording,
                isSavingRecording: self.isSavingRecording,
                presetName: self.meetingPresets.first { $0.number == digits }?.name ?? "",
                readiness: self.startReadiness)
            ParticipantGridWindowController.refresh(on: target.screen, session: session, form: target.form)
            return true
        }
        // Once now, so the window exists by the time the caller places it.
        _ = tick()
        customUIGridTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled || !tick() { return }
            }
        }
    }

    /// Consecutive pinning corrections with no stable tick in between -
    /// the fight detector for maintainPeopleViewPlacement. Reset whenever
    /// the follow loop (re)starts: session start, layout re-apply, Snap
    /// Windows Back - each of those is an explicit re-arm.
    /// Custom-UI gallery refresh. Cancelled with the session.
    /// When the current session began.
    /// Readable so the notes bar can time a note taken before the tape rolls.
    /// Published for the control bar's clock.
    @Published private(set) var sessionStartedAt: Date?
    /// Whether THIS session arranges windows, captured once at Start. Every gate
    /// reads this, never the live setting, so flipping the switch mid-class
    /// cannot start (or half-stop) a layout. True until a session says
    /// otherwise, so nothing outside a session behaves differently.
    @Published private(set) var sessionArranges = true

    /// Whether the layout tools (Snap Windows Back, the speaker tile toggle)
    /// mean anything right now. Off only inside a meeting that arranged nothing (Record has its own Snap Back).
    var layoutToolsAvailable: Bool {
        LayoutPieceModeRules.toolsAvailable(inSession: phase.isInMeeting, sessionArranges: sessionArranges)
    }
    private var customUIGridTask: Task<Void, Never>?
    // MARK: Meeting window (custom UI)

    /// One set of controls per session, read by the meeting window's toolbar and
    /// by the floating pill. Made when the meeting is live, dropped with it.
    private(set) var meetingControls: MeetingControlsModel?

    /// Settings key: the invite link goes on the clipboard as the meeting goes live.
    static let copyInviteOnStartKey = SavedSettings.copyInviteOnStart.key

    /// Puts the invite link on the clipboard once the meeting is live, so it can be
    /// pasted straight into a message. On unless turned off in Settings. The link
    /// arrives a moment after the meeting starts, so it waits for it (up to 10s)
    /// rather than copying nothing. Runs once per start, never on a reconnect.
    func copyInviteWhenReady() {
        // A room has one lasting link, copied when somebody asks for it: the clipboard is left alone.
        guard !RoomsSurface.isOn, SavedSettings.copyInviteOnStart.load(from: .standard) else { return }
        Task { @MainActor [weak self] in
            for _ in 0..<20 {
                guard let self else { return }
                if let controls = self.meetingControls, !controls.meetingFacts.joinURL.isEmpty {
                    controls.copyInviteLink()
                    self.log("Invite link copied as the meeting went live (Settings turns this off).")
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self?.log("The invite link was not ready within 10 seconds, so it was not copied. Copy it from the meeting's info menu.")
        }
    }

    func ensureMeetingControls() {
        if meetingControls == nil { meetingControls = MeetingControlsModel(coordinator: self) }
    }

    /// A live meeting always has a bar to land on: built here if it never was (or was
    /// dropped). Record-only sessions have no meeting surfaces and never get one.
    private func ensureMeetingBar() {
        guard MeetingSurfaceOwner.isLive, zoomChatClient.didInit, !recordOnlyActive,
              !MeetingControlBarController.isInstalled else { return }
        ensureMeetingControls()
        guard let controls = meetingControls else { return }
        MeetingControlBarController.install(coordinator: self, model: controls)
    }

    /// Greenroom's own meeting window exists (on screen or not).
    var meetingWindowOpen: Bool { ParticipantGridWindowController.meetingWindowIsOpen }

    /// Opens the window, or brings it back from minimised, hidden or covered,
    /// without activating the app: the teacher's slides stay in front of
    /// Greenroom's own main window.
    func openMeetingWindow() {
        guard zoomChatClient.didInit, !roomIsOpen else { return }
        ensureMeetingControls()
        // The chat is a panel inside the window now; a loose chat window would
        // be a second copy of it. (An arranged session keeps its column.)
        if !sessionArranges, ChatWindowController.isOpen { ChatWindowController.close() }
        // Likewise the People pop-out: the window opens on its People panel.
        if PeoplePopOutController.isOpen {
            PeoplePopOutController.close()
            meetingControls?.sidePanel = .people
        }
        let alreadyOpen = ParticipantGridWindowController.meetingWindowIsOpen
        meetingWindowWanted = true
        // Brought up some other way: it stays the teacher's choice (the model drops its
        // "started small by itself" mark with the expand).
        MeetingSurfaceOwner.send(.expand)
        // A deliberate reopen: the room the layout gave the neighbour goes back,
        // before the window is placed, so it is placed as shown.
        giveRoomBackToMeeting()
        startCustomUIGridFollow()
        if alreadyOpen { ParticipantGridWindowController.show() }
        // R45: it comes back where it was; nothing else moves or comes forward.
        // (This used to re-place the Chat, every view and the window itself.)
        placeCustomSurfaces(trigger: .meetingShown)
        MeetingSurfaceOwner.syncWindowFacts()
    }

    // MARK: The two sizes

    /// The screen's facts plus the session's own, as one snapshot for `MeetingSurface`'s flow (R76).
    private var meetingFacts: MeetingSurface.Facts {
        var facts = MeetingSurfaceOwner.screenFacts()
        facts.arranged = sessionArranges
        facts.sharesNothing = shareTarget.sharesNothing
        facts.inMeeting = phase.isInMeeting
        facts.viewWindowsOpen = MeetingViewWindows.anyOpen
        if let template = sessionTemplate { facts.placesMeeting = layoutEngine.placedMeeting(template) != nil }
        return facts
    }

    /// The size the meeting is at now, read from what is on screen. A morph
    /// heading for the window counts as the window; one heading for the bar,
    /// as the bar.
    var meetingSize: MeetingSize { meetingFacts.size }

    /// One step down: the yellow light, Command-M, the top bar's Smaller button.
    /// Window to bar. The bar is the bottom.
    func collapseMeeting() {
        guard zoomChatClient.didInit else { return }
        // R30.2: Smaller, More > Shrink, Command-M and the collapse shortcut are the person's own ask: they go to
        // the Bar whatever the share is, and the tip is done only when the Bar really came up.
        let moved = move(to: .bar, byPerson: true)
        if MeetingShrinkTip.markedDoneAfter(moved: moved) { MeetingShrinkTip.markDone() }
    }

    /// The window goes to the control bar by the morph (the choice in the close
    /// prompt, which names the bar). Where the window is not showing, it is already
    /// the bar.
    func shrinkMeetingToBar() {
        guard zoomChatClient.didInit else { return }
        let moved = move(to: .bar, byPerson: true)
        if MeetingShrinkTip.markedDoneAfter(moved: moved) { MeetingShrinkTip.markDone() }
    }

    /// The bar's Meeting button: straight back to the Meeting window. A click
    /// during a morph turns it round.
    func expandMeetingFromBar() {
        guard zoomChatClient.didInit else { return }
        switch MeetingSurface.expandPlan(facts: meetingFacts) {
        case .turnRound:
            MeetingSurfaceOwner.send(.expand)
            if meetingWindowOpen { giveRoomBackToMeeting(); MeetingControlBarController.morph(toward: 1) }
            else { openMeetingWindow() }
        case .openWindow:
            // The bar shows while the window is merely covered: bring the window up.
            openMeetingWindow()
        case .step:
            move(to: .window)
        }
    }

    /// The active layout places a Meeting window piece (on a display that is
    /// connected). Leave my windows alone never does. Read at Start and at go-live.
    var layoutPlacesMeeting: Bool {
        guard sessionArranges, let template = sessionTemplate else { return false }
        return layoutEngine.placesMeeting(template)
    }

    /// A start on the Bar with nothing arranged: what is shared comes to the front
    /// (a layout hands focus over itself, in finalizeLayout).
    func bringSharedForwardOnABarStart() {
        guard !sessionArranges, MeetingSurfaceOwner.model.surface == .bar, zoomChatClient.didInit,
              MeetingControlBarController.isInstalled else { return }
        bringRecordedForward()
    }

    /// Goes to a size from wherever the meeting is.
    func moveMeeting(to size: MeetingSize) {
        guard zoomChatClient.didInit else { return }
        move(to: size)
    }

    /// The shortcut and the one click: one step the other way from where it is.
    /// Window goes down; the bar comes up. A click during a morph turns it round.
    func toggleMeetingShrunk() {
        guard zoomChatClient.didInit else { return }
        switch MeetingSurface.togglePlan(facts: meetingFacts) {
        case .expandFromBar: expandMeetingFromBar()
        case .shrinkToBar: shrinkMeetingToBar()
        case .collapse: collapseMeeting()
        }
    }

    /// Performs `MeetingSurface.movePlan`: tells the model, then keeps the rest in step (the neighbour's room
    /// and the bar's visibility). Decides nothing itself.
    /// Returns whether the meeting really moved (the Bar came up or the window came back).
    @discardableResult
    private func move(to wanted: MeetingSize, byPerson: Bool = false) -> Bool {
        let plan = MeetingSurface.movePlan(to: wanted, byPerson: byPerson, facts: meetingFacts)
        guard let event = plan.event else { return false }
        MeetingSurfaceOwner.send(event)
        switch plan.move {
        case .collapse:
            if plan.neighbourTakesRoom { giveRoomToNeighbour() }
            MeetingControlBarController.morph(toward: 0)
        case .expand:
            showWindowFromBar()
        case .stay:
            return false
        }
        return true
    }

    /// The window comes back from the bar: by the morph when it is open, else opened.
    private func showWindowFromBar() {
        if meetingWindowOpen {
            giveRoomBackToMeeting()
            MeetingControlBarController.morph(toward: 1)
        } else {
            openMeetingWindow()
        }
    }

    /// The Meeting leaves its slot (or is closed): it counts as hidden, the same as hiding the speaker tile.
    private func giveRoomToNeighbour() {
        guard sessionTemplate != nil else { return }
        speakerTileQuickHidden = true
        // R45: nobody grows into the gap; a gap is accepted.
    }

    /// The Meeting is coming back: the neighbour gives the room up, and the views
    /// that went with it return. Idempotent.
    private func giveRoomBackToMeeting() {
        guard speakerTileQuickHidden else { return }
        speakerTileQuickHidden = false
        MeetingViewWindows.setHiddenTogether(false)
    }

    func closeMeetingWindow(byPerson: Bool = false) {
        guard customUIGridTask != nil || ParticipantGridWindowController.isOpen else { return }
        meetingWindowWanted = false
        // The follow loop also feeds the view windows: it stops only when none is open.
        if !MeetingViewWindows.anyOpen {
            customUIGridTask?.cancel()
            customUIGridTask = nil
            zoomChatClient.onParticipantCountChanged = nil
        }
        if byPerson, let window = ParticipantGridWindowController.frameInScreen { MeetingControlBarController.follow(window: window) }
        ParticipantGridWindowController.close()
        MeetingSurfaceOwner.send(MeetingSurface.closePlan(byPerson: byPerson, facts: MeetingSurface.Facts()).event)
    }

    /// Whether the follow loop should keep Greenroom's meeting window open. False
    /// when the layout shows the meeting only as views, or the window was closed.
    private(set) var meetingWindowWanted = true

    /// The close button. A placed Meeting counts as hidden: the neighbour that
    /// joins it grows into the room (\u{2325}\u{2318}Z, or the pill, brings it back).
    private func meetingWindowClosedByUser() {
        closeMeetingWindow(byPerson: true)   // R18.9: the Bar comes up, whatever the share
        if MeetingSurface.closePlan(byPerson: true, facts: meetingFacts).neighbourTakesRoom { giveRoomToNeighbour() }
    }

    /// The pill's Meeting window button, and People when no window is up. With
    /// the window on screen it closes it; otherwise it brings it forward.
    func toggleMeetingWindow() {
        guard zoomChatClient.didInit else { return }
        if ParticipantGridWindowController.meetingWindowIsShowing {
            closeMeetingWindow()
        } else {
            openMeetingWindow()
        }
    }

    /// Single source of truth for whether the Start action can run. The
    /// main window and menu bar previously duplicated PARTIAL versions of
    /// this - the menu bar skipped the credential/meeting-ID checks, so
    /// "Start Meeting" was clickable with no credentials and "Join
    /// Meeting" with no meeting ID (Codex design audit #1).
    var startActionDisabled: Bool { startUnavailableReason != nil }

    /// Why Start cannot run, or nil when it can: the same answer guards the action and words the faded button
    /// (ButtonReasons.start; DESIGN.md "A faded button says what is missing").
    var startUnavailableReason: String? {
        ButtonReasons.start(phaseBlock: phase.startBlockReason, mode: meetingMode, hostingReady: zoomHostingReady,
                            meetingDigits: meetingNumberDigits.count)
    }


    /// Confirmation gate in front of stop() for every user-facing trigger
    /// (End Session button, menu bar item, \u{2325}\u{2318}X):
    /// ending the session is destructive - it can end the meeting for the
    /// whole class - and the system-wide hotkey especially is one stray
    /// keystroke away. Internal/automatic paths (Zoom-side meeting end,
    /// app quit) still call stop()/prepareForTermination directly: the
    /// destructive event already happened or is separately confirmed.
    /// True while a class is actually live.
    ///
    /// Excludes `isStopping`: a session already being torn down does not need a
    /// second confirmation, and asking again during teardown would be a dialog
    /// nobody can act on usefully.
    var hasLiveSession: Bool {
        phase.isLiveAndNotStopping
    }

    /// Asks before quitting out from under a live class.
    ///
    /// Quitting is not "close the window". It ends the Zoom meeting for everyone
    /// when Greenroom is hosting, drops the students, and finalises whatever is
    /// recording. ⌘Q sits one key from ⌘W and one slip from ending somebody's
    /// lesson in front of their class.
    ///
    /// Cancel is the default button, against the usual convention of making the
    /// titular action default. A teacher who hit ⌘Q by accident is exactly the
    /// person about to hit Return by reflex, and the answer that reflex gives
    /// should be the recoverable one.
    ///
    /// Returns true when quitting should proceed.
    func confirmQuitWhileLive(systemEnding: Bool = false, workSaid: Bool = false) -> Bool {
        // Logout, shutdown and restart finish cleanly and save; nobody is there
        // to answer a question, and a question would block the system.
        if systemEnding { return true }
        // The countdown question was answered: this is the quit it asked for.
        if quitConfirmed { quitConfirmed = false; return true }
        let live = RoomSessionRules.quitIsAsked(live: hasLiveSession, roomIsOpen: roomIsOpen, rolling: isRecording,
                                                remoteHere: roomHasRemotePeople || roomQuestionsWaiting > 0
                                                    || roomMeetingIsOpen)
        // Rooms: changes not saved in the layout editor or a room being set up. Said in the same one question.
        let unsaved = RoomsSurface.isOn && RoomVisit.live?.unsavedWork == true
        // Rooms: what the editor is still making, unless the jobs question has said it already.
        let work = RoomsSurface.isOn && !workSaid ? RoomEditModel.quitLoses : nil
        guard live || isUploadingToYouTube || unsaved || work != nil else { return true }
        // Something live: the same countdown question as every End and Stop (a floating card; nothing is torn down until
        // it is answered). Only an upload in flight is left to the alert below.
        if live {
            // A room asks in its own dialog, with no clock that would quietly cancel the quit.
            if roomIsOpen && RoomsSurface.isOn { return askToQuitRoom(unsaved: unsaved, work: work) }
            requestEnd(.quit, from: .appQuit)
            return false
        }
        // The quit may have been triggered from the menu bar while another app
        // held focus, so the alert has to come forward with the app.
        NSApp.activate(ignoringOtherApps: true)
        if !isUploadingToYouTube && (unsaved || work != nil) {
            return RoomAskFirst.quitLosing(work: work, unsaved: unsaved).run() == 0
        }

        let alert = NSAlert()
        if !roomIsOpen, let prompt = LiveExit.quitPrompt(liveExitState) {
            alert.messageText = prompt.title
            alert.informativeText = prompt.message + (isUploadingToYouTube ? " A YouTube upload in progress is cancelled too." : "")
            Self.addButtons(prompt.choices, to: alert)
        } else {
            // Only an upload is in flight: quitting abandons it (the recording
            // itself is safe on disk and can be uploaded again from Recordings).
            let percent = Int(((youtubeUploadProgress ?? 0) * 100).rounded())
            alert.messageText = "Quit Greenroom and cancel the YouTube upload?"
            alert.informativeText = "The upload is \(percent)% done. Quitting cancels it; the recording stays in Documents/Greenroom and can be uploaded again from Recordings."
            Self.addButtons([.endMeetingAndQuit, .cancel], to: alert, firstTitle: "Quit Greenroom")
        }
        if let work { alert.informativeText += " " + work }
        if unsaved { alert.informativeText += " " + RoomAskFirst.unsavedLost }
        alert.alertStyle = .warning
        let response = alert.runRoomsModal()
        return response == .alertFirstButtonReturn
    }

    /// What is live, for the close and quit prompts. The host is whoever made the
    /// meeting; joining one makes you a participant.
    var liveExitState: LiveExitState {
        var s = LiveExitState()
        guard hasLiveSession else { return s }
        if phase.isRecordMode {
            s.kind = .recordOnly
        } else {
            s.kind = LiveExit.meetingKind(createdHere: meetingStartedHere, endsForAll: zoomChatClient.endsForAll,
                                          joinedByLink: guestJoin != nil)
        }
        s.isRecording = isRecording
        s.canShrink = zoomChatClient.didInit && meetingWindowOpen
        return s
    }

    /// Buttons in prompt order. The first is the action; Cancel is the default
    /// (Return) and Escape; a middle choice has no key.
    private static func addButtons(_ choices: [LiveExitChoice], to alert: NSAlert, firstTitle: String? = nil) {
        for (index, choice) in choices.enumerated() {
            let button = alert.addButton(withTitle: index == 0 ? (firstTitle ?? choice.title) : choice.title)
            button.hasDestructiveAction = choice.isDestructive
            button.keyEquivalent = choice == .cancel ? "\r" : ""
            button.roomsKind = choice == .cancel ? .wayOut : .destructive
        }
        // Escape reaches Cancel, the last button, as the sheet's cancel button.
        alert.buttons.last?.keyEquivalent = "\r"
    }

    /// The meeting window's close button and Command-W. True means close as
    /// usual (nothing is live); false means a sheet is up on `window` and the
    /// close waits for the answer.
    func confirmCloseMeetingWindow(_ window: NSWindow) -> Bool {
        guard LiveExit.closePrompt(liveExitState) != nil else { return true }
        // ONE question (no sheet first): End or Leave with the countdown, Shrink to bar, or Keep going.
        MeetingSurfaceOwner.send(.closeRequested)
        closeAnswered = false
        requestEnd(.closeWindow, from: .windowClose)
        return false
    }

    /// The close card's Shrink to bar.
    func shrinkFromExitAsk() {
        closeAnswered = true
        disarmExit()
        shrinkMeetingToBar()
        MeetingSurfaceOwner.send(.closeShrink)
    }

    private var closeAnswered = false

    /// Where a Dock click, Show Greenroom or the menu bar's live header goes.
    private var reopenState: LiveExit.ReopenState {
        var s = LiveExit.ReopenState()
        s.isLive = hasLiveSession
        s.hasMeetingSurfaces = zoomChatClient.didInit && !recordOnlyActive
        s.meetingShrunk = MeetingSurfaceOwner.screenFacts().shrunkForReopen
        return s
    }

    /// True when it brought a meeting surface forward (so no main window is
    /// needed); false means the caller shows the main window, which reads the
    /// live state. A deliberate click, so the app activates.
    @discardableResult
    func bringLiveSessionForward() -> Bool {
        if roomIsOpen { return false }   // the rooms window is the room's surface
        let state = reopenState
        guard LiveExit.reopenHandledByMeeting(state) else {
            // Record-only, window hidden for it: the recording bar is the way back,
            // not the main window.
            if state.isLive, mainWindowHiddenForSession {
                recordingChrome.bringBarForward()
                return true
            }
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        switch LiveExit.reopenTarget(state) {
        case .meetingWindow:
            MeetingSurfaceOwner.send(.reopen)
            if ParticipantGridWindowController.meetingWindowIsOpen {
                ParticipantGridWindowController.show()
                ParticipantGridWindowController.makeMeetingWindowKey()
            } else {
                openMeetingWindow()
            }
        case .controlBar:
            // No bar built is a dead end, so fall back to the first surface that
            // exists: the Meeting window.
            if !MeetingControlBarController.bringForward() { openMeetingWindow() }
        case .mainWindow:
            return false
        }
        return true
    }

    /// What the armed End does, for the buttons' Confirm help.
    var exitConfirmHelp: String {
        switch exitAsk {
        case .stopTake:
            return sessionMode == .stage ? StageSessionRules.endSessionWords(recording: isRecording).confirm
                                         : EndConfirm.words(.endRecording).confirm
        case .stopRecording: return "Stop and save the recording"
        case .stopStageTake: return StageSessionRules.stopRecordingWords().confirm
        case .quit, .closeWindow: return exitAskConfirm
        case .end: return (LiveExit.endPrompt(liveExitState)?.choices.first ?? .endMeetingForAll).title
        case nil: return ""
        }
    }

    /// The menu bar's "Snap Windows Back": re-tiles everything to the
    /// session layout after the user has dragged windows around - the apps, the
    /// chat and the meeting window - through the same engine that placed them.
    ///
    /// `userInitiated: false` is the same re-tiling after a display change or a
    /// layout edit: it leaves the person's \u{2325}\u{2318}Z choice and the usage
    /// count alone.
    func snapWindowsBack(userInitiated: Bool = true, trigger: PlacementTrigger = .snapBack) {
        guard layoutToolsAvailable else {
            log("Snap Windows Back skipped \u{2014} this session arranges no windows.")
            return
        }
        guard let chosen = workspaceInUse, chosen.movesWindows else {
            log("Snap Windows Back skipped \u{2014} the workspace moves no windows.")
            return
        }
        reapplyLayout(userInitiated: userInitiated, openApps: false, trigger: trigger)
    }

    /// A display was plugged in or pulled out (R45: not a placing pass). Windows stay where they
    /// are; a piece that is not open yet (a Projector the unplug closed, a view that never opened)
    /// is opened at its rectangle against the displays as they are now. What the owner closed stays closed.
    func openMissingWindows(trigger: PlacementTrigger) {
        guard !LayoutPlacementRules.isExplicit(trigger), layoutToolsAvailable,
              let chosen = workspaceInUse, chosen.movesWindows, phase.isInMeeting else { return }
        presentMeetingSurfaces(trigger: trigger)
    }

    /// Re-places everything from the session's layout (or, outside a class, the
    /// one chosen in Settings), re-resolved against the displays as they are NOW.
    /// `openApps` also opens the apps that open at start (Apply now).
    ///
    /// Only the passes the owner asked for come here (R45): Snap Back, Start and
    /// choosing a workspace. `LayoutPlacementRules` says so.
    private func reapplyLayout(userInitiated: Bool, openApps: Bool, trigger: PlacementTrigger) {
        guard LayoutPlacementRules.isExplicit(trigger) else { return }
        guard let template = workspaceInUse, template.movesWindows else { return }
        liveEditWaitingForSnap = false
        // Snap Back: back to the layout's own starting state (hidden if the Meeting
        // starts hidden). A display change can turn a placed Meeting into a
        // whole-display one (or take it away): nothing is hidden then.
        speakerTileQuickHidden = DisplayChange.hiddenAfterRetile(
            userInitiated: userInitiated, layoutStartsHidden: layoutEngine.startsHidden(template),
            hasPlacedSurface: layoutEngine.hasPlacedSurface(template), wasHidden: speakerTileQuickHidden)
        // meeting-setup R5.1: windows only. What is shared and the camera stay as they are now.
        Task {
            await layoutEngine.apply(template, open: openApps)
            if trigger == .snapBack, workspaceInUse?.id == template.id { await layoutEngine.raiseWorkspace(template) }
        }
        // Snap Back is also the manual "fix the composite" action: hand the
        // picture its settings again alongside the window re-tiling.
        applyShapeForPreview()
        // A Record session places its own subset of the workspace (the same rule as Get ready).
        if phase.isRecordMode, sessionMode == .record {
            layoutEngine.placeRecordWindows(template, trigger: trigger)
            return
        }
        // The meeting's own windows exist only while a class does.
        guard phase.isInMeeting else { return }
        // The workspace has a Meeting window and it was folded to the Bar (or closed): a pass the owner asked for
        // brings it back, by the one model that says which is up (R45.9).
        if layoutEngine.placesMeeting(template), !speakerTileQuickHidden, MeetingSurfaceOwner.personChoseTheBar || !meetingWindowOpen {
            meetingWindowWanted = true
            MeetingSurfaceOwner.send(.expand)
            if MeetingControlBarController.morphRunning { MeetingControlBarController.morph(toward: 1) }
        }
        // Our own windows: re-place them.
        presentMeetingSurfaces(trigger: trigger)
    }

    // MARK: Displays coming and going

    /// One registration, at launch. Everything that reacts to a display being
    /// plugged in or pulled out hangs off the monitor\u{2019}s settled event, so
    /// there is exactly one place to read to learn what happens.
    private func observeDisplays() {
        ParticipantGridWindowController.readinessDismiss = { [weak self] in self?.dismissStartFailure() }
        ParticipantGridWindowController.readinessTryAgain = { [weak self] in self?.retryAfterFailure() }
        DisplayMonitor.shared.onChange { [weak self] change in self?.displaysChanged(change) }
        // R45.6: a desktop switch keeps Greenroom's windows stacked as they were.
        WindowStackKeeper.shared.start { [weak self] line in self?.log(line) }
    }

    /// The failure card\u{2019}s Close: clears the card and what drew it.
    private func dismissStartFailure() {
        guard !isRunning else { return }
        customUIGridTask?.cancel()
        customUIGridTask = nil
        ParticipantGridWindowController.close()
        ReadinessHUDController.close()
        recordFlowHUD = false
        finishStartReadiness()
    }

    /// The failure card\u{2019}s Try again: wait for the unwind of the failed start
    /// to finish (the Start guard refuses anything while it runs), then Start.
    private func retryAfterFailure() {
        if startFailureFix == .openOwnZoomApps {
            startFailureFix = nil
            dismissStartFailure()
            openZoomOwnApps()
            return
        }
        dismissStartFailure()
        if sendStartToRooms() { return }
        Task {
            for _ in 0..<50 where phase.isStartOrStopInFlight {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if lastStartWasRecordFlow { startRecordingFlow() } else { beginStart() }
        }
    }

    /// The displays have settled after a plug or unplug. In order: say what
    /// happened; keep the class picture on a display that exists (it never goes
    /// black meanwhile); bring in any window of ours stranded on a screen that
    /// is gone; and re-tile the workspace against the arrangement that is there
    /// now. The meeting itself is not touched - the picture keeps flowing to
    /// Zoom through the same sender.
    private func displaysChanged(_ change: DisplayMonitor.Change) {
        let moment = DisplayChange.Moment(hasStage: stage != nil, sceneInUse: sceneInUse, isRunning: isRunning,
                                          stageLive: stageLive, joined: zoomChatClient.isJoined,
                                          arranges: sessionArranges)
        for reaction in DisplayChange.reactions(removed: change.removed.count, added: change.added.count,
                                                setChanged: change.displaySetChanged,
                                                now: DisplayMonitor.describe(change.after), moment: moment) {
            carryOut(reaction, change)
        }
    }

    /// One reaction of `DisplayChange.reactions`; the order is the rules'.
    private func carryOut(_ reaction: DisplayChange.Reaction, _ change: DisplayMonitor.Change) {
        switch reaction {
        case .log(let line):
            log(line)
        case .tellStage:
            stage?.displaysDidChange(connected: DisplayMonitor.connectedForCapture(),
                                     main: LocalDeviceResolver.mainDisplayUUID,
                                     displaySetChanged: change.displaySetChanged)
        case .refreshCapture:
            refreshCaptureDisplay()
        case .scheduleRescue:
            // R45.7: only after the displays settle, and only a window on no screen.
            DisplayMonitor.shared.scheduleRescue { [weak self] line in self?.log(line) }
        case .syncReadinessCard:
            syncReadinessHUD()
        case .followUp(let followUp):
            // R45: a display plugged in or pulled out places everything again, as before. The same displays with a
            // new resolution, arrangement or Dock move nothing (stranded windows were rescued above); Snap Back does.
            switch followUp {
            case .deferToStart: displayChangedDuringStart = true
            case .nothing: break
            case .openMissing(let trigger): openMissingWindows(trigger: trigger)
            case .leaveWindows:
                log("Your windows stay where they are. \(ShortcutStore.phrase(.snapBack)) or Snap Windows Back places the workspace again.")
            }
        }
    }

    /// The Open Greenroom / Open Sessions shortcuts. From the menu bar, SwiftUI's
    /// openWindow recreates a closed window; here there is no view to ask, so a
    /// closed window is brought back by reopening the app (the same event as a
    /// Dock click, which the Window scene answers by recreating it).
    func bringMainWindowForward() {
        mainWindowOpenedOnPurpose()
        if MainWindow.current != nil {
            showMainWindow()
        } else {
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                               configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Menu bar's "Show Greenroom" - surfaces the main window.
    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        MainWindow.current?.makeKeyAndOrderFront(nil)
    }

    /// The create-mode meeting, made WHILE the picture comes up (see the async
    /// lets in start()). nil in join mode - the guard at the use site is
    /// unreachable by construction.
    /// The meeting to host for the open room (`meetingForRoom`), as the meeting this session made. Starts nothing.
    func prepareRoomMeeting() async throws -> ZoomServerToServerClient.CreatedMeeting {
        let meeting = try await meetingForRoom()
        meetingNumber = meeting.number
        meetingPassword = meeting.password
        meetingCreatedHere = meeting.number
        return meeting
    }

    func prepareMeetingIfNeeded() async throws -> ZoomServerToServerClient.CreatedMeeting? {
        guard startMeetingMode == .create else { return nil }
        // Both are network calls to Zoom. The clean-up is a courtesy and is
        // dropped if slow; the creation is the step the whole start needs.
        // They run side by side: Zoom's one-live-meeting rule only bites when
        // the SDK starts the new meeting, and this function returns (so
        // startAsHost can run) only after the clean-up has finished or timed out.
        async let staleCheck: Void = runStaleCheck()
        let created: ZoomServerToServerClient.CreatedMeeting
        do {
            created = try await withStartTimeout(30, step: "Creating the meeting",
                advice: "Check your internet connection and the Server-to-Server credentials in Settings (\u{2318},) \u{2192} Connections \u{2192} Zoom, then press Try again.") {
                try await self.createMeetingViaAPI()
            }
        } catch {
            await staleCheck
            throw error
        }
        await staleCheck
        // Ended only now that the new meeting's id is known, so it can never
        // be the one that is ended.
        await endStaleMeetings(except: created.number)
        return created
    }

    private var staleLiveFound: [Int64] = []

    private func runStaleCheck() async {
        do {
            try await withStartTimeout(15, step: "Checking for meetings left running",
                                       advice: "Carrying on without it.") { await self.findStaleLiveMeetings() }
        } catch let error as StartTimeoutError {
            Self.sessionLog("Pre-flight: \(error.localizedDescription)")
        } catch {}
    }

    /// Ends any meeting still live on the account before starting a new one.
    ///
    /// Zoom allows a host exactly one live meeting. A previous one left
    /// running - after a crash, a force quit, or anything else that skipped
    /// the termination path that ends it - collides with the new one, and Zoom
    /// resolves the collision by ending a meeting itself. From inside the SDK
    /// that arrives as status Ended with reason None, reported as "the meeting
    /// ended before Greenroom finished joining": a start that sits on the
    /// Meeting step and then gives up, with nothing on screen explaining why.
    ///
    /// Ending it deliberately is strictly better than letting Zoom pick which
    /// of the two dies. It is still someone's live meeting, so it is never
    /// silent - the status log names how many and says it is doing it.
    ///
    /// Logs the clean case too. Finding nothing live is the result that
    /// DISPROVES this being the cause of a failed start, and that is worth as
    /// much as finding something when the next one goes wrong.
    private func findStaleLiveMeetings() async {
        staleLiveFound = []
        guard let access = zoomAccess else { return }
        let live = await access.liveMeetings()
        staleLiveFound = live
    }

    private func endStaleMeetings(except newNumber: String) async {
        let live = staleLiveFound.filter { String($0) != newNumber }
        staleLiveFound = []
        guard !live.isEmpty else {
            Self.sessionLog("Pre-flight: no meetings already live on the account.")
            return
        }
        log("\(live.count) meeting\(live.count == 1 ? " is" : "s are") still live on your Zoom account "
            + "\u{2014} ending \(live.count == 1 ? "it" : "them") first, or this start would collide.")
        for id in live {
            let ended = await zoomAccess?.endMeetingReporting(id: id).ok ?? false
            Self.sessionLog("Pre-flight: ending stale meeting \(id) \(ended ? "succeeded" : "FAILED")")
        }
    }

    /// Lets a previous meeting finish tearing down before a new one starts.
    ///
    /// Silent on the common path - back-to-back sessions are the only time
    /// there is anything to wait for, and that is exactly when the start used
    /// to fail. Says so only if the wait is long enough to notice, so the
    /// readiness card explains the pause rather than just sitting there.
    private func settleBeforeJoining() async {
        // Not in the middle of a cable being plugged or pulled. A live run
        // that lost its display during this exact step got Zoom error 22 on
        // installing the picture and then a meeting that never connected.
        // Only a start that opened apps or places windows has windows to protect;
        // any other start joins without waiting for the screens (up to 6 s).
        if StartChoreography.needsDisplayQuiet(opensApps: startOpenedApps, arranges: sessionArranges) {
            let quietStarted = Date()
            if !(await DisplayMonitor.shared.awaitQuiet()) {
                log("A display is still changing \u{2014} starting anyway. If this start fails, wait a few seconds after plugging or unplugging a screen, then press Try again.")
            } else if Date().timeIntervalSince(quietStarted) > 1 {
                log("Waited for the screens to settle before joining.")
            }
        }
        let started = Date()
        let idle = await zoomChatClient.awaitMeetingIdle()
        let waited = Date().timeIntervalSince(started)
        if !idle {
            log("The previous meeting is still closing \u{2014} starting anyway. If this start fails, wait a moment and press Start again.")
        } else if waited > 1 {
            log("Waited \(Int(waited.rounded()))s for the previous meeting to finish closing.")
        }
    }

    /// Warms the Zoom SDK auth in parallel with the picture coming up.
    /// Errors are swallowed here on purpose: the meeting flows call
    /// ensureReady again (now a no-op on success), and THEIR failure
    /// path carries the real error to the log.
    func prefetchSDKAuth() async {
        guard let signer = try? zoomSDKSigner() else { return }
        try? await ensureZoomSDKReady(signer: signer)
    }

    /// Quietly gets the two slow, silent parts of Start done while idle: the
    /// Server-to-Server token (cached in ZoomServerToServerClient) and the
    /// Meeting SDK init + auth (ensureReady is idempotent and de-duplicates
    /// with a later call). Neither opens UI or asks for a permission; the
    /// secrets are plain UserDefaults, not Keychain. Skipped while a session
    /// is running or starting.
    func warmUpForStart() {
        guard !phase.isStartOrStopInFlight, !isConnectingChat else { return }
        loadSecretsIfNeeded()
        let access = zoomAccess
        Task { [weak self] in
            await access?.warm()
            guard let self, let signer = try? self.zoomSDKSigner() else { return }
            guard !self.phase.isStartOrStopInFlight, !self.isConnectingChat else { return }
            try? await self.ensureZoomSDKReady(signer: signer)
        }
    }

    private func createMeetingViaAPI() async throws -> ZoomServerToServerClient.CreatedMeeting {
        log("Creating a new meeting\u{2026}")
        guard let access = zoomAccess else {
            throw NSError(domain: "Greenroom", code: 26, userInfo: [
                NSLocalizedDescriptionKey: zoomRouteMissingText
            ])
        }
        let meeting = try await access.startInstantMeeting(topic: "Greenroom Meeting")
        meetingNumber = meeting.number
        meetingPassword = meeting.password
        meetingCreatedHere = meeting.number
        log("Meeting \(meeting.number) created.")
        return meeting
    }

    // MARK: Scheduled meetings - pulled from the Zoom account with the
    // same S2S credentials that create meetings, so the My Meetings tab can
    // offer the account's recurring class meeting instead of making the
    // user paste an ID every morning.

    /// The account's meetings, the personal room, who the account is and the warmed host key:
    /// one module (App/Zoom/MeetingsDirectory.swift). The properties below forward to it so
    /// the views keep reading the coordinator.
    lazy var meetingsDirectory = MeetingsDirectory(
        service: { [unowned self] in zoomAccess },
        unavailableText: { [unowned self] in zoomRouteMissingText },
        prepare: { [unowned self] in loadSecretsIfNeeded() },
        log: { [unowned self] in log($0) },
        defaults: defaults)

    var scheduledMeetings: [ZoomServerToServerClient.ScheduledMeeting] { meetingsDirectory.scheduledMeetings }
    /// The account's personal room (PMI), pinned first on the My Meetings list.
    var personalRoom: ZoomPersonalRoom? { meetingsDirectory.personalRoom }
    /// Who the own-Zoom-apps account is; nil until /users/me answers and after sign-out.
    var zoomAccount: ZoomPersonalRoom.Account? { meetingsDirectory.account }
    var isLoadingScheduled: Bool { meetingsDirectory.isLoading }
    /// What the My Meetings picker lists: the personal room first, then the meetings.
    var scheduledEntries: [ScheduledEntry] { meetingsDirectory.entries }

    /// Reads GET /users/me on the own-apps route so Heresay knows the sender without Home's list.
    /// Called at launch (nothing stored yet), by Check Zoom setup, and by the list load.
    func refreshZoomAccount() {
        loadSecretsIfNeeded()
        guard zoomRESTSource == .ownApps else { return }
        meetingsDirectory.refreshAccount()
    }

    func refreshScheduledMeetings() { meetingsDirectory.refresh() }

    /// Fills the meeting number from a picked scheduled meeting.
    func selectScheduledMeeting(_ meeting: ZoomServerToServerClient.ScheduledMeeting) {
        meetingMode = .join   // R107: picking it in the Meeting picker
        let choice = MeetingChoice.scheduled(meeting)
        meetingNumber = choice.number
        meetingPassword = choice.password
        log("Selected \u{201C}\(meeting.topic)\u{201D} (\(meetingNumber)).")
        meetingsDirectory.prefetchZAK(for: meetingNumberDigits)
    }

    /// Fills the meeting number from the personal room.
    func selectPersonalRoom(_ room: ZoomPersonalRoom) {
        meetingMode = .join   // R107: picking it in the Meeting picker
        let choice = MeetingChoice.personalRoom(room)
        meetingNumber = choice.number
        meetingPassword = choice.password
        log("Selected your personal room (\(room.spacedNumber)).")
        meetingsDirectory.prefetchZAK(for: meetingNumberDigits)
    }

    func selectScheduledEntry(_ entry: ScheduledEntry) {
        switch entry {
        case .personalRoom(let room): selectPersonalRoom(room)
        case .meeting(let meeting): selectScheduledMeeting(meeting)
        }
    }

    /// Schedules a meeting on the Zoom account, then picks the new one and copies its invite link.
    /// Throws Zoom's error so the sheet can show it.
    func createScheduledMeeting(_ spec: NewMeetingRequest) async throws {
        let created = try await meetingsDirectory.create(spec)
        selectScheduledMeeting(created.meeting)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(created.joinURL, forType: .string)
        log("Created \(created.topic). Invite link copied.")
    }

    /// What an edit sheet pre-fills from: the settings, and the invite (link, passcode).
    func loadMeetingForEdit(id: Int64) async throws -> MeetingEditLoad {
        try await meetingsDirectory.loadForEdit(id: id)
    }

    /// Saves an edit (either sheet); see `MeetingsDirectory.saveEdit`.
    func saveMeetingEdit(id: Int64, original: NewMeetingRequest, request: NewMeetingRequest, schedule: Bool,
                         label: String) async throws -> (now: MeetingEditLoad, kept: [MeetingSetting], sentence: String?) {
        let result = try await meetingsDirectory.saveEdit(id: id, original: original, request: request,
                                                          schedule: schedule, label: label)
        if let meeting = result.reselect { selectScheduledMeeting(meeting) }
        return (result.now, result.kept, result.sentence)
    }

    /// Deletes the meeting, refreshes the list and clears the selection.
    func deleteScheduledMeeting(id: Int64, name: String) async throws {
        try await meetingsDirectory.delete(id: id, name: name)
        if meetingNumberDigits == String(id) { meetingNumber = ""; meetingPassword = "" }
    }

    /// The reference display: the one the layout's Meeting piece fills (the
    /// layout's own second-display rule, resolved now), nil when the layout has
    /// no such piece or the display is not connected. A session that arranges
    /// nothing uses the first other display, if there is one.
    private func peopleViewTargetScreen() -> NSScreen? {
        if sessionArranges, let template = sessionTemplate {
            return layoutEngine.referenceScreen(template)
        }
        return DisplayResolver.firstSecondaryScreen()
    }

    /// Whether this session should put the gallery on another display: the layout
    /// has a Meeting that fills one AND that display exists right now. A class that
    /// arranges nothing never does.
    private var peopleViewWanted: Bool {
        sessionArranges && sessionTemplate != nil && peopleViewTargetScreen() != nil
    }

    /// The z-order finale: Zoom reduced to just the parked meeting tile,
    /// Greenroom's own window out of the way at the back, and the main
    /// pane's app active as the thing the user actually works in.
    /// Idempotent - runs after the chat window appears AND after the Zoom
    /// window parks, whichever finishes last wins.
    private func finalizeLayout() {
        // Title match, minus the browser: its title is the page's, and the
        // default home page is our own site.
        for window in NSApp.windows
        where window.isVisible && MainWindow.matches(window) && !BrowserWindowController.owns(window) {
            window.orderBack(nil)
        }
        // The largest App piece on the main display is what the teacher works in.
        if let template = sessionTemplate { layoutEngine.activateLargestApp(template, after: .start) }
    }

    func runPipeline() async throws {
        try await buildScene()
        // Installed before the meeting opens: it applies at once if the SDK is
        // already signed in, and right after sign-in if it is not.
        applyMeetingFeed()
        apply(.meetingPictureUp)

        if cameraDirectorSettings.isUsable {
            // Nothing else may hold a camera once the director owns them.
            cameraProbe.stop()
        }
        log("Ready \u{2014} Greenroom is sending its own picture to the meeting.")
    }

    /// The picture must be IN the meeting before the meeting opens. If Zoom
    /// refuses it (after the client\u{2019}s own retries) the start stops here, with
    /// the reason in plain words, instead of becoming a class that sees nothing.
    private func ensurePictureInstalled() async throws {
        let installed = try await withStartTimeout(25, step: "Putting your picture into the meeting",
            advice: "Press Try again. If it keeps happening, quit and reopen Greenroom.") {
            await self.zoomChatClient.awaitStageVideo()
        }
        guard installed else {
            throw ZoomMeetingSDKError.videoInstallFailed(detail: zoomChatClient.stageVideoFailure ?? "no answer from Zoom")
        }
    }

    /// Said once the meeting client is ready and before it joins, so a picture
    /// that could not be installed is named while it can still be acted on.
    private func reportMeetingVideo() {
        if zoomChatClient.stageVideoActive {
            log("Meeting video: Greenroom sends its own picture. There is no camera to pick in Zoom.")
        } else {
            log("Meeting video: Greenroom couldn\u{2019}t install its picture in the meeting (details in the session log), so your video may be blank. Ending and starting again usually clears it.")
        }
    }

    /// The picture half of a Start: the compositor up, the first camera open,
    /// the screen capture running, and the recorder ready - everything a
    /// meeting and a Record-mode recording share, which is the point of there
    /// being one Webcam page. Says out loud anything that did not come out as
    /// set.
    func buildScene() async throws {
        guard let stage = ensureStage() else {
            throw NSError(domain: "Greenroom", code: 10, userInfo: [
                NSLocalizedDescriptionKey: "Greenroom couldn\u{2019}t set up its picture (the graphics system said no). Quit and open Greenroom again, then try Start."
            ])
        }
        // The first camera only. The rest join once the meeting is live -
        // see bringInExtraCameras.
        // A preview's director holds the extra cameras; a session brings its
        // own in once the meeting is live.
        cameraDirector.stop()
        stageCameraUIDs = sceneCameraUIDs(limit: 1)
        let configuration = makeStageConfiguration()
        let wantsScreen = configuration.share.kind.capturesScreen

        // A first Start on a new Mac: macOS asks now, and applies a yes only after a
        // relaunch. The Picture step fails in words rather than reporting done for a
        // meeting that would see no screen.
        if let reason = StartChoreography.screenRecordingFailure(wantsScreen: wantsScreen,
                                                                 screenRecordingGranted: StageCompositor.screenRecordingGranted) {
            log("Screen Recording is off, so the screen can\u{2019}t be shared. macOS is asking now.")
            StageCompositor.requestScreenRecordingAccess()
            throw NSError(domain: "Greenroom", code: 11, userInfo: [NSLocalizedDescriptionKey: reason])
        }

        attachNewRecorder(to: stage)

        log("Starting the picture (screen + webcam)\u{2026}")
        let probe = StageFrameProbe()
        stage.addSink(probe)
        defer { stage.removeSink(probe) }
        stage.start(configuration)
        stage.cut(toSlot: 0, fade: 0)
        attachPreview()

        // The first composited frame, with the screen and the camera in it
        // when they are going to be. A source that has not come by then is
        // reported below and the start carries on: a class can begin on
        // the camera alone, but not on a silent failure.
        let wantsCamera = configuration.normalizedLayout.opensCamera && !configuration.cameraUIDs.isEmpty
        let screenExpected = wantsScreen && StageCompositor.screenRecordingGranted
        let began = Date()
        while Date().timeIntervalSince(began) < 8 {
            try Task.checkCancellation()
            if probe.hasFrame,
               !screenExpected || stage.status.screenLive,
               !wantsCamera || stage.status.camerasLive.first == true { break }
            try? await Task.sleep(nanoseconds: StartChoreography.pictureLook(rooms: RoomsSurface.isOn))
        }
        // Done only with a picture: no frame at all is a meeting with no video.
        if let reason = StartChoreography.pictureFailure(gotFrame: probe.hasFrame, waitedSeconds: 8) {
            throw NSError(domain: "Greenroom", code: 12, userInfo: [NSLocalizedDescriptionKey: reason])
        }
        reportStageStart(stage.status, configuration: configuration,
                         wantsScreen: screenExpected, wantsCamera: wantsCamera)
    }

    private func reportStageStart(_ status: StageStatus, configuration: StageConfiguration,
                                  wantsScreen: Bool, wantsCamera: Bool) {
        if configuration.cameraUIDs.isEmpty, !cameraRuns {
            log("No camera, as set in Settings \u{2192} Workspaces \u{2014} the picture is what you share.")
        } else if configuration.cameraUIDs.isEmpty {
            log("No webcam connected \u{2014} running screen-only. Plug a camera in and press Start to bring your video back.")
        } else if wantsCamera, status.camerasLive.first != true {
            let name = LocalDeviceResolver.cameraName(uid: configuration.cameraUIDs[0]) ?? "The camera"
            log("\u{201C}\(name)\u{201D} hasn\u{2019}t sent a picture yet. It may be unplugged, or in use by another app. The class sees the screen until it does.")
        }
        if shareTarget.sharesNothing {
            log("Nothing shared, as set in Settings \u{2192} Workspaces \u{2014} your camera fills the picture.")
        }
        if shareTarget.kind == .whiteboard {
            log("Sharing the whiteboard \u{2014} what you draw on the page is the picture.")
        }
        if let reason = status.shareFallback {
            log("\(reason) \u{2014} sharing the whole screen instead. Open it and press Start again, or change what you share in Settings (\u{2318},) \u{2192} Workspaces.")
            Notifier.post(title: "Sharing the whole screen",
                          body: "\(reason), so everyone sees your whole screen.")
        } else if let label = status.shareLabel {
            log("Sharing only \u{201C}\(label)\u{201D}.")
        }
        if status.displayFellBack {
            log("The screen you picked to share isn\u{2019}t plugged in \u{2014} sharing the main display instead. Change it in Settings (\u{2318},) \u{2192} Workspaces.")
        }
        // Never let a black picture ship silently: this is the one thing a
        // class cannot work without.
        if wantsScreen, !status.screenLive {
            if let label = status.shareLabel {
                // A window or app that came up empty is nearly always one that is
                // minimised or on another Space, not a broken capture.
                log("\u{201C}\(label)\u{201D} came up blank \u{2014} it needs to be open on this screen, not minimised or on another desktop. Bring it here, then End and press Start.")
                Notifier.post(title: "Shared window is blank",
                              body: "\u{201C}\(label)\u{201D} isn\u{2019}t on this screen. Bring it here and start again.")
            } else {
                log("The screen capture hasn\u{2019}t started \u{2014} the class sees your camera only. \(status.lastError ?? "End the session and press Start to try again, or pick a different screen in Settings (\u{2318},) \u{2192} Workspaces.")")
                Notifier.post(title: "Screen sharing is blank",
                              body: "Greenroom couldn\u{2019}t capture the screen. Check Settings \u{2192} Workspaces and Screen Recording permission.")
            }
        }
    }

    /// The recorder stopped on its own (disk nearly full, the writer failed).
    /// What was written is kept; this tidies up the same way a normal stop
    /// would, and says so.
    func recorderStoppedItself(_ message: String) {
        noteRoomStoppedItself()
        sessionRun.recorderEndedItself(message)
        if roomIsOpen { closeRoomQuestions() }   // as at Stop
    }

    /// Names shortcuts another app has already claimed, so a dead key is
    /// explained rather than just dead.
    func reportUnavailableShortcuts(_ labels: [String]) {
        let list = labels.joined(separator: ", ")
        log("These shortcuts are already taken by another app and will not work: \(list). Quit whatever owns them, or use the menu bar icon instead.")
    }

    /// Internal, not private: the YouTube extension lives in its own file
    /// and writes to the same status log.
    /// One warning per meeting when Zoom takes the picture under HD (meeting-video-size R8).
    private func noteMeetingVideoOffer(joined: Bool, tallest: Int?) {
        guard joined else { return }
        guard MeetingVideoQualityRules.shouldWarn(tallestOffered: tallest, inMeeting: joined,
                                                  alreadyWarned: warnedMeetingVideoLow),
              let tallest else { return }
        warnedMeetingVideoLow = true
        log(MeetingVideoQualityRules.logLine(tallestOffered: tallest))
        ToastController.show(MeetingVideoQualityRules.title, detail: MeetingVideoQualityRules.detail,
                             kind: .info, dismissAfter: 12)
    }

    ///
    /// R108: callable from ANY thread. The status log is published UI state, so
    /// it changes on the main thread only; a line from a worker (the second
    /// camera's frame queue, the phone server, the layout engine, the camera
    /// director, Cues...) is handed to the main queue in order. Before, such a
    /// line mutated `statusLines` on the cutout queue and SwiftUI trapped.
    /// Every `log:` hook passed to a helper goes through here, so the whole
    /// family is closed at one entry point.
    nonisolated func log(_ message: String) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { logOnMain(message) }
        } else {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.logOnMain(message) }
            }
        }
    }

    private func logOnMain(_ message: String) {
        statusLines.append(message)
        Self.sessionLog(message)
        // The readiness card shows the step; this shows what that step is
        // actually doing. A start can legitimately sit on "Meeting" for a
        // couple of minutes (the SDK join watchdog alone is 120s), and a bare
        // spinner for that long is indistinguishable from a hang - which is
        // exactly how it was reported.
        if !startReadiness.steps.isEmpty { startReadiness.detail = message }
    }

    /// The same lines the main window shows, on disk with timestamps.
    ///
    /// They only ever lived in `statusLines`, which is an in-window view that
    /// the centred readiness card covers - so when a start stalled, the one
    /// stream of text that says WHY was both invisible to the teacher and gone
    /// the moment the app quit. Every diagnosis of a stalled start starts here.
    nonisolated static func sessionLog(_ message: String) {
        AppLog.mirror(message, to: .session)
        SessionLogFile.shared.write(message)
    }
}

/// Lets exactly one of two racing callers through.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func take() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if taken { return false }
        taken = true
        return true
    }
}

// MARK: Shape preview host
// What `ShapePreviewController` asks of the coordinator (spec: docs/specs/shape-preview.md).
extension CoordinatorController: ShapePreviewHost {
    var previewStage: StageCompositor? { stage }
    var previewCameraBusy: Bool { phase.isCameraBusy }
    func previewEnsureStage() -> StageCompositor? { ensureStage() }
    func previewConfiguration() -> StageConfiguration { makeStageConfiguration() }
    func previewSyncIdleDirector() { syncIdleDirector(restart: true) }
    func previewStopStage() { stopStage() }
    func previewAspectChanged(_ aspect: CGSize?) { shapePreviewAspect = aspect }
    func previewContentChanged(_ content: CGRect?) { shapePreviewContent = content }
}
