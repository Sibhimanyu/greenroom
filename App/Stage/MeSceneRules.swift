//
//  MeSceneRules.swift
//  Greenroom
//
//  What the "Me" scene draws (studio-recording R54), as one pure decision, plus what the Projector leaves out.
//  Foundation only; the tests compile this file as it is. The drawing is `ShotDrawing.mePicture`.
//
import Foundation

enum MeScene: Equatable {
    /// Sharing with a camera: the shared screen, the camera picture in the fixed standard corner.
    case screenWithCorner
    /// Sharing, no camera (off, or left out): the screen alone.
    case screenOnly
    /// Not sharing: the camera picture fills the frame.
    case cameraFull
    /// Nothing to show: a calm card with the owner's name.
    case card

    static func decide(sharing: Bool, camera: Bool) -> MeScene {
        switch (sharing, camera) {
        case (true, true): return .screenWithCorner
        case (true, false): return .screenOnly
        case (false, true): return .cameraFull
        case (false, false): return .card
        }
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
