//
//  SecondCameraRules.swift
//  Greenroom
//
//  The pure part of the one owner of the second camera (docs/specs/studio-recording.md, R66): who can want it, what it
//  can be (a Mac camera by id, or the phone over wifi), and the one decision of when it is open. Foundation only (with
//  `CameraPictureRules` and `Camera2Rules`); the tests compile it as it is. `SecondCamera` does the opening.
//

import Foundation

/// Greenroom Rooms: the owner's second camera as a tile of its own: one more person to every layout, never the one
/// talking. Its number is above a call's and below the direct guests' (`GuestLinkRules.firstID`).
enum RoomSecondTile {
    static let id: UInt32 = 0x7E00_0001
}

/// R66.1: the things that draw the second camera's picture.
enum SecondCameraConsumer: Hashable, CaseIterable {
    /// What Zoom gets (the meeting channel's camera picture).
    case meeting
    /// The program: every scene's "My camera" box and the Record arrangement.
    case program
    /// Home's live preview of the meeting, while it is on screen (R57.3).
    case preview

    /// How the log says it.
    var name: String {
        switch self {
        case .meeting: return "the meeting"
        case .program: return "the recording"
        case .preview: return "Home\u{2019}s preview"
        }
    }
}

/// R66.1: where the second camera's pictures come from.
enum SecondCameraSource: Equatable {
    /// A camera on this Mac, by its unique id.
    case device(String)
    /// The phone over wifi (R39): no capture to open, its pictures are sent in.
    case phone
}

enum SecondCameraRules {

    /// Greenroom Rooms: a participant's picture as your second camera, "guest:<their key>".
    static let guestPrefix = "guest:"

    /// The source for the saved Camera 2 as it counts now (nil or empty is None).
    static func source(uid: String?) -> SecondCameraSource? {
        guard let uid, !uid.isEmpty else { return nil }
        // A participant's picture is sent in as a phone's is.
        return Camera2Rules.isWifiPhone(uid) || uid.hasPrefix(guestPrefix) ? .phone : .device(uid)
    }

    enum Action: Equatable {
        case nothing
        case open(SecondCameraSource)
        case close
        case restart(SecondCameraSource)
    }

    /// R66.1: it is open while the picture needs a second camera, there is one, and someone draws it. A different source
    /// than the open one restarts it.
    static func action(open current: SecondCameraSource?, plan: CameraPictureRules.Plan, source: SecondCameraSource?,
                       wanting: Set<SecondCameraConsumer>) -> Action {
        let wanted = (CameraPictureRules.needsSecondCamera(plan) && !wanting.isEmpty) ? source : nil
        switch (current, wanted) {
        case (nil, nil): return .nothing
        case (nil, let next?): return .open(next)
        case (_?, nil): return .close
        case (let now?, let next?): return now == next ? .nothing : .restart(next)
        }
    }

    /// The drawers, as the log names them ("the meeting and the recording"), in a fixed order.
    static func drawers(_ wanting: Set<SecondCameraConsumer>) -> [String] {
        SecondCameraConsumer.allCases.filter { wanting.contains($0) }.map(\.name)
    }
}
