//
//  CoordinatorController+MeetingOutputShadow.swift
//  Greenroom
//
//  Meeting output, R8 (docs/specs/meeting-output.md): the silent comparison. DEBUG builds feed every event the old
//  path sees to the `MeetingOutput` reducer too, and write one line to Greenroom-video.log wherever its commands or
//  status differ from what the old path did:
//      meeting-output shadow: <event> old=<...> new=<...>
//  It changes nothing: the old path stays in charge, and release builds contain none of this (all of it is DEBUG).
//
//  Old actions are recorded where the old code acts (`shadowOldDid`); the reducer's commands are mapped to the same
//  tokens. They are compared when the outermost hook ends, so a nested event (Zoom's stop moving the camera, which
//  comes back as a setup change) is judged together with what started it.
//  Not compared: share channel start/stop calls (the old code makes them later, in `applyMeetingFeed`), Zoom's
//  "share stopped" callback (the old ledger lives in the SDK client; its verdict reaches the coordinator as
//  `shareChannelRefused`), and the host's request to start video (a no-op today).
//
#if DEBUG
import Foundation

struct MeetingOutputShadow {
    var output = MeetingOutput()
    var depth = 0
    var label = ""
    var oldDid: [String] = []
    var newDid: [String] = []
}

extension CoordinatorController {

    /// The old path did something the reducer also speaks of (a token such as `video:off`, `camera:turnOff`).
    func shadowOldDid(_ token: String) { shadowMeetingOutput.oldDid.append(token) }

    /// Feed an event before the old code runs (so a command's guard is in place when the old code's own change comes back).
    func shadowBegin(_ event: MeetingOutput.Event) {
        if shadowMeetingOutput.depth == 0 { shadowMeetingOutput.label = "\(event)" }
        shadowMeetingOutput.depth += 1
        shadowSyncFacts()
        shadowFeed(event)
    }

    /// The old code finished: at the outermost hook, compare and write any difference.
    func shadowEnd() {
        shadowMeetingOutput.depth -= 1
        guard shadowMeetingOutput.depth == 0 else { return }
        let old = shadowMeetingOutput.oldDid, new = shadowMeetingOutput.newDid
        let label = shadowMeetingOutput.label
        shadowMeetingOutput.oldDid = []; shadowMeetingOutput.newDid = []
        let status = shadowMeetingOutput.output.status
        var differences: [(String, String)] = []
        if old != new { differences.append((old.joined(separator: ","), new.joined(separator: ","))) }
        if status.videoStopped != videoIsStopped {
            differences.append(("videoStopped=\(videoIsStopped)", "videoStopped=\(status.videoStopped) \(String(describing: status.videoStopReason))"))
        }
        if status.ownShare != ownShareStatus { differences.append(("ownShare=\(ownShareStatus)", "ownShare=\(status.ownShare)")) }
        if status.shareDelivery != shareDeliveryState {
            differences.append(("delivery=\(shareDeliveryState)", "delivery=\(status.shareDelivery)"))
        }
        for (o, n) in differences {
            ZoomMeetingSDKClient.videoLog("meeting-output shadow: \(label) old=<\(o)> new=<\(n)>")
        }
    }

    /// Zoom answered the old code's `setMyVideo`: the reducer hears it too.
    func shadowVideoRequestAnswered(on: Bool, accepted: Bool) {
        shadowOldDid(on ? "video:on" : "video:off")
        shadowFeed(.videoRequestAnswered(accepted: accepted))
    }

    /// Facts the old code reads from Zoom directly (joined, own share) reach the reducer as events when they differ.
    private func shadowSyncFacts() {
        let joined = zoomChatClient.myUserID != nil
        if roomVideoHeldOff != shadowMeetingOutput.output.heldOff { shadowFeed(.videoHeldOff(roomVideoHeldOff)) }
        if joined != shadowMeetingOutput.output.joined { shadowFeed(joined ? .zoomJoined : .zoomLeft) }
        let sharing = zoomChatClient.shareViewer.selfSharing
        if sharing != shadowMeetingOutput.output.zoomReportsOwnShare { shadowFeed(.zoomReportsOwnShare(sharing)) }
    }

    private func shadowFeed(_ event: MeetingOutput.Event) {
        let commands = shadowMeetingOutput.output.reduce(event, now: ProcessInfo.processInfo.systemUptime)
        for command in commands {
            switch command {
            case let .askZoomVideo(on): shadowMeetingOutput.newDid.append(on ? "video:on" : "video:off")
            case let .cameraStateForThisMeeting(move): shadowMeetingOutput.newDid.append("camera:\(move)")
            case .stopSharingForThisMeeting: shadowMeetingOutput.newDid.append("stopSharingForThisMeeting")
            case .stopZoomShare: shadowMeetingOutput.newDid.append("stopZoomShare")
            case .startShareChannel, .stopShareChannel, .log, .tell: break
            }
        }
    }
}
#endif
