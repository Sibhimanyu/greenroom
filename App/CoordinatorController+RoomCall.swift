//
//  CoordinatorController+RoomCall.swift
//  Greenroom Rooms
//
//  An open room gains a call and loses it, without its picture closing (plans/rooms/briefs/step9-design.md, 2 and 7).
//  Both directions go through `turnRoom(intoCall:)`: the same stage, program, recorder, take and folder; only the
//  meeting is new or gone. The order of adding, and its undoing, is `RoomAttach`'s. Everything is behind `roomIsOpen`.
//
import Foundation

@MainActor
private enum RoomCallState {
    static var adding: Task<Void, Never>?
    static var meeting: ZoomServerToServerClient.CreatedMeeting?
    /// The room that is opening has been got ready (or is being).
    static var prepared = false
    static var early: [Task<Void, Never>] = []
    /// When the call was asked for.
    static var asked: Date?
}

extension CoordinatorController: RoomAttachHost {

    var roomIsAddingCall: Bool { RoomCallState.adding != nil }

    /// Guests come into the open room. `done` hears nil once they can, else why the call could not be made; the room
    /// is then as it was.
    func addCallToRoom(done: @escaping (String?) -> Void) {
        guard !roomIsAddingCall, attachStillWanted else { return }
        loadSecretsIfNeeded()
        // A Record session holds a layout it arranges nothing with; a meeting would open its chat window from it.
        releaseSessionLayout()
        RoomCallState.asked = Date()
        log("Room call: asked for.")
        RoomCallState.adding = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await RoomAttach.run(self)
            RoomCallState.adding = nil
            RoomCallState.meeting = nil
            // The next join reads the meeting again; the host key and the recording setting stay for a while.
            self.endRoomCallPrep(cancel: false)
            self.objectWillChange.send()
            switch outcome {
            case .attached:
                self.logRoomCall("in the call, from asking", since: RoomCallState.asked)
                done(nil)
            case .failed(let why):
                self.log("Participants couldn\u{2019}t be added: \(why)")
                done(why)
            case .abandoned:
                // Given up by itself with the room still here: the room says so, it is not left "joining".
                if !Task.isCancelled && self.roomIsOpen && !self.isStopping {
                    done(RoomAttach.CallLost().localizedDescription)
                }
            }
        }
        objectWillChange.send()
    }

    /// The room is closing while guests were still being added.
    func abandonAddingCall() {
        endRoomCallPrep(cancel: true)
        guard let task = RoomCallState.adding else { return }
        task.cancel()
        zoomChatClient.abandonPendingCallbacks()
    }

    // MARK: Got ready early

    /// Once for each opening: reads and the call software\u{2019}s own setup, side by side with the room\u{2019}s picture.
    /// No meeting is made, changed or started, and nothing is said on screen.
    func prepareRoomCall() {
        guard roomIsOpen, !roomIsCall, !roomIsAddingCall, !isStopping, !RoomCallState.prepared,
              NetworkPathWatch.shared.isOnline else { return }
        RoomCallState.prepared = true
        log("Room call: getting ready while the room opens.")
        startRoomCallReads()
    }

    /// The room is closing, or its participants were turned off, before the call was asked for.
    func forgetRoomCallPrep() {
        guard RoomCallState.prepared, !roomIsAddingCall else { return }
        endRoomCallPrep(cancel: true)
    }

    /// A join is over, a room is closing or another opening: what was got ready is this one\u{2019}s no longer.
    func endRoomCallPrep(cancel: Bool) {
        if cancel { RoomCallState.early.forEach { $0.cancel() } }
        RoomCallState.early = []
        RoomCallState.prepared = false
        forgetRoomCallReads(cancel: cancel)
    }

    private func startRoomCallReads() {
        RoomCallState.early.append(Task { @MainActor [weak self] in await self?.readRoomCallAhead() })
        RoomCallState.early.append(Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, let signer = try? self.zoomSDKSigner() else { return }
            let began = Date()
            // Its failure is met again, and said, by the join.
            try? await self.ensureZoomSDKReady(signer: signer)
            self.logRoomCall("call software ready", since: began)
        })
    }

    private func logRoomCall(_ step: String, since began: Date?) {
        if let began { log(RoomCallTiming.took(step, Date().timeIntervalSince(began))) }
    }

    // MARK: RoomAttachHost

    var attachStillWanted: Bool {
        roomIsOpen && !roomIsCall && !isStopping && phase.recordOnlyActive && !phase.isRunning
            && !(RoomCallState.adding?.isCancelled ?? false)
    }

    func createCallMeeting() async throws {
        callBegins()
        let began = Date()
        // After a drop the SDK may still be letting go of the last connection: a start before it has is refused.
        await zoomChatClient.awaitMeetingClosed(timeout: 5)
        logRoomCall("last call let go", since: began)
        // Everything independent is asked at once; what follows picks the answers up in its own order, so a refusal
        // still comes before anything is started.
        startRoomCallReads()
        async let recording: Void = ensureRoomLocalRecording()
        let meeting = try await prepareRoomMeeting()
        RoomCallState.meeting = meeting
        await recording
        // It writes to the meeting it is given, and the personal meeting is never written to.
        if !isRoomPersonalMeeting(meeting.number) { await ensureRoomHostVideo(meetingNumber: meeting.number) }
        logRoomCall("meeting got ready", since: began)
    }

    func joinCallMeeting() async throws {
        guard let meeting = RoomCallState.meeting else { throw RoomAttach.CallLost() }
        let began = Date()
        applyMeetingFeed()   // the plain camera, in place before the meeting opens
        joiningRoomMeeting(meeting.number)
        defer { if zoomChatClient.isJoined { gotIntoRoomMeeting() } }
        do {
            do {
                try await hostAllInOne(meeting: meeting)
            } catch let error as ZoomMeetingSDKError where error.isMeetingGone {
                markRoomLinkRefused()
                let other = try await prepareRoomMeeting()
                joiningRoomMeeting(other.number)
                try await hostAllInOne(meeting: other)
            }
        } catch {
            forgetRoomHostKey()   // it may be why
            throw error
        }
        logRoomCall("joined", since: began)
    }

    var callMeetingIsUp: Bool { zoomChatClient.isJoined }

    var takeIsBetweenStates: Bool { recordingCountdown != nil || takeBusy || isSavingRecording }

    func pauseForTake() async { try? await Task.sleep(nanoseconds: 200_000_000) }

    func becomeCall() {
        turnRoom(intoCall: true)
        applyMeetingFeed()
        syncDirectorFeed()
        bringGuestsIntoTheTake()
    }

    func leaveCallMeeting() {
        leaveAndEndMeeting()   // ends it only if this Mac got into it
        letGoOfTheCall()
        callEnded()   // after `leaveAndEndMeeting`, which needs to know whose meeting it was
        letGoOfRoomMeeting(ended: false)
    }

    // MARK: The call ended and the room did not

    /// The network, the time limit or somebody elsewhere ended the meeting: the room and its take carry on.
    func roomCallDropped() {
        guard roomIsOpen, roomIsCall, phase.isMeetingFullyLive, !isStopping else { return }
        log("The call ended without the room being closed. The room carries on without participants.")
        haltMeetingAudio()
        // Read while still in the call. Only ever set here: you let it go by starting your video or camera.
        if callFacts.holdsVideoOff(videoStopped: videoStopped,
                                   ruleWantsVideo: ShareDeliveryRules.zoomVideoShouldBeOn(shareDeliveryState)) {
            roomVideoHeldOff = true
        }
        callEnded()
        // Only left, never ended: it may be running on the host's other device, with guests waiting in it.
        zoomChatClient.leaveWithoutEnding()
        letGoOfTheCall()
        letGoOfRoomMeeting(ended: false)   // still ours to rejoin
        turnRoom(intoCall: false)
        program?.clearPeople()
        roomReading = RoomReading()
        syncDirectorFeed()
        syncProgramInputs(tick: true)
        // The Stage's layout has the screen only when it is asked to.
        if !shareTarget.sharesNothing {
            setStageScreenOn(true)
            RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
        }
        if !isRecording { closeRoomQuestions() }
        noteRoomCallEnded()
    }

    private func letGoOfTheCall() {
        tearDownChannels()
        zoomChatClient.useStageVideo(nil)
        zoomChatClient.releaseCustomUIVideo()
        dropMeetingControls()
        zoomChatBridge.reset()
    }

    // MARK: Both directions

    /// The one place the open room changes between alone and in a call.
    private func turnRoom(intoCall: Bool) {
        disarmExit()
        // Set before the phase changes, so the session's mode goes straight from one to the other.
        meetingMode = intoCall ? .create : .stage
        RoomSettingsSnapshot.mark(["meetingMode"], in: defaults)
        meetingShareDelivery = intoCall ? roomShareDelivery : nil
        roomIsCall = intoCall
        apply(intoCall ? .recordBecameMeeting : .meetingBecameRecord)
        // The shape preview is Home's, which Rooms never shows: kept attached for the studio it drew a picture and a
        // camera mask on every frame of the call, for nobody.
        preview.studioWants = !intoCall && !RoomsSurface.isOn
        soundTake.meetingLive = intoCall
        soundTake.recordOnly = !intoCall
        refreshSoundRoutes()
        if intoCall { ensureMeetingControls(); tellCallTheSpeaker(); tellCallWhoShares() }
    }

    /// A take that was rolling before the call has no lane for the guests yet: it is opened now, and only now, so a
    /// take no guest joins is exactly what it always was. A take from before a drop has its lane; only the meeting's
    /// sound is started again.
    private func bringGuestsIntoTheTake() {
        guard isRecording, soundTake.includeMeetingAudio, let recorder else { return }
        if saveChatWithRecording { recorder.openChatLog() }
        recorder.openMeetingLane()
        refreshSoundRoutes()
        startMeetingAudio(for: recorder)
    }
}
