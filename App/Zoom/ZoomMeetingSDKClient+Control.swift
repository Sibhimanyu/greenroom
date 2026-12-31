//
//  ZoomMeetingSDKClient+Control.swift
//  Greenroom
//
//  The roster, and every action a host can take on it.
//
//  Custom UI hands us bare video views and nothing else, so Greenroom's own
//  windows have to ask the SDK for both the roster and the actions.
//
//  Worth recording, because the header layout hides it: participant mute is NOT
//  a named method. There is no `muteUser:`. It is reached through the generic
//  `actionMeetingWithCmd:userID:onScreen:` with `ActionMeetingCmd_MuteAudio`,
//  which is why searching the headers for "mute" turns up only waiting-room
//  presets and callbacks. The same entry point carries mute-all, video mute,
//  unmute-by-self permission and meeting lock.
//
import AppKit
import Foundation
import ZoomSDK

@MainActor
extension ZoomMeetingSDKClient {

    // MARK: - Roster

    /// One participant, flattened into the facts the reference display draws.
    ///
    /// A value type on purpose: the display diffs these to decide what changed,
    /// and holding live `ZoomSDKUserInfo` objects across a refresh would mean
    /// reading SDK state at draw time from views that may outlive the user.
    struct RosterEntry: Identifiable, Equatable {
        var id: UInt32
        var name: String
        var isMyself: Bool
        var isHost: Bool
        var isCoHost: Bool
        var videoOn: Bool
        /// Muted, by themselves or by the host. `hasJoinedAudio == false` is a
        /// different state and is drawn differently: no microphone at all is
        /// not the same as a microphone that is off.
        var isMuted: Bool
        var hasJoinedAudio: Bool
        var isTalking: Bool
        var isRaisingHand: Bool
        var isSpotlighted: Bool
        var isPinned: Bool
        /// Zoom says they are recording the meeting on their own computer (participant-recording R5).
        var isRecordingLocally = false
        /// Lasts the whole meeting, across a rejoin; nil when Zoom gives none.
        var persistentID: String? = nil
    }

    private var actionController: ZoomSDKMeetingActionController? {
        ZoomSDK.shared().getMeetingService()?.getMeetingActionController()
    }

    /// The full roster, self included. Callers filter; this stays honest about
    /// who the SDK says is in the room.
    func meetingRoster() -> [RosterEntry] {
        guard let action = actionController else { return [] }
        let ids = (action.getParticipantsList() as? [NSNumber])?.map { $0.uint32Value } ?? []
        let spotlighted = spotlights.current(list: Self.userIDs(action.getSpotlightedUserList())) { id in
            var answer = ZoomSDKSpotlightResult_Unknown
            return action.canUnSpotlight(id, result: &answer) == ZoomSDKError_Success && answer == ZoomSDKSpotlightResult_Success
        }
        let pinned = pins.current(list: Self.userIDs(action.getPinnedUserListFromFirstView())) { _ in true }
        return ids.compactMap { id in
            guard let info = action.getUserByUserID(id) else { return nil }
            // Someone held at the door has no video to render and no state
            // worth acting on yet. They belong in the waiting-room count, not
            // as a black tile on the wall.
            guard !info.isInWaitingRoom() else { return nil }
            let audio = info.getAudioStatus()
            return RosterEntry(
                id: id,
                name: info.getUserName() ?? "Guest",
                isMyself: info.isMySelf(),
                isHost: info.isHost(),
                isCoHost: info.getUserRole() == UserRole_CoHost,
                videoOn: info.isVideoOn(),
                isMuted: audio == ZoomSDKAudioStatus_Muted
                    || audio == ZoomSDKAudioStatus_MutedByHost
                    || audio == ZoomSDKAudioStatus_MutedAllByHost,
                hasJoinedAudio: audio != ZoomSDKAudioStatus_None,
                isTalking: info.isTalking(),
                isRaisingHand: info.isRaisingHand(),
                isSpotlighted: spotlighted.contains(id),
                isPinned: pinned.contains(id),
                isRecordingLocally: recordingEvents.recorders.isRecording(id),
                persistentID: info.getPersistentId()
            )
        }
    }

