//
//  StudioStartRules.swift
//
//  The pure decisions behind how a meeting's recording STARTS (docs/specs/studio-recording.md, R24): the
//  starting shot and the shots that can be one, which Settings rows show, the line that lists the shot keys,
//  and what Home's lite Recording pop-out says and does. Everything stays changeable in the Studio panel
//  during the meeting; these are only the starting values. Foundation only (with DirectorRules and
//  OverlayRules); the tests compile this file as it is.
//

import Foundation

/// R24.1: the shot a meeting's recording starts on. Only the shots that mean something before anyone has
/// joined (One person and Side by side need people). My stage is the default: today's recording.
enum StartingShot: String, CaseIterable {
    case myStage
    case activeSpeaker
    case shareAndCamera
    case everyone

    /// The shot the program is set to when it is made.
    var shot: Shot {
        switch self {
        case .myStage: return .myStage
        case .activeSpeaker: return .activeSpeaker
        case .shareAndCamera:
            return .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner, widthFraction: DirectorRules.defaultWidthFraction)
        case .everyone: return .everyone
        }
    }

    var title: String { shot.label }

    var symbol: String {
        switch self {
        case .myStage: return "rectangle.inset.filled"
        case .activeSpeaker: return "person.wave.2"
        case .shareAndCamera: return "rectangle.inset.filled.and.person.filled"
        case .everyone: return "square.grid.2x2"
        }
    }
}

/// R24.2 to R24.6: the Settings "Recording studio" section.
enum StudioSettingsRules {
    /// The chat's corner only means something while a chat overlay is on (the house rule: fold, never grey).
    static func showsChatPosition(style: ChatOverlayStyle) -> Bool { style != .off }

    /// R22.1: moderation applies only to the chat overlay.
    static func showsModeration(style: ChatOverlayStyle) -> Bool { style != .off }

    /// R22.4: the owner's words only while the filter is on (and the chat overlay is).
    static func showsWordList(style: ChatOverlayStyle, filterOn: Bool) -> Bool { showsModeration(style: style) && filterOn }

    /// R18.10: how the camera looks in the recording (shape, background, removal) is set here, and only matters
    /// with share on: with share off the camera is always the plain full frame (R18.7).
    static func showsCameraLook(sharing: Bool) -> Bool { sharing }
    /// R34.1: Camera 2's line under its picker. The meeting never gets it.
    static func camera2Caption(chosen: Bool) -> String {
        chosen
            ? "Shows beside your camera in the recording only, in the shots \u{201C}Me + Camera 2\u{201D} and \u{201C}Camera 2\u{201D}. Everyone in the meeting still sees just your main camera."
            : "Pick a second camera (an iPhone, a camera app, a USB webcam) to record a stage and an audience at once. It does not list your main camera or cameras in the camera-switch list."
    }
    /// R36.1: the line under "Follow the speaker".
    static let followSpeakerCaption = "Crops Camera 2 to the person on stage and follows them as they move."
    static let cameraLookTitle = "Your camera in the recording"
    static let cameraLookCaption = "How your camera looks in the picture the recording takes. The meeting always gets your plain camera."

    static let shotsCaption = "Shots are made of boxes that name roles, never people, so each one works in any meeting. A shot on the recording changes when you press Save."
    static let startingShotCaption = "The shot a recording starts on. You can cut to another in the Studio panel at any time."
    static let footer = "These set how each meeting starts. Everything can still be changed during the meeting, in the Studio panel."

    /// R24.6: read-only, built from the shots themselves so it cannot drift from the keys.
    static var keysLine: String {
        let shots: [Shot] = [.activeSpeaker, .onePerson(0), .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner,
                                                                           widthFraction: DirectorRules.defaultWidthFraction),
                             .sideBySide(0, 0), .everyone, .myStage]
        let keys = shots.sorted { $0.key < $1.key }.map { "\($0.key) \($0.label)" }.joined(separator: ", ")
        return "In the Studio panel, keys \(keys). S cuts to the person sharing."
    }
}

/// R24.7, R24.8: Home's lite Recording pop-out.
enum RecordLiteRules {
    static let tileLabel = "Recording"

    /// R18.10: one compact link to the camera's look, only with share on (it is the plain full frame otherwise).
    static func showsCameraLookLink(sharing: Bool) -> Bool { StudioSettingsRules.showsCameraLook(sharing: sharing) }

    static func headerValue(shot: StartingShot) -> String { shot.title }

    static func summary(autoRecord: Bool, shot: StartingShot) -> String {
        (autoRecord ? "Recording starts with the meeting" : "Recording starts when you press Record") + ", on \(shot.title)."
    }

    static func tileHelp(autoRecord: Bool) -> String {
        autoRecord ? "Recording starts by itself with the meeting." : "Recording starts when you press Record."
    }

    /// One switch for the whole overlay: on while the chat or the reactions show.
    static func chatAndReactionsOn(_ s: OverlaySettings) -> Bool { s.chatStyle != .off || s.reactionsOn }

    /// Turning it on keeps an existing chat choice (else a chat window) and shows reactions; off hides both.
    /// Position and moderation are left as they were.
    static func settingChatAndReactions(_ on: Bool, from s: OverlaySettings) -> OverlaySettings {
        var next = s
        if on {
            if next.chatStyle == .off { next.chatStyle = .window }
            next.reactionsChosen = true
        } else {
            next.chatStyle = .off
            next.reactionsChosen = false
        }
        return next
    }
}
