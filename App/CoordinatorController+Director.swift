//
//  CoordinatorController+Director.swift
//  Greenroom
//
//  The coordinator's half of the recording director (docs/specs/studio-recording.md,
//  P6): it owns the `ProgramCompositor`, feeds the recorder from it, runs Zoom's people
//  feed only while it is needed, and keeps the Meeting window up while the share is
//  Nothing. The panel itself is P7; it reads the published `directorState` and sends cuts through `sendCut`.
//  R65: the shot is decided by one pure `ProgramDirector`; `direct(_:)` is the one place that sends it an event and
//  applies its Decision.
//
//  The program only ever feeds the recorder (R29.4). Zoom gets the plain camera and a
//  separate share (CoordinatorController+Channels.swift, R29), never the Stage or the
//  program. With the defaults (My stage, panel closed) the recorder is fed by the program,
//  which passes the Stage's buffer through untouched, and no Zoom raw subscription is made.
//

import AppKit
import Foundation

extension CoordinatorController {

    // MARK: The program

    /// Made with the stage (`ensureStage`). Nil when the graphics system said no: the recorder
    /// then takes the Stage itself, as before.
    func makeProgram(for stage: StageCompositor) {
        guard let made = ProgramCompositor(upstream: stage) else { log("The program picture could not be set up; the recording takes the Stage."); return }
        made.onCut = { [weak self] shot, speaker in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.noteLayerShot(shot, speaker: speaker) } }
        }
        program = made
        RoomScreen.setProgram(made)   // R54: the Projector draws from the program while it exists
        wireChannelEvents()
        wireOverlays(to: made)
        stage.onSharedWindowClosed = { [weak self] in self?.sharedWindowClosed() }
        // R65.2: every setting goes in, then the program starts: the director decides the first shot (R24.1, R36.3, R38.3)
        // and the first configuration is a hard cut onto it (R62.3).
        seedDirector()
        direct(.programStarted)
        startAutoSwitchTimer()
        syncProgramPreview()
        cameraSetupChanged()   // the picture is current before the program draws it
        secondCamera.want(.program, target: made)   // R66.3
        zoomChatClient.onActiveAudio = { [weak self] ids in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let program = self.program else { return }
                    let me = self.zoomChatClient.myUserID
                    program.noteActiveSpeakers(ids.map { $0 == me ? SpeakerDwell.owner : $0 })
                }
            }
        }
    }

    /// With the stage: the people feed off, the program let go, every choice back to its default.
    func tearDownProgram() {
        stopDirectorFeed()
        secondCamera.letGo(.program)   // R66.3
        reportWifiCameraInUse(false)
        zoomChatClient.onActiveAudio = nil
        zoomChatClient.roomEvents.onReaction = nil
        RoomScreen.setProgram(nil)
        program?.stop()
        program = nil
        syncProgramPreview()
        programPeople = ProgramPeople()
        autoSwitchTimer?.invalidate()
        autoSwitchTimer = nil
        direct(.programStopped)
        pendingShotReason = nil
        shareEndWatch = ShareEndRules.Watch()
        lastRemoteShare = false
        shotChoices = ShotChoices()
        directorPanelOpen = false
        tearDownChannels()
    }

    /// R38.3: "Start recordings here" on a look card.
    /// R110: a pick by hand: the director hears it first (so a repeat pick of the saved scene still counts, and it wins over
    /// following my share), then the saved id follows (its own event is then a repeat).
    func startRecordingsHere(_ id: String) {
        direct(.startingScenePicked(id))
        startingSceneID = id
    }

    /// R110, R115.2: THE answer to "what does the recording start on" (id and name), as the director will start it, or as it
    /// will once a program is up: what the Recording panel selects and says, the preview's words, Settings' "Starts here" and
    /// the arranger's scene all read it. Scenes off and Record mode answer too (their own start, not the saved scene).
    var recordingStart: RecordingStartRules.Start { recordingStart(for: sessionMode) }

    /// The same for a given kind of session: Settings' "Starts here" is about meetings whichever tab Home is on.
    func recordingStart(for session: SessionMode) -> RecordingStartRules.Start {
        RecordingStartRules.start(session: session, scenesOn: studioOn, startingSceneID: startingSceneID,
                                  followsMyShare: program != nil && director.startFollowsMyShare, library: shotLibrary)
    }

    /// R115.1: THE answer to "does the recording start by itself with the meeting". The notch's Recording step, the start
    /// plan and Home's tile and panel read it, whatever the Scenes switch says.
    var recordingStartsWithMeeting: Bool {
        RecordingStartRules.startsWithMeeting(autoRecord: autoRecordOnStart, session: sessionMode)
    }

    /// R115.3: THE answer to "where is the recording up to": every surface words it from this one value.
    var recordingPhase: RecordingPhase {
        RecordingPhase(recording: isRecording, paused: isRecordingPaused, saving: isSavingRecording, countdown: recordingCountdown != nil)
    }

    // MARK: Choices (any time, mid-meeting and mid-take, R12.4)

    /// R65.2: the one way anything reaches the recording's shot. The event goes to the director; the Decision it returns (if any) is
    /// applied here and nowhere else: through the one configuration (R62.3). `transition` is the switcher's choice (R35.4: Cut is
    /// instant, Fade is 0.5 s); nil is every other change, which keeps the 0.3 s fade the Fades switch turns off.
    @discardableResult
    func direct(_ event: ProgramDirector.Event) -> ProgramDirector.Decision? {
        let decision = director.handle(event)
        if directorState != director.state { directorState = director.state }
        guard let decision else { return nil }
        // R120: what the recording picture shows and why, so a report of a missing screen can be read from the log.
        log("The recording picture shows \(decision.shot.label)\(decision.reason.map { " (\($0))" } ?? "")"
            + " [sharing: \(director.state.ownerSharing), in my video: \(director.state.screenInMyVideo),"
            + " picked while sharing: \(director.state.startPickedWhileSharing)].")
        pendingShotReason = decision.reason.map { (decision.shot, $0) }
        applyProgramConfiguration(transition: decision.transition)
        syncDirectorFeed()
        return decision
    }

    /// The settings the director follows, as they are now. Sent when a program is made: the director keeps no copy of its own.
    private func seedDirector() {
        direct(.modeChanged(sessionMode))
        direct(.scenesSwitched(studioOn))
        direct(.startingSceneChanged(startingSceneID))
        direct(.libraryChanged(shotLibrary))
        direct(.arrangementChanged(recordArrangement))
        direct(.comboChanged(recordCombo))
        direct(.ownerShareChanged(on: ownShareStatus.screenIsChosen))
        direct(.screenInMyVideoChanged(screenInMyVideo))
        direct(.sessionChanged(meetingLive: phase.isInMeeting))
    }

    /// R80: my own screen on or off, as the share chosen says. The director ignores a repeat. Sent when the share changes, when
    /// a session phase changes and twice a second, so no path can miss it.
    func syncOwnerShareToDirector() {
        guard program != nil else { return }
        direct(.ownerShareChanged(on: myScreenIsOn))
        direct(.screenInMyVideoChanged(screenInMyVideo))
    }

    /// R120: the meeting's video is the scene (In my video) and a screen is chosen, so the scene must carry the screen.
    var screenInMyVideo: Bool {
        ownShareStatus.screenIsChosen && ShareDeliveryRules.meetingSeesProgram(shareDeliveryState)
    }

    func sendStartingScene() { direct(.startingSceneChanged(startingSceneID)) }

    func sendRecordCombo() { direct(.comboChanged(recordCombo)) }

    /// R65.1: the session mode follows Home's switch while nothing runs and is held through the session and its takes.
    func syncSessionMode() {
        if phase.isStopping { return }
        let next: SessionMode
        if phase.isRecordMode { next = .record }
        else if phase.isSessionUp { next = .meeting }
        else { next = meetingMode.isRecordStyle ? .record : .meeting }
        if sessionMode != next { sessionMode = next }
    }

    /// The panel's and the keys' cuts.
    func sendCut(_ request: ProgramDirector.CutRequest) {
        direct(.cutRequested(request, now: ProcessInfo.processInfo.systemUptime))
    }

    /// The Share + camera corner chosen in the panel (R20.3): remembered, and applied to the scene on air.
    func setShotCorner(_ corner: Corner) {
        var choices = RecordingPanelRules.choices(shotChoices, showing: shot)
        choices.corner = corner
        shotChoices = choices
        if let live = RecordingPanelRules.cornered(live: shot, corner: corner) { sendCut(.refine(live)) }
    }

    // MARK: Automatic switching (R65.5)

    private func startAutoSwitchTimer() {
        guard autoSwitchTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoSwitchTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoSwitchTimer = timer
    }

    /// Twice a second while a program exists: the room as it is now, for the switcher's automatic parts.
    private func autoSwitchTick() {
        guard program != nil else { return }
        syncOwnerShareToDirector()
        direct(.autoTick(directorRoom(), now: ProcessInfo.processInfo.systemUptime))
    }

    /// Who is here, who shares, and the choices the tiles need. Someone else's share, or the owner's own screen while it runs.
    private func directorRoom() -> DirectorRoom {
        let roster = zoomChatClient.meetingRoster()
        let others = roster.filter { !$0.isMyself }.map { PanelPerson(id: $0.id, name: $0.name, cameraOn: $0.videoOn) }
        let ownerName = roster.first(where: \.isMyself)?.name ?? "You"
        let choices = RecordingPanelRules.choices(shotChoices, showing: shot)
        // R115.4: the chat and reactions the program draws (a Record take has neither), so a tile never counts them as on.
        let overlays = RecordModeRules.overlays(overlaySettings, mode: sessionMode)
        var share: ShotTileRules.Share?
        if sessionMode == .record {
            // R36.3: with no meeting, your own screen is the share while you share it (Screen + Camera 1).
            share = ownShareStatus.screenIsChosen ? .init(sharerID: SpeakerDwell.owner) : nil
        } else if let theirs = zoomChatClient.shareViewer.current {
            share = .init(sharerID: theirs.userID)
        } else if myScreenIsOn {
            share = .init(sharerID: SpeakerDwell.owner)
        }
        return DirectorRoom(others: others, owner: PanelPerson(id: SpeakerDwell.owner, name: ownerName, cameraOn: !cameraIsOff),
                            share: share, recentSpeakers: program?.recentSpeakerIDs ?? [],
                            corner: choices.corner, widthFraction: choices.widthFraction,
                            chatOn: overlays.chatOn, reactionsOn: overlays.reactionsOn)
    }

    func setDirectorFades(_ on: Bool) {
        directorFades = on
        applyProgramConfiguration()
    }

    /// What Zoom gets (R29). The camera channel always carries the plain camera (`ChannelCompositor.cameraOnly`),
    /// never the Stage or the program; a share channel carries the screen while the person shares
    /// (`ChannelRules.plan`). The recorder always takes the program (`DirectorRules.recorderSource`), set when it is made.
    func applyMeetingFeed() {
        guard let stage else { return }
        // No camera-only picture (graphics refused) means no video, never the Stage in its place (R29.1). The sender holds one
        // switch that carries the plain camera, or the program with In my video (R69.4); swapping never touches the sender.
        let source = meetingVideoSource(for: stage)
        if let source { syncMeetingVideo(source) }
        zoomChatClient.useStageVideo(source)
        syncShareChannel(channelPlan)
    }

    // MARK: The take's timeline (R15.1)

    func noteLayerShot(_ shot: Shot, speaker: UInt32?) {
        // R73: a scene is its design id; the people it is cast with are `people`. (Takes from before R73 wrote the old shot
        // names and a corner; nothing reads those back, the layout timeline carries what was drawn.)
        var fields: [String: LayerValue] = [
            "shot": .string(shot.design.id),
            "label": .string(shot.label),
            "people": .array(shot.people.map { .number(Double($0)) }),
            "design": .string(shot.design.id),
        ]
        if let place = shot.cornerCamera {
            fields["corner"] = .string(place.corner.rawValue)
            fields["widthFraction"] = .number(place.widthFraction)
        }
        if shot.followsSpeaker, let speaker {
            fields["speaker"] = speaker == SpeakerDwell.owner ? .string("owner") : .number(Double(speaker))
        }
        if let pending = pendingShotReason, pending.shot == shot {
            fields["reason"] = .string(pending.reason)   // R30.8
            pendingShotReason = nil
        }
        recorder?.noteLayerEvent("shot", fields)
    }

    // MARK: Zoom's people feed (R12.5)

    /// Runs while the live shot, the open panel or the backup (not built yet) needs it.
    func syncDirectorFeed() {
        guard program != nil else { stopDirectorFeed(); refreshRecordPermission(); return }
        let needed = DirectorRules.needsPeopleFeed(shot: shot, panelOpen: directorPanelOpen, backupOn: false)
        guard needed else { stopDirectorFeed(); refreshRecordPermission(); return }
        // R16.1, R16.3: as a participant the feed waits for the host; it starts when the rules allow.
        refreshRecordPermission()
        guard recordPermission.feedsMayRun else { stopDirectorFeed(); return }
        if directorTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.directorTick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            directorTimer = timer
        }
        directorTick()
    }

    private func stopDirectorFeed() {
        directorTimer?.invalidate()
        directorTimer = nil
        if let token = directorFeedToken {
            zoomChatClient.peopleFeed.removeListener(token)
            directorFeedToken = nil
        }
        program?.clearPeople()
    }

    /// Follows the roster: who to subscribe, who has a camera on, what they are called.
    private func directorTick() {
        guard let program else { return }
        let roster = zoomChatClient.meetingRoster()
        let feed = zoomChatClient.peopleFeed
        guard !roster.isEmpty else {
            if let token = directorFeedToken {
                feed.removeListener(token)
                directorFeedToken = nil
                program.clearPeople()
            }
            return
        }
        // The feed may have been stopped under us (the meeting ended): listen again.
        if directorFeedToken.map({ feed.hasListener($0) }) != true {
            var mine = ZoomPeopleVideoFeed.Listener()
            mine.onFrame = { [weak program] frame in program?.offer(frame) }
            directorFeedToken = feed.addListener(mine)
        }
        let others = roster.filter { !$0.isMyself }
        // R28.3: ask Zoom who shares, not only wait for its event (a share whose event never came is still found).
        zoomChatClient.shareViewer.reconcile()
        feed.sync(people: others.map(\.id), shareSourceID: zoomChatClient.shareViewer.current?.sourceID,
                  cameraOn: Set(others.filter(\.videoOn).map(\.id)))
        let theirShare = zoomChatClient.shareViewer.current?.userID
        programPeople = ProgramPeople(
            ownerName: roster.first(where: \.isMyself)?.name ?? "You",
            names: Dictionary(others.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
            onCamera: others.filter(\.videoOn).map(\.id),
            sharer: theirShare ?? (myScreenIsOn ? SpeakerDwell.owner : nil))
        applyProgramConfiguration()
    }

    /// R111: THE answer to "is my own screen on the recording": a share is chosen and the program draws it from this Mac's
    /// capture, whatever Zoom reports (its own-share event can lag, fail or, with In my video, never come). The director's
    /// follow (R80), the Recording panel's Share + camera row and the program's sharer all read this one value; before, the
    /// follow read the share chosen while the row and the sharer waited for Zoom, so Share + camera went on air drawn as Me
    /// and its row said "Needs a shared screen" while the owner shared. R114.3: it derives from `ownShareStatus` (a screen is
    /// chosen, however the meeting gets it, even after Zoom ended or refused the share: the recording still has it).
    var myScreenIsOn: Bool { program != nil && ownShareStatus.screenIsChosen }

    // MARK: Share Nothing (R11)

    /// Choosing Nothing brings the Meeting window up when the meeting is on the Bar; it then stays
    /// (`move` refuses a collapse). Choosing a screen again lifts that, and today's rule stands.
    /// Nothing is picked from the same share menu as any other share, at any time (R11.3): that menu
    /// (`PresentMenuSpec`, "Just my camera") only greys it when there is no camera to show.
    func applyShareNothingSurface(old: ShareTarget, new: ShareTarget) {
        guard new.sharesNothing, !old.sharesNothing, MeetingSurfaceOwner.isLive, meetingSize == .bar else { return }
        expandMeetingFromBar()
    }
}
