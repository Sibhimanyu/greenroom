//
//  SavedSettings.swift
//  Greenroom
//
//  The one owner of the settings the app keeps in UserDefaults (docs/specs/saved-settings.md;
//  GLOSSARY.md "Saved setting"): each is declared once below with its key, its type and its
//  default. The coordinator loads and saves through these; the settings file and the views
//  that spell a key read it from here.
//
//  A plain value, no property wrapper: `@Published` and every `didSet` side effect stay on
//  the coordinator, which calls `save` where it used to call `defaults.set`. The store is
//  passed in, so a test uses an in-memory suite. Foundation only; compiled by the test target.
//
//  Not here (and why): the camera look (`CameraLook`), the meeting window's choices
//  (`MeetingViewPrefs`), Keychain secrets (`SecretStore`), layouts, shortcuts and anything with
//  its own loader. The spec lists them.
//
import Foundation


// MARK: How a setting meets the settings file

/// Where a setting's value lives in the file: a field of `SettingsTransfer` and how a value goes in and comes out.
struct Wire<Value> {
    let put: (Value, inout SettingsTransfer) -> Void
    let get: (SettingsTransfer) -> Value?
}

/// What the settings file does with a setting (docs/specs/saved-settings.md D9): it TRAVELS (export writes it,
/// import reads it), is IMPORT-ONLY (an older file may carry it), or is EXCLUDED with a written reason. A travelling
/// or import-only setting names its `SettingsTransfer` field and the path to it, so the declaration is also the
/// export and the import. `travelsByHand` is for the few settings whose import has real logic of its own.
struct FileRole<Value> {
    enum Kind {
        case travels(field: String)
        case importOnly(field: String)
        case excluded(reason: String)
    }
    let kind: Kind
    var note = ""
    var wire: Wire<Value>?

    /// Same type in the file as in the store (Bool, Int, String, arrays of Codable).
    static func travels(_ field: String, _ path: WritableKeyPath<SettingsTransfer, Value?>, note: String = "") -> FileRole {
        FileRole(kind: .travels(field: field), note: note,
                 wire: Wire(put: { v, t in t[keyPath: path] = v }, get: { t in t[keyPath: path] }))
    }
    static func travelsByHand(_ field: String, note: String = "") -> FileRole {
        FileRole(kind: .travels(field: field), note: note, wire: nil)
    }
    static func importOnly(_ field: String, _ path: WritableKeyPath<SettingsTransfer, Value?>) -> FileRole {
        FileRole(kind: .importOnly(field: field), wire: Wire(put: { v, t in t[keyPath: path] = v }, get: { t in t[keyPath: path] }))
    }
    static func excluded(_ reason: String) -> FileRole { FileRole(kind: .excluded(reason: reason), wire: nil) }
}

extension FileRole where Value: RawRepresentable, Value.RawValue == String {
    /// An enum kept as its raw string in the file. A string that is not a case imports as nothing.
    static func travels(_ field: String, raw path: WritableKeyPath<SettingsTransfer, String?>, note: String = "") -> FileRole {
        FileRole(kind: .travels(field: field), note: note,
                 wire: Wire(put: { v, t in t[keyPath: path] = v.rawValue }, get: { t in t[keyPath: path].flatMap(Value.init(rawValue:)) }))
    }
    /// An enum an older file carries as its raw string; read on import, never written.
    static func importOnly(_ field: String, raw path: WritableKeyPath<SettingsTransfer, String?>) -> FileRole {
        FileRole(kind: .importOnly(field: field),
                 wire: Wire(put: { v, t in t[keyPath: path] = v.rawValue }, get: { t in t[keyPath: path].flatMap(Value.init(rawValue:)) }))
    }
}

/// Who holds the setting while the app runs.
enum SettingHome {
    /// A `@Published` property on the coordinator, tied to the declaration by `bind` (BoundSetting.swift).
    case coordinator
    /// Nobody: views read UserDefaults themselves. `SettingsDefaultsBridge` does its export and import.
    case defaults
}

