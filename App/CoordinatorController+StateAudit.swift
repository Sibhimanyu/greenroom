//
//  CoordinatorController+StateAudit.swift
//  Greenroom
//
//  The coordinator's half of the state audit (docs/specs/studio-recording.md, R30): what happens when a
//  share ends under a recording (R30.8), when someone else's share ends after Zoom refused ours (R30.14)
//  and when the window being shared closes. The rules are in `StateAuditRules.swift` and `ChannelRules`.
//
import Foundation

extension CoordinatorController {

    /// Once a second, from the sound tick (which runs for the life of the app): watches the shares.
    func stateWatchTick() {
        guard phase.isInMeeting, zoomChatClient.isJoined else {
            shareEndWatch = ShareEndRules.Watch()
            lastRemoteShare = false
            return
        }
        let remote = zoomChatClient.shareViewer.current != nil
        let exists = ShareEndRules.shareExists(remote: remote, ownSharesNothing: shareTarget.sharesNothing)
        if shareEndWatch.update(shareExists: exists) { cutAfterShareEnded() }
        // R30.14: Zoom refused our share because another was running; theirs ended, so ask again.
        if lastRemoteShare, !remote, ChannelRules.retriesAfterOtherShareEnded(shareChannelState) {
            log("The other share ended. Sharing your screen again.")
            shareChannelState = .idle
            applyMeetingFeed()
        }
        lastRemoteShare = remote
    }

    /// R30.8: the program was on a share and there is none now: Active speaker (My stage when alone), noted in the
    /// timeline with the reason, so the recording never sits on a name card.
    private func cutAfterShareEnded() {
        let others = zoomChatClient.meetingRoster().filter { !$0.isMyself }.count
        guard let next = ShareEndRules.cutAfterShareEnded(live: shot, shareStillExists: false, otherPeople: others) else { return }
        log(ShareEndRules.logLine(to: next))
        setShot(next, reason: ShareEndRules.timelineReason)
        // R35.7: the panel says so in one line.
        switcher = SwitcherRules.shareEnded(backTo: next, in: switcher, now: ProcessInfo.processInfo.systemUptime)
    }

    /// The shared window closed (or its app quit): the Zoom share stops and share is off (Just me). Share again
    /// restores the whole screen, since the window is gone. The recording follows R30.8 on the next tick.
    func sharedWindowClosed() {
        guard shareTarget.kind == .window else { return }
        var target = SharePopoutRules.settingShared(false, in: shareTarget)
        target.kindBeforeOff = .display
        shareTarget = target
        log(SharedWindowRules.toast)
        ToastController.show(SharedWindowRules.toast, kind: .info)
    }
}
