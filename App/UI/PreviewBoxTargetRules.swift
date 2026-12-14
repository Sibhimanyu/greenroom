//
//  PreviewBoxTargetRules.swift
//  Greenroom
//
//  Double-click a box on Home's live preview and that source's own dock pop-out opens, where it normally opens
//  (docs/specs/studio-recording.md, R82). This is the pure mapping from a preview box (a Record piece, a scene box's role,
//  a Meeting board tile's role) to the dock tile whose pop-out changes it. Boxes with no tile of their own (other people's
//  pictures, chat and reactions) map to nil: a double-click there does nothing. Foundation only; the tests compile it as it is.
//  Spec: studio-recording R82
//
import Foundation

enum PreviewBoxTargetRules {
    typealias Tile = HomeDockRules.Tile

    /// Record mode's pieces (R61): both cameras open the Camera tile (the list of sources), the screen opens the Screen tile.
    static func tile(piece: RecordPiece) -> Tile {
        piece.isCamera ? .camera : .share
    }

    /// A scene box (the arranged boxes in Meeting mode, R61.8). Your own cameras open Camera, your own screen (the share, or
    /// Me with its screen) opens Screen. Other people's pictures have no tile here, and chat and reactions are drawn by the
    /// program, not changed from a dock tile, so they open nothing.
    /// R82.4 (owner, 2026-12-14: double-clicking "Sharer's camera" showing their own camera did nothing): what the box
    /// SHOWS decides first — your camera opens Camera, your screen opens Screen, whatever the role is called; then the role.
    static func tile(role: ShotRole, source: ProgramSource?) -> Tile? {
        switch source {
        case .ownerCamera, .camera1, .camera2: return .camera
        case .ownerScreen: return .share
        default: return tile(role: role)
        }
    }

    static func tile(role: ShotRole) -> Tile? {
        switch role {
        case .myCamera, .mainCamera, .secondCamera: return .camera
        case .share, .myScreen: return .share
        case .activeSpeaker, .secondSpeaker, .sharer, .everyoneGrid, .chat, .reactions: return nil
        }
    }

    /// A tile of the Meeting tab's board (R79): your video is the camera, your screen share is the screen.
    static func tile(boardRole: PreviewTile.Role) -> Tile? {
        switch boardRole {
        case .camera: return .camera
        case .screen: return .share
        case .stage, .placeholder: return nil
        }
    }

    /// The tooltip on the boxes: said once, in the calm voice of the other hints.
    static let help = "Double-click to change"
    /// The accessibility action's name.
    static let actionName = "Change\u{2026}"
}
