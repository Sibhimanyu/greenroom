//
//  ChannelRules.swift
//  Greenroom
//
//  One model (docs/specs/studio-recording.md, R29): Zoom always gets the plain camera as video and,
//  while the person shares, the screen as a real Zoom share beside it. Never the Stage, never the
//  program. This file decides whether the share channel runs, what the camera picture is made of, and
//  the words when Zoom refuses the share. Pure; the coordinator applies the answer.
//
import CoreGraphics
import Foundation

enum ChannelRules {
    /// How the share channel stands. `refused` is remembered until what is shared changes kind.
    enum ShareChannelState: Equatable { case idle, running, refused(String) }

    struct Plan: Equatable {
        /// The share channel (external share source) should be running (R29.2).
        var runsShareChannel: Bool
        /// R29.7: say why nothing is shared with the meeting after a refusal.
        var refusalSentence: String?
    }

    /// R29.2, R29.3, R29.7. The camera channel has no plan: it always carries the plain camera (R29.1).
    static func plan(sharesNothing: Bool, shareChannel: ShareChannelState) -> Plan {
        // R29.3: nothing shared, no share channel.
        if sharesNothing { return Plan(runsShareChannel: false, refusalSentence: nil) }
        // R29.7: Zoom refused the share: nothing is shared with the meeting (never the Stage in its place).
        if case .refused(let reason) = shareChannel {
            return Plan(runsShareChannel: false, refusalSentence: refusalSentence(reason: reason))
        }
        return Plan(runsShareChannel: true, refusalSentence: nil)
    }

    /// What the plain camera picture is drawn from (R29.1).
    enum CameraPicture: Equatable {
        /// The raw camera, full frame: no shape, cutout, background, blur or screen.
        case rawCamera
        /// No camera in the picture (Off, Only me, no device): the card, as a camera that is off shows today.
        case offCard
    }

    static func cameraPicture(cameraInFrame: Bool) -> CameraPicture { cameraInFrame ? .rawCamera : .offCard }

    /// R29.7: a refusal is tried again when what is shared changes kind (the other sharer may be gone,
    /// or the person picked something else); a share that ends clears it.
    static func stateAfterShareChange(_ state: ShareChannelState, old: ShareTarget.Kind, new: ShareTarget.Kind) -> ShareChannelState {
        if case .refused = state, old != new { return .idle }
        return state
    }

    /// R30.14: a refusal because someone else was sharing is tried again when their share ends (the other reasons
    /// do not change by themselves; they are tried again when what is shared changes kind, above).
    static func retriesAfterOtherShareEnded(_ state: ShareChannelState) -> Bool {
        if case .refused("other-sharing") = state { return true }
        return false
    }

    /// R90.7: the one answer to "am I sharing with the meeting right now": a share is chosen and Zoom has not refused
    /// or ended it. The Share menu's ticks, Draw, the warning and the share tile all read this, never the chosen target alone.
    static func sharesWithMeeting(targetSharesNothing: Bool, shareChannel: ShareChannelState) -> Bool {
        if targetSharesNothing { return false }
        if case .refused = shareChannel { return false }
        return true
    }

    /// R29.7: a refusal only counts while something is shared (a late "ended" after Stop sharing is not news).
    static func recordsRefusal(sharesNothing: Bool) -> Bool { !sharesNothing }

    /// R29.7. `reason` is the key the SDK layer gave (`ZoomMeetingSDKClient.shareRefusalKey`).
    static func refusalSentence(reason: String) -> String {
        let why: String
        switch reason {
        case "other-sharing": why = "Someone else is sharing, and this meeting allows one sharer."
        case "host-only": why = "Only the host can share in this meeting."
        case "disabled": why = "Sharing is turned off in this meeting."
        case "ended": why = "Zoom ended your screen share."
        case "no-licence": why = "Zoom did not allow a custom share for this app."
        default: why = "Zoom would not start your screen share."
        }
        return "\(why) Nothing is shared with the meeting. Your recording still has your screen."
    }

    /// R100.1: the share sent to Zoom is always this size, from the first frame. Every picture (a small window,
    /// the whole screen, the whiteboard) is letterboxed into it by `I420Converter`, never squeezed.
    static let shareSendSize = CGSize(width: 1920, height: 1080)

    /// R19.8: the share plate's own size (not what is sent: see `shareSendSize`), never larger than 1920x1080, same shape, even numbers. A screen that
    /// is smaller is not enlarged.
    static func shareFrameSize(screen: CGSize, limit: CGSize = CGSize(width: 1920, height: 1080)) -> CGSize {
        guard screen.width >= 2, screen.height >= 2 else { return limit }
        let s = min(1, limit.width / screen.width, limit.height / screen.height)
        let w = max(2, Int((screen.width * s).rounded()) & ~1)
        let h = max(2, Int((screen.height * s).rounded()) & ~1)
        return CGSize(width: w, height: h)
    }

    /// R19.8: at most 15 frames a second.
    static let shareFrameRate = 15
}