struct SavedSetting<Value> {
    /// The UserDefaults key. Never changes: it is what an installed Mac already holds.
    let key: String
    /// What loads when nothing usable is saved.
    let defaultValue: Value
    /// A value that is not the default, for the round-trip test.
    let other: Value
    /// The default as `SettingsCatalog` states it, where it is a plain bool, int or string.
    let plainDefault: SettingDefault?
    /// What the settings file does with it.
    let file: FileRole<Value>
    let home: SettingHome
    /// The catalog's way of saying the default where it is not a plain one ("worked out at load").
    let catalogDefault: SettingDefault?
    fileprivate let read: (UserDefaults) -> Value?
    fileprivate let write: (Value, UserDefaults) -> Void

    /// What is saved, or nil when the key is absent (or holds the wrong kind of value).
    /// For the optional settings (`Value` is itself optional) use `load`.
    func stored(in defaults: UserDefaults) -> Value? { read(defaults) }

    func load(from defaults: UserDefaults) -> Value { read(defaults) ?? defaultValue }

    func save(_ value: Value, to defaults: UserDefaults) { write(value, defaults) }
}

// MARK: Declaring one

extension SavedSetting where Value == Bool {
    /// A default of `false` reads like `bool(forKey:)` did; a default of `true` like
    /// `(object(forKey:) as? Bool) ?? true` did. Either way, a missing key is the default.
    static func bool(key: String, default fallback: Bool, file: FileRole<Bool>, home: SettingHome = .coordinator,
                     catalogDefault: SettingDefault? = nil) -> SavedSetting<Bool> {
        SavedSetting(key: key, defaultValue: fallback, other: !fallback, plainDefault: .bool(fallback),
                     file: file, home: home, catalogDefault: catalogDefault,
                     read: { d in
                         if fallback { return d.object(forKey: key) as? Bool }
                         return d.object(forKey: key) == nil ? nil : d.bool(forKey: key)
                     },
                     write: { v, d in d.set(v, forKey: key) })
    }
}

extension SavedSetting where Value == Int {
    static func int(key: String, default fallback: Int, file: FileRole<Int>, catalogDefault: SettingDefault? = nil) -> SavedSetting<Int> {
        SavedSetting(key: key, defaultValue: fallback, other: fallback + 1, plainDefault: .int(fallback),
                     file: file, home: .coordinator, catalogDefault: catalogDefault,
                     read: { d in d.object(forKey: key) as? Int },
                     write: { v, d in d.set(v, forKey: key) })
    }
}

extension SavedSetting where Value == String {
    static func string(key: String, default fallback: String, file: FileRole<String>,
                       catalogDefault: SettingDefault? = nil) -> SavedSetting<String> {
        SavedSetting(key: key, defaultValue: fallback, other: fallback + "x", plainDefault: .string(fallback),
                     file: file, home: .coordinator, catalogDefault: catalogDefault,
                     read: { d in d.string(forKey: key) },
                     write: { v, d in d.set(v, forKey: key) })
    }
}

extension SavedSetting where Value: RawRepresentable & CaseIterable, Value.RawValue == String {
    /// Stored as the case's raw string; a string that is not a case reads as the default.
    static func choice(key: String, default fallback: Value, file: FileRole<Value>) -> SavedSetting<Value> {
        let other = Value.allCases.first { $0.rawValue != fallback.rawValue } ?? fallback
        return SavedSetting(key: key, defaultValue: fallback, other: other, plainDefault: .string(fallback.rawValue),
                            file: file, home: .coordinator, catalogDefault: nil,
                            read: { d in d.string(forKey: key).flatMap(Value.init(rawValue:)) },
                            write: { v, d in d.set(v.rawValue, forKey: key) })
    }
}

extension SavedSetting where Value: Codable {
    /// Stored as JSON `Data`. Data that does not decode reads as the default; a value that
    /// does not encode writes nothing.
    static func json(key: String, default fallback: Value, other: Value, file: FileRole<Value>,
                     catalogDefault: SettingDefault? = nil) -> SavedSetting<Value> {
        SavedSetting(key: key, defaultValue: fallback, other: other, plainDefault: nil,
                     file: file, home: .coordinator, catalogDefault: catalogDefault,
                     read: { d in d.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } },
                     write: { v, d in if let data = try? SavedSettingsJSON.encoder.encode(v) { d.set(data, forKey: key) } })
    }
}

