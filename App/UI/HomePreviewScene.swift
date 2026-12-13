//
//  HomePreviewScene.swift
//  Greenroom
//
//  Which picture Home's Recording preview draws for the starting scene (docs/specs/studio-recording.md, R58.6, owner
//  2026-12-13). Isolated and Foundation-only on purpose: it only mirrors the recording's own rules for the first frame.
//    Me             = just the camera picture, full frame, never the screen (both cameras when the camera is Two cameras).
//    Share + camera = whoever is sharing, here you: your screen with the camera picture in the standard corner;
//                     while you are not sharing, it shows Me.
//  The Stage's own picture films the first camera only and draws the screen, so it is used only where it is exactly the
//  camera picture: Me, one camera, not sharing.
//
import Foundation

enum HomePreviewScene {
    enum Picture: Equatable {
        /// The live Stage picture (one camera, nothing shared): it is the camera picture.
        case liveStage
        /// The camera feed (`CameraPictureDrawing`'s picture) filling the frame.
        case cameraFull
        /// The screen filling the frame, the camera picture in the standard corner.
        case screenWithCorner
    }

    /// nil: a shot that is not drawn from the camera picture (Active speaker, Everyone).
    static func decide(shot: StartingShot, sharing: Bool, twoCameras: Bool) -> Picture? {
        switch shot {
        case .myStage: return twoCameras || sharing ? .cameraFull : .liveStage
        case .shareAndCamera: return sharing ? .screenWithCorner : .cameraFull
        case .activeSpeaker, .everyone: return nil
        }
    }
}
