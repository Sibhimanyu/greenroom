//
//  CoordinatorController+MeetingStart.swift
//  Greenroom
//
//  The coordinator as `MeetingStartHost` (a meeting's Start sequence and its unwinding,
//  `App/Recording/MeetingStart.swift`): each method is one named step, a call into the windows, the Zoom client, the
//  layout engine, Cues and the recorder that was already in the coordinator. The order of the steps is
//  `MeetingStartRules`' and `MeetingStart`'s.
//

import AppKit
import Foundation

extension CoordinatorController: MeetingStartHost {
    typealias Meeting = ZoomServerToServerClient.CreatedMeeting
    typealias Fix = StartFailureFix

    // MARK: Before any step runs

    var startMode: MeetingStartRules.Mode {
        switch startMeetingMode {
        case .create: return .create
        case .join: return .join
        case .record, .stage: return .record
        }
    }

    var refusalFacts: MeetingStartRules.Facts {
        .init(mode: startMode, isGuestJoin: guestJoin != nil, sdkReady: zoomSDKReady,
              routeUsesGreenroomApp: zoomRoute.usesGreenroomApp, needsMorePermission: zoomNeedsMorePermission,
              hostingReady: zoomHostingReady, hasMeetingNumber: !meetingNumberDigits.isEmpty)
    }

    var planInputs: (arranges: Bool, autoRecord: Bool) { (sessionArranges, recordingStartsWithMeeting) }

    /// R115.1: the plan this start will run (the steps and what they do). The island's counted steps are marked from it too
    /// (`resetStartReadiness`), so what it counts is what runs.
    var startPlan: MeetingStartRules.Plan {
        let inputs = planInputs
        return MeetingStartRules.plan(mode: startMode, isGuestJoin: guestJoinPresent, arranges: inputs.arranges,
                                      autoRecord: inputs.autoRecord)
    }

    var guestJoinPresent: Bool { guestJoin != nil }

    /// A Start refused before any step ran (not signed in, a missing permission): said on the island with Try again,
    /// not only in the collapsed log. The first Start on a new Mac used to do nothing visible here.
    func refuseStart(_ refusal: MeetingStartRules.Refusal) {
        let reason: String
        switch refusal {
        case .sdkNotReady:
            let why = zoomSDKAuthChoice == .notFinished ? ZoomCredentialRules.notFinishedText : zoomRouteMissingText
            reason = "Can't start yet \u{2014} \(why)"
        case .needsMorePermission:
            reason = "\(zoomAttentionTitle). Settings (\u{2318},) \u{2192} Connections \u{2192} Zoom \u{2192} Sign in again, then press Start."
        case .cannotCreate:
            reason = "Can't create a meeting yet \u{2014} \(zoomRouteMissingText)"
        case .noMeetingChosen:
            reason = "Choose a scheduled meeting first."
        }
        log(reason)
        showStartRefusal(reason)
    }

    func announceRoute() {
        // The route this start takes, named in the log and under any failure.
        let route = zoomRoute
        rememberStartRoute(route)
        log(ZoomRouteWords.logLine(route))
    }

    func surfaceOwnerStartBegan() {
        MeetingSurfaceOwner.coordinator = self
        MeetingSurfaceOwner.send(.startBegan)
    }

    func chooseLayout() {
        // The layout this class runs: the card chosen in Settings right now, held for the whole class. None (nil)
        // arranges nothing. The saved camera state, camera piece and share are what the meeting starts with;
        // starting with a workspace never changes the share (layouts-builder R50).
        // Stage (stage-mode S2.2) has no workspaces: it never moves a window.
        holdMeetingLayout(meetingMode == .stage || roomIsOpen ? nil : layoutLibrary.active)
        if !sessionArranges { LayoutShareChoice.reset() }
        setSpeakerTileQuickHidden(sessionTemplate.map { layoutEngine.startsHidden($0) } ?? false)
        // The Meeting window opens at Start only where the layout places a Meeting piece; otherwise the Bar is the
        // surface (MeetingSurface.wentLive).
        setMeetingWindowWanted(MeetingSurface.windowWantedAtStart(layoutPlacesMeeting: layoutPlacesMeeting,
                                                                  sharesNothing: shareTarget.sharesNothing))
        MeetingViewWindows.reset()
        MeetingViewWindows.layoutActive = sessionArranges
        if let template = sessionTemplate, !layoutEngine.viewPieces(template).isEmpty {
            let names = layoutEngine.viewPieces(template).compactMap { $0.piece.kind.view?.title }.joined(separator: ", ")
            log("Workspace has view windows: \(names).")
        }
    }

    func nameSessionFolder() {
        let startedAt = Date()
        // Named now, created later - see sessionFolder. Unique, so two starts inside one minute cannot land in each
        // other's folder; the stamp only goes to the minute.
        holdSessionFolder(SessionFolders.uniqueSessionFolder(
            named: SessionFolders.sessionFolderName(className: className, started: startedAt),
            in: SessionFolders.recordingsDirectory), startedAt: startedAt)
        // The session is in the account from its start (one-truth Phase A): the folder is made now, the row too when someone is signed in.
        if let folder = sessionFolder {
            SessionLibrary.shared.sessionBegan(folder: folder, mode: .meeting, typedTitle: SessionFolders.sanitizedClassName(className), startedAt: startedAt)
        }
    }

