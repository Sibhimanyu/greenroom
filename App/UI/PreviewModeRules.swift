//
//  PreviewModeRules.swift
//  Greenroom
//
//  What Home's LIVE PREVIEW shows in each of its two modes (docs/specs/studio-recording.md, R25):
//  Meeting is what everyone in the meeting gets under R29 (the plain camera as a video tile and, while
//  sharing, the screen as a separate share beside it); Recording is what the recording starts on (the
//  starting shot from Settings > Studio, with the chat and reactions placeholders). Pure: the view and
//  the render script only draw the board this returns. Foundation and CoreGraphics (and the director's
//  own layout and the overlay settings); the tests compile this file as it is.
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

/// What the chat and reactions overlay placeholders show (R25.4).
struct PreviewOverlayMarks: Equatable {
    var chat: ChatOverlayStyle
    var corner: Corner
    var reactions: Bool
}

struct PreviewBoard: Equatable {
    var tiles: [PreviewTile]
    /// The board is the live Stage picture filling the card (My stage), not a drawn 16:9 board.
    var isLiveStage: Bool
    var overlays: PreviewOverlayMarks?
    /// Home's workspace outlines on the screen in the picture, and dragging the camera in it (both are
    /// about the Stage picture, so only on My stage in Recording).
    var showsOutlines: Bool
    var allowsCameraDrag: Bool
    /// Which live pictures the board needs, so the others are never drawn (CPU).
    var needsCameraFeed: Bool
    var needsScreenFeed: Bool
    var needsStageFeed: Bool
}

enum PreviewModeRules {
    struct Inputs: Equatable {
        var camera: PreviewCamera
        /// Something is shared (not Share off).
        var sharing: Bool
        /// The screen can be drawn: Screen Recording is allowed, or the share is the whiteboard.
        var screenReady: Bool
        var startingShot: StartingShot
        var overlays: OverlaySettings
        /// R36.2: the meeting camera arrangement (camera boxes only) while one is chosen and works; nil is Camera 1 alone.
        var meetingArrangement: ShotDesign? = nil
        /// R36.3: Home is in Record mode: no meeting, so no chat or reactions marks, and the starting shot is the one a
        /// take with nobody else can use.
        var recordMode = false
    }

    /// R36.3: Record mode previews the Recording only (there is no meeting to preview); Meeting mode keeps the choice.
    static func mode(recordMode: Bool, remembered: PreviewMode) -> PreviewMode { recordMode ? .recording : remembered }

    /// R36.3: the modes the preview's switch offers.
    static func modes(recordMode: Bool) -> [PreviewMode] { recordMode ? [.recording] : PreviewMode.allCases }

    static func board(_ mode: PreviewMode, _ i: Inputs) -> PreviewBoard {
        switch mode {
        case .meeting: return meeting(i)
        case .recording: return recording(i)
        }
    }

    // MARK: Meeting (R25.2)

    /// A 16:9 board. Camera only: one tile filling it. Sharing: the screen large and the camera a small
    /// separate tile beside it, as Zoom shows a share. No labels over the pictures (R25.5). No outlines, no chat, no reactions.
    static func meeting(_ i: Inputs) -> PreviewBoard {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        var cameraTiles = [PreviewTile(role: .camera, face: cameraFace(i.camera), rect: whole, label: nil)]
        if let design = i.meetingArrangement, design.isForMeeting {
            // R36.2: the arrangement as the meeting gets it: Camera 1 is the live camera, Camera 2 a placeholder card
            // (its own capture runs only while the meeting needs it).
            cameraTiles = design.boxes.map { box in
                let r = CGRect(x: box.rect.x, y: box.rect.y, width: box.rect.w, height: box.rect.h)
                return box.role == .camera2
                    ? PreviewTile(role: .placeholder, face: .card("Second camera", nil), rect: r, label: nil)
                    : PreviewTile(role: .camera, face: cameraFace(i.camera), rect: r, label: nil)
            }
        }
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
        return PreviewBoard(tiles: tiles, isLiveStage: false, overlays: nil, showsOutlines: false, allowsCameraDrag: false,
                            needsCameraFeed: i.camera == .live, needsScreenFeed: screenFeed, needsStageFeed: false)
    }

