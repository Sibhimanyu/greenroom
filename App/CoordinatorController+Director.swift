//
//  CoordinatorController+Director.swift
//  Greenroom
//
//  The coordinator's half of the recording director (docs/specs/studio-recording.md,
//  P6): it owns the `ProgramCompositor`, picks what the recorder and the meeting
//  take, runs Zoom's people feed only while it is needed, and keeps the Meeting
//  window up while the share is Nothing. The panel itself is P7; it reads the
//  published state (`shot`, `shotChoices`, `sendProgramToMeeting`, `directorPanelOpen`)
//  and calls `setShot` and `setSendProgramToMeeting`.
//
//  With the defaults (My stage, Send off, panel closed) nothing here changes
//  today's behaviour: the recorder is fed by the program, which passes the Stage's
//  buffer through untouched, the meeting still gets the Stage, and no Zoom raw
//  subscription is made.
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
        wireChannelEvents()
        wireOverlays(to: made)
        shot = .myStage
        sendProgramToMeeting = false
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
        zoomChatClient.onActiveAudio = nil
        zoomChatClient.roomEvents.onReaction = nil
        program?.stop()
        program = nil
        shot = .myStage
        shotChoices = ShotChoices()
        sendProgramToMeeting = false
        directorPanelOpen = false
        tearDownChannels()
    }

    // MARK: Choices (any time, mid-meeting and mid-take, R12.4)

    func setShot(_ next: Shot) {
        shot = next
        program?.setShot(next, fades: directorFades)
        syncDirectorFeed()
    }

    func setDirectorFades(_ on: Bool) {
        directorFades = on
        program?.setShot(shot, fades: on)
    }

    /// R14.4: switch the meeting between the Stage and the program, with no restart.
    func setSendProgramToMeeting(_ on: Bool) {
        sendProgramToMeeting = on
        applyMeetingFeed()
    }

    /// The meeting's picture: the Stage, or the program when asked (`DirectorRules.meetingSource`).
    /// The recorder always takes the program (`DirectorRules.recorderSource`), set when it is made.
    /// R19: with "Send my camera and screen separately" the camera channel carries the camera alone and
    /// a share channel carries the screen (`ChannelRules.plan`).
    func applyMeetingFeed() {
        guard let stage else { return }
        let plan = channelPlan
        switch plan.cameraCarries {
        case .stage: zoomChatClient.useStageVideo(stage)
        case .program: zoomChatClient.useStageVideo(program ?? stage)
        case .cameraOnly: zoomChatClient.useStageVideo(channelCompositor(.cameraOnly, for: stage) ?? stage)
        }
        syncShareChannel(plan)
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
        if case .activeSpeaker = shot, let speaker {
            fields["speaker"] = speaker == SpeakerDwell.owner ? .string("owner") : .number(Double(speaker))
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
        program.setPeople(onCamera: others.filter(\.videoOn).map(\.id),
                          names: Dictionary(others.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          ownerName: roster.first(where: \.isMyself)?.name ?? "You")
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