    // MARK: - Per-participant actions

    /// Mute and unmute, via the generic command entry point. `ScreenType_First`
    /// is the only screen this app renders to; the parameter exists for dual
    /// monitor Zoom layouts we do not use.
    func setMuted(_ muted: Bool, userID: UInt32) -> Bool {
        run { $0.actionMeeting(with: muted ? ActionMeetingCmd_MuteAudio : ActionMeetingCmd_UnMuteAudio,
                               userID: userID, on: ScreenType_First) }
    }

    /// Turning a camera OFF is a real host power. Turning one ON is only a
    /// request the participant must accept, which is why Zoom's own UI labels
    /// it "ask to start video" - the button here says the same.
    func setVideoMuted(_ muted: Bool, userID: UInt32) -> Bool {
        run { $0.actionMeeting(with: muted ? ActionMeetingCmd_MuteVideo : ActionMeetingCmd_UnMuteVideo,
                               userID: userID, on: ScreenType_First) }
    }

    func spotlight(_ on: Bool, userID: UInt32) -> Bool {
        let ok = run { on ? $0.spotlightVideo(userID) : $0.unSpotlightVideo(userID) }
        if ok { spotlights.accepted(on, userID); roomEvents.changed() }
        return ok
    }

    func clearAllSpotlights() -> Bool {
        let ok = run { $0.unSpotlightAllVideos() }
        if ok { spotlights.reset(); roomEvents.changed() }
        return ok
    }

    func pin(_ on: Bool, userID: UInt32) -> Bool {
        let ok = run { on ? $0.pinVideo(toFirstView: userID) : $0.unPinVideo(fromFirstView: userID) }
        if ok {
            // One pin at a time on this view: a new one takes the last one's place.
            if on { pins.reset() }
            pins.accepted(on, userID); roomEvents.changed()
        }
        return ok
    }

    private static func userIDs(_ list: [Any]?) -> Set<UInt32> {
        PickedPeople.ids(list) { ($0 as? ZoomSDKUserInfo)?.getUserID() }
    }

    /// Zoom says who is spotlighted changed. The kinds of thing in its list are logged, never who.
    func noteSpotlightList(_ list: [Any]?) {
        let kinds = Set((list ?? []).map { String(describing: type(of: $0)) }).sorted().joined(separator: ", ")
        Self.videoLog("spotlight list changed: \(list?.count ?? 0) [\(kinds)], read as \(Self.userIDs(list).count)")
        roomEvents.changed()
    }

    func makeHost(userID: UInt32) -> Bool { run { $0.makeHost(userID) } }

    func setCoHost(_ on: Bool, userID: UInt32) -> Bool {
        run { on ? $0.assignCoHost(userID) : $0.revokeCoHost(userID) }
    }

    func rename(userID: UInt32, to name: String) -> Bool {
        run { $0.changeUserName(userID, newName: name) }
    }

    func lowerHand(userID: UInt32) -> Bool { run { $0.raiseHand(false, userID: userID) } }

    func expel(userID: UInt32) -> Bool { run { $0.expelUser(userID) } }

    // MARK: - Yourself

    /// The controls a teacher reaches for constantly, and the ones the first
    /// version of the panel simply did not have.
    ///
    /// There is no self-audio controller in this SDK; muting yourself is the
    /// same generic command used on anyone else, addressed to your own user ID.
    /// The panel used to hide every per-person control for `isMyself`, which is
    /// right for "make host" and wrong for the two buttons Zoom puts first.
    var myUserID: UInt32? { actionController?.getMyself()?.getUserID() }

    var iAmMutedByHost: Bool {
        guard let me = actionController?.getMyself() else { return false }
        let status = me.getAudioStatus()
        return status == ZoomSDKAudioStatus_MutedByHost || status == ZoomSDKAudioStatus_MutedAllByHost
    }

