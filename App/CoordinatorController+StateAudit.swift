//
//  CoordinatorController+StateAudit.swift
//  Greenroom
//
//  The coordinator's half of the state audit (docs/specs/studio-recording.md, R30): what happens when someone else's share
//  ends after Zoom refused ours (R30.14) and when the window being shared closes. A share ending under a recording (R30.8)
//  is the director's, from the Room in its snapshot (R123). The rules are in `StateAuditRules.swift` and `ChannelRules`.
//
import Foundation

extension CoordinatorController {

    /// Once a second, from the sound tick (which runs for the life of the app): watches for someone else's share ending.
    func stateWatchTick() {
        guard phase.isInMeeting, zoomChatClient.isJoined else {
            lastRemoteShare = false
            return
        }
        let remote = zoomChatClient.shareViewer.current != nil
        // R30.14: Zoom refused our share because another was running; theirs ended, so ask again.
        if lastRemoteShare, !remote, ChannelRules.retriesAfterOtherShareEnded(shareChannelState) {
            log("The other share ended. Sharing your screen again.")
            shareChannelState = .idle
            applyMeetingFeed()
        }
        lastRemoteShare = remote
    }

    /// The shared window closed (or its app quit): the Zoom share stops and share is off (Just me). Share again
    /// restores the whole screen, since the window is gone. The recording follows R30.8 on the next tick (the director sees the share gone from the Room).
    func sharedWindowClosed() {
        guard shareTarget.kind == .window else { return }
        // A slide show's window closing is the show ending: back to the first one.
        if returnFromRoomShow() { return }
        // A room says it in its own words and offers another window.
        if roomIsOpen {
            stopRoomShare()
            log(SharedWindowRules.toast)
            NotificationCenter.default.post(name: .roomSharedWindowClosed, object: nil)
            return
        }
        var target = SharePopoutRules.settingShared(false, in: shareTarget)
        target.kindBeforeOff = .display
        shareTarget = target
        log(SharedWindowRules.toast)
        ToastController.show(SharedWindowRules.toast, kind: .info)
    }
}
