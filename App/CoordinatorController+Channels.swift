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
        ChannelRules.plan(sharesNothing: shareTarget.sharesNothing, shareChannel: shareChannelState)
    }

    // MARK: Changes

    /// What is shared changed (a screen, a window, the whiteboard, or nothing). A refusal is tried again:
    /// the other sharer may be gone (R29.7).
    func shareChangedForChannels(old: ShareTarget, new: ShareTarget) {
        shareChannelState = ChannelRules.stateAfterShareChange(shareChannelState, old: old.kind, new: new.kind)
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
            if cameraOnlyCompositor == nil {
                let made = ChannelCompositor(kind: .cameraOnly, upstream: stage)
                made.onMeasure = { [weak self] line in DispatchQueue.main.async { MainActor.assumeIsolated { self?.log(line) } } }
                cameraOnlyCompositor = made
                // R36.2: the meeting camera arrangement (and Camera 2 for it) applies from the first picture.
                DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in self?.syncCamera2() } }
            }
            return cameraOnlyCompositor
        case .sharePlate:
            if sharePlateCompositor == nil { sharePlateCompositor = ChannelCompositor(kind: .sharePlate, upstream: stage) }
            return sharePlateCompositor
        }
    }

    // MARK: The share channel

    /// Start or stop the Zoom share to match the plan (R29.2, R29.3, R19.7).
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

    /// R29.7: Zoom said no, or the share ended. Nothing is shared with the meeting (the camera carries on, the
    /// recording still has the screen) and one plain sentence says why.
    func shareChannelRefused(_ key: String) {
        guard ChannelRules.recordsRefusal(sharesNothing: shareTarget.sharesNothing) else { return }
        shareChannelState = .refused(key)
        if let sentence = channelPlan.refusalSentence {
            log(sentence)
            ToastController.show(sentence, kind: .failure, dismissAfter: 8)
        }
        applyMeetingFeed()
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
        cameraOnlyCompositor?.stop(); cameraOnlyCompositor = nil
        camera2Relay.set(program: program, meeting: nil, preview: previewCameraCompositor)
        sharePlateCompositor?.stop(); sharePlateCompositor = nil
        shareChannelState = .idle
    }
}
