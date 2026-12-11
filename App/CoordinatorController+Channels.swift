//
//  CoordinatorController+Channels.swift
//  Greenroom
//
//  The coordinator's half of "Send my camera and screen separately"
//  (docs/specs/studio-recording.md, R19). `ChannelRules.plan` decides; this file makes it so:
//  it owns the two small compositors (camera only, share plate), starts and stops the Zoom
//  share channel, remembers a refusal, and says it once on the island.
//
//  Switchable at any time (R12.4, R19.1): the choice, the share target and the meeting coming
//  up all end in `applyMeetingFeed`, which re-reads the plan. Nothing restarts the meeting.
//
import Foundation

extension CoordinatorController {

    /// What the meeting should get right now.
    var channelPlan: ChannelRules.Plan {
        ChannelRules.plan(separateChannels: sendCameraAndScreenSeparately,
                          sharesNothing: shareTarget.sharesNothing,
                          sendProgramToMeeting: sendProgramToMeeting,
                          shareChannel: shareChannelState)
    }

    // MARK: Changes

    /// The choice was switched. A fresh start: an earlier refusal is forgotten.
    func separateChannelsChanged() {
        shareChannelState = .idle
        log(sendCameraAndScreenSeparately ? "Camera and screen go to the meeting separately." : "The meeting gets one picture again.")
        applyMeetingFeed()
    }

    /// What is shared changed (a screen, a window, the whiteboard, or nothing). A refusal is tried again:
    /// the other sharer may be gone.
    func shareChangedForChannels(old: ShareTarget, new: ShareTarget) {
        if case .refused = shareChannelState, old.kind != new.kind { shareChannelState = .idle }
        applyMeetingFeed()
    }

    /// Wired once by `makeProgram`: the meeting coming up starts the share channel, if it is wanted.
    func wireChannelEvents() {
        zoomChatClient.onJoined = { [weak self] in
            MainActor.assumeIsolated { self?.applyMeetingFeed() }
        }
    }

    // MARK: The pictures

    /// The camera-only or share-plate picture, made once from the Stage and kept until the stage goes.
    func channelCompositor(_ kind: ChannelCompositor.Kind, for stage: StageCompositor) -> ChannelCompositor? {
        switch kind {
        case .cameraOnly:
            if cameraOnlyCompositor == nil { cameraOnlyCompositor = ChannelCompositor(kind: .cameraOnly, upstream: stage) }
            return cameraOnlyCompositor
        case .sharePlate:
            if sharePlateCompositor == nil { sharePlateCompositor = ChannelCompositor(kind: .sharePlate, upstream: stage) }
            return sharePlateCompositor
        }
    }

    // MARK: The share channel

    /// Start or stop the Zoom share to match the plan (R19.2, R19.3, R19.7).
    func syncShareChannel(_ plan: ChannelRules.Plan) {
        let client = zoomChatClient
        guard plan.runsShareChannel else {
            client.stopShareChannel()
            if case .running = shareChannelState { shareChannelState = .idle }
            return
        }
        // Zoom takes a share only once the meeting is up; `onJoined` calls again.
        guard client.isJoined, !client.shareChannelActive, let stage, let plate = channelCompositor(.sharePlate, for: stage) else { return }
        client.startShareChannel(source: plate) { [weak self] key in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.shareChannelRefused(key) } }
        }
        if client.shareChannelActive { shareChannelState = .running }
    }

    /// R19.6: Zoom said no, or the share ended. The meeting gets the single picture and one plain sentence.
    func shareChannelRefused(_ key: String) {
        guard sendCameraAndScreenSeparately, !shareTarget.sharesNothing else { return }
        shareChannelState = .refused(key)
        if let sentence = channelPlan.fallbackSentence {
            log(sentence)
            ToastController.show(sentence, kind: .failure, dismissAfter: 8)
        }
        applyMeetingFeed()
    }

    /// R19.11: the Meeting window's "Your screen" tile is fed from the share plate while the channel runs.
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
        cameraOnlyCompositor?.stop(); cameraOnlyCompositor = nil
        sharePlateCompositor?.stop(); sharePlateCompositor = nil
        shareChannelState = .idle
    }
}
