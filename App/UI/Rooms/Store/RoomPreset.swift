//
//  RoomPreset.swift
//  Greenroom Rooms
//
//  The builder\u{2019}s ready-made rooms: each tile is a name and a list of changes. Pure.
//

import Foundation

/// The first screen's tiles: each a ready list of changes.
enum RoomPreset: String, CaseIterable {
    case teaching, interview, panel, demo, justMe, empty

    var title: String {
        switch self {
        case .teaching: return "Teaching"
        case .interview: return "Interview"
        case .panel: return "Panel"
        case .demo: return "Demo"
        case .justMe: return "Just me recording"
        case .empty: return "Start empty"
        }
    }

    /// What the room is called while no name is typed.
    var roomName: String {
        switch self {
        case .justMe: return "My recording"
        case .empty: return "New room"
        default: return title
        }
    }

    var changes: [RoomChange] {
        func records(_ mode: RoomRecordingMode) -> [RoomChange] { [.separateRecording(true), .recordingLayout(mode)] }
        switch self {
        case .teaching: return records(.screenAndSpeaker) + [.shareOnOpen(true)]
        case .interview: return records(.sideBySide) + [.guests(true)]
        case .panel: return records(.everyone) + [.guests(true)]
        case .demo: return records(.screenOnly) + [.shareOnOpen(true)]
        case .justMe: return records(.justMe) + [.guests(false), .questions(false), .shareOnOpen(false)]
        case .empty: return []
        }
    }
}
