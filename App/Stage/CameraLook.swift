//
//  CameraLook.swift
//  Greenroom
//
//  The one owner of the camera look (docs/specs/camera-look.md; GLOSSARY.md "Look"):
//  the background (Normal / Blur / Image), its picture, and Mirror my camera. The same in every
//  layout and every meeting. Not the camera devices (`CameraDirectorSettings`).
//
//  A value type. The coordinator keeps exactly one; every screen reads it and every change
//  goes through it. It persists under the keys the three loose settings and the mirror
//  toggle always used, so nothing migrates. Foundation only; compiled by the test target.
//
import Foundation

struct CameraLook: Equatable {

    /// Behind you in the camera picture.
    var background: CameraBackground = .normal
    /// The picture for `.image`: a preset's name, or `custom-<stamp>`.
    var backgroundImage: String = CameraBackgroundPreset.defaultChoice
    /// Mirror my camera: flips only the owner's own view of it.
    var mirror: Bool = true

    // The keys are the old ones (R2.1). `mirrorKey` is also `SettingsKeys.mirrorSelfView`, which the settings file reads.
    static let backgroundKey = "cameraBackground"
    static let backgroundImageKey = "cameraBackgroundImage"
    static let mirrorKey = "camera.mirrorSelfView"

    // MARK: Persistence

    /// A missing key, or a value that is not one of the cases, is that field's default (R2.2).
    static func load(from defaults: UserDefaults) -> CameraLook {
        var look = CameraLook()
        if let raw = defaults.string(forKey: backgroundKey), let value = CameraBackground(rawValue: raw) { look.background = value }
        if let raw = defaults.string(forKey: backgroundImageKey) { look.backgroundImage = raw }
        if let value = defaults.object(forKey: mirrorKey) as? Bool { look.mirror = value }
        return look
    }

    func save(to defaults: UserDefaults) {
        defaults.set(background.rawValue, forKey: Self.backgroundKey)
        defaults.set(backgroundImage, forKey: Self.backgroundImageKey)
        defaults.set(mirror, forKey: Self.mirrorKey)
    }

    // MARK: The wanted look

    /// What an open room asks for behind you, over this Mac\u{2019}s own choice. Never saved as the Mac\u{2019}s.
    struct RoomChoice: Equatable {
        var background: CameraBackground
        var picture: String
    }

    /// The one answer to "which look is wanted": the room\u{2019}s own choice over this one, the Mac\u{2019}s.
    func wanted(room: RoomChoice?) -> CameraLook {
        guard let room else { return self }
        var look = self
        look.background = room.background
        look.backgroundImage = room.picture
        return look
    }

    // MARK: The Stage

    /// Mirror never reaches the Stage: the meeting's picture and the recordings are never flipped (R3.1).
    static func reachesStage(from old: CameraLook, to new: CameraLook) -> Bool {
        old.background != new.background || old.backgroundImage != new.backgroundImage
    }

    // MARK: The settings file (mirror travels through SettingsDefaultsBridge, R4.4)

    var exportedBackground: String { background.rawValue }
    var exportedBackgroundImage: String { backgroundImage }

    /// What an imported file changes: each field that is present and known; the rest stay (R4.2).
    /// The picture goes in with the mode, so Image never shows an empty one (R4.3).
    func importing(background: String?, picture: String?) -> CameraLook {
        var look = self
        if let picture { look.backgroundImage = picture }
        if let background, let mode = CameraBackground(rawValue: background) { look.background = mode }
        return look
    }
}
