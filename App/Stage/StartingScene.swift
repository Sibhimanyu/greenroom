//
//  StartingScene.swift
//
//  "The scene a recording starts on" as ONE saved value: a scene id (`SavedSettings.startingSceneID`, travels in the
//  settings file). Every surface reads and writes it through here: Home's pop-out, Settings' "Start recordings here",
//  reset, the director's first shot, Home's summary and VoiceOver line, the previews. An id that is not in the library
//  (a deleted scene, a custom scene from another Mac) falls back to Me. It replaces the pair `startingShot` +
//  `startingLookID` (studio-recording R72). Foundation only; the tests compile this file as it is.
//
import Foundation

enum StartingScene {
    /// What an unknown id falls back to.
    static let fallbackID = ShotBuiltIns.myStageID

    /// The id to show and to go on air with: `id` while the library has it, else Me.
    static func resolve(_ id: String, library: ShotLibrary) -> String {
        library.design(id) != nil ? id : fallbackID
    }

    /// The design of the starting scene (never nil: Me is always in the library).
    static func design(_ id: String, library: ShotLibrary) -> ShotDesign? {
        library.design(resolve(id, library: library))
    }

    /// Its name, for Home's summary, header value and VoiceOver line.
    static func name(_ id: String, library: ShotLibrary) -> String {
        design(id, library: library)?.name ?? ShotBuiltIns.all.first { $0.id == fallbackID }?.name ?? "Me"
    }

    // MARK: The legacy shots

    /// The built-in scene a legacy starting shot stood for.
    static func builtInID(_ shot: StartingShot) -> String {
        switch shot {
        case .myStage: return ShotBuiltIns.myStageID
        case .activeSpeaker: return ShotBuiltIns.activeSpeakerID
        case .shareAndCamera: return ShotBuiltIns.shareCameraID
        case .everyone: return ShotBuiltIns.everyoneID
        }
    }

    /// Home's quick choices: the four built-in scenes that mean something before anyone has joined, in order.
    static let quickChoices: [(id: String, shot: StartingShot)] = StartingShot.allCases.map { (builtInID($0), $0) }

    /// The one place an unedited built-in goes on air as its legacy `Shot` (until the legacy shots are retired). Nil for
    /// a custom scene, an edited built-in, or one with no legacy shot (Side by side): those go on air as their design.
    static func legacyShot(_ id: String, library: ShotLibrary) -> Shot? {
        guard !library.isEdited(id) else { return nil }
        return StartingShot.allCases.first { builtInID($0) == id }?.shot
    }

    // MARK: Old settings

    /// The id the two old keys stood for, worked out exactly as `LookGalleryRules.startsHereID` did: the saved look
    /// while the library still has it, else the legacy starting shot's built-in (Me when absent or unreadable).
    static func migrated(lookID: String, legacyShot: String?, library: ShotLibrary) -> String {
        if !lookID.isEmpty, library.design(lookID) != nil { return lookID }
        return builtInID(legacyShot.flatMap(StartingShot.init(rawValue:)) ?? .myStage)
    }

    /// What an imported settings file says: its own id, else (an older file) the id its legacy `startingShot` stood for.
    /// Nil when the file says nothing usable, so this Mac keeps its own.
    static func imported(sceneID: String?, legacyShot: String?) -> String? {
        if let sceneID, !sceneID.isEmpty { return sceneID }
        return legacyShot.flatMap(StartingShot.init(rawValue:)).map(builtInID)
    }

    /// The saved value: the new key, else derived from the two old keys on this Mac (first launch after the update).
    static func load(from defaults: UserDefaults) -> String {
        if let saved = SavedSettings.startingSceneID.stored(in: defaults), !saved.isEmpty { return saved }
        let library = ShotLibrary(saved: SavedSettings.shotDesigns.load(from: defaults),
                                  order: SavedSettings.lookOrder.load(from: defaults))
        return migrated(lookID: SavedSettings.startingLookID.load(from: defaults),
                        legacyShot: SavedSettings.startingShot.stored(in: defaults)?.rawValue, library: library)
    }
}
