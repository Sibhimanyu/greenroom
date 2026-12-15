//
//  StopVideoRules.swift
//  Greenroom
//
//  Stop video (GLOSSARY.md; spec R49; owner, 2026-11-26, option A): Zoom's own video off for the owner,
//  everyone sees the owner's name or avatar. Since R29 the screen is a separate Zoom share, so a share
//  keeps going while video is stopped. Since R30.1 camera Off and Stop video are one thing: the camera
//  button, its shortcut, the camera menu row, Home's Camera switch and Zoom's own callback keep the two in
//  step (`requestToMatch`), so camera Off really turns Zoom's video off and nothing sends an "off card"
//  picture. The local stage and the recording keep running. R114.2: "Zoom's video should be on" is ONE rule,
//  `ShareDeliveryRules.zoomVideoShouldBeOn`: camera Off (or Only me) with In my video and a screen shared keeps the
//  video on, because the screen is in it. Every function here takes that answer, never `cameraState == .off`.
//
//  Zoom's own state is the truth for "video stopped": the coordinator reads it back from the SDK's
//  video-status callback (`OwnVideoStatus`), so a stop made by Zoom or a co-host shows too.
//
//  This file decides, from camera state x video stopped, the camera button's icon, colour, words and
//  caption, what its click does, the menu row, and which moments clear it. Foundation only: the test
//  target compiles it as it is (Tests/StopVideoRulesTests.swift, Tests/CameraMatrixTests.swift).
//
import Foundation

/// Zoom's word for the owner's own video, as a plain value (App/Zoom maps the SDK's status onto it).
enum OwnVideoStatus: Equatable {
    case on
    case off
    /// A host or co-host stopped it (Zoom's MutedByHost).
    case stoppedByHost
    /// Zoom would not say (its None).
    case unknown
}

/// What a press on the one camera button does (R30.1): Zoom's real video, on or off, always.
enum CameraButtonPress: Equatable {
    case startVideo, stopVideo
}

enum StopVideoRules {
    static let stopTitle = "Stop video"
    static let startTitle = "Start video"
    static var stoppedWords: String { VisibilitySymbol.videoStopped.words }
    /// The menu row's one line, while video goes out (R30.1: a screen share is its own Zoom share and goes on).
    static let stopNote = "Everyone sees your name. A screen share, if you have one, keeps going."
    /// The menu row's one line, while video is stopped.
    static let startNote = "Everyone sees your picture again."

    /// What Greenroom asks Zoom for.
    enum Request: Equatable { case stop, start }

    static func request(videoStopped: Bool) -> Request { videoStopped ? .start : .stop }

    /// The session-log line when Zoom refuses; nil when it accepted. Either way the UI waits for Zoom's
    /// callback, so a refusal leaves it as it was.
    static func refusalLine(_ request: Request, accepted: Bool) -> String? {
        guard !accepted else { return nil }
        return "\(request == .stop ? stopTitle : startTitle): Zoom refused. Nothing changed."
    }

    /// What the shortcut ran into (`CoordinatorController.toggleStopVideo`'s answer).
    enum ShortcutOutcome: Equatable {
        case notInMeeting
        case asked(Request, accepted: Bool)
    }

    /// The shortcut's toast.
    struct ShortcutToast: Equatable {
        enum Style: Equatable { case done, refused, quiet }
        var title: String
        var style: Style
    }

    /// "Video stopped" / "Video on"; a refusal says so; outside a meeting a quiet word and nothing else.
    static func shortcutToast(_ outcome: ShortcutOutcome) -> ShortcutToast {
        switch outcome {
        case .notInMeeting:
            return ShortcutToast(title: "Stop video works during a meeting", style: .quiet)
        case let .asked(request, accepted):
            if let line = refusalLine(request, accepted: accepted) { return ShortcutToast(title: line, style: .refused) }
            return ShortcutToast(title: request == .stop ? stoppedWords : "Video on", style: .done)
        }
    }

    /// R114.2: the one "video is stopped" the labels read: Zoom's own flag, or, in a meeting, the rule saying the meeting's
    /// video should be off (so the button, the menus and the caption agree with each other before Zoom's callback lands).
    static func videoIsStopped(zoomStopped: Bool, inMeeting: Bool, state: ShareDeliveryRules.State) -> Bool {
        zoomStopped || (inMeeting && !ShareDeliveryRules.zoomVideoShouldBeOn(state))
    }

    /// The menu-bar menu's item, in its title case.
    static func menuBarTitle(videoStopped: Bool) -> String { videoStopped ? "Start Video" : "Stop Video" }

    // MARK: Zoom's state, and the moments

    /// Zoom's callback is the truth. An unknown status changes nothing.
    static func videoStopped(after status: OwnVideoStatus, was: Bool) -> Bool {
        switch status {
        case .on: return false
        case .off, .stoppedByHost: return true
        case .unknown: return was
        }
    }

    // MARK: One thing: camera Off and Zoom's video (R30.1)

    /// What to ask Zoom so its video matches `ShareDeliveryRules.zoomVideoShouldBeOn`: off stops it, on starts it. nil when
    /// they already agree. The caller asks only in a meeting, and never from Zoom's own callback.
    static func requestToMatch(videoWanted: Bool, videoStopped: Bool) -> Request? {
        if !videoWanted, !videoStopped { return .stop }
        if videoWanted, videoStopped { return .start }
        return nil
    }

