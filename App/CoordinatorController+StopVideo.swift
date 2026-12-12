//
//  CoordinatorController+StopVideo.swift
//  Greenroom
//
//  Stop video (GLOSSARY.md; spec R49; owner, 2026-11-26, option A). Zoom's own video mute for the
//  owner: everyone sees the owner's name. Since R30.1 it is the same thing as camera Off: the camera
//  button, its shortcut, the menu row, Home's Camera switch and Zoom's callback keep the two in step,
//  and Off asks Zoom for a real video stop (no "off card" frame). A screen share is its own Zoom share
//  and goes on; the local stage and the recording keep running, since neither goes through Zoom's video.
//
//  This is the one file that calls `setMyVideo` (SourceScanTests allows exactly this call site).
//  Greenroom never sets `videoStopped` from its own request: it waits for Zoom's video-status
//  callback, so a refusal leaves the UI as it was and a stop made by a co-host or Zoom shows too.
//  The decisions are StopVideoRules.swift's.
//
import Foundation

extension CoordinatorController {

    /// Once, at init: Zoom's word on the owner's video feeds `videoStopped`.
    func installStopVideoHooks() {
        zoomChatClient.onMyVideoStatus = { [weak self] status in
            self?.noteOwnVideoStatus(status, followsWithCamera: true)
        }
        zoomChatClient.onMyVideoAtJoin = { [weak self] status in
            self?.noteOwnVideoAtJoin(status)
        }
    }

    /// Zoom's read of the owner's video, once per meeting, just after join (R49.13). Shows Zoom's truth,
    /// then, if Zoom started the meeting with video off and the owner has not stopped it, asks Zoom to
    /// start it, once. A refusal leaves "Video stopped" with the usual Start video path.
    func noteOwnVideoAtJoin(_ status: OwnVideoStatus) {
        // The join read only shows Zoom's truth; it never moves the camera (a camera that is Off asks for the stop below).
        noteOwnVideoStatus(status, followsWithCamera: false)
        switch StopVideoRules.joinAction(status: status, cameraOff: cameraState == .off,
                                         ownerStoppedThisMeeting: ownerStoppedVideoThisMeeting,
                                         alreadyTried: autoStartedVideoThisMeeting) {
        case .none:
            break
        case .start:
            autoStartedVideoThisMeeting = true
            log("Zoom started the meeting with your video off. Starting it.")
            if !sendMyVideoRequest(on: true) { log(StopVideoRules.autoStartRefusedLine) }
        case .stop:
            // R30.1: the camera is Off, so the meeting is joined with video off.
            autoStartedVideoThisMeeting = true
            log("Your camera is off, so your video is stopped for the meeting.")
            if sendMyVideoRequest(on: false) { ownerStoppedVideoThisMeeting = true }
            else { log(StopVideoRules.refusalLine(.stop, accepted: false) ?? "") }
        }
    }

    /// Zoom's video-status callback for the owner: the truth for "video stopped". `followsWithCamera`: a change that
    /// Zoom or a co-host made (not one Greenroom just asked for) moves the camera state with it (R30.1), so the
    /// recording agrees with what the meeting sees.
    func noteOwnVideoStatus(_ status: OwnVideoStatus, followsWithCamera: Bool) {
        let next = StopVideoRules.videoStopped(after: status, was: videoStopped)
        guard next != videoStopped else { return }
        videoStopped = next
        log(next ? (status == .stoppedByHost ? "Video stopped by the host."
                                             : "Video stopped. Everyone sees your name.")
                 : "Video started. Everyone sees your picture again.")
        guard followsWithCamera else { return }
        switch StopVideoRules.cameraFollowing(videoStopped: next, cameraOff: cameraState == .off) {
        case .turnOff: setCameraStateWithoutVideoRequest(.off)
        case .turnOn: setCameraStateWithoutVideoRequest(meetingSetup.cameraTurnOnTarget ?? .everyoneAndMe)
        case nil: break
        }
    }

    /// The camera state moves because Zoom's video did: it must not ask Zoom again.
    private func setCameraStateWithoutVideoRequest(_ state: CameraState) {
        syncingCameraFromVideo = true
        defer { syncingCameraFromVideo = false }
        setLiveCameraState(state)
    }

    /// The camera state changed (Home's switch, the button, a layout): Zoom's video follows (R30.1). Only in a meeting,
    /// and never when the change came from Zoom's own callback.
    func syncVideoToCameraState() {
        guard !syncingCameraFromVideo, zoomChatClient.myUserID != nil else { return }
        guard let request = StopVideoRules.requestToMatch(cameraOff: cameraState == .off, videoStopped: videoStopped) else { return }
        let accepted = sendMyVideoRequest(on: request == .start)
        if request == .stop, accepted { ownerStoppedVideoThisMeeting = true }
        if let line = StopVideoRules.refusalLine(request, accepted: accepted) { log(line) }
    }

    /// The one place that asks Zoom to change the owner's video (SourceScanTests allows this one call).
    /// A start also tells the picture sender, which then makes sure it is waiting for Zoom's size change
    /// (meeting-video-size R3: Zoom sends none when the meeting began with video off).
    private func sendMyVideoRequest(on: Bool) -> Bool {
        let accepted = zoomChatClient.setMyVideo(on: on)
        if on, accepted { zoomChatClient.noteVideoTurnedOnByGreenroom() }
        return accepted
    }

    /// The camera button, its shortcut, the camera menu's last row and the menu-bar item (R30.1): Zoom's real video
    /// off, or back on, and the camera state with it, so the recording agrees. In a meeting only. The answer is
    /// what the request met, for the shortcut's toast. A refusal changes nothing.
    @discardableResult
    func toggleStopVideo() -> StopVideoRules.ShortcutOutcome {
        guard zoomChatClient.myUserID != nil else { return .notInMeeting }
        let request = StopVideoRules.request(videoStopped: videoStopped || cameraState == .off)
        let accepted = sendMyVideoRequest(on: request == .start)
        if request == .stop, accepted { ownerStoppedVideoThisMeeting = true }
        Analytics.track(.controlAction, [.action: request == .stop ? "stop_video" : "start_video",
                                         .refused: accepted ? "no" : "yes"])
        if let line = StopVideoRules.refusalLine(request, accepted: accepted) { log(line) }
        if accepted {
            setCameraStateWithoutVideoRequest(request == .stop ? .off : (meetingSetup.cameraTurnOnTarget ?? .everyoneAndMe))
        }
        return .asked(request, accepted: accepted)
    }

    /// The one camera button's click (bar, Meeting toolbar, the "You" tile's hover button): Zoom's video on or off.
    func pressCameraButton() { toggleStopVideo() }
}
