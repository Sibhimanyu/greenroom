//
//  MeSceneRules.swift
//  Greenroom
//
//  What the "Me" scene draws (studio-recording R54), as one pure decision, plus what the Projector leaves out.
//  Foundation only; the tests compile this file as it is. The drawing is `ShotDrawing.mePicture`.
//
import Foundation

/// R60.8 (supersedes R54.3): "Me" is exactly your video channel, the camera picture as the meeting sees it (R49), full
/// frame, always: it never shows the screen, even while you share.
enum MeScene: Equatable {
    /// The camera picture fills the frame.
    case cameraFull
    /// No camera (off, or left out): a calm card with the owner's name, never black.
    case card

    static func decide(camera: Bool) -> MeScene { camera ? .cameraFull : .card }
}

/// R60.8: "Share + camera": whoever is sharing (may be you), their screen with their camera in the standard corner.
/// Nobody sharing: the Me picture, never an empty scene. The shape (R60) applies to the corner only when the camera is yours.
enum ShareCameraScene: Equatable {
    case screenWithCorner
    case screenOnly
    /// Nobody shares: the Me picture.
    case me

    static func decide(sharing: Bool, camera: Bool) -> ShareCameraScene {
        guard sharing else { return .me }
        return camera ? .screenWithCorner : .screenOnly
    }

    /// Other people's cameras in the corner stay Rounded.
    static func cornerShape(chosen: RecordingCameraShape, cameraIsMine: Bool) -> RecordingCameraShape {
        cameraIsMine ? chosen : .rounded
    }
}

extension DirectorSources {
    /// R54: the same sources with none of the owner's cameras, for the Projector.
    var withoutOwnCamera: DirectorSources {
        var out = self
        out.ownerCameraOn = false
        out.camera2On = false
        return out
    }
}
