//
//  MeetingOutput.swift
//  Greenroom
//
//  Meeting output (docs/specs/meeting-output.md, ADR 0006): what everyone in the meeting gets from the owner.
//  Is my video stopped (and why), am I sharing, how is the share delivered. A pure reducer: events in
//  (Zoom's reports, the owner's presses, the Meeting setup's in-use values), commands out (what the driver
//  asks Zoom or the Meeting setup to do). It holds the state that used to be loose coordinator fields.
//  The rules stay where they were (StopVideoRules, ShareDeliveryRules, ChannelRules, OwnShareStatus,
//  OwnShareStopLedger); this only wires them into a sequence. Foundation only: no app or SDK types.
//
//  In P1 the old path is still in charge and a DEBUG-only shadow compares this with it (R8).
//  Spec: meeting-output R1, R2, R5, R7.
//
import Foundation

struct MeetingOutput: Equatable {

    // MARK: Events and commands

    enum Event: Equatable {
        /// The Start sequence began a meeting (`CameraStateSession.Moment.start`): per-meeting memory clears.
        case meetingStarted
        /// The meeting ended: everything per-meeting clears, the share channel is let go.
        case meetingEnded
        /// Zoom gave this Mac a user id (joined) / lost it.
        case zoomJoined
        case zoomLeft
        /// The Meeting setup's in-use values changed (or the pipeline noticed a delivery input changed).
        /// `cameraChanged`: the camera state is what moved (R30.1: ask Zoom to match, always).
        case setupChanged(ShareDeliveryRules.State, cameraChanged: Bool)
        /// What is shared changed kind (a screen, a window, the whiteboard, nothing): a refusal is tried again.
        case shareKindChanged
        /// Zoom's video-status callback for the owner (incl. stopped by host).
        case myVideoStatus(OwnVideoStatus)
        /// Zoom's read of the owner's video, once, just after join.
        case joinVideoRead(OwnVideoStatus)
        /// The owner pressed the one camera button / shortcut.
        case ownerPressedVideoButton
        /// Zoom's answer to the last `setMyVideo` command.
        case videoRequestAnswered(accepted: Bool)
        /// The host asked the owner to start their video. P1: recorded, no UI.
        case hostAskedToStartVideo
        case hostRequestDismissed
        /// The video was stopped by someone before the call dropped, and this call keeps it off (or no longer does).
        case videoHeldOff(Bool)
        /// The owner pressed Stop sharing in any Greenroom control.
        case ownerStoppedOwnShare
        /// "Share again" after Zoom ended the share.
        case shareAgain
        /// Zoom's report of a share from this Mac (`ShareViewer.selfSharing`).
        case zoomReportsOwnShare(Bool)
        /// The share channel's source went to Zoom, and Zoom's answers: it stopped (whoever caused it), the share failed
        /// to start, or the SDK layer refused with a key.
        case shareChannelStarted
        case zoomShareStopped(someoneElseSharing: Bool)
        case zoomShareFailedToStart
        case shareRefused(key: String)
    }

    enum Command: Equatable {
        /// Ask Zoom to start or stop the owner's video. Never produced by a Zoom report (the guard).
        case askZoomVideo(on: Bool)
        /// The camera state follows Zoom's video, for this meeting. Must not ask Zoom again.
        case cameraStateForThisMeeting(StopVideoRules.CameraFollow)
        case startShareChannel
        case stopShareChannel
        /// Stop Zoom's own share (a display shared through Zoom itself).
        case stopZoomShare
        /// What is shared goes off for this meeting only, through the Meeting setup (`SharePopoutRules.settingShared(false, ...)`).
        case stopSharingForThisMeeting
        /// A session-log line.
        case log(String)
        /// A sentence for the owner (log and toast): a refusal.
        case tell(String)
    }

    enum StopReason: Equatable { case byMe, byHost, refused, notInMeeting }

    /// R1: the one answer every surface reads.
    struct Status: Equatable {
        var videoStopped: Bool
        /// nil while the video is going out.
        var videoStopReason: StopReason?
        var ownShare: OwnShareStatus
        var shareDelivery: ShareDeliveryRules.State
        /// The host asked to start the video and nothing has answered it yet.
        var hostAsksToStartVideo: Bool
    }

    // MARK: State

    enum Origin: Equatable { case sync, join, toggle(turnsCameraOn: Bool) }
    struct PendingRequest: Equatable { var on: Bool; var origin: Origin }

