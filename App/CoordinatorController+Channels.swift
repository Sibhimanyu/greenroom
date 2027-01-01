//
//  CoordinatorController+Channels.swift
//  Greenroom
//
//  The coordinator's half of the one model (docs/specs/studio-recording.md, R29): Zoom always gets
//  the plain camera as video and, while the person shares, the screen as a separate Zoom share.
//  `ChannelRules.plan` decides; this file makes it so: it owns the two small compositors (camera
//  only, share plate), starts and stops the Zoom share channel, remembers a refusal, and says it once.
//
//  The share target and the meeting coming up end in `applyMeetingFeed`, which re-reads the plan.
//  Nothing restarts the meeting, and the camera is never touched by a share starting or stopping.
//
import Foundation

extension CoordinatorController {

    /// What the meeting should get as a share right now (the camera has no plan: it is always plain, R29.1).
    var channelPlan: ChannelRules.Plan {
        // R69.1: with In my video no Zoom share starts, so the plan sees "nothing to share".
        ChannelRules.plan(sharesNothing: !ShareDeliveryRules.startsZoomShare(shareDeliveryState), shareChannel: shareChannelState)
    }

    /// R69: what decides the video channel's source, the Zoom share and where the shared sound goes.
    var shareDeliveryState: ShareDeliveryRules.State {
        ShareDeliveryRules.State(delivery: shareDeliveryInUse, session: sessionMode,
                                 sharesNothing: shareTarget.sharesNothing, cameraOff: cameraIsOff, inMeeting: phase.isInMeeting,
                                 showsScene: roomSendsSceneToGuests || roomPictureLingers, soundInMicrophone: RoomsSurface.isOn)
    }

    /// R114.3: the display choice as it is captured: a saved display that is not plugged in falls back to the main display
    /// (`LocalDeviceResolver.resolveCaptureDisplay`), so the pop-out and the Present menu tick Automatic, not the absent one.
    var capturedDisplayChoice: String {
        LocalDeviceResolver.resolveCaptureDisplay(preferred: screenCaptureDisplayUUID).fellBack ? "" : screenCaptureDisplayUUID
    }

    /// R114.3: THE answer to "am I sharing right now" (`OwnShareStatus`): the chosen target, how the screen is delivered, the
    /// share channel and Zoom's own report of a share from this Mac, read as one.
    var ownShareStatus: OwnShareStatus {
        OwnShareStatus.make(targetSharesNothing: shareTarget.sharesNothing,
                            delivery: ShareDeliveryRules.effective(shareDeliveryState),
                            channel: shareChannelState,
                            zoomReportsOwnShare: zoomChatClient.shareViewer.selfSharing)
    }

    /// The pipeline's hook (every coordinator change, one hop later): the meeting feed is redone only when a delivery input changed.
    func shareDeliveryMayHaveChanged() {
        let now = shareDeliveryState
        guard now != lastShareDeliveryState else { return }
        lastShareDeliveryState = now
        #if DEBUG
        shadowBegin(.setupChanged(now, cameraChanged: false)); defer { shadowEnd() }
        #endif
        // R114.2: whether Zoom's video should be on moves with the share and the delivery too, not only with the camera.
        syncVideoIfWantedChanged()
        guard meetingVideoSwitch != nil else { return }   // no meeting feed yet; `applyMeetingFeed` configures it when there is
        applyMeetingFeed()
    }

    // MARK: Changes

    /// What is shared changed (a screen, a window, the whiteboard, or nothing). A refusal is tried again:
    /// the other sharer may be gone (R29.7).
    func shareChangedForChannels(old: ShareTarget, new: ShareTarget) {
        #if DEBUG
        let shadowing = old.kind != new.kind
        if shadowing { shadowBegin(.shareKindChanged) }
        defer { if shadowing { shadowEnd() } }
        #endif
        shareChannelState = ChannelRules.stateAfterShareChange(shareChannelState, old: old.kind, new: new.kind)
        applyMeetingFeed()
    }