/// Stored JSON is written with sorted keys: the same value is always the same bytes. Without it the key order of a
/// struct changes from one encode to the next, so a value that did not change read back as "different" (the flaky
/// `SavedSettingsDeclarationTests` round trip of `meetingPresets`).
enum SavedSettingsJSON {
    static var encoder: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }
}

extension SavedSetting {
    /// A Bool that may never have been answered. Saving nil removes the key.
    static func optionalBool(key: String, file: FileRole<Bool?>, catalogDefault: SettingDefault? = nil) -> SavedSetting<Bool?> where Value == Bool? {
        SavedSetting(key: key, defaultValue: nil, other: true, plainDefault: nil,
                     file: file, home: .coordinator, catalogDefault: catalogDefault,
                     read: { d in d.object(forKey: key) == nil ? nil : .some(d.object(forKey: key) as? Bool) },
                     write: { v, d in if let v { d.set(v, forKey: key) } else { d.removeObject(forKey: key) } })
    }

    /// JSON that may be absent. Saving nil, or a value that does not encode, removes the key.
    static func optionalJSON<T: Codable>(key: String, other: T, file: FileRole<T?>, catalogDefault: SettingDefault? = nil) -> SavedSetting<T?> where Value == T? {
        SavedSetting(key: key, defaultValue: nil, other: other, plainDefault: nil,
                     file: file, home: .coordinator, catalogDefault: catalogDefault,
                     read: { d in d.data(forKey: key) == nil ? nil : .some(d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }) },
                     write: { v, d in
                         if let data = v.flatMap({ try? SavedSettingsJSON.encoder.encode($0) }) { d.set(data, forKey: key) }
                         else { d.removeObject(forKey: key) }
                     })
    }
}

// MARK: Listing them

/// A setting without its type, so the catalog, the bridge and the tests can walk every declaration.
struct SavedSettingInfo {
    let key: String
    let plainDefault: SettingDefault?
    let home: SettingHome
    /// What the catalog says about it, built from the declaration (D10).
    let catalogEntry: SettingsEntry
    /// The file field it names, if it travels or is import-only.
    let field: String?
    /// Has a wire: export and import need no hand-written code.
    let hasWire: Bool
    /// Saves a value that is not the default and loads it back equal.
    let roundTrips: (UserDefaults) -> Bool
    /// Loads what is stored and saves it back (the stored value must come out as it went in).
    let resave: (UserDefaults) -> Void
    /// An empty store loads the default.
    let defaultsWhenEmpty: (UserDefaults) -> Bool
    /// Exports what the store holds (the default where nothing is saved) into the file. Nil without a wire.
    let exportStored: ((UserDefaults, inout SettingsTransfer) -> Void)?
    /// Saves what the file carries into the store, if it carries it. Nil without a wire.
    let importStored: ((SettingsTransfer, UserDefaults) -> Void)?
    /// Exports a value that is not the default into a blank file. Nil without a wire.
    let exportOther: ((inout SettingsTransfer) -> Void)?
    /// A file carrying that value imports to it. Nil without a wire.
    let importsOther: ((SettingsTransfer) -> Bool)?
}

extension SavedSetting where Value: Equatable {
    var info: SavedSettingInfo {
        let setting = self
        let disposition: SettingsEntry.Disposition
        let field: String?
        switch file.kind {
        case .travels(let f): disposition = .travels(transferKey: f); field = f
        case .importOnly(let f): disposition = .importOnly(transferKey: f); field = f
        case .excluded(let r): disposition = .excluded(reason: r); field = nil
        }
        let wire = file.wire
        return SavedSettingInfo(
            key: key, plainDefault: plainDefault, home: home,
            catalogEntry: SettingsEntry(key: key, defaultValue: catalogDefault ?? plainDefault ?? .unset,
                                        disposition: disposition, note: file.note),
            field: field, hasWire: wire != nil,
            roundTrips: { d in
                setting.save(setting.other, to: d)
                return setting.load(from: d) == setting.other
            },
            resave: { d in setting.save(setting.load(from: d), to: d) },
            defaultsWhenEmpty: { d in setting.load(from: d) == setting.defaultValue },
            exportStored: wire.map { w in { d, t in w.put(setting.load(from: d), &t) } },
            importStored: wire.map { w in { t, d in if let v = w.get(t) { setting.save(v, to: d) } } },
            exportOther: wire.map { w in { t in w.put(setting.other, &t) } },
            importsOther: wire.map { w in { t in w.get(t) == setting.other } })
    }
}