    func showStartOnIsland() { beginStartOnIsland() }

    // MARK: Steps

    func markStep(_ step: StartStep, _ state: StartStepState) {
        let mapped: ParticipantGridWindowController.Readiness.State
        switch state {
        case .pending: mapped = .pending
        case .active: mapped = .active
        case .done: mapped = .done
        case .failed: mapped = .failed
        case .skipped: mapped = .skipped
        }
        mark(step, mapped)
    }

    func openWorkspaceApps() {
        // Perceived speed: the main app doesn't depend on anything else - open it first so something visibly happens
        // the instant Start is pressed.
        let opensApps = sessionTemplate.map { template in
            layoutEngine.resolve(template).apps.contains { $0.piece.kind.app?.opensAtStart == true }
        } ?? false
        noteStartOpenedApps(opensApps)
        mark(.workspace, opensApps ? .active : .skipped)
        if opensApps, let template = sessionTemplate {
            layoutEngine.openApps(template)
            mark(.workspace, .done)
        }
    }

    func runMeetingPipeline() async throws { try await runPipeline() }

    func prepareMeeting() async throws -> Meeting? { try await prepareMeetingIfNeeded() }

    func installPictureOutputs() {
        // Everything this session writes goes in the session's own folder - the recording, and the clip-buffer saves
        // that become clips. Done here rather than only before the tape rolls, because a clip taken without
        // recording is written too and would otherwise land in the recordings root.
        pointOutputsAtSessionFolder()
        // Armed as soon as the picture exists, so the shortcuts work from the first minute of the class.
        armClipBuffer()
    }

    func ensureZoomLocalRecording() async {
        // R8 (zoom-recording-settings): every kind of start gets Record to computer files on before the meeting
        // begins. Not for a join: that setting is the owner's own account's, for meetings they host.
        if guestJoin == nil { await ensureZoomLocalRecordingBeforeStart() }
    }

    func ensureHostVideo(for meeting: Meeting) async { await ensureHostVideoBeforeStart(meetingNumber: meeting.number) }

    func hostMeeting(_ meeting: Meeting) async throws { try await hostAllInOne(meeting: meeting) }

    func joinByLink() async throws {
        if let guest = guestJoin { try await joinByLink(guest) }
    }

    func joinByNumber() async throws { try await joinAllInOne() }

    var isInMeeting: Bool { zoomChatClient.isJoined }

    func noteHostedStartOutcome() {
        if let route = startRoute { noteStartOutcome(route: route, crossAccountRefusal: false) }
    }

    func wentLive() {
        // The island has carried the start since the click; the floating bar first appears now, live. It is the
        // surface unless the layout places a Meeting window piece (owner, 2026-11-26), whoever is already in the
        // meeting; the Bar's Meeting button and \u{2303}\u{2325}\u{2318}H open the window on demand.
        MeetingSurfaceOwner.send(MeetingSurface.wentLive(layoutPlacesMeeting: layoutPlacesMeeting,
                                                          sharesNothing: shareTarget.sharesNothing))
        if !sessionArranges {
            ensureMeetingControls()
            // The follow loop still runs: it feeds the window once it is asked for. Nothing shared: the window is
            // the surface, so it stays wanted (R11.2).
            setMeetingWindowWanted(shareTarget.sharesNothing)
            startCustomUIGridFollow()
        }
        // The bar is the surface of last resort, so a live meeting always has one built: Greenroom's own window in a
        // layout can go to the bar too, and every way back must land somewhere.
        clearStartBarText()
        // Every live meeting has its bar (R14): the controls exist even if nothing above made them.
        ensureMeetingControls()
        if let controls = meetingControls {
            MeetingControlBarController.install(coordinator: self, model: controls)
        }
        MeetingSurfaceOwner.syncWindowFacts()
        bringSharedForwardOnABarStart()
        bringInExtraCameras()
    }

    func startAutoRecording() {
        // The meeting flow has returned, so the session is live - start the tape. Uses the same path as the Record
        // button, so End Session's finish-the-file step still applies.
        log("Starting the recording automatically (Settings \u{2192} Devices).")
        toggleRecording(withCountdown: false)
    }

    var recordingProof: (rolling: Bool, firstFrameWritten: Bool) {
        (isRecording, recorder?.elapsedMilliseconds != nil)
    }

    func showRecordingProofFailure(_ words: String) { ToastController.show(words, kind: .failure) }

    var placementFinished: Bool { startPlacementWasFinished }

    func takeDisplayChangedDuringStart() -> Bool { takeDisplayChangeNote() }

    func openMissingWindowsAfterDisplayChange() {
        openMissingWindows(trigger: .displaysConnectedOrDisconnected)
    }

