//
//  PreviewModeRules.swift
//  Greenroom
//
//  What Home's LIVE PREVIEW shows in each of its two modes (docs/specs/studio-recording.md, R25):
//  Meeting is what everyone in the meeting gets under R29 (the plain camera as a video tile and, while
//  sharing, the screen as a separate share beside it). Recording has no board: it shows the program's own
//  picture (R62.1, `ProgramPreviewView`), the one drawing of the recording. Pure: the view and the render
//  script only draw the board this returns. Foundation and CoreGraphics; the tests compile this file as it is.
//
import CoreGraphics
import Foundation

enum PreviewMode: String, CaseIterable, Equatable {
    case meeting, recording
    var title: String { self == .meeting ? "Meeting" : "Recording" }
    /// R25.1: the preview opens on Meeting (kept for the run only, never saved).
    static let `default`: PreviewMode = .meeting
}

/// The owner's camera as the preview sees it.
enum PreviewCamera: Equatable {
    case live
    /// Off or Only me: the meeting gets no video from the owner.
    case videoOff
    case noDevice
}

/// One thing drawn on the preview board. `rect` is a fraction of the board (top-left origin).
struct PreviewTile: Equatable {
    enum Role: Equatable { case stage, camera, screen, placeholder }
    enum Face: Equatable {
        /// The live picture for the role (nil picture in the view: it draws the plain card).
        case picture
        /// A name card: a title and an optional second line.
        case card(String, String?)
    }
    var role: Role
    var face: Face
    var rect: CGRect
    var label: String?
}

struct PreviewBoard: Equatable {
    var tiles: [PreviewTile]
    /// Which live pictures the board needs, so the others are never drawn (CPU).
    var needsCameraFeed: Bool
    var needsScreenFeed: Bool
}

enum PreviewModeRules {
    struct Inputs: Equatable {
        var camera: PreviewCamera
        /// Something is shared (not Share off).
        var sharing: Bool
        /// The screen can be drawn: Screen Recording is allowed, or the share is the whiteboard.
        var screenReady: Bool
        /// R36.3: Home is in Record mode (the Meeting tab is not offered).
        var session: SessionMode = .meeting
    }

    /// R36.3: Record mode previews the Recording only (there is no meeting to preview); Meeting mode keeps the choice.
    static func mode(session: SessionMode, remembered: PreviewMode) -> PreviewMode { session == .record ? .recording : remembered }

    /// R36.3: the modes the preview's switch offers.
    static func modes(session: SessionMode) -> [PreviewMode] { session == .record ? [.recording] : PreviewMode.allCases }

    // MARK: Meeting (R25.2)

    /// A 16:9 board. Camera only: one tile filling it. Sharing: the screen large and the camera a small
    /// separate tile beside it, as Zoom shows a share. No labels over the pictures (R25.5).
    static func meeting(_ i: Inputs) -> PreviewBoard {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        // R57.3: with two cameras the one picture is already drawn as the meeting gets it (the feed is
        // `CameraPictureDrawing`'s, both real cameras), so it is one tile, never two halves.
        let cameraTiles = [PreviewTile(role: .camera, face: cameraFace(i.camera), rect: whole, label: nil)]
        var tiles = cameraTiles
        var screenFeed = false
        if i.sharing {
            // 16:9 tiles on a 16:9 board: a fraction of the width is the same fraction of the height.
            let screen = PreviewTile(role: .screen, face: screenFace(i), rect: CGRect(x: 0.02, y: 0.15, width: 0.70, height: 0.70), label: nil)
            let area = CGRect(x: 0.74, y: 0.15, width: 0.24, height: 0.24)
            tiles = [screen] + cameraTiles.map { t in
                var t = t
                t.rect = CGRect(x: area.minX + t.rect.minX * area.width, y: area.minY + t.rect.minY * area.height,
                                width: t.rect.width * area.width, height: t.rect.height * area.height)
                return t
            }
            screenFeed = i.screenReady
        }
        return PreviewBoard(tiles: tiles, needsCameraFeed: i.camera == .live, needsScreenFeed: screenFeed)
    }

    // MARK: Faces

    static func cameraFace(_ camera: PreviewCamera) -> PreviewTile.Face {
        switch camera {
        case .live: return .picture
        case .videoOff: return .card("Video off", nil)
        case .noDevice: return .card("No camera", nil)
        }
    }

    static func screenFace(_ i: Inputs) -> PreviewTile.Face {
        i.screenReady ? .picture : .card("No screen", "Allow Screen Recording in System Settings")
    }

    /// VoiceOver and the tooltip: one sentence for what the preview says.
    static func summary(_ mode: PreviewMode, _ i: Inputs, startingShot: StartingShot = .myStage) -> String {
        switch mode {
        case .meeting:
            let video = i.camera == .live ? "your camera" : (i.camera == .videoOff ? "no video" : "no camera")
            return i.sharing ? "The meeting gets \(video) and, separately, your screen." : "The meeting gets \(video)."
        case .recording:
            return "The recording starts on \(startingShot.title)."
        }
    }
}
