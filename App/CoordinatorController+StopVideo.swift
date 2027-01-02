//
//  CoordinatorController+StopVideo.swift
//  Greenroom
//
//  Stop video (GLOSSARY.md; spec R49; owner, 2026-11-26, option A). Zoom's own video mute for the
//  owner: everyone sees the owner's name. Since R30.1 it is the same thing as camera Off: the camera
//  button, its shortcut, the menu row, Home's Camera switch and Zoom's callback keep the two in step,
//  and Off asks Zoom for a real video stop (no "off card" frame). A screen share is its own Zoom share
//  and goes on; the local stage and the recording keep running, since neither goes through Zoom's video.
//  R114.2: whether Zoom's video should be on is `ShareDeliveryRules.zoomVideoShouldBeOn` (`zoomVideoWanted`), so with In
//  my video and a screen shared, camera Off keeps the video, and the screen, on air.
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
        #if DEBUG
        shadowBegin(.joinVideoRead(status)); defer { shadowEnd() }
        #endif
        // The join read only shows Zoom's truth; it never moves the camera (a camera that is Off asks for the stop below).
        noteOwnVideoStatus(status, followsWithCamera: false)
        switch callFacts.joinAction(status: status, videoWanted: zoomVideoWanted) {
        case .none:
            break
        case .start:
            autoStartedVideoThisMeeting = true
            log("Zoom started the meeting with your video off. Starting it.")
            if !sendMyVideoRequest(on: true) { log(StopVideoRules.autoStartRefusedLine) }
        case .stop:
            // R30.1: the camera is Off, so the meeting is joined with video off.
            autoStartedVideoThisMeeting = true
            log(roomVideoHeldOff ? "Your video was stopped before the call dropped, so it stays stopped."
                                 : "Nothing of yours is in the meeting's video, so your video is stopped for the meeting.")
            if sendMyVideoRequest(on: false) { ownerStoppedVideoThisMeeting = true }
            else { log(StopVideoRules.refusalLine(.stop, accepted: false) ?? "") }
        }
    }

    /// Zoom's video-status callback for the owner: the truth for "video stopped". `followsWithCamera`: a change that
    /// Zoom or a co-host made (not one Greenroom just asked for) moves the camera state with it (R30.1), so the
    /// recording agrees with what the meeting sees.
    func noteOwnVideoStatus(_ status: OwnVideoStatus, followsWithCamera: Bool) {
        #if DEBUG
        if followsWithCamera { shadowBegin(.myVideoStatus(status)) }
        defer { if followsWithCamera { shadowEnd() } }
        #endif
        let next = StopVideoRules.videoStopped(after: status, was: videoStopped)
        if status != .unknown { videoStoppedByHost = status == .stoppedByHost }
        guard next != videoStopped else { return }
        videoStopped = next
        log(next ? (status == .stoppedByHost ? "Video stopped by the host."
                                             : "Video stopped. Everyone sees your name.")
                 : "Video started. Everyone sees your picture again.")
        guard followsWithCamera else { return }
        switch StopVideoRules.cameraFollowing(videoStopped: next, state: shareDeliveryState) {
        case .turnOff: setCameraStateWithoutVideoRequest(.off)
        case .turnOn: setCameraStateWithoutVideoRequest(meetingSetup.cameraTurnOnTarget ?? .everyoneAndMe)
        case nil: break
        }
    }

    /// The camera state moves because Zoom's video did: it must not ask Zoom again.
    private func setCameraStateWithoutVideoRequest(_ state: CameraState) {
        #if DEBUG
        shadowOldDid(state == .off ? "camera:turnOff" : "camera:turnOn")
        #endif
        syncingCameraFromVideo = true
        defer { syncingCameraFromVideo = false }
        setLiveCameraState(state)
    }

    /// R114.2: whether Zoom's video should be on, from the one rule (camera, delivery and what is shared), unless a
    /// stop from the call before is still held.
    var zoomVideoWanted: Bool {
        CallFacts.videoWanted(rule: ShareDeliveryRules.zoomVideoShouldBeOn(shareDeliveryState), heldOff: roomVideoHeldOff)
    }

    /// R114.2: the one "video is stopped" every label reads (the bar, the toolbar, the menus, the menu bar, Home's chip):
    /// Zoom's own flag, or, in a meeting, the rule saying the video should be off.
    var videoIsStopped: Bool {
        StopVideoRules.videoIsStopped(zoomStopped: videoStopped, inMeeting: zoomChatClient.myUserID != nil, state: shareDeliveryState)
    }

    /// The camera state changed (Home's switch, the button, a layout), or the share or its delivery did: Zoom's video
    /// follows (R30.1, R114.2). Only in a meeting, and never when the change came from Zoom's own callback.
    func syncVideoToCameraState() {
        lastZoomVideoWanted = zoomVideoWanted
        guard !syncingCameraFromVideo, zoomChatClient.myUserID != nil else { return }
        guard let request = StopVideoRules.requestToMatch(videoWanted: zoomVideoWanted, videoStopped: videoStopped) else { return }
        let accepted = sendMyVideoRequest(on: request == .start)
        if request == .stop, accepted { ownerStoppedVideoThisMeeting = true }
        if let line = StopVideoRules.refusalLine(request, accepted: accepted) { log(line) }
    }

    /// The share, its delivery or the camera moved: ask Zoom only when "the video should be on" itself flipped, so a
    /// host's stop of a video that stays wanted is never undone by an unrelated change.
    func syncVideoIfWantedChanged() {
        guard lastZoomVideoWanted != zoomVideoWanted else { return }
        syncVideoToCameraState()
    }

    /// A room's camera is off and the call still shows it: asked again.
    func stopMyVideoAgain() {
        _ = sendMyVideoRequest(on: false)
    }

    /// The one place that asks Zoom to change the owner's video (SourceScanTests allows this one call).
    /// A start also tells the picture sender, which then makes sure it is waiting for Zoom's size change
    /// (meeting-video-size R3: Zoom sends none when the meeting began with video off).
    private func sendMyVideoRequest(on: Bool) -> Bool {
        let accepted = zoomChatClient.setMyVideo(on: on)
        #if DEBUG
        shadowVideoRequestAnswered(on: on, accepted: accepted)
        #endif
        if on, accepted { zoomChatClient.noteVideoTurnedOnByGreenroom() }
        return accepted
    }

    /// The camera button, its shortcut, the camera menu's last row and the menu-bar item (R30.1): Zoom's real video
    /// off, or back on, and the camera state with it, so the recording agrees. In a meeting only. The answer is
    /// what the request met, for the shortcut's toast. A refusal changes nothing.
    @discardableResult
    func toggleStopVideo() -> StopVideoRules.ShortcutOutcome {
        guard zoomChatClient.myUserID != nil else { return .notInMeeting }
        #if DEBUG
        shadowBegin(.ownerPressedVideoButton); defer { shadowEnd() }
        #endif
        let request = StopVideoRules.request(videoStopped: videoIsStopped)
        let turnsCameraOn = StopVideoRules.startTurnsCameraOn(state: shareDeliveryState)
        let accepted = sendMyVideoRequest(on: request == .start)
        if request == .stop, accepted { ownerStoppedVideoThisMeeting = true }
        if request == .start, accepted { roomVideoHeldOff = false }
        if let line = StopVideoRules.refusalLine(request, accepted: accepted) { log(line) }
        if accepted {
            if request == .stop { setCameraStateWithoutVideoRequest(.off) }
            else if turnsCameraOn { setCameraStateWithoutVideoRequest(meetingSetup.cameraTurnOnTarget ?? .everyoneAndMe) }
        }
        return .asked(request, accepted: accepted)
    }

    /// The one camera button's click (bar, Meeting toolbar, the "You" tile's hover button): Zoom's video on or off.
    func pressCameraButton() { toggleStopVideo() }
}