    // MARK: Ending

    func explainFailure(_ error: Error) -> (message: String, fix: StartFailureFix?) {
        let crossAccount = (error as? ZoomMeetingSDKError)?.isCrossAccountRejection ?? false
        if guestJoin != nil {
            // R17.5: one plain sentence, no route line, no hosting advice.
            return (JoinRules.refusal(error.localizedDescription, crossAccount: crossAccount), nil)
        }
        let route = startRoute ?? zoomRoute
        noteStartOutcome(route: route, crossAccountRefusal: crossAccount)
        return ZoomRefusalRules.startFailure(error.localizedDescription, crossAccount: crossAccount, route: route)
    }

    func failReadiness(_ message: String, fix: StartFailureFix?) {
        failStartReadiness(message, fix: fix)
    }

    // MARK: Stop

    var isStartInBar: Bool { startBarText != nil }

    func clearStartBar(restoringHome: Bool) {
        clearStartBarText()
        if restoringHome { mainWindowStartFailed() }
    }

    func forgetSessionFolder() { releaseSessionFolder() }

    func releaseSurfaceOwner() { MeetingSurfaceOwner.reset() }

    func abandonPendingZoomCallbacks() { zoomChatClient.abandonPendingCallbacks() }

    func stopCuesAtEnd() {
        stopCues()
        cuesSurfaceReported = false
    }

    func closeMeetingChrome(fade: Bool) {
        MeetingControlBarController.close(fade: fade)
        dropMeetingControls()
        PeoplePopOutController.close()
        PoppedPanels.shared.closeForMeetingEnd()
        if ChatWindowController.isOpen {
            ChatWindowController.close()
            log("Left the meeting chat.")
        }
        zoomChatBridge.reset()
    }

    func closeWorkspaceApps() async {
        // Nothing arranged means nothing was opened, so nothing is closed.
        if sessionArranges, let template = sessionTemplate {
            await layoutEngine.closeApps(template)
        }
    }

    func stopFollowLoop() {
        stopFollowLoopTask()
    }

    func clearIsland() {
        finishStartReadiness()
        ReadinessHUDController.close()
    }

    /// Custom UI: stop the SDK rendering into views that are about to go away, then drop our window.
    func letGoOfTheMeetingPicture(closingMeetingWindow: Bool) {
        recorder?.disarmClipBuffer()
        zoomChatClient.onParticipantCountChanged = nil
        if closingMeetingWindow { ParticipantGridWindowController.close() }
        RoomScreen.close()
        MeetingViewWindows.reset()
        // The session is over: nothing that waits for a window may move one, and what the owner closed is forgotten.
        layoutEngine.cancelPlacementRuns()
        OwnerClosed.ledger.reset()
        setMeetingWindowWanted(true)
        zoomChatClient.releaseCustomUIVideo()
    }

    /// A beat between cancelling the window-follow loops and the SDK tearing its meeting windows down: the crash
    /// logs' seven zVideoUIBridge dealloc SEGVs look like that teardown racing in-flight window manipulation.
    func pauseBeforeLeaving() async { try? await Task.sleep(nanoseconds: 300_000_000) }

    func leaveAndEndMeeting() {
        guard RoomSessionRules.endsCallOnLeaving(roomIsOpen: roomIsOpen, inTheCall: zoomChatClient.isJoined,
                                                 notOurs: roomMayOnlyLeaveTheMeeting) else {
            return zoomChatClient.leaveWithoutEnding()
        }
        letGoOfRoomMeeting(ended: true)
        endMeetingForEveryone(askedSDKToEnd: zoomChatClient.leave())
    }

    /// Stop the tape now, finish the file in the background. Quit still waits for it.
    func finishTapeInBackground() {
        if let task = sessionRun.finishAtMeetingEnd() { holdSavingTask(task) }
    }

    func tearDownThePicture() async { await tearDownStage() }

    func resetForNextStart(keepingJoin: Bool) {
        if roomIsOpen { scheduleRoomRestore() }
        clearSessionMeetingFacts()
        letGoOfRoomMeeting(ended: false)
        // A failed start keeps its join for Try again; start() clears it for anything new.
        if !keepingJoin { forgetGuestJoin() }
        warmUpForStart()
        releaseSessionLayout()
        // A for-this-meeting change does not outlast it (`applySetupEvent(.meetingEnded)` in tearDownStage).
        LayoutShareChoice.reset()
        setSpeakerTileQuickHidden(false)
    }

    func resumePreview() { resumePreviewIfWanted() }

    func showMainWindowAgain() {
        if !reconcileMainWindow() { showMainWindow() }
    }

    func presentOutcome() {
        if roomIsOpen {
            closeRoomServices()   // helpers, a laptop and questions end with the room, after its take
            scheduleRoomRestore()
        }
        if let saving = takeSavingTask() {
            Task { if let path = await saving.value { recordingFinished(path: path) } }
        } else {
            // A recording stopped earlier in the class: its card now.
            presentFinishedSession()
        }
    }
}