// MARK: The settings

enum SavedSettings {

    // Meeting and Zoom
    static let meetingMode = SavedSetting<MeetingMode>.choice(key: "meetingMode", default: MeetingMode.create, file: .travels("meetingMode", raw: \.meetingMode))
    static let meetingPresets = SavedSetting<[MeetingPreset]>.json(
        key: "meetingPresets", default: [MeetingPreset](),
        other: [MeetingPreset(id: UUID(), name: "A", number: "1", password: "")], file: .travels("meetingPresets", \.meetingPresets))
    static let sdkClientID = SavedSetting<String>.string(key: "zoomSDKClientID", default: "", file: .travels("sdkClientID", \.sdkClientID))
    static let s2sAccountID = SavedSetting<String>.string(key: "zoomS2SAccountID", default: "", file: .travels("s2sAccountID", \.s2sAccountID))
    static let s2sClientID = SavedSetting<String>.string(key: "zoomS2SClientID", default: "", file: .travels("s2sClientID", \.s2sClientID))
    static let userDisplayName = SavedSetting<String>.string(key: "userDisplayName", default: NSFullUserName(), file: .travels("userDisplayName", \.userDisplayName), catalogDefault: .derived("NSFullUserName()"))
    static let className = SavedSetting<String>.string(key: "className", default: "", file: .travels("className", \.className))
    static let micDeviceUID = SavedSetting<String>.string(key: "micDeviceUID", default: "", file: .travels("micDeviceUID", \.micDeviceUID, note: "Applied only if that microphone is connected to the importing Mac."))
    /// docs/specs/multiple-mics.md: microphones turned on besides Main, each recorded on its own track, in the order they were turned on.
    static let extraMicUIDs = SavedSetting<[String]>.json(key: "extraMicUIDs", default: [String](), other: ["mic-a"], file: .excluded("Ids of microphones on this Mac; they mean nothing on another Mac."), catalogDefault: .derived("[]"))
    static let screenCaptureDisplayUUID = SavedSetting<String>.string(key: "screenCaptureDisplayUUID", default: "", file: .travels("screenCaptureDisplayUUID", \.screenCaptureDisplayUUID))
    /// R34.1: the second camera (recording only); empty is None.
    static let camera2UID = SavedSetting<String>.string(key: "camera2UID", default: "", file: .excluded("A camera on this Mac; its id means nothing on another Mac."))
    /// R36.2: the meeting camera: empty is Camera 1 alone; otherwise the id of a camera-only shot design.
    /// R72: the scene a recording starts on, the one saved value (an id; one the library lacks falls back to Me). Absent on
    /// a Mac that has not saved it: `StartingScene.load` derives it from the two old keys below.
    static let startingSceneID = SavedSetting<String>.string(key: "startingSceneID", default: ShotBuiltIns.myStageID, file: .travels("startingSceneID", \.startingSceneID, note: "An id this Mac's scenes lack falls back to Me."))
    /// R38.3, replaced by `startingSceneID` (R72): only read to migrate the look a recording started on ("" = the starting shot).
    static let startingLookID = SavedSetting<String>.string(key: "startingLookID", default: "", file: .excluded("Only read to migrate the old starting look; startingSceneID replaced it."))
    /// R49.1: only read to migrate (the meeting camera was a scene id); replaced by `cameraArrangement`.
    static let meetingCameraDesignID = SavedSetting<String>.string(key: "meetingCameraDesignID", default: "", file: .excluded("Only read to migrate the old meeting camera; the arrangement replaced it."))
    /// R49.1: how two cameras sit in the camera picture ("sideBySide", "corner"); empty is not Two.
    static let cameraArrangement = SavedSetting<String>.string(key: "cameraArrangement", default: "", file: .excluded("Two cameras need a second camera on this Mac; the choice stays here."))
    static let copyInviteOnStart = SavedSetting<Bool>.bool(key: "copyInviteOnStart", default: true, file: .travels("copyInviteOnStart", \.copyInviteOnStart), home: .defaults)
    static let meetingViewsEnabled = SavedSetting<Bool>.bool(key: "meetingViews.enabled", default: true, file: .travels("meetingViewsEnabled", \.meetingViewsEnabled), home: .defaults)