    /// What the camera state should become when Zoom's own word changed the video (a co-host, Zoom): nil when it
    /// already agrees. Stopped is Off, but only where Off would stop the video too (with In my video and a screen shared,
    /// the video carries the screen without the camera, so a stop leaves the camera alone); started comes back as the last
    /// on state, but only where the camera being off means video off.
    enum CameraFollow: Equatable { case turnOff, turnOn }
    static func cameraFollowing(videoStopped: Bool, state: ShareDeliveryRules.State) -> CameraFollow? {
        var off = state, on = state
        off.cameraOff = true; on.cameraOff = false
        if videoStopped, !state.cameraOff, !ShareDeliveryRules.zoomVideoShouldBeOn(off) { return .turnOff }
        if !videoStopped, state.cameraOff, !ShareDeliveryRules.zoomVideoShouldBeOn(state) { return .turnOn }
        return nil
    }

    /// What Start video does to the camera: it comes back on only where it being off keeps the video off.
    static func startTurnsCameraOn(state: ShareDeliveryRules.State) -> Bool {
        state.cameraOff && !ShareDeliveryRules.zoomVideoShouldBeOn(state)
    }

    /// At join: what Greenroom asks Zoom, once. A video that should be off joins with it off (stop it if Zoom started it);
    /// a room that started the owner's video off while it should be on gets it started (R49.13).
    enum JoinAction: Equatable { case none, start, stop }
    static func joinAction(status: OwnVideoStatus, videoWanted: Bool, ownerStoppedThisMeeting: Bool,
                           alreadyTried: Bool) -> JoinAction {
        if !videoWanted { return status == .on && !alreadyTried ? .stop : .none }
        return shouldAutoStart(atJoin: status, ownerStoppedThisMeeting: ownerStoppedThisMeeting,
                               alreadyTried: alreadyTried) ? .start : .none
    }

    /// A layout switch or Snap Back never starts the video. Start begins with video on (as today) and
    /// the end of the meeting clears it. Nothing here ever stops it.
    static func videoStopped(after moment: CameraStateSession.Moment, was: Bool) -> Bool {
        switch moment {
        case .start, .end: return false
        case .snapBack, .layoutSwitch: return was
        }
    }

    // MARK: Zoom starts the meeting with the owner's video off (R49.13)

    /// Zoom's own flag for the owner, as a status.
    static func status(isVideoOn: Bool) -> OwnVideoStatus { isVideoOn ? .on : .off }

    /// At join only (once per meeting): Zoom says the owner's video is off (a room set to "Host video:
    /// off"), so Greenroom starts it. Never after the owner's own stop in this meeting, never when a
    /// host stopped it, never a second try. A later stop, by the owner, a co-host or Zoom, is never
    /// undone: this is asked once, at join, and nowhere else.
    static func shouldAutoStart(atJoin status: OwnVideoStatus, ownerStoppedThisMeeting: Bool, alreadyTried: Bool) -> Bool {
        status == .off && !ownerStoppedThisMeeting && !alreadyTried
    }

    /// The one log line when Zoom refuses the automatic start (e.g. a host-only restriction).
    static let autoStartRefusedLine = "Zoom started the meeting with your video off and refused to start it. Video stopped; use Start video."

    // MARK: The camera button

    /// A click is Zoom's video on or off, always (R30.1); the camera shortcut does the same.
    static func press(videoStopped: Bool) -> CameraButtonPress { videoStopped ? .startVideo : .stopVideo }

    /// The bar's, the toolbar's and the "You" tile's camera button. Stopped: Zoom's red, filled
    /// video.slash (`VisibilitySymbol.videoStopped`), which camera state Off (the quiet outline) never
    /// wears. Otherwise the camera state's own cell.
    /// `videoStopped` is `videoIsStopped` (R114.2): camera Off with no video wears the red mark (R30.1), camera Off with a
    /// screen on air in the video does not (the video is on).
    static func cell(state: CameraState, videoStopped: Bool) -> MeetingBarModel.IconCell {
        guard videoStopped else { return MeetingBarModel.cameraStateCell(state) }
        let symbol = VisibilitySymbol.videoStopped
        return MeetingBarModel.IconCell(
            symbol: symbol.name,
            help: "\(stoppedWords). Everyone sees your name. Click to start video again.",
            spoken: "\(stoppedWords). Click to start video",
            on: false, symbolBadge: symbol.badge, tint: symbol.tint)
    }

    /// The Meeting toolbar's caption under the camera glyph: what a press does, as Zoom words it (R30.1).
    static func caption(videoStopped: Bool) -> String { videoStopped ? startTitle : stopTitle }

    /// The camera menu's last row, after a divider: "Stop video", or "Start video" while stopped.
    static func menuRow(videoStopped: Bool, toggle: @escaping () -> Void) -> [MenuEntry] {
        [.separator,
         .item(videoStopped ? startTitle : stopTitle, note: videoStopped ? startNote : stopNote, toggle)]
    }
}