    /// Wired once by `makeProgram`: the meeting coming up starts the share channel, if it is wanted.
    func wireChannelEvents() {
        zoomChatClient.onJoined = { [weak self] in
            MainActor.assumeIsolated {
                // Every InMeeting status, a reconnect included: Zoom may hand out a new chat controller and the
                // bridge holds it weakly, so listen again (the same controller twice is a no-op).
                if let self, let controller = self.zoomChatClient.chatController() { self.zoomChatBridge.attach(to: controller) }
                self?.applyMeetingFeed()
                self?.meetingCameBack()
            }
        }
        zoomChatClient.onReconnecting = { [weak self] in MainActor.assumeIsolated { self?.meetingConnectionLost() } }
    }

    // MARK: Zoom reconnects (studio-recording R144)

    /// The connection dropped mid-meeting. The meeting's sound is let go and waits, as it does for the host's yes, so it starts
    /// again by itself; the take goes on meanwhile with your own picture and sound.
    func meetingConnectionLost() {
        log("Zoom lost the connection and is reconnecting.")
        reconnectingMeeting = true
        if zoomChatClient.audioFeed.isRunning {
            haltMeetingAudio()
            meetingAudioWaiting = isRecording && recorder?.recordsMeetingAudio == true
        }
        shareChannelState = .idle   // what was shared starts again when the meeting is back
    }

    /// InMeeting again after a reconnect: the feeds the recording needs start again (the video and the share did in `applyMeetingFeed`).
    private func meetingCameBack() {
        guard reconnectingMeeting else { return }
        reconnectingMeeting = false
        log("Zoom is back in the meeting. Starting everyone\u{2019}s sound and video again.")
        refreshRecordPermission()
        syncDirectorFeed()
        if isRecording {
            Notifier.post(title: "Zoom reconnected", body: "Your recording kept going. Other people\u{2019}s sound and video may be missing for a few seconds.")
        }
    }

    // MARK: The pictures

    /// The camera-only or share-plate picture, made once from the Stage and kept until the stage goes.
    func channelCompositor(_ kind: ChannelCompositor.Kind, for stage: StageCompositor) -> ChannelCompositor? {
        switch kind {
        case .cameraOnly:
            if cameraOnlyCompositor == nil {
                let made = ChannelCompositor(kind: .cameraOnly, upstream: stage)
                made.onMeasure = { [weak self] line in DispatchQueue.main.async { MainActor.assumeIsolated { self?.log(line) } } }
                cameraOnlyCompositor = made
                // R36.2: the meeting camera arrangement (and Camera 2 for it) applies from the first picture.
                made.setArrangement(meetingArrangement)
                secondCamera.want(.meeting, target: made)   // R66.3
            }
            return cameraOnlyCompositor
        case .sharePlate:
            if sharePlateCompositor == nil { sharePlateCompositor = ChannelCompositor(kind: .sharePlate, upstream: stage) }
            return sharePlateCompositor
        }
    }