    // Meeting window and camera (the old keys; each layout carries its own camera state now)
    static let cameraShownOnMyScreen = SavedSetting<Bool>.bool(key: "cameraShownOnMyScreen", default: true, file: .importOnly("cameraShownOnMyScreen", \.cameraShownOnMyScreen))
    static let hideSelfView = SavedSetting<Bool>.bool(key: "hideSelfView", default: false, file: .travels("hideSelfView", \.hideSelfView))
    static let speakerTileShortcutEnabled = SavedSetting<Bool>.bool(key: "speakerTileShortcutEnabled", default: true, file: .importOnly("speakerTileShortcutEnabled", \.speakerTileShortcutEnabled))

    // Recording
    static let autoRecordOnStart = SavedSetting<Bool>.bool(key: "autoRecordOnStart", default: false, file: .travels("autoRecordOnStart", \.autoRecordOnStart))
    static let recordingCountdownSeconds = SavedSetting<Int>.int(key: "recordingCountdownSeconds", default: 3, file: .travels("recordingCountdownSeconds", \.recordingCountdownSeconds))
    static let recordSystemAudio = SavedSetting<Bool>.bool(key: "recordSystemAudio", default: false, file: .travels("recordSystemAudio", \.recordSystemAudio))
    static let includeMeetingAudio = SavedSetting<Bool>.bool(key: "includeMeetingAudio", default: true, file: .travels("includeMeetingAudio", \.includeMeetingAudio))
    /// One audio file per person beside the recording; needs `includeMeetingAudio`
    /// (docs/specs/recording-voices-and-chat.md R1.1).
    static let saveEachVoice = SavedSetting<Bool>.bool(key: "saveEachVoice", default: true, file: .travels("saveEachVoice", \.saveEachVoice))
    /// The meeting's chat beside the recording (R1.2).
    static let saveChatWithRecording = SavedSetting<Bool>.bool(key: "saveChatWithRecording", default: true, file: .excluded("No setting any more: fixed on (studio-recording R37). The old value is ignored on this Mac and in imported files."))
    /// A screen file, a camera file and the layout beside the recording, for editing later
    /// (docs/specs/recording-layers.md R1.1). Off by default; read when a recording starts.
    static let saveLayersForEditing = SavedSetting<Bool>.bool(key: "saveLayersForEditing", default: false, file: .excluded("No setting any more: fixed off (studio-recording R37). The old value is ignored on this Mac and in imported files."))
    /// Chat on the recording (docs/specs/studio-recording.md R21.1, R44.6): "off" or on. Older builds wrote "window" or
    /// "liveComments"; both mean on (`OverlaySettings.migratedChatOn`). There is no corner setting any more (R44.6).
    static let overlayChatStyle = SavedSetting<String>.string(key: "overlayChatStyle", default: "off", file: .travelsByHand("overlayChatStyle"))
    /// Reactions on the recording (R21.3, R44.6). Absent until chosen; an old absent value followed the chat
    /// (`OverlaySettings.migratedReactions`).
    static let overlayReactions = SavedSetting<Bool?>.optionalBool(key: "overlayReactions", file: .travelsByHand("overlayReactions"))
    /// R24.1, replaced by `startingSceneID` (R72): an older file or Mac carries it; read to migrate, never written.
    static let startingShot = SavedSetting<StartingShot>.choice(key: "startingShot", default: StartingShot.myStage, file: .importOnly("startingShot", raw: \.startingShot))
    /// R60.1: how your camera is drawn where it sits over something in the recording.
    static let recordingCameraShape = SavedSetting<RecordingCameraShape>.choice(key: "recordingCameraShape", default: RecordingCameraShape.rounded, file: .travels("recordingCameraShape", raw: \.recordingCameraShape))
    /// R69.1: how the screen reaches the meeting: as a Zoom share (default) or inside the video channel's picture.
    static let shareDelivery = SavedSetting<ShareDelivery>.choice(key: "shareDelivery", default: ShareDelivery.asShare, file: .travels("shareDelivery", raw: \.shareDelivery))
    /// R61.4: where Record mode's pieces (Camera 1, Camera 2, Screen) sit, remembered per combination.
    static let recordArrangement = SavedSetting<RecordArrangement>.json(key: "recordArrangement", default: RecordArrangement(),
                                                      other: RecordArrangement().setting(.camera1, UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3), RecordCombo(twoCameras: false, screen: true)), file: .excluded("Where Record mode's pieces sit on this Mac, per combination (studio-recording R61)."), catalogDefault: .derived("RecordArrangement()"))
    /// stage-mode S17: the Stage's Screen switch, the layout last chosen and the host's hand-made changes to layouts.
    static let stageLayoutState = SavedSetting<StageLayoutRules.State>.json(key: "stageLayoutState", default: StageLayoutRules.State(),
                                                      other: StageLayoutRules.State(screenOn: false, chosen: "split"), file: .excluded("Which layout the Stage uses and how the host adjusted it (stage-mode S17)."), catalogDefault: .derived("StageLayoutRules.State()"))
    /// The shots made or edited in the shot editor (R33): custom shots, and an edited copy of each built-in that was
    /// changed. Built-ins that were not touched are not stored.
    static let shotDesigns = SavedSetting<[ShotDesign]>.json(key: "shotDesigns", default: [ShotDesign](), other: [ShotDesign(id: "custom-a", name: "A")], file: .travelsByHand("shotDesigns"))
    /// R41.2: Settings > Studio's switch. On (default): the studio mixes the recording from the scenes. Off: the recording is My stage.
    static let studioOn = SavedSetting<Bool>.bool(key: "studio.enabled", default: true, file: .excluded("Whether this Mac mixes recordings from scenes; a choice about this Mac's setup (studio-recording R41)."))
    /// R41.3: the order of the scenes in the strip (ids); empty is the default order.
    static let lookOrder = SavedSetting<[String]>.json(key: "lookOrder", default: [String](), other: ["custom-a"], file: .excluded("The order of the scenes on this Mac; the scenes travel, their order stays here (studio-recording R41)."), catalogDefault: .derived("[]"))
    static let clipBufferEnabled = SavedSetting<Bool>.bool(key: "clipBufferEnabled", default: true, file: .excluded("No setting any more: fixed on (studio-recording R37). The old value is ignored on this Mac and in imported files."))
    static let sessionNotesEnabled = SavedSetting<Bool>.bool(key: "sessionNotesEnabled", default: false, file: .travels("sessionNotesEnabled", \.sessionNotesEnabled), home: .defaults)

    // Browser
    static let browserRestoresTabs = SavedSetting<Bool>.bool(key: "browserRestoresTabs", default: true, file: .travels("browserRestoresTabs", \.browserRestoresTabs))
    static let browserSearchSuggestions = SavedSetting<Bool>.bool(key: "browserSearchSuggestions", default: true, file: .travels("browserSearchSuggestions", \.browserSearchSuggestions))

    // Cues (the keys keep the feature's old name, "prompter")
    static let cuesEnabled = SavedSetting<Bool>.bool(key: "prompterEnabled", default: false, file: .travels("prompterEnabled", \.prompterEnabled))
    static let cuesVideoSearch = SavedSetting<Bool>.bool(key: "prompterVideoSearch", default: true, file: .travels("prompterVideoSearch", \.prompterVideoSearch))
    static let cuesUseModel = SavedSetting<Bool>.bool(key: "prompterUseModel", default: false, file: .travels("prompterUseModel", \.prompterUseModel))
    static let cuesSaveTranscript = SavedSetting<Bool>.bool(key: "prompterSaveTranscript", default: true, file: .travels("prompterSaveTranscript", \.prompterSaveTranscript))
    static let cuesUseWhisper = SavedSetting<Bool>.bool(key: "cuesUseWhisper", default: false, file: .travels("cuesUseWhisper", \.cuesUseWhisper))
    static let cuesLocaleIdentifier = SavedSetting<String>.string(key: "prompterLocaleIdentifier", default: "", file: .travels("prompterLocaleIdentifier", \.prompterLocaleIdentifier))

    // YouTube
    static let youtubeUploadMode = SavedSetting<YouTubeUploadMode>.choice(key: "youtubeUploadMode", default: YouTubeUploadMode.off, file: .travels("youtubeUploadMode", raw: \.youtubeUploadMode))
    static let youtubePrivacy = SavedSetting<String>.string(key: "youtubePrivacy", default: "unlisted", file: .travels("youtubePrivacy", \.youtubePrivacy))
    static let youtubeClientID = SavedSetting<String>.string(key: "youtubeClientID", default: "", file: .travels("youtubeClientID", \.youtubeClientID))
    /// Absent until chosen; `YouTubeRouteRules.initialPrefersOwnApp` decides what absent means.
    static let youtubeUsesOwnApp = SavedSetting<Bool?>.optionalBool(key: "youtubeUsesOwnApp", file: .excluded("Picks between Greenroom's Google app and the pasted one for this Mac's sign-in; the sign-in does not travel, so neither does the choice."), catalogDefault: .derived("your own Google app when one was pasted before, else Greenroom's"))
    static let youtubeMadeForKids = SavedSetting<Bool?>.optionalBool(key: "youtubeMadeForKids", file: .excluded("An answer the person gives about their own videos, on their own Mac."))
    static let youtubeChannel = SavedSetting<YouTubeChannel?>.optionalJSON(key: "youtubeChannel", other: YouTubeChannel(name: "A", avatarURL: nil), file: .excluded("The signed-in account's channel name and picture; each Mac signs in itself."))
    static let youtubeChannels = SavedSetting<[YouTubeConnectedChannel]>.json(
        key: "youtubeChannels", default: [YouTubeConnectedChannel](),
        other: [YouTubeConnectedChannel(id: "UC1", name: "A", avatarURL: nil, app: .shared)],
        file: .excluded("The channels this Mac is signed in to (names and pictures; the tokens are in the Keychain); each Mac signs in itself."))
    static let youtubeDefaultChannelID = SavedSetting<String>.string(key: "youtubeDefaultChannelID", default: "",
        file: .excluded("Which signed-in channel uploads start on; it goes with the sign-ins."))

    /// Every setting above, for the tests: no shared key, every key round-trips, nothing missing.
    static let all: [SavedSettingInfo] = [
        meetingMode.info, meetingPresets.info, sdkClientID.info, s2sAccountID.info, s2sClientID.info,
        userDisplayName.info, className.info, micDeviceUID.info, extraMicUIDs.info, screenCaptureDisplayUUID.info, camera2UID.info, meetingCameraDesignID.info, cameraArrangement.info, startingLookID.info, startingSceneID.info,
        copyInviteOnStart.info, meetingViewsEnabled.info,
        cameraShownOnMyScreen.info, hideSelfView.info, speakerTileShortcutEnabled.info,
        autoRecordOnStart.info, recordingCountdownSeconds.info, recordSystemAudio.info, includeMeetingAudio.info,
        saveEachVoice.info, saveChatWithRecording.info, saveLayersForEditing.info,
        overlayChatStyle.info, overlayReactions.info,
        startingShot.info, recordingCameraShape.info, shareDelivery.info, recordArrangement.info, stageLayoutState.info, shotDesigns.info, studioOn.info, lookOrder.info, clipBufferEnabled.info,
        sessionNotesEnabled.info,
        browserRestoresTabs.info, browserSearchSuggestions.info,
        cuesEnabled.info, cuesVideoSearch.info, cuesUseModel.info, cuesSaveTranscript.info,
        cuesUseWhisper.info, cuesLocaleIdentifier.info,
        youtubeUploadMode.info, youtubePrivacy.info, youtubeClientID.info, youtubeUsesOwnApp.info,
        youtubeMadeForKids.info, youtubeChannel.info, youtubeChannels.info, youtubeDefaultChannelID.info,
    ]
}
