//
//  CoordinatorController+Director.swift
//  Greenroom
//
//  The coordinator's half of the recording director (docs/specs/studio-recording.md,
//  P6): it owns the `ProgramCompositor`, feeds the recorder from it, runs Zoom's people
//  feed only while it is needed, and keeps the Meeting window up while the share is
//  Nothing. The panel itself is P7; it reads the published state (`shot`, `shotChoices`,
//  `directorPanelOpen`) and calls `setShot`.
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
        // R24.1: a meeting starts on the saved starting shot (My stage until chosen).
        // R24.1, R36.3: a meeting starts on the saved starting shot; a Record take on the one that fits with nobody else there.
        shot = startingShotNow()
        // R62.3: every setting (shot, camera shape, overlays, fades, arrangement, names) goes in as one configuration; the
        // first is a hard cut onto the starting shot.
        applyProgramConfiguration(transition: .cut)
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
        shot = .myStage
        switcher = SwitcherRules.fresh
        pendingShotReason = nil
        shareEndWatch = ShareEndRules.Watch()
        lastRemoteShare = false
        shotChoices = ShotChoices()
        directorPanelOpen = false
        tearDownChannels()
    }

    /// R38.3: the first shot of a meeting or take: the "Starts here" look (a deleted one falls back to the starting shot).
    func startingShotNow() -> Shot {
        if phase.isRecordMode { return recordShotNow() }   // R61: a Record take is the arrangement of its pieces, not a scene
        guard studioOn else { return StudioSwitchRules.scenesOffShot(recordMode: phase.isRecordMode) }   // R41.2, R60.8
        return StartingLookRules.shot(savedID: startingLookID, startingShot: startingShot, library: shotLibrary, recordMode: phase.isRecordMode)
    }

    /// R38.3: "Start recordings here" on a look card.
    func startRecordingsHere(_ id: String) {
        let choice = StartingLookRules.choice(for: id, library: shotLibrary)
        if let shot = choice.startingShot { startingShot = shot }
        startingLookID = choice.lookID
    }

    // MARK: Choices (any time, mid-meeting and mid-take, R12.4)

    /// `transition` is the switcher's choice (R35.4: Cut is instant, Fade is 0.5 s); nil is every other change (the
    /// share ended, a saved design, the starting shot), which keeps the 0.3 s fade the Fades switch turns off.
    func setShot(_ requested: Shot, reason: String? = nil, transition: SwitcherTransition? = nil) {
        // R61: Record mode ignores scenes and the Scenes switch: the take is always the arrangement.
        let next = phase.isRecordMode ? recordShotNow() : StudioSwitchRules.effective(requested, studioOn: studioOn, recordMode: false)   // R41.2, R60.8: with the studio off, Share + camera (Me when nobody shares)
        pendingShotReason = reason.map { (next, $0) }
        shot = next
        switcher = SwitcherRules.programChanged(to: next, in: switcher)
        applyProgramConfiguration(transition: transition)   // R62.3
        syncDirectorFeed()
        syncCamera2()
    }

    // MARK: Shot designs (R33)

    /// Saves a design from the shot editor. A shot that is live on the recording changes only now (R33.5): the
    /// program gets the saved design, never a half-edited one.
    func saveShotDesign(_ design: ShotDesign) {
        var library = shotLibrary
        library.save(design)
        shotLibrary = library
        let saved = library.design(design.id) ?? design
        let live = ShotLibrary.liveShot(afterSaving: saved, live: shot)
        if live != shot { setShot(live, reason: "edited") }
    }

    /// Deleting the shot that is on air cuts to My stage and says so in the log (R33.4).
    func deleteShotDesign(_ id: String) {
        var library = shotLibrary
        guard library.delete(id) else { return }
        shotLibrary = library
        let next = ShotLibrary.shotAfterRemoving(id, live: shot)
        if next != shot {
            log("The look on the recording was deleted; the program went back to Me.")
            setShot(next, reason: "deleted")
        }
    }

    /// R41.5: the inline editor's every edit, and the strip's reorder, duplicate and delete, and Settings undo, all end here: the
    /// whole library is replaced, and the scene on air follows its saved version (or cuts to My stage if it is gone).
    func replaceShotLibrary(_ library: ShotLibrary) {
        guard library != shotLibrary else { return }
        shotLibrary = library
        let next = StudioSwitchRules.shotAfterReplacing(live: shot, in: library)
        if next != shot {
            if case .design = shot, library.design({ if case .design(let d) = shot { return d.id } else { return "" } }()) == nil {
                log("The scene on the recording was deleted; the program went back to Me.")
            }
            setShot(next, reason: "edited")
        }
    }

    /// R41.1: "Reset to defaults": the built-in scenes in the built-in order, the recording starts on My stage.
    func resetStudioScenes() {
        replaceShotLibrary(ShotLibrary())
        startingLookID = ""
        startingShot = .myStage
    }

    func resetShotDesign(_ id: String) {
        var library = shotLibrary
        guard library.reset(id) else { return }
        shotLibrary = library
        if let back = library.design(id) {
            let live = ShotLibrary.liveShot(afterSaving: back, live: shot)
            if live != shot { setShot(live, reason: "reset") }
        }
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
        // No camera-only picture (graphics refused) means no video, never the Stage in its place (R29.1).
        zoomChatClient.useStageVideo(channelCompositor(.cameraOnly, for: stage))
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
            sharer: theirShare ?? (!shareTarget.sharesNothing && zoomChatClient.shareViewer.selfSharing ? SpeakerDwell.owner : nil))
        applyProgramConfiguration()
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
