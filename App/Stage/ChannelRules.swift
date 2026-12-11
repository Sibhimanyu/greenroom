//
//  ChannelRules.swift
//  Greenroom
//
//  Camera and screen as separate Zoom channels (docs/specs/studio-recording.md, R19):
//  what the camera channel carries, whether a share channel runs, whether "Send to the
//  meeting too" is offered, and the words when Zoom refuses the share. Pure; the
//  coordinator applies the answer.
//
import CoreGraphics
import Foundation

enum ChannelRules {
    /// What the camera channel (`ZoomVideoSender`) carries.
    enum CameraCarries: Equatable {
        /// The Stage as today: screen with the camera on it, or the plain camera when nothing is shared.
        case stage
        /// The program, when "Send to the meeting too" is on (R14.4).
        case program
        /// The owner's camera alone, full frame, with the Look's background or blur: no shape, no cutout, no screen (R19.2).
        case cameraOnly
    }

    /// How the share channel stands. `refused` is remembered until the share or the choice changes.
    enum ShareChannelState: Equatable { case idle, running, refused(String) }

    struct Plan: Equatable {
        var cameraCarries: CameraCarries
        /// The share channel (external share source) should be running.
        var runsShareChannel: Bool
        /// R19.5: the "Send to the meeting too" switch is shown.
        var offersSendToMeeting: Bool
        /// The one line shown instead of the switch when it is hidden.
        var sendHiddenReason: String?
        /// R19.6: say why the meeting got the single picture after a refusal.
        var fallbackSentence: String?
    }

    static let sendHiddenSentence = "Everyone already gets your camera and your screen as two pictures."

    /// R19.1 to R19.6.
    static func plan(separateChannels: Bool, sharesNothing: Bool, sendProgramToMeeting: Bool,
                     shareChannel: ShareChannelState) -> Plan {
        let single: CameraCarries = sendProgramToMeeting ? .program : .stage
        guard separateChannels else {
            return Plan(cameraCarries: single, runsShareChannel: false, offersSendToMeeting: true,
                        sendHiddenReason: nil, fallbackSentence: nil)
        }
        // R19.3: nothing shared means no share channel; the camera is today's Just me, the Stage.
        if sharesNothing {
            return Plan(cameraCarries: .stage, runsShareChannel: false, offersSendToMeeting: false,
                        sendHiddenReason: sendHiddenSentence, fallbackSentence: nil)
        }
        // R19.6: Zoom refused the share, so the meeting has today's single picture again.
        if case .refused(let reason) = shareChannel {
            return Plan(cameraCarries: single, runsShareChannel: false, offersSendToMeeting: true,
                        sendHiddenReason: nil, fallbackSentence: fallbackSentence(reason: reason))
        }
        return Plan(cameraCarries: .cameraOnly, runsShareChannel: true, offersSendToMeeting: false,
                    sendHiddenReason: sendHiddenSentence, fallbackSentence: nil)
    }

    /// R19.6. `reason` is the key the SDK layer gave (`ZoomMeetingSDKClient.shareRefusalKey`).
    static func fallbackSentence(reason: String) -> String {
        let why: String
        switch reason {
        case "other-sharing": why = "Someone else is sharing, and this meeting allows one sharer."
        case "host-only": why = "Only the host can share in this meeting."
        case "disabled": why = "Sharing is turned off in this meeting."
        case "ended": why = "Zoom ended your screen share."
        case "no-licence": why = "Zoom did not allow a custom share for this app."
        default: why = "Zoom would not start your screen share."
        }
        return "\(why) Everyone gets the single picture instead."
    }

    /// R19.8: the share's own size, never larger than 1920x1080, same shape, even numbers. A screen that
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