    private(set) var delivery = ShareDeliveryRules.State()
    private(set) var joined = false
    /// Zoom's own flag for the owner's video (old `videoStopped`).
    private(set) var zoomStopped = false
    private(set) var stoppedByHost = false
    private(set) var lastStartRefused = false
    private(set) var ownerStoppedVideoThisMeeting = false
    private(set) var autoStartedVideoThisMeeting = false
    private(set) var lastVideoWanted: Bool?
    private(set) var hostAsksToStartVideo = false
    private(set) var heldOff = false
    private(set) var shareChannel = ChannelRules.ShareChannelState.idle
    private(set) var shareChannelActive = false
    private(set) var zoomReportsOwnShare = false
    private(set) var ledger = OwnShareStopLedger()
    private var pending: PendingRequest?
    /// The reducer's guard: set when it told the camera to follow Zoom; the next camera change is that one.
    private var followingZoom = false

    init() {}

    var status: Status {
        let stopped = StopVideoRules.videoIsStopped(zoomStopped: zoomStopped, inMeeting: joined, state: delivery)
        var reason: StopReason?
        if stopped {
            if !joined { reason = .notInMeeting }
            else if stoppedByHost { reason = .byHost }
            else if lastStartRefused { reason = .refused }
            else { reason = .byMe }
        }
        return Status(
            videoStopped: stopped, videoStopReason: reason,
            ownShare: OwnShareStatus.make(targetSharesNothing: delivery.sharesNothing,
                                          delivery: ShareDeliveryRules.effective(delivery),
                                          channel: shareChannel, zoomReportsOwnShare: zoomReportsOwnShare),
            shareDelivery: delivery, hostAsksToStartVideo: hostAsksToStartVideo)
    }

    var videoWanted: Bool { CallFacts.videoWanted(rule: ShareDeliveryRules.zoomVideoShouldBeOn(delivery), heldOff: heldOff) }

    // MARK: Reducer

    mutating func reduce(_ event: Event, now: TimeInterval = 0) -> [Command] {
        let following = followingZoom
        followingZoom = false
        var out: [Command] = []
        switch event {
        case .meetingStarted:
            clearMeeting(); zoomStopped = false; lastVideoWanted = nil
        case .meetingEnded:
            if shareChannelActive { out += stopChannel(now: now) }
            clearMeeting(); zoomStopped = false
            joined = false; lastVideoWanted = nil; shareChannel = .idle; zoomReportsOwnShare = false
        case .zoomJoined:
            joined = true
            out += applyChannel(now: now)
        case .zoomLeft:
            joined = false
        case let .setupChanged(state, cameraChanged):
            delivery = state
            if cameraChanged { out += syncVideo(followingZoom: following) }
            else if lastVideoWanted != videoWanted { out += syncVideo(followingZoom: false) }
            out += applyChannel(now: now)
        case .shareKindChanged:
            // A refusal is tried again when what is shared changes kind (R29.7).
            if case .refused = shareChannel { shareChannel = .idle }
            out += applyChannel(now: now)
        case let .myVideoStatus(status):
            out += noteVideoStatus(status, follows: true)
        case let .joinVideoRead(status):
            // Shows Zoom's truth only; never moves the camera.
            out += noteVideoStatus(status, follows: false)
            switch StopVideoRules.joinAction(status: status, videoWanted: videoWanted,
                                             ownerStoppedThisMeeting: ownerStoppedVideoThisMeeting,
                                             alreadyTried: autoStartedVideoThisMeeting) {
            case .none: break
            case .start:
                autoStartedVideoThisMeeting = true
                out.append(.log("Zoom started the meeting with your video off. Starting it."))
                out.append(request(on: true, .join))
            case .stop:
                autoStartedVideoThisMeeting = true
                out.append(.log("Nothing of yours is in the meeting's video, so your video is stopped for the meeting."))
                out.append(request(on: false, .join))
            }
        case .ownerPressedVideoButton:
            guard joined else { break }
            let ask = StopVideoRules.request(videoStopped: status.videoStopped)
            let turnsCameraOn = StopVideoRules.startTurnsCameraOn(state: delivery)
            out.append(request(on: ask == .start, .toggle(turnsCameraOn: turnsCameraOn)))
        case let .videoRequestAnswered(accepted):
            guard let asked = pending else { break }
            pending = nil
            let ask: StopVideoRules.Request = asked.on ? .start : .stop
            lastStartRefused = !accepted && asked.on
            if !asked.on, accepted { ownerStoppedVideoThisMeeting = true }
            if !accepted {
                let line = asked.origin == .join && asked.on
                    ? StopVideoRules.autoStartRefusedLine : StopVideoRules.refusalLine(ask, accepted: false)
                if let line { out.append(.log(line)) }
            } else if case let .toggle(turnsCameraOn) = asked.origin {
                if !asked.on { out += follow(.turnOff) }
                else if turnsCameraOn { out += follow(.turnOn) }
            }
        case .hostAskedToStartVideo:
            hostAsksToStartVideo = true
        case .hostRequestDismissed:
            hostAsksToStartVideo = false
        case let .videoHeldOff(on):
            heldOff = on
        case .ownerStoppedOwnShare:
            switch status.ownShare.stopAction {
            case .turnTargetOff:
                out.append(.stopSharingForThisMeeting)
                out.append(.log("Stopped sharing"))
            case .stopZoomShare:
                ledger.stopRequested(now: now)
                out.append(.stopZoomShare)
            case .nothingToStop: break
            }
        case .shareAgain:
            shareChannel = .idle
            out += applyChannel(now: now)
        case let .zoomReportsOwnShare(on):
            zoomReportsOwnShare = on
        case .shareChannelStarted:
            shareChannelActive = true
            ledger.shareStarted()
            shareChannel = .running
        case let .zoomShareStopped(someoneElse):
            guard shareChannelActive else { break }
            let ending = ledger.ended(now: now, someoneElseSharing: someoneElse)
            if let key = ending.refusalKey { out += refuse(key, now: now) }
            else { shareChannelActive = false }
        case .zoomShareFailedToStart:
            guard shareChannelActive else { break }
            out += refuse("other", now: now)
        case let .shareRefused(key):
            out += refuse(key, now: now)
        }
        return out
    }

