//
//  RoomRecordingMode.swift
//  Greenroom Rooms
//
//  What a room's recording is asked to show (plans/rooms/briefs/day-5-who-is-shown.md, A to C): Auto, or a pick by
//  hand. The recording panel reads and sets it on the coordinator (`CoordinatorController+RoomRecordingView`).
//

import Foundation

enum RoomRecordingMode: Hashable {
    case auto, activeSpeaker, screenAndSpeaker, sideBySide, everyone, screenOnly, justMe
    /// The screen with you beside it, and you small in its corner.
    case screenAndMe, meCorner
    /// One person, by the picture's own id: the meeting's or the direct guest's number, `SpeakerDwell.owner` for you.
    case person(UInt32)
    /// A layout of the host\u{2019}s own, by its id (`RoomOwnLayout`).
    case own(String)
    /// What the audience screen shows (`RoomAudienceLayouts.recorded`). The engine is never given it.
    case audience
}

/// The panel\u{2019}s choice as the picture takes it.
struct RoomViewChoice: Equatable {
    var mode = RoomRecordingMode.auto
    /// More, "Always include me": adds you as one small tile to a picture you are not in.
    var alwaysIncludeMe = false
    /// The recording has a layout of its own. Off: it is Auto, one picture with your view, whatever was picked.
    var separate = false
    /// The screen on the stage is this other laptop\u{2019}s: the sentence names them, not you.
    var laptop: String?
    /// It was put up while a guest was sharing: it is drawn in front of theirs.
    var laptopOverGuest = false
    /// The room\u{2019}s own layouts, so a pick and its layout arrive together.
    var layouts: [RoomOwnLayout] = []
    /// The editor\u{2019}s draft: drawn for the editor alone, never recorded.
    var draft: RoomOwnLayout?
    /// The layout got ready in the Recording panel: drawn for its Next picture alone, never recorded.
    var next: RoomRecordingMode?

    /// The audience screen\u{2019}s layout as one of the recording\u{2019}s, kept up while the screen changes. Nil: your view.
    var followed: RoomOwnLayout?
    /// An own layout as it was before the editor saved over it: recorded so until the saved one is taken from Next.
    var held: RoomOwnLayout?

    /// The name the saved one goes by for Next while the recording has the held one.
    static func saved(_ id: String) -> String { id + "\u{1}saved" }

    /// What the engine is given: following the screen is one more own layout, or your view.
    var forProgram: RoomViewChoice {
        guard mode == .audience || next == .audience || held != nil else { return self }
        var out = self
        if let held, let at = out.layouts.firstIndex(where: { $0.id == held.id }) {
            var saved = out.layouts[at]
            out.layouts[at] = held
            if next == .own(held.id) {
                saved.id = Self.saved(held.id)
                out.layouts.append(saved)
                out.next = .own(saved.id)
            }
        }
        out.held = nil
        if let followed { out.layouts.append(followed) }
        if next == .audience { out.next = followed.map { .own($0.id) } ?? .auto }
        if mode == .audience {
            if let followed {
                out.mode = .own(followed.id)
            } else {
                out.mode = .auto
                out.separate = false
            }
        }
        out.followed = nil
        return out
    }

    var own: RoomOwnLayout? {
        guard case .own(let id) = mode else { return nil }
        return layouts.first { $0.id == id }
    }
}

/// What the picture shows now.
struct RoomViewReport: Equatable {
    /// One plain sentence saying why.
    var sentence = ""
    /// The people in the picture (`SpeakerDwell.owner` for you); anyone else is "not on screen".
    var shown: [UInt32] = []
    /// What the pick needed is gone: the mode is Auto again.
    var backToAuto = false
    /// The recording\u{2019}s picture is not the room\u{2019}s (who is in it, or how).
    var differs = false
    /// The cutouts being drawn now, in the recording or in the editor.
    var cutouts = RoomCutouts()
}
