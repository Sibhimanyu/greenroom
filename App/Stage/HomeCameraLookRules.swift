//
//  HomeCameraLookRules.swift
//  Greenroom
//
//  The camera look on Home's Camera pop-out (docs/specs/studio-recording.md, R68): two tiles, Blur and Image, and the
//  one caption under them. It reads and writes the setting Settings > Devices already has (`CameraBackground`), so
//  there is nothing new to save. Nothing selected is no background (R46): the selected tile tapped again turns it
//  off, and there is no "None" tile. Foundation only; the tests compile this file as it is.
//

import Foundation

enum HomeCameraLookRules {
    enum Tile: String, CaseIterable, Identifiable {
        case blur, image
        var id: String { rawValue }
        var title: String { self == .blur ? "Blur" : "Image" }
        var symbol: String { self == .blur ? "circle.dotted" : "photo" }
        var background: CameraBackground { self == .blur ? .blur : .image }
        var help: String {
            self == .blur ? "Softens everything but you." : "Puts a picture behind you."
        }
    }

    static let sectionTitle = "Background"
    /// "Mirror my camera", the same words as Settings > Devices.
    static let mirrorTitle = "Mirror my camera"
    static let mirrorHelp = "Flips your camera on your screen only. The meeting and Greenroom\u{2019}s recordings always see you the right way round."
    static let clickAgainHelp = "Click again for no background"

    /// The tile that shows as chosen; nil with no background effect.
    static func selected(_ background: CameraBackground) -> Tile? {
        switch background {
        case .normal: return nil
        case .blur: return .blur
        case .image: return .image
        }
    }

    /// R46: a tap selects an unselected tile; a tap on the selected one is off (`.normal`).
    static func tapped(_ tile: Tile, current: CameraBackground) -> CameraBackground {
        selected(current) == tile ? .normal : tile.background
    }

    /// The picture row shows only with Image chosen (it folds away otherwise).
    static func showsPictures(_ background: CameraBackground) -> Bool { background == .image }

    /// Hidden with the camera off; with no camera at all the pop-out shows only its note.
    static func showsSection(cameraOff: Bool) -> Bool { !cameraOff }

    /// R68.3: one short line, true by mode. The look is drawn on the first camera's picture (R49.1), so Two cameras
    /// says so; the recording's Cutout always uses the plain camera (R60.2). Record mode has no meeting words (R49.4).
    static func caption(session: SessionMode, mode: CameraMode) -> String {
        var line: String
        switch session {
        case .record: line = "The recording shows this background."
        case .stage: line = "The stage shows this background."
        case .meeting: line = "Everyone in the meeting sees this background. The recording\u{2019}s Cutout always uses your plain camera."
        }
        if mode == .two { line += " It goes on your first camera." }
        return line
    }

    /// R68.4: a picture slot in the row.
    enum Slot: Equatable {
        case preset(String)
        /// The user's own picture; `exists` is false when the saved file is gone (the thumb shows as missing).
        case yours(exists: Bool)
    }

    /// The thumbnails: the pictures offered here, then the user's own when they have one. The saved choice ticks one; a
    /// custom choice whose file is gone ticks "Yours" shown missing (the drawing falls back as `CameraEffects` does).
    static func slots(customChosen: Bool, customFileExists: Bool) -> [Slot] {
        CameraBackgroundPreset.offered.map { Slot.preset($0.rawValue) }
            + (customChosen || customFileExists ? [Slot.yours(exists: customFileExists)] : [])
    }

    static func isSelected(_ slot: Slot, choice: String) -> Bool {
        switch slot {
        case .preset(let key): return CameraBackgroundPreset.shown(choice) == key
        case .yours: return CameraBackgroundPreset.isCustomPicture(choice)
        }
    }
}
