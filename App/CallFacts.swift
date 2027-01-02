//
//  CallFacts.swift
//  Greenroom Rooms
//
//  Every fact that belongs to one call and starts empty. The coordinator holds one (`callFacts`), and only
//  `callBegins()` and `callEnded()` replace it, so a room that joins again after a drop knows nothing of the call
//  before. What the person chose (camera, mute, speaker, what is shared) is not here: it outlives a drop.
//  Pure and Foundation only (Tests/RoomCallFactsTests.swift).
//

import Foundation

struct CallFacts: Equatable {
    /// Stop video in this call (R49.13): by you, or by Greenroom because the camera is off.
    var ownerStoppedVideoThisMeeting = false
    /// Greenroom has already asked for the video once, at join.
    var autoStartedVideoThisMeeting = false
    /// The call\u{2019}s host or co-host stopped your video.
    var videoStoppedByHost = false
    /// What "the video should be on" last said, so the call is asked only when it flips.
    var lastZoomVideoWanted: Bool?
    /// The mode the old Start began with (the Home Mode switch can move afterwards).
    var sessionStartMode: MeetingMode?
    /// The meeting this session created: only one Greenroom made is Greenroom\u{2019}s to end for everyone.
    var meetingCreatedHere: String?
    /// The low-video warning has been given.
    var warnedMeetingVideoLow = false
    /// The connection dropped and the call is trying to come back by itself.
    var reconnectingMeeting = false
    /// The take wants the call\u{2019}s sound and is waiting for it.
    var meetingAudioWaiting = false

    /// Whether the call\u{2019}s video should be on: the rule (camera, delivery, what is shared), unless a stop from the
    /// call before is still held.
    static func videoWanted(rule: Bool, heldOff: Bool) -> Bool { rule && !heldOff }

    /// What the join read asks for (`StopVideoRules.joinAction`, from this call\u{2019}s facts).
    func joinAction(status: OwnVideoStatus, videoWanted: Bool) -> StopVideoRules.JoinAction {
        StopVideoRules.joinAction(status: status, videoWanted: videoWanted,
                                  ownerStoppedThisMeeting: ownerStoppedVideoThisMeeting,
                                  alreadyTried: autoStartedVideoThisMeeting)
    }

    /// Asked as the call drops: somebody stopped the video and the camera alone would not keep it off (One picture
    /// with a screen shared). The next call must then keep it off until you start it.
    func holdsVideoOff(videoStopped: Bool, ruleWantsVideo: Bool) -> Bool {
        videoStopped && ruleWantsVideo && (ownerStoppedVideoThisMeeting || videoStoppedByHost)
    }
}
