//
//  PreviewModeRules.swift
//  Greenroom
//
//  What Home's LIVE PREVIEW shows in each of its two modes (docs/specs/studio-recording.md, R25):
//  Meeting is what everyone in the meeting gets under R29, drawn as separate things (R79): your video as a participant tile and, while
//  sharing, your screen as a share in its own shape, never as one composed picture. Recording has no board: it shows the program's own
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
    /// R79: the words under the tile ("Your video", "Your screen share"), drawn in `captionRect`, never over the picture.
    var caption: String? = nil
    var captionRect: CGRect? = nil
}

struct PreviewBoard: Equatable {
    var tiles: [PreviewTile]
    /// Which live pictures the board needs, so the others are never drawn (CPU).
    var needsCameraFeed: Bool
    var needsScreenFeed: Bool
    /// R79: the strip the video tile sits in beside a share (like Zoom's speaker strip); nil when nothing is shared.
    var strip: CGRect? = nil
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
        /// R79: the shape (width / height) of the picture being shared, so the share is drawn in its own shape.
        var screenAspect: CGFloat = 16.0 / 9.0
    }

    /// R79: the words under the tiles.
    static let videoCaption = "Your video"
    static let shareCaption = "Your screen share"

    /// R36.3: Record mode previews the Recording only (there is no meeting to preview); Meeting mode keeps the choice.
    /// R106: what a tab draws. The Recording tab: the program with chat and reactions, as the finished video has them (R63.6).
    /// The Meeting tab: the separate pieces (R79) when sharing as a Zoom share, or, In my video, the program WITHOUT chat
    /// and reactions, which is exactly what the meeting's video carries (Zoom shows its own chat).
    enum Picture: Equatable {
        case board
        case program(chatAndReactions: Bool)
    }

    static func picture(_ mode: PreviewMode, meetingSeesProgram: Bool) -> Picture {
        switch mode {
        case .recording: return .program(chatAndReactions: true)
        case .meeting: return meetingSeesProgram ? .program(chatAndReactions: false) : .board
        }
    }

    /// The ONE rule for which views the preview has (owner, 2026-12-15): Meeting mode has Meeting and Recording; Record and Stage
    /// (`recordStyle`, `MeetingMode.isRecordStyle`: no Zoom meeting) have the Recording only, so no switch is drawn.
    /// Read from Home's tab (`MeetingMode`), the one truth, never from a copy that can lag behind it.
    static func modes(recordStyle: Bool) -> [PreviewMode] { recordStyle ? [.recording] : PreviewMode.allCases }

    /// The view shown: the remembered one if this mode offers it, else the first it does. A remembered Meeting from an
    /// earlier visit cannot stick in Record or Stage.
    static func mode(recordStyle: Bool, remembered: PreviewMode) -> PreviewMode {
        let offered = modes(recordStyle: recordStyle)
        return offered.contains(remembered) ? remembered : offered[0]
    }

    /// The name field's placeholder before Start (UI words: Meeting says "Meeting", Record and Stage say "Session").
    static func namePlaceholder(recordStyle: Bool) -> String { recordStyle ? "Session name (optional)" : "Meeting name (optional)" }

    // MARK: Meeting (R25.2)

    /// R79 (revises R57.3): the board shows what people RECEIVE as separate things, never one composed picture.
    /// Not sharing: your video alone, filling the card edge to edge (R79.2). Sharing as a Zoom share: the screen in its own
    /// shape in the main area, and your video as a small separate 16:9 tile in its own strip beside it (Zoom's speaker
    /// strip), each captioned under itself. In my video (R69) never reaches this board (`picture` gives the program, R106).
    /// Fractions of a 16:9 board, so a 16:9 tile has equal width and height fractions.
    static func meeting(_ i: Inputs) -> PreviewBoard {
        let captionH = 0.06, gap = 0.01
        let face = cameraFace(i.camera)
        guard i.sharing else {
            // R79.2: nothing to tell apart, so your video is the whole card (flush: square, no border, no caption).
            let t = PreviewTile(role: .camera, face: face, rect: CGRect(x: 0, y: 0, width: 1, height: 1), label: nil)
            return PreviewBoard(tiles: [t], needsCameraFeed: i.camera == .live, needsScreenFeed: false)
        }
        // The strip: the right-hand fifth, its own panel.
        let strip = CGRect(x: 0.785, y: 0.03, width: 0.195, height: 0.94)
        let pad = 0.01
        let cam = CGRect(x: strip.minX + pad, y: strip.minY + pad, width: strip.width - 2 * pad, height: strip.width - 2 * pad)
        let camera = PreviewTile(role: .camera, face: face, rect: cam, label: nil, caption: videoCaption,
                                 captionRect: CGRect(x: cam.minX, y: cam.maxY + gap, width: cam.width, height: captionH))
        // The share fits its own shape in the main area (left of the strip), with its caption under it.
        let area = CGRect(x: 0.02, y: 0.03, width: 0.745, height: 0.94)
        let aspect = min(max(i.screenAspect, 0.5), 3)
        let maxW = area.width * 16, maxH = (area.height - captionH - gap) * 9
        let (wu, hu) = aspect > maxW / maxH ? (maxW, maxW / aspect) : (maxH * aspect, maxH)
        let size = CGSize(width: wu / 16, height: hu / 9)
        let top = area.minY + (area.height - size.height - captionH - gap) / 2
        let shareRect = CGRect(x: area.minX + (area.width - size.width) / 2, y: top, width: size.width, height: size.height)
        let screen = PreviewTile(role: .screen, face: screenFace(i), rect: shareRect, label: nil, caption: shareCaption,
                                 captionRect: CGRect(x: shareRect.minX, y: shareRect.maxY + gap, width: shareRect.width, height: captionH))
        return PreviewBoard(tiles: [screen, camera], needsCameraFeed: i.camera == .live, needsScreenFeed: i.screenReady, strip: strip)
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

    /// R136: the line under the Meeting tab when the meeting gets the scene, so it is clear why it looks like the recording.
    static func sceneLine(_ mode: PreviewMode, meetingSeesProgram: Bool, sceneName: String) -> String? {
        mode == .meeting && meetingSeesProgram ? "Everyone sees your scene: \(sceneName)" : nil
    }

    /// VoiceOver and the tooltip: one sentence for what the preview says.
    static func summary(_ mode: PreviewMode, _ i: Inputs, startingSceneName: String = "Me", meetingSeesProgram: Bool = false) -> String {
        switch mode {
        case .meeting:
            if let line = sceneLine(mode, meetingSeesProgram: meetingSeesProgram, sceneName: startingSceneName) { return line + "." }
            let video = i.camera == .live ? "your camera as your video" : (i.camera == .videoOff ? "no video from you" : "no camera")
            return i.sharing ? "Everyone sees your screen as a share and, separately, \(video)." : "Everyone sees \(video)."
        case .recording:
            return "The recording starts on \(startingSceneName)."
        }
    }
}