    /// R69.4: the one source the video sender holds. It carries the plain camera, or the program's own frames with In my
    /// video, and swaps between them without the sender noticing. Nil when the plain camera could not be made.
    func meetingVideoSource(for stage: StageCompositor) -> MeetingVideoSwitch? {
        guard let plain = channelCompositor(.cameraOnly, for: stage) else { return nil }
        if meetingVideoSwitch == nil {
            let made = MeetingVideoSwitch(plain: plain)
            made.onProgramCarried = { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.noteProgramCarried() } }
            }
            meetingVideoSwitch = made
        }
        return meetingVideoSwitch
    }

    /// Hands the switch the delivery state and the program, and moves the shared sound to where it goes (R69.4, R69.5).
    func syncMeetingVideo(_ source: MeetingVideoSwitch) {
        let state = shareDeliveryState
        lastShareDeliveryState = state
        syncVideoIfWantedChanged()   // R114.2: this path records the state too, so it asks for the video as well
        source.configure(state: state, program: program)
        if !state.inMeeting || ShareDeliveryRules.effective(state) != .inMyVideo { loggedInMyVideoSize = false }
        syncSharedSound(state)
    }

    /// The first program frame went out as the meeting's video: say so once, with the size Zoom takes (R69.4).
    private func noteProgramCarried() {
        // The picture is on its way: a share that was held for it can stop now.
        endRoomShareHold()
        guard !loggedInMyVideoSize else { return }
        loggedInMyVideoSize = true
        logInMyVideoSize(attempt: 0)
    }

    private func logInMyVideoSize(attempt: Int) {
        if let size = zoomChatClient.stageVideoSendSize {
            log(ShareDeliveryRules.sizeLine(width: size.width, height: size.height))
        } else if attempt < 5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { self.logInMyVideoSize(attempt: attempt + 1) } }
        } else {
            log("My scene: Zoom has not asked for the video yet, so the size is not known.")
        }
    }

    /// R69.5: the owner's shared sound goes one way, decided by `SoundRoutes` and applied by the sound router. In my video: into
    /// the microphone Zoom gets (its own microphone is replaced only once ours is running); as a share: Zoom's share audio; the
    /// recording keeps its copy either way. This part only brings the microphone route up or down to match.
    func syncSharedSound(_ state: ShareDeliveryRules.State) {
        let running: Bool
        if case .running = shareChannelState { running = true } else { running = false }
        let wanted = ShareDeliveryRules.soundDestination(state, shareChannelRunning: running)
        let client = zoomChatClient
        // A room turning back to a share: its microphone stays ours for the moment until the share is up.
        if RoomsSurface.isOn,
           ShareDeliveryRules.keepsSoundRoute(state, wanted: wanted, channelIdle: shareChannelState == .idle,
                                              microphoneIsOurs: client.sharedSoundMicActive) {
            return refreshSoundRoutes()
        }
        if wanted == .microphone {
            if RoomsSurface.isOn {
                client.onSharedSoundLost = { [weak self] in MainActor.assumeIsolated { self?.sharedSoundWentOut() } }
                client.retakeSharedSoundMicrophoneIfStale()
                client.keepSharedSoundMicrophone(micUID: micDeviceUID)
            }
            // While a room waits to try again, nothing else tries for it.
            if !client.sharedSoundMicBusy, roomSoundRetryTask == nil, !roomSoundTries.usedUp {
                // Until the microphone route is up the sound stays out of the meeting (the router holds it back; the recording still has it).
                client.wantSharedSoundMicrophone(micUID: micDeviceUID,
                                                 terms: RoomsSurface.isOn ? roomSoundTries.terms : .init()) { [weak self] event in
                    guard let self else { return }
                    switch event {
                    case .on:
                        // After a try that reached nobody, only Zoom asking says the sound is back (`.heard`).
                        if self.roomSoundTries.failed == 0 { self.roomSoundRetry.worked(at: ProcessInfo.processInfo.systemUptime) }
                    case .heard:
                        self.roomSoundTries.asked()
                        self.roomSoundRetry.worked(at: ProcessInfo.processInfo.systemUptime)
                    case .off: break
                    case .failed:
                        self.log("My scene: your shared sound could not be put into your microphone, so it stays out of the meeting.")
                        // A room tries again after a wait, so the watch that gave up goes first.
                        if RoomsSurface.isOn {
                            self.zoomChatClient.releaseSharedSoundMicrophone()
                            self.sharedSoundWentOut()
                        }
                    case .noVoiceReachedZoom:
                        self.log("My scene: your voice was not reaching the meeting, so Zoom\u{2019}s own microphone is back. Your computer\u{2019}s sound stays out of the meeting.")
                        // A room tries again and says it in its own line (`noteSharedSoundOut`); it has no As a share to offer.
                        if RoomsSurface.isOn {
                            self.sharedSoundNotHeard()
                        } else {
                            self.notify(title: "Your microphone was reset",
                                        body: "Your voice wasn\u{2019}t reaching the meeting for a few seconds. People can\u{2019}t hear your computer\u{2019}s sound now. To share it, choose As a share.")
                        }
                    }
                    self.noteSharedSoundOut()
                    self.refreshSoundRoutes()
                }
            }
        } else {
            startRoomSoundOver()
            if client.sharedSoundMicBusy { client.releaseSharedSoundMicrophone() }
        }
        noteSharedSoundOut()
        refreshSoundRoutes()
    }

    /// A room: what was lost is tried again while the share is on, each time after a longer wait.
    private func sharedSoundWentOut() {
        guard RoomsSurface.isOn, roomSoundRetryTask == nil else { return }
        let wait = roomSoundRetry.failed(at: ProcessInfo.processInfo.systemUptime)
        roomSoundRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.roomSoundRetryTask = nil
            self.syncSharedSound(self.shareDeliveryState)
        }
        noteSharedSoundOut()
    }

    /// A room: no voice reached Zoom through ours, and its own microphone is already back. Tried again after a wait, while
    /// there are tries left. The watch that gave up stays until then, so nothing else puts ours in.
    private func sharedSoundNotHeard() {
        roomSoundRetryTask?.cancel()
        roomSoundRetryTask = nil
        roomSoundTries.noVoice()
        guard !roomSoundTries.usedUp else {
            log("Shared sound: \(RoomSoundTries.limit) tries, and no voice reached the meeting through any. Not tried again until asked.")
            return noteSharedSoundOut()
        }
        let wait = roomSoundRetry.failed(at: ProcessInfo.processInfo.systemUptime)
        log("Shared sound: try \(roomSoundTries.number) of \(RoomSoundTries.limit) in \(Int(wait)) s.")
        roomSoundRetryTask = Task { @MainActor [weak self] in
            var pause = wait
            repeat {
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                guard self != nil, !Task.isCancelled else { return }
                pause = 0.3
                // Muted: ours may still be waiting for the call's mute before it can leave.
            } while self?.zoomChatClient.soundMute.leaving == true
            guard let self else { return }
            self.roomSoundRetryTask = nil
            self.zoomChatClient.releaseSharedSoundMicrophone()
            self.syncSharedSound(self.shareDeliveryState)
        }
        noteSharedSoundOut()
    }

    /// The share, the room or the microphone changed: nothing is waited for and the tries are whole again.
    private func startRoomSoundOver() {
        roomSoundRetryTask?.cancel()
        roomSoundRetryTask = nil
        roomSoundRetry = RoomRetry()
        roomSoundTries = RoomSoundTries()
        roomSoundReport.startOver()
    }

    /// "Try again" on the line that says they can't hear what you're sharing, once the tries are used up.
    func retryRoomSound() {
        log("Shared sound: trying again, as asked.")
        startRoomSoundOver()
        zoomChatClient.releaseSharedSoundMicrophone()
        syncSharedSound(shareDeliveryState)
    }

    /// The room's one line about it: tried and still out, or the call would not take ours while you are muted.
    func noteSharedSoundOut() {
        let out = roomSoundRetry.out || zoomChatClient.soundMute.distrusted || roomSoundTries.out
            || roomSoundReport.stuck || (!RoomsSurface.isOn && zoomChatClient.sharedSoundMicGaveUp)
        if out != roomSharedSoundOut { roomSharedSoundOut = out }
        let spent = roomSoundTries.usedUp && roomSoundTries.out || roomSoundReport.spent
        if spent != roomSharedSoundStopped { roomSharedSoundStopped = spent }
    }

    /// R98.1: the microphone changed while the owner's shared sound rides in it: the route reads the old device, so it is
    /// let go and made again on the new one (Zoom's own microphone is back in between, for a moment).
    func remakeSharedSoundMicrophone() {
        guard zoomChatClient.sharedSoundMicBusy else { return }
        // A room: the call keeps ours, so the plain microphone is never back in between.
        if RoomsSurface.isOn, zoomChatClient.sharedSoundMicActive {
            return zoomChatClient.rereadSharedSoundMicrophone(micUID: micDeviceUID)
        }
        startRoomSoundOver()
        zoomChatClient.releaseSharedSoundMicrophone()
        syncSharedSound(shareDeliveryState)
    }

    // MARK: The share channel

    /// Start or stop the Zoom share to match the plan (R29.2, R29.3, R19.7).
    func syncShareChannel(_ plan: ChannelRules.Plan) {
        let client = zoomChatClient
        guard plan.runsShareChannel else {
            // Turning to One picture: no moment with neither on screen.
            if roomHoldsShare { return }
            client.stopShareChannel()
            if case .running = shareChannelState { shareChannelState = .idle }
            if shareDeliveryState.soundInMicrophone { syncSharedSound(shareDeliveryState) }
            return
        }
        // Zoom takes a share only once the meeting is up; `onJoined` calls again.
        guard client.isJoined, !client.shareChannelActive, let stage, let plate = channelCompositor(.sharePlate, for: stage) else { return }
        client.startShareChannel(source: plate, withSound: !shareDeliveryState.soundInMicrophone) { [weak self] key in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.shareChannelRefused(key) } }
        }
        if client.shareChannelActive {
            shareChannelState = .running
            if shareDeliveryState.soundInMicrophone { syncSharedSound(shareDeliveryState) }
            #if DEBUG
            shadowBegin(.shareChannelStarted); shadowEnd()
            #endif
        }
    }

    /// R90.7: "Share again" after Zoom ended the share: the chosen target stands, the channel is asked again.
    func shareAgainAfterZoomEnded() {
        #if DEBUG
        shadowBegin(.shareAgain); defer { shadowEnd() }
        #endif
        shareChannelState = .idle
        applyMeetingFeed()
    }

    /// R90: the one entry for "stop my share" from any Greenroom control (toolbar, pill, Meeting window card, bar). What it
    /// does is `OwnShareStatus.stopAction`: while the screen really reaches the meeting (a share, or In my video) it is share
    /// off, and the channel stop that follows is recorded as the owner's (`OwnShareStopLedger`), so no warning; only a display
    /// shared through Zoom's own sharing stops the SDK's way, through the same recording door.
    func stopOwnShare() {
        #if DEBUG
        shadowBegin(.ownerStoppedOwnShare); defer { shadowEnd() }
        #endif
        switch ownShareStatus.stopAction {
        case .turnTargetOff:
            #if DEBUG
            shadowOldDid("stopSharingForThisMeeting")
            #endif
            shareTarget = SharePopoutRules.settingShared(false, in: shareTarget)
            log("Stopped sharing")
        case .stopZoomShare:
            #if DEBUG
            shadowOldDid("stopZoomShare")
            #endif
            log(zoomChatClient.stopShare() ? "Stopped sharing" : "Zoom refused that \u{2014} nothing changed. (Stopped sharing)")
        case .nothingToStop:
            break
        }
    }

    /// R29.7: Zoom said no, or the share ended. Nothing is shared with the meeting (the camera carries on, the
    /// recording still has the screen) and one plain sentence says why.
    func shareChannelRefused(_ key: String) {
        guard ChannelRules.recordsRefusal(sharesNothing: shareTarget.sharesNothing) else { return }
        #if DEBUG
        shadowBegin(.shareRefused(key: key)); defer { shadowEnd() }
        #endif
        shareChannelState = .refused(key)
        if let sentence = channelPlan.refusalSentence {
            log(sentence)
            // A room says why in its own words (LiveRoomSharing).
            if !roomIsOpen { ToastController.show(sentence, kind: .failure, dismissAfter: 8) }
        }
        applyMeetingFeed()
        if shareDeliveryState.soundInMicrophone { syncSharedSound(shareDeliveryState) }
    }

    /// R19.11, R29.6: the Meeting window's "Your screen" tile is fed from the share plate whenever the share channel runs, that is whenever the person shares.
    func syncOwnShareFeed() {
        if case .running = shareChannelState, let plate = sharePlateCompositor {
            OwnShareFeed.shared.start(source: plate)
        } else {
            OwnShareFeed.shared.stop()
        }
    }

    /// With the stage (and the meeting): the share stopped, both pictures let go.
    func tearDownChannels() {
        zoomChatClient.stopShareChannel()
        zoomChatClient.releaseSharedSoundMicrophone()
        meetingVideoSwitch?.stop(); meetingVideoSwitch = nil
        lastShareDeliveryState = nil; loggedInMyVideoSize = false
        cameraOnlyCompositor?.stop(); cameraOnlyCompositor = nil
        secondCamera.letGo(.meeting)   // R66.3
        sharePlateCompositor?.stop(); sharePlateCompositor = nil
        shareChannelState = .idle
        refreshSoundRoutes()
    }
}
