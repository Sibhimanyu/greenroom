//
//  CoordinatorController+Director.swift
//  Greenroom
//
//  The coordinator's half of the recording director (docs/specs/studio-recording.md,
//  P6): it owns the `ProgramCompositor`, feeds the recorder from it, runs Zoom's people
//  feed only while it is needed, and keeps the Meeting window up while the share is
//  Nothing. The panel itself is P7; it reads the published `directorState` and sends cuts through `sendCut`.
//  R65, R123: the shot is decided by one pure `ProgramDirector`. `makeProgramInputs()` builds the one snapshot it follows;
//  `syncProgramInputs(tick:)` hands it over (on the 0.5 s tick and at once when any input changes) and `direct(_:)` sends the
//  few events that remain; both apply the Decision through `applyDecision`.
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
        RoomScreen.setProgram(made)   // R54: the audience screen draws from the program while it exists
        wireChannelEvents()
        wireOverlays(to: made)
        stage.onSharedWindowClosed = { [weak self] in self?.sharedWindowClosed() }
        stage.onScreenStoppedByUser = { [weak self] in MainActor.assumeIsolated { self?.screenStoppedBySystem() == true } }
        // R65.2: every setting goes in, then the program starts: the director decides the first shot (R24.1, R36.3, R38.3)
        // and the first configuration is a hard cut onto it (R62.3).
        readRoom()
        let first = makeProgramInputs()
        programInputs = first
        _ = director.update(first, now: ProcessInfo.processInfo.systemUptime)   // the settings go in before the program starts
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
                    let empty = program.noteActiveSpeakers(ids.map { $0 == me ? SpeakerDwell.owner : $0 })
                    if empty, RoomsSurface.isOn, self.roomIsOpen {
                        let lists = program.talkingLists
                        self.log("Talking: an empty list arrived (\(lists.empty) empty of \(lists.all)).")
                    }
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
        PresentationFeed.shared.setRoomOwnsCards(roomIsOpen)   // the feed outlives a room
        syncProgramPreview()
        programInputs = ProgramInputs()
        roomReading = RoomReading()
        autoSwitchTimer?.invalidate()
        autoSwitchTimer = nil
        direct(.programStopped)
        pendingShotReason = nil
        lastRemoteShare = false
        shotChoices = ShotChoices()
        directorPanelOpen = false
        everyoneHidden = []   // R141: for this meeting only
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
        // A room records when its own switch says so.
        !roomIsOpen && RecordingStartRules.startsWithMeeting(autoRecord: autoRecordOnStart, session: sessionMode)
    }

    /// R115.3: THE answer to "where is the recording up to": every surface words it from this one value.
    var recordingPhase: RecordingPhase {
        RecordingPhase(recording: isRecording, paused: isRecordingPaused, saving: isSavingRecording, countdown: recordingCountdown != nil)
    }

    // MARK: Choices (any time, mid-meeting and mid-take, R12.4)

    /// R65.2: the few events that remain (R123): a program started or stopped, a starting scene picked, a cut, a take started. The
    /// Decision the director returns (if any) is applied by `applyDecision`, the one place that does.
    @discardableResult
    func direct(_ event: ProgramDirector.Event) -> ProgramDirector.Decision? {
        let decision = director.handle(event)
        return applyDecision(decision)
    }

    /// R123: THE one way the director learns anything else. Builds the snapshot of the program inputs and hands it over; the
    /// director compares it with the last. `tick` is the 0.5 s clock (it reads Zoom's roster and shares afresh and runs the
    /// switcher's automatic parts); without it the last reading of Zoom is reused, so a setting change shows at once.
    func syncProgramInputs(tick: Bool = false) {
        guard program != nil else { applyProgramConfiguration(); return }
        syncRoomCards()
        if tick { readRoom() }
        let inputs = makeProgramInputs()
        let changed = inputs != programInputs
        programInputs = inputs
        guard changed || tick else { applyProgramConfiguration(); return }
        let now = ProcessInfo.processInfo.systemUptime
        var decision = director.update(inputs, now: now)
        if tick, let ticked = director.handle(.tick(now: now)) { decision = ticked }
        if applyDecision(decision) == nil { applyProgramConfiguration() }
        if tick { syncPeopleFeed(inputs.room) }
    }

    /// Publishes the director's state and, for a Decision, logs it and gives it to the program through the one configuration.
    @discardableResult
    private func applyDecision(_ decision: ProgramDirector.Decision?) -> ProgramDirector.Decision? {
        if directorState != director.state { directorState = director.state }
        guard let decision else { return nil }
        // R120: what the recording picture shows and why, so a report of a missing screen can be read from the log.
        log("The recording picture shows \(decision.shot.label)\(decision.reason.map { " (\($0))" } ?? "")"
            + " [sharing: \(director.state.ownerSharing), in my video: \(director.state.screenInMyVideo),"
            + " picked while sharing: \(director.state.startPickedWhileSharing)].")
        if decision.reason == ShareEndRules.timelineReason { log(ShareEndRules.logLine(to: decision.shot)) }   // R30.8
        pendingShotReason = decision.reason.map { (decision.shot, $0) }
        applyProgramConfiguration(transition: decision.transition)
        syncDirectorFeed()
        return decision
    }

    /// R120: the meeting's video is the scene (In my video) and a screen is chosen, so the scene must carry the screen.
    var screenInMyVideo: Bool {
        ownShareStatus.screenIsChosen && ShareDeliveryRules.meetingSeesProgram(shareDeliveryState)
    }

    /// R65.1: the session mode follows Home's switch while nothing runs and is held through the session and its takes.
    /// THE one place `meetingMode` (Home's tab) becomes a `SessionMode`; everything else reads `sessionMode` (stage-mode S2.6).
    func syncSessionMode() {
        if phase.isStopping { return }
        let chosen: SessionMode = meetingMode == .stage ? .stage : meetingMode.isRecordStyle ? .record : .meeting
        let next: SessionMode
        if phase.isRecordMode { next = chosen.takesTheRecordPath ? chosen : .record }
        else if phase.isSessionUp { next = .meeting }
        else { next = chosen }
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

    /// Twice a second while a program exists: the one clock (R123).
    private func autoSwitchTick() {
        guard program != nil else { return }
        syncProgramInputs(tick: true)
    }

    /// R123: asks Zoom who is here and who shares, once (the share viewer is reconciled first). Only the tick asks; a change of
    /// a setting reuses this reading.
    private func readRoom() {
        roomReading = RoomReading.read(ZoomRoomAdapter(client: zoomChatClient), mode: sessionMode)
    }

    /// R123: THE one place the director's snapshot is built, from the coordinator's settings and the last reading of Zoom.
    /// The Room in it holds who is here, speaking and sharing; my own screen is `ownShareStatus.screenIsChosen` (R114.3), the
    /// one answer to "is my screen on" (R111): a share is chosen and the program draws it from this Mac's capture, whatever
    /// Zoom reports (its own-share event can lag, fail or, with In my video, never come).
    func makeProgramInputs() -> ProgramInputs {
        let choices = RecordingPanelRules.choices(shotChoices, showing: shot)
        var facts = RoomFacts()
        facts.mode = sessionMode
        facts.ownScreenChosen = ownShareStatus.screenIsChosen
        facts.ownerCameraOn = !cameraIsOff
        facts.faces = roomIsOpen ? roomFaces : nil
        facts.overlaySettings = overlaySettings
        facts.recentSpeakers = program?.recentSpeakerIDs ?? []
        facts.hidden = everyoneHidden
        facts.directGuests = oneLinkMembers
        facts.directShare = oneLinkShare
        facts.corner = choices.corner
        facts.widthFraction = choices.widthFraction
        facts.sharePictureArrived = program?.sharePictureArrived ?? false
        var inputs = ProgramInputs()
        inputs.mode = sessionMode
        inputs.meetingLive = phase.isInMeeting
        inputs.scenesOn = studioOn
        inputs.startingSceneID = startingSceneID
        inputs.library = shotLibrary
        inputs.arrangement = recordArrangement
        inputs.combo = recordCombo
        inputs.stageLayout = sessionMode == .stage ? StageLayoutRules.design(roomLayoutShown) : nil
        inputs.screenInMyVideo = screenInMyVideo
        inputs.room = RoomRules.make(roomReading, facts)
        inputs.room.showsCameraOff = roomIsOpen && (roomIsCall || oneLinkGuestCount > 0)
        // Direct guests with no call: the Stage's layout gives way to the people.
        if inputs.stageLayout != nil, let people = oneLinkScene(screen: inputs.room.share != nil) { inputs.stageLayout = people }
        return inputs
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
        applyRoomFace(stage)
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
        let needed = RoomPeopleScreenDemand.wantsFeed
            || DirectorRules.needsPeopleFeed(shot: shot, panelOpen: directorPanelOpen, backupOn: false)
        guard needed else { stopDirectorFeed(); refreshRecordPermission(); return }
        // R16.1, R16.3: as a participant the feed waits for the host; it starts when the rules allow.
        refreshRecordPermission()
        guard recordPermission.feedsMayRun else { stopDirectorFeed(); return }
        directorFeedWanted = true
        syncPeopleFeed(programInputs.room)
    }

    private func stopDirectorFeed() {
        directorFeedWanted = false
        peopleFeedPlanner = PeopleFeedPlanner()
        if let token = directorFeedToken {
            zoomChatClient.peopleFeed.removeListener(token)
            directorFeedToken = nil
        }
        program?.clearPeople()
    }

    /// Follows the Room and what is drawn: who to subscribe and at what size (R142, `PeopleFeedRules`). Runs on the one
    /// 0.5 s clock while the feed is wanted.
    func syncPeopleFeed(_ room: Room) {
        guard directorFeedWanted, let program else { return }
        let feed = zoomChatClient.peopleFeed
        guard room.rosterKnown else {
            if let token = directorFeedToken {
                feed.removeListener(token)
                directorFeedToken = nil
                program.clearPeople()
                peopleFeedPlanner = PeopleFeedPlanner()
            }
            return
        }
        // The feed may have been stopped under us (the meeting ended): listen again.
        if directorFeedToken.map({ feed.hasListener($0) }) != true {
            var mine = ZoomPeopleVideoFeed.Listener()
            mine.onFrame = { [weak program] frame in program?.offer(frame) }
            directorFeedToken = feed.addListener(mine)
            peopleFeedPlanner = PeopleFeedPlanner()
        }
        let drawn = PeopleFeedRules.adding(RoomPeopleScreenDemand.next, to: program.peopleDemand(next: director.state.switcher.next))
        var plan = peopleFeedPlanner.plan(withoutDirectGuests(drawn),
                                          now: ProcessInfo.processInfo.systemUptime)
        // The rooms people screen draws from the same feed: each person once, at the larger of the two sizes.
        if RoomPeopleScreenDemand.isUp { plan = RoomPeopleScreenDemand.adding(to: plan, cameraOn: room.others.filter { $0.cameraOn && !GuestLinkRules.isDirect($0.id) }.map(\.id)) }
        if !RoomPeopleScreenDemand.drawn.isEmpty { plan = RoomPeopleScreenDemand.addingFaces(to: plan, faces: RoomPeopleScreenDemand.drawn, cameraOn: Set(room.others.filter { $0.cameraOn && !GuestLinkRules.isDirect($0.id) }.map(\.id))) }
        feed.sync(plan: plan, shareSourceID: room.shareSourceID,
                  cameraOn: Set(room.others.filter { $0.cameraOn && !GuestLinkRules.isDirect($0.id) }.map(\.id)),
                  summary: PeopleFeedRules.summary(plan, windowUnits: windowVideoUnits, share: room.shareSourceID != nil))
    }

    /// The shared units the Meeting window and the view windows hold now, for the log line only (R142).
    private var windowVideoUnits: Int {
        let meeting = zoomChatClient.meetingWindowVideoUsage(), views = zoomChatClient.viewVideo.liveUsage
        return VideoTier.allCases.reduce(0) { $0 + (meeting.count($1) + views.count($1)) * $1.sharedUnits }
    }

    // MARK: In Everyone (R141)

    /// Hides a person from Everyone boxes (or shows them again), for this meeting only.
    func setHiddenFromEveryone(_ id: UInt32, _ hidden: Bool) {
        if hidden { everyoneHidden.insert(id) } else { everyoneHidden.remove(id) }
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
