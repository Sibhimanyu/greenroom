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
    /// R22.1, R44.6: moderation applies only to the chat; its "Moderate..." link under the Chat switch folds away with chat off.
    static func showsModeration(chatOn: Bool) -> Bool { chatOn }

    /// R22.4: the owner's words only while the filter is on (and the chat is).
    static func showsWordList(chatOn: Bool, filterOn: Bool) -> Bool { showsModeration(chatOn: chatOn) && filterOn }

    /// R18.10: how the camera looks in the recording (shape, background, removal) is set here, and only matters
    /// with share on: with share off the camera is always the plain full frame (R18.7).
    static func showsCameraLook(sharing: Bool) -> Bool { sharing }
    /// R34.1, R36.1: Camera 2's line under its picker. It is a camera slot, so it can also be part of the meeting camera.
    static func camera2Caption(chosen: Bool) -> String {
        chosen
            ? "Shows beside your main camera in the recording, in the scenes \u{201C}Two cameras\u{201D} and \u{201C}Second camera\u{201D}. Everyone in the meeting sees it only if you choose a scene for the meeting."
            : "Pick a second camera (an iPhone, a camera app, a USB webcam) to record a stage and an audience at once. It does not list your main camera or cameras in the camera-switch list."
    }
    static let cameraLookTitle = "Your camera in the recording"
    static let cameraLookCaption = "How your camera looks in the picture the recording takes. The meeting always gets your plain camera."

    static let shotsCaption = "Scenes are made of boxes that name roles, never people, so each one works in any meeting. A scene on the recording changes when you press Save."
    static let startingShotCaption = "The scene a recording starts on. You can cut to another in the Recording panel at any time."
    static let footer = "These set how each meeting starts. Everything can still be changed during the meeting, in the Recording panel."

    /// R24.6: read-only, built from the shots themselves so it cannot drift from the keys.
    static var keysLine: String {
        let shots: [Shot] = [.activeSpeaker, .onePerson(0), .shareAndCamera(personID: nil, corner: DirectorRules.defaultCorner,
                                                                           widthFraction: DirectorRules.defaultWidthFraction),
                             .sideBySide(0, 0), .everyone, .myStage]
        let keys = shots.enumerated().map { "\($0.offset + 1) \($0.element.label)" }.joined(separator: ", ")
        return "In the Recording panel, scenes have keys \(keys). S cuts to the person sharing. Scenes you make take the next keys."
    }
}

/// R24.7, R24.8: Home's lite Recording pop-out.
enum RecordLiteRules {
    static let tileLabel = "Recording"

    /// R72: both take the NAME of the starting scene (`StartingScene.name`), so a custom scene is named as it is.
    static func headerValue(scene: String) -> String { scene }

    /// R115: with Scenes off there is no scene to name; the recording follows sharing (`StudioSwitchRules.offCaption`).
    static func summary(autoRecord: Bool, scene: String, scenesOn: Bool = true) -> String {
        let start = autoRecord ? "Recording starts with the meeting" : "Recording starts when you press Record"
        return scenesOn ? start + ", on \(scene)." : start + ". " + StudioSwitchRules.offCaption
    }

    /// R115.1: the tile's value: whether the recording starts by itself. It says nothing about Scenes (they are their own
    /// switch), so a recording that starts by itself never reads "Recording off".
    static func dockValue(startsWithMeeting: Bool) -> String { startsWithMeeting ? "Auto-start" : "Manual" }

    /// VoiceOver for the same.
    static func tileSpoken(startsWithMeeting: Bool) -> String {
        startsWithMeeting ? "Starts with the meeting" : "Starts when I press Record"
    }

    static func tileHelp(autoRecord: Bool) -> String {
        autoRecord ? "Recording starts by itself with the meeting." : "Recording starts when you press Record."
    }

    /// R44.6: chat and reactions are two switches. Chat is on while its switch is.
    static func chatOn(_ s: OverlaySettings) -> Bool { s.chatOn }

    /// Chat on or off by itself; reactions and moderation are left as they were.
    static func settingChat(_ on: Bool, from s: OverlaySettings) -> OverlaySettings {
        var next = s
        next.chatOn = on
        return next
    }

    /// Reactions on or off by themselves; the chat is left as it was.
    static func settingReactions(_ on: Bool, from s: OverlaySettings) -> OverlaySettings {
        var next = s
        next.reactionsChosen = on
        return next
    }
}
