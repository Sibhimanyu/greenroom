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
    func startRecordingsHere(_ id: String) { startingSceneID = id }

    // MARK: Choices (any time, mid-meeting and mid-take, R12.4)

    /// R65.2: the one way anything reaches the recording's shot. The event goes to the director; the Decision it returns (if any) is
    /// applied here and nowhere else: through the one configuration (R62.3). `transition` is the switcher's choice (R35.4: Cut is
    /// instant, Fade is 0.5 s); nil is every other change, which keeps the 0.3 s fade the Fades switch turns off.
    @discardableResult
    func direct(_ event: ProgramDirector.Event) -> ProgramDirector.Decision? {
        let decision = director.handle(event)
        if directorState != director.state { directorState = director.state }
        guard let decision else { return nil }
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
        direct(.ownerShareChanged(on: !shareTarget.sharesNothing))
        direct(.sessionChanged(meetingLive: phase.isInMeeting))
    }

    /// R80: my own screen on or off, as the share chosen says. The director ignores a repeat. Sent when the share changes, when
    /// a session phase changes and twice a second, so no path can miss it.
    func syncOwnerShareToDirector() {
        guard program != nil else { return }
        direct(.ownerShareChanged(on: !shareTarget.sharesNothing))
    }

    func sendStartingScene() { direct(.startingSceneChanged(startingSceneID)) }

    func sendRecordCombo() { direct(.comboChanged(recordCombo)) }

    /// R65.1: the session mode follows Home's switch while nothing runs and is held through the session and its takes.
    func syncSessionMode() {
        if phase.isStopping { return }
        let next: SessionMode
        if phase.isRecordMode { next = .record }
        else if phase.isSessionUp { next = .meeting }
        else { next = meetingMode == .record ? .record : .meeting }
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
        var share: ShotTileRules.Share?
        if sessionMode == .record {
            // R36.3: with no meeting, your own screen is the share while you share it (Screen + Camera 1).
            share = shareTarget.sharesNothing ? nil : .init(sharerID: SpeakerDwell.owner)
        } else if let theirs = zoomChatClient.shareViewer.current {
            share = .init(sharerID: theirs.userID)
        } else if !shareTarget.sharesNothing && program != nil && ownerShareIsOnAir {
            share = .init(sharerID: SpeakerDwell.owner)
        }
        return DirectorRoom(others: others, owner: PanelPerson(id: SpeakerDwell.owner, name: ownerName, cameraOn: !cameraIsOff),
                            share: share, recentSpeakers: program?.recentSpeakerIDs ?? [],
                            corner: choices.corner, widthFraction: choices.widthFraction,
                            chatOn: overlaySettings.chatOn, reactionsOn: overlaySettings.reactionsOn)
    }

    // MARK: Shot designs (R33)

    /// Saves a design from the shot editor. A shot that is live on the recording changes only now (R33.5): the
    /// program gets the saved design, never a half-edited one. (The library's `didSet` tells the director.)
    func saveShotDesign(_ design: ShotDesign) {
        var library = shotLibrary
        library.save(design)
        shotLibrary = library
    }

    /// Deleting the shot that is on air cuts to My stage and says so in the log (R33.4).
    func deleteShotDesign(_ id: String) {
        var library = shotLibrary
        guard library.delete(id) else { return }
        if case .design(let d) = shot, d.id == id { log("The look on the recording was deleted; the program went back to Me.") }
        shotLibrary = library
    }

    /// R41.5: the inline editor's every edit, and the strip's reorder, duplicate and delete, and Settings undo, all end here: the
    /// whole library is replaced, and the scene on air follows its saved version (or cuts to My stage if it is gone).
    func replaceShotLibrary(_ library: ShotLibrary) {
        guard library != shotLibrary else { return }
        if case .design(let d) = shot, d.id != RecordArrangementRules.designID, library.design(d.id) == nil {
            log("The scene on the recording was deleted; the program went back to Me.")
        }
        shotLibrary = library
    }

    /// R41.1: "Reset to defaults": the built-in scenes in the built-in order, the recording starts on My stage.
    func resetStudioScenes() {
        replaceShotLibrary(ShotLibrary())
        startingSceneID = StartingScene.fallbackID
    }

    func resetShotDesign(_ id: String) {
        var library = shotLibrary
        guard library.reset(id) else { return }
        shotLibrary = library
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
        var fields: [String: LayerValue] = [
            "shot": .string(shot.timelineName),
            "label": .string(shot.label),
            "people": .array(shot.people.map { .number(Double($0)) }),
        ]
        if case .shareAndCamera(_, let corner, let fraction) = shot {
            fields["corner"] = .string(corner.rawValue)
            fields["widthFraction"] = .number(fraction)
        }
        if case .design(let d) = shot { fields["design"] = .string(d.id) }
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
            sharer: theirShare ?? (!shareTarget.sharesNothing && ownerShareIsOnAir ? SpeakerDwell.owner : nil))
        applyProgramConfiguration()
    }

    /// The owner's screen is on air in the meeting: Zoom reports our own share, or (R69) it is inside the video picture.
    var ownerShareIsOnAir: Bool {
        zoomChatClient.shareViewer.selfSharing || ShareDeliveryRules.wantsProgram(shareDeliveryState)
    }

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