    // MARK: Pieces

    private mutating func clearMeeting() {
        ownerStoppedVideoThisMeeting = false
        autoStartedVideoThisMeeting = false
        stoppedByHost = false
        lastStartRefused = false
        hostAsksToStartVideo = false
        pending = nil
    }

    private mutating func request(on: Bool, _ origin: Origin) -> Command {
        pending = PendingRequest(on: on, origin: origin)
        return .askZoomVideo(on: on)
    }

    private mutating func follow(_ move: StopVideoRules.CameraFollow) -> [Command] {
        followingZoom = true
        return [.cameraStateForThisMeeting(move)]
    }

    /// The camera state, the share or its delivery moved: Zoom's video follows (R30.1, R114.2).
    /// Only in a meeting, and never when the change came from Zoom's own report (the guard).
    private mutating func syncVideo(followingZoom skip: Bool) -> [Command] {
        lastVideoWanted = videoWanted
        guard !skip, joined else { return [] }
        guard let ask = StopVideoRules.requestToMatch(videoWanted: videoWanted, videoStopped: zoomStopped) else { return [] }
        return [request(on: ask == .start, .sync)]
    }

    /// Zoom's word on the owner's video. Produces a camera follow, never a Zoom request.
    private mutating func noteVideoStatus(_ s: OwnVideoStatus, follows: Bool) -> [Command] {
        let next = StopVideoRules.videoStopped(after: s, was: zoomStopped)
        guard next != zoomStopped else { return [] }
        zoomStopped = next
        stoppedByHost = next && s == .stoppedByHost
        if !next { hostAsksToStartVideo = false; lastStartRefused = false }
        var out: [Command] = [.log(next ? (s == .stoppedByHost ? "Video stopped by the host."
                                                              : "Video stopped. Everyone sees your name.")
                                        : "Video started. Everyone sees your picture again.")]
        guard follows else { return out }
        switch StopVideoRules.cameraFollowing(videoStopped: next, state: delivery) {
        case .turnOff?: out += follow(.turnOff)
        case .turnOn?: out += follow(.turnOn)
        case nil: break
        }
        return out
    }

    private mutating func stopChannel(now: TimeInterval) -> [Command] {
        ledger.stopRequested(now: now)
        shareChannelActive = false
        if case .running = shareChannel { shareChannel = .idle }
        return [.stopShareChannel]
    }

    /// Start or stop the Zoom share to match the plan (R29.2, R29.3).
    private mutating func applyChannel(now: TimeInterval) -> [Command] {
        let plan = ChannelRules.plan(sharesNothing: !ShareDeliveryRules.startsZoomShare(delivery), shareChannel: shareChannel)
        if !plan.runsShareChannel { return shareChannelActive ? stopChannel(now: now) : [] }
        guard joined, !shareChannelActive else { return [] }
        return [.startShareChannel]
    }

    /// A refusal or an ending by Zoom: remembered while something is shared, said once.
    private mutating func refuse(_ key: String, now: TimeInterval) -> [Command] {
        shareChannelActive = false
        guard ChannelRules.recordsRefusal(sharesNothing: delivery.sharesNothing) else { return [] }
        shareChannel = .refused(key)
        var out: [Command] = []
        let plan = ChannelRules.plan(sharesNothing: !ShareDeliveryRules.startsZoomShare(delivery), shareChannel: shareChannel)
        if let sentence = plan.refusalSentence { out.append(.tell(sentence)) }
        return out + applyChannel(now: now)
    }
}