    // MARK: Recording (R25.3, R25.4)

    // The recording is the picture itself: no labels on it (only Meeting names its tiles).

    /// Placeholder guest for shots that need other people: nobody has joined yet.
    static let guestID: UInt32 = 1

    static func recording(_ input: Inputs) -> PreviewBoard {
        var i = input
        i.startingShot = RecordModeRules.startingShot(i.startingShot, recordMode: i.recordMode)
        i.overlays = RecordModeRules.overlays(i.overlays, recordMode: i.recordMode)
        let marks: PreviewOverlayMarks? = i.overlays.isOff ? nil
            : PreviewOverlayMarks(chat: i.overlays.chatStyle, corner: i.overlays.chatCorner, reactions: i.overlays.reactionsOn)
        if i.startingShot == .myStage {
            return PreviewBoard(tiles: [PreviewTile(role: .stage, face: .picture, rect: CGRect(x: 0, y: 0, width: 1, height: 1), label: nil)],
                                isLiveStage: true, overlays: marks, showsOutlines: true, allowsCameraDrag: true,
                                needsCameraFeed: false, needsScreenFeed: false, needsStageFeed: true)
        }
        // The real director layout, with one placeholder guest standing in for people who have not joined.
        let sources = DirectorSources(people: needsGuest(i.startingShot) ? [guestID] : [], ownerCameraOn: i.camera == .live,
                                      ownerScreenOn: i.sharing, shareOn: false, speaker: nil)
        let program = DirectorRules.programSize
        var cam = false, scr = false, stage = false
        let tiles: [PreviewTile] = DirectorRules.layout(for: i.startingShot.shot, sources: sources).map { cell in
            let rect = CGRect(x: cell.rect.minX / program.width, y: cell.rect.minY / program.height,
                              width: cell.rect.width / program.width, height: cell.rect.height / program.height)
            switch cell.source {
            case .stage:
                stage = true
                return PreviewTile(role: .stage, face: .picture, rect: rect, label: nil)
            case .ownerCamera:
                cam = true
                return PreviewTile(role: .camera, face: .picture, rect: rect, label: nil)
            case .ownerScreen:
                scr = i.screenReady
                return PreviewTile(role: .screen, face: screenFace(i), rect: rect, label: nil)
            case .camera2:
                return PreviewTile(role: .placeholder, face: .card("Second camera", nil), rect: rect, label: nil)
            case .share:
                return PreviewTile(role: .placeholder, face: .card("No share", "Nobody is sharing yet"), rect: rect, label: nil)
            case .person:
                let title = i.startingShot == .activeSpeaker ? "Whoever is speaking" : "A guest"
                return PreviewTile(role: .placeholder, face: .card(title, "Nobody has joined yet"), rect: rect, label: nil)
            }
        }
        return PreviewBoard(tiles: tiles, isLiveStage: false, overlays: marks, showsOutlines: false, allowsCameraDrag: false,
                            needsCameraFeed: cam, needsScreenFeed: scr, needsStageFeed: stage)
    }

    /// Active speaker and Everyone are about other people.
    static func needsGuest(_ shot: StartingShot) -> Bool { shot == .activeSpeaker || shot == .everyone }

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

    /// VoiceOver and the tooltip: one sentence for what the board says.
    static func summary(_ mode: PreviewMode, _ i: Inputs) -> String {
        switch mode {
        case .meeting:
            let video = i.camera == .live ? "your camera" : (i.camera == .videoOff ? "no video" : "no camera")
            return i.sharing ? "The meeting gets \(video) and, separately, your screen." : "The meeting gets \(video)."
        case .recording:
            return "The recording starts on \(i.startingShot.title)."
        }
    }
}
