//
//  OwnerShareFollowRules.swift
//  Greenroom
//
//  While my own screen is on (a share chosen), the scene on air must show it. Zoom's share events never fire for my
//  own share with "In my video", nor before a meeting, so the director is told by the coordinator (`ownerShareChanged`)
//  and this rule says which scene to show: a scene with no screen box (Me, Active speaker, Everyone...) gives way to
//  Share + camera; a scene that already shows the screen stays. Pure: Foundation only (with Shot, ShotDesign).
//  Spec: studio-recording R80
//

import Foundation

enum OwnerShareFollowRules {

    /// R80.1: the scene draws a screen. Me (`.myScreen`) is the camera picture only (R60.8), so it does not count.
    static func showsScreen(_ shot: Shot) -> Bool {
        switch shot {
        case .shareAndCamera: return true
        case .activeSpeaker, .onePerson, .sideBySide, .everyone, .myStage: return false
        case .design(let design): return design.boxes.contains { $0.role == .share }
        }
    }

    /// R80.1: the scene to put on air for `shot` while my screen is `ownerSharing`: `shot` itself when it shows the
    /// screen (or nothing is shared), else `shareScene` (Share + camera, the library's copy).
    static func shot(_ shot: Shot, ownerSharing: Bool, shareScene: Shot) -> Shot {
        ownerSharing && !showsScreen(shot) ? shareScene : shot
    }
}