    /// In the meeting with its audio joined, muted or not.
    var iAmInAudio: Bool {
        guard isJoined, let me = actionController?.getMyself() else { return false }
        return me.getAudioStatus() != ZoomSDKAudioStatus_None
    }

    var iAmMuted: Bool {
        guard let me = actionController?.getMyself() else { return false }
        let status = me.getAudioStatus()
        return status == ZoomSDKAudioStatus_Muted
            || status == ZoomSDKAudioStatus_MutedByHost
            || status == ZoomSDKAudioStatus_MutedAllByHost
    }

    var myVideoIsOn: Bool { actionController?.getMyself()?.isVideoOn() ?? false }
    /// The owner's name as the meeting shows it (the "You" tile's video-off look while video is stopped).
    var myName: String? { actionController?.getMyself()?.getUserName() }
    var myHandIsRaised: Bool { actionController?.getMyself()?.isRaisingHand() ?? false }

    func setMyMute(_ muted: Bool) -> Bool {
        guard let me = myUserID else { return false }
        return setMuted(muted, userID: me)
    }

    /// Reads Zoom's own video flag for the owner once, a moment after InMeeting (R49.13). Waits 1.5 s so
    /// a meeting that starts with video on has reported it, then retries up to 5 times a second apart
    /// while Zoom has not yet named "myself". Reports exactly once per join, never loops on a result.
    func scheduleJoinVideoRead(attempt: Int = 0) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: attempt == 0 ? 1_500_000_000 : 1_000_000_000)
            guard let self, self.isJoined else { return }
            guard let me = self.actionController?.getMyself() else {
                if attempt < 5 { self.scheduleJoinVideoRead(attempt: attempt + 1) }
                return
            }
            let status = StopVideoRules.status(isVideoOn: me.isVideoOn())
            Self.videoLog("my video at join -> \(status)")
            self.onMyVideoAtJoin?(status)
        }
    }

    /// Zoom's own video mute for the owner. Called from one place only, Stop video
    /// (CoordinatorController+StopVideo.swift, R49); every other control goes through the camera state.
    func setMyVideo(on: Bool) -> Bool {
        guard let me = myUserID else { return false }
        return setVideoMuted(!on, userID: me)
    }

    /// Your computer audio. `None` is "not on audio at all", which is different
    /// from muted and is what the toolbar's Join audio answers.
    var iHaveJoinedAudio: Bool {
        guard let me = actionController?.getMyself() else { return true }
        return me.getAudioStatus() != ZoomSDKAudioStatus_None
    }

    func joinAudio() -> Bool {
        run { $0.actionMeeting(with: ActionMeetingCmd_JoinVoip, userID: 0, on: ScreenType_First) }
    }

    func setMyHand(raised: Bool) -> Bool {
        guard let me = myUserID else { return false }
        return run { $0.raiseHand(raised, userID: me) }
    }

    // MARK: - Meeting info, for the Info button

    /// What Zoom's own (i) button shows: how someone else gets into this room.
    ///
    /// All of it comes from one accessor, `getMeetingProperty`, rather than
    /// separate getters - which is why searching the headers for "getMeetingURL"
    /// finds nothing.
    struct MeetingInvite {
        var topic: String
        var number: String
        var passcode: String
        var joinURL: String

        /// One block of text to hand to a parent or a colleague. Built here so
        /// the panel and any future share sheet cannot word it differently.
        var shareText: String {
            var lines: [String] = []
            if !topic.isEmpty { lines.append(topic) }
            if !joinURL.isEmpty { lines.append("Join: \(joinURL)") }
            if !number.isEmpty { lines.append("Meeting ID: \(number)") }
            if !passcode.isEmpty { lines.append("Passcode: \(passcode)") }
            return lines.joined(separator: "\n")
        }
    }

    func meetingInvite() -> MeetingInvite? {
        guard let service = ZoomSDK.shared().getMeetingService() else { return nil }
        func property(_ command: MeetingPropertyCmd) -> String {
            service.getMeetingProperty(command) ?? ""
        }
        let invite = MeetingInvite(
            topic: property(MeetingPropertyCmd_Topic),
            number: property(MeetingPropertyCmd_MeetingNumber),
            passcode: property(MeetingPropertyCmd_MeetingPassword),
            joinURL: property(MeetingPropertyCmd_JoinMeetingUrl))
        // Nothing at all means we are not in a meeting yet; the caller should
        // show nothing rather than an empty panel.
        return invite.number.isEmpty && invite.joinURL.isEmpty ? nil : invite
    }

    // MARK: - Sharing

    /// Zoom's own screen share, which is separate from the composite this
    /// app sends as its camera. Both can run; they are different things, and the
    /// toolbar label has to say which.
    private var shareController: ZoomSDKASController? {
        ZoomSDK.shared().getMeetingService()?.getASController()
    }

    func shareableDisplays() -> [(id: CGDirectDisplayID, label: String)] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let number = screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let size = screen.frame.size
            return (CGDirectDisplayID(number.uint32Value),
                    "Display \(index + 1) \u{2014} \(Int(size.width))\u{00D7}\(Int(size.height))")
        }
    }

    func startShare(displayID: CGDirectDisplayID) -> Bool {
        shareController?.startMonitorShare(displayID) == ZoomSDKError_Success
    }

    func stopShare() -> Bool {
        askZoomToStopOwnShare() == ZoomSDKError_Success
    }

    // MARK: - Reactions

    /// Kept as a Swift enum so the UI never has to import ZoomSDK. The panel
    /// should know about students and actions, not about SDK constants.
    enum Reaction: String, CaseIterable {
        case thumbsUp   = "Thumbs up"
        case clap       = "Clap"
        case heart      = "Heart"
        case joy        = "Joy"
        case openMouth  = "Open mouth"
        case tada       = "Tada"

        fileprivate var sdkValue: ZoomSDKEmojiReactionType {
            switch self {
            case .thumbsUp:  return ZoomSDKEmojiReactionType_Thumbsup
            case .clap:      return ZoomSDKEmojiReactionType_Clap
            case .heart:     return ZoomSDKEmojiReactionType_Heart
            case .joy:       return ZoomSDKEmojiReactionType_Joy
            case .openMouth: return ZoomSDKEmojiReactionType_Openmouth
            case .tada:      return ZoomSDKEmojiReactionType_Tada
            }
        }
    }

    func send(_ reaction: Reaction) -> Bool {
        sendReaction(reaction.sdkValue)
    }

    private func sendReaction(_ type: ZoomSDKEmojiReactionType) -> Bool {
        ZoomSDK.shared().getMeetingService()?.getReactionController()
            .send(type) == ZoomSDKError_Success
    }

    // MARK: - Room-wide actions

    func muteEveryone() -> Bool {
        run { $0.actionMeeting(with: ActionMeetingCmd_MuteAll, userID: 0, on: ScreenType_First) }
    }

    /// Unmute-all is a request in Zoom's model, not a command: participants are
    /// asked, and each one accepts. Reported as sent, not as done.
    func askEveryoneToUnmute() -> Bool {
        run { $0.actionMeeting(with: ActionMeetingCmd_UnmuteAll, userID: 0, on: ScreenType_First) }
    }

    func setMeetingLocked(_ locked: Bool) -> Bool {
        run { $0.actionMeeting(with: locked ? ActionMeetingCmd_LockMeeting : ActionMeetingCmd_UnLockMeeting,
                               userID: 0, on: ScreenType_First) }
    }

    func lowerEveryHand() -> Bool { run { $0.lowerAllHands(false) } }

    func setAllowUnmuteSelf(_ allow: Bool) -> Bool {
        run { $0.actionMeeting(with: allow ? ActionMeetingCmd_EnableUnmuteBySelf : ActionMeetingCmd_DisableUnmuteBySelf,
                               userID: 0, on: ScreenType_First) }
    }

    func setAllowChat(_ allow: Bool) -> Bool { run { $0.allowParticipants(toChat: allow) } }
    func setAllowRename(_ allow: Bool) -> Bool { run { $0.allowParticipants(toRename: allow) } }
    func setAllowStartVideo(_ allow: Bool) -> Bool { run { $0.allowParticipants(toStartVideo: allow) } }
    func setFocusMode(_ on: Bool) -> Bool { run { $0.turnFocusMode(on: on) } }

    /// Local only: stops audio reaching this Mac. It does not mute anyone for
    /// each other, and the button has to say so or it reads as mute-all.
    func setIncomingAudioStopped(_ stopped: Bool) -> Bool { run { $0.stopIncomingAudio(stopped) } }

    func suspendAllActivities() -> Bool { run { $0.suspendParticipantsActivities() } }

    // MARK: - Readable room state

    struct RoomFlags: Equatable {
        var chatAllowed = true
        var shareAllowed = true
        var renameAllowed = true
        var startVideoAllowed = true
        var unmuteSelfAllowed = true
        var focusModeOn = false
        var incomingAudioStopped = false
        var iAmHostOrCoHost = false
        var canSuspend = false
    }

    func roomFlags() -> RoomFlags {
        guard let action = actionController else { return RoomFlags() }
        let me = action.getMyself()
        return RoomFlags(
            chatAllowed: action.isParticipantsChatAllowed(),
            shareAllowed: action.isParticipantsShareAllowed(),
            renameAllowed: action.isParticipantsRenameAllowed(),
            startVideoAllowed: action.isParticipantsStartVideoAllowed(),
            unmuteSelfAllowed: action.isParticipantsUnmuteSelfAllowed(),
            focusModeOn: action.isFocusModeOn(),
            incomingAudioStopped: action.isIncomingAudioStopped(),
            iAmHostOrCoHost: (me?.isHost() ?? false) || (me?.getUserRole() == UserRole_CoHost),
            canSuspend: action.canSuspendParticipantsActivities()
        )
    }

    // MARK: - Waiting room

    /// People held at the door. A class that starts on time needs this visible,
    /// not buried: a student stuck in the waiting room looks identical to a
    /// student who never showed up.
    func waitingRoomNames() -> [(id: UInt32, name: String)] {
        guard let room = ZoomSDK.shared().getMeetingService()?.getWaitingRoomController(),
              room.isSupportWaitingRoom(),
              let ids = room.getWaitRoomUserList() as? [NSNumber] else { return [] }
        let people = ids.map { number -> WaitingPerson in
            let id = number.uint32Value
            return WaitingPerson(id: id, name: room.getWaitingRoomUserInfo(id)?.getUserName() ?? "Guest")
        }
        // Longest waiting first (WaitingRoomLedger), so the list never shuffles.
        roomEvents.syncWaiting(present: Set(people.map(\.id)))
        return roomEvents.waiting.ordered(people).map { ($0.id, $0.name) }
    }

    func admitFromWaitingRoom(userID: UInt32) -> Bool {
        ZoomSDK.shared().getMeetingService()?.getWaitingRoomController()
            .admit(toMeeting: userID) == ZoomSDKError_Success
    }

    func admitEveryoneWaiting() -> Bool {
        ZoomSDK.shared().getMeetingService()?.getWaitingRoomController()
            .admitAllToMeeting() == ZoomSDKError_Success
    }

    // MARK: -

    /// Every action funnels through here so a failure is a `false` rather than a
    /// silently discarded `ZoomSDKError`. The control surface reports what did
    /// not work; swallowing these is how the black screen-share bug survived
    /// four releases.
    private func run(_ body: (ZoomSDKMeetingActionController) -> ZoomSDKError) -> Bool {
        guard let action = actionController else { return false }
        return body(action) == ZoomSDKError_Success
    }
}
