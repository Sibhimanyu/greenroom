//
//  SettingsCatalog.swift
//  Greenroom
//
//  The one list of every setting Greenroom persists: its key, its default, and
//  whether it TRAVELS in the settings file (export and import), is IMPORT-ONLY
//  (an older file may carry it; nothing writes it), or is EXCLUDED with a
//  written reason. docs/specs/settings-transfer.md.
//
//  A saved setting is declared once in SavedSettings and appears here by itself;
//  `otherEntries` lists the persisted keys that are not saved settings.
//  SettingsCatalogTests scans the sources and fails, naming the key, when one is missing.
//
import Foundation

/// A setting's default, as the coordinator loads it when nothing is saved.
enum SettingDefault: Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    /// Nothing is saved until the person sets it.
    case unset
    /// Worked out at load (a layout's size, the user's Mac name...).
    case derived(String)
}

struct SettingsEntry: Equatable {
    enum Disposition: Equatable {
        /// Written by export and read by import, under this key in the file.
        case travels(transferKey: String)
        /// Read from older files; nothing writes it any more.
        case importOnly(transferKey: String)
        /// Stays on this Mac, for this reason.
        case excluded(reason: String)
    }

    /// The UserDefaults (or Keychain) key. A trailing `*` means "every key that
    /// starts with this" (keys built at run time).
    let key: String
    let defaultValue: SettingDefault
    let disposition: Disposition
    /// Said when only part of the value travels.
    var note: String = ""

    var isPrefix: Bool { key.hasSuffix("*") }

    func matches(_ other: String) -> Bool {
        isPrefix ? other.hasPrefix(String(key.dropLast())) : other == key
    }

    var transferKey: String? {
        switch disposition {
        case .travels(let k), .importOnly(let k): return k
        case .excluded: return nil
        }
    }
}

/// Keys of the settings that live only in UserDefaults (no published property
/// on the coordinator), so the views that read them and the settings file agree
/// on one spelling.
enum SettingsKeys {
    // The camera look's keys come from `CameraLook`, the rest from `SavedSettings`: one spelling each.
    static let cameraBackground = CameraLook.backgroundKey
    static let cameraBackgroundImage = CameraLook.backgroundImageKey
    static let className = SavedSettings.className.key
    static let meetingMode = SavedSettings.meetingMode.key
    static let micDeviceUID = SavedSettings.micDeviceUID.key
    static let copyInviteOnStart = SavedSettings.copyInviteOnStart.key
    static let sessionNotesEnabled = SavedSettings.sessionNotesEnabled.key
    static let mirrorSelfView = CameraLook.mirrorKey
    // The meeting window's own choices: `MeetingViewPrefs` owns them (SettingsDefaultsBridgeTests pins the match).
    static let meetingWindowView = "meetingWindow.view"
    static let meetingWindowShareLayout = "meetingWindow.shareLayout"
    static let meetingWindowShareSplit = "meetingWindow.shareSplit"
    static let meetingWindowHideSelfView = "meetingWindow.hideSelfView"
    static let meetingWindowHideVideoOff = "meetingWindow.hideVideoOff"
    static let meetingViewsEnabled = SavedSettings.meetingViewsEnabled.key
}

enum SettingsCatalog {

    private static func travels(_ key: String, _ def: SettingDefault, as transferKey: String? = nil,
                                note: String = "") -> SettingsEntry {
        SettingsEntry(key: key, defaultValue: def, disposition: .travels(transferKey: transferKey ?? key), note: note)
    }

    private static func importOnly(_ key: String, _ def: SettingDefault, as transferKey: String? = nil) -> SettingsEntry {
        SettingsEntry(key: key, defaultValue: def, disposition: .importOnly(transferKey: transferKey ?? key))
    }

    private static func excluded(_ key: String, _ def: SettingDefault = .unset, _ reason: String, note: String = "") -> SettingsEntry {
        SettingsEntry(key: key, defaultValue: def, disposition: .excluded(reason: reason), note: note)
    }

    /// Every persisted key (docs/specs/saved-settings.md D10): the saved settings, each built from its own
    /// declaration (`SavedSettings`), and the keys that are not saved settings (`otherEntries`).
    static let entries: [SettingsEntry] = SavedSettings.all.map(\.catalogEntry) + otherEntries

    /// Keys that are not saved settings: Keychain secrets, the camera look, the meeting window's choices, layouts,
    /// shortcuts, Screenroom, view state, tokens. A saved setting never has a line here; it is declared once.
    static let otherEntries: [SettingsEntry] = [
        // Greenroom Rooms: the person's own values while a room holds different ones (RoomSettingsSnapshot).
        excluded("rooms.updateWelcomed", .unset, "Whether somebody updating was shown the first-run pages on this Mac."),
        excluded("roomsImportDone", .unset, "Whether a development build\u{2019}s rooms and choices were brought over on this Mac."),
        excluded("rooms.firstSetup", .unset, "How far this Mac\u{2019}s first-time setup got: the step, and whether macOS has been asked here."),
        excluded("rooms.recordingsFolder", .unset, "Where recordings are saved on this Mac; a folder here means nothing on another."),
        excluded("rooms.earlierRecordingsFolders", .unset, "Folders recordings were saved in before, still listed."),
        excluded("rooms.settingsToRestore", .unset, "Held only while a room is open."),
        excluded("roomLeftover", .unset, "In this Mac\u{2019}s Keychain: the room that was open when the app ended without closing it, so it can carry on or be closed."),
        excluded("rooms.leftoverAlive", .unset, "When this Mac last had that room open."),
        excluded("rooms.guestWhileRecording", .unset, "A trial switch for adding a guest while recording; a build\u{2019}s own testing choice on one Mac."),
        excluded("rooms.oneLink", .unset, "One link for a room, off until its page is deployed; a build\u{2019}s own testing choice on one Mac."),
        excluded("rooms.anyoneLink", .unset, "Switch for Anyone with the link, set by hand until the service is deployed"),
        excluded("rooms.oneLink.addresses", .unset, "Each room\u{2019}s own address at the service; its key is in this Mac\u{2019}s Keychain."),
        excluded("rooms.oneLink.origin", .unset, "A Debug build\u{2019}s local service, for trying the page on one Mac."),
        excluded("rooms.shortcuts", .unset, "Keys chosen for this Mac\u{2019}s keyboard."),
        excluded("rooms.shortcuts.overOtherApps", .bool(true), "A choice for this Mac and the apps on it."),
        excluded("rooms.describe.assistant", .unset, "Which assistant on this Mac reads a description; another Mac may not have it."),
        excluded("rooms.sharingBar.places", .unset, "Where the bar was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.chatWindow.places", .unset, "Where the chat window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.galleryWindow.places", .unset, "Where the Gallery window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.participantsWindow.places", .unset, "Where the people window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.recordingWindow.places", .unset, "Where the Recording window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.questionsWindow.places", .unset, "Where the Questions window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.feedbackWindow.places", .unset, "Where the Feedback window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.audienceWindow.places", .unset, "Where the Audience screen window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.reactionsWindow.places", .unset, "Where the Reactions window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.myScreen.places", .unset, "Where the My screen window was left on each of this Mac\u{2019}s screens."),
        excluded("rooms.alwaysIncludeMe", .bool(false), "A choice made in the room\u{2019}s Recording panel on this Mac."),
        excluded("roomsWatchReactions", .bool(false), "Whether the reactions graph on the Watch page is open on this Mac."),
        // Zoom and YouTube credentials (the secrets live in the Keychain).
        travels("zoomSDKClientSecret", .string(""), as: "sdkClientSecret"),
        travels("zoomS2SClientSecret", .string(""), as: "s2sClientSecret"),
        excluded("greenroom.allowOwnerRemoteControl", .bool(true), "Whether the owner may open this Mac\u{2019}s live session from the web; a security choice each Mac makes for itself."),
        excluded("wifiPairedDevices", .unset, "The phones and browsers paired with this Mac over wifi; a device is paired to one Mac, so the list stays here."),
        excluded("greenroom.photoHost", .unset, "Which Zoho data centre\u{2019}s photo host this Mac last heard from the service; the Zoho photo sign-in lives on this Mac only."),
        excluded("zoomSDKAppID", .unset, "The Marketplace app ID the Zoom window last saw for the Meeting app; it only builds links on this Mac."),
        excluded("zoomS2SAppID", .unset, "The Marketplace app ID the Zoom window last saw for the Hosting app; it only builds links on this Mac."),
        excluded("zoomRefusedAccountIDs", .string(""), "Zoom accounts that Zoom refused on this Mac's sign-in; learned per Mac."),
        excluded("greenroomAccountOwner", .unset, "The id and email of the Greenroom account last signed in here, so queued uploads stay with it; the sign-in does not travel."),
        excluded("zoomPrefersSignIn", .bool(false), "Picks between this Mac's Zoom sign-in and the pasted apps; the sign-in does not travel, so neither does the choice."),
        travels("youtubeClientSecret", .string("")),
        excluded("sectionsAutoStart", .bool(true), "New section when the presenter changes: a switch on the Stage console that follows the Stage sessions run from this Mac."),

        // The picture and the person.
        travels("cameraDirectorSettings", .derived("CameraDirectorSettings()"), as: "cameraDirector"),
        travels("shareTarget", .derived("ShareTarget()")),

        // Recording, Cues, browser, layouts, shortcuts, Screenroom.
        travels("layoutLibrary", .derived("LayoutLibrary.loadOrMigrate")),
        travels("shortcuts.bindings", .unset, as: "shortcutBindings"),
        travels("screenroomAgentSettings", .unset, as: "screenroomAgent"),
        travels("screenroomDefaultRubric", .unset, as: "screenroomRubric"),
        travels("screenroomTranscriberSettings", .unset, as: "screenroomLanguage",
                note: "Only the language travels; the model path is a file on the exporting Mac."),

        // Settings-transfer D1: added once an audit found them missing.
        travels(SettingsKeys.cameraBackground, .string("Normal"), as: "cameraBackground"),
        travels(SettingsKeys.cameraBackgroundImage, .string("studio"), as: "cameraBackgroundImage",
                note: "A custom picture is a file on the exporting Mac; import falls back to Blur without it."),
        travels(SettingsKeys.mirrorSelfView, .bool(true), as: "mirrorSelfView"),
        travels(SettingsKeys.meetingWindowView, .string("gallery"), as: "meetingWindowView"),
        travels(SettingsKeys.meetingWindowShareLayout, .string("standard"), as: "meetingWindowShareLayout"),
        travels(SettingsKeys.meetingWindowShareSplit, .derived("MeetingSplit.defaultFraction"), as: "meetingWindowShareSplit"),
        travels(SettingsKeys.meetingWindowHideSelfView, .bool(false), as: "meetingWindowHideSelfView"),
        travels(SettingsKeys.meetingWindowHideVideoOff, .bool(false), as: "meetingWindowHideVideoOff"),

        // Read from older files, never written now.
        importOnly("browserClosesOnStop", .bool(false)),
        importOnly("workspaceLayout", .unset),
        importOnly("chromeLayout", .unset),
        importOnly("chromeURL", .unset),
        importOnly("chromeOnStart", .unset),
        importOnly("mainAppBundleID", .unset),
        importOnly("mainAppURL", .unset),
        importOnly("mainAppOnStart", .unset),
        importOnly("peopleViewOnStart", .unset),
        importOnly("peopleViewDisplayUUID", .unset),

        // Stays on this Mac.
        excluded("hasCompletedOnboarding", .bool(false), "A new Mac runs onboarding."),
        excluded("setupResumePermission", .unset, "The permission step the setup guide reopens on after Screen Recording relaunches this copy; per Mac, used once."),
        excluded("setupFailedProof", .unset, "Which permissions the setup guide last found allowed but not working on this Mac; each Mac proves its own."),
        excluded("setupScreenReopened", .bool(false), "Whether this Mac already reopened Greenroom for Screen Recording; per Mac."),
        excluded("rooms.newInterface", .derived("on"), "A development build\u{2019}s hidden switch between the rooms interface and the old one; a Release build is always rooms."),
        excluded("watchPlayerVolume", .unset, "Per Mac listening level."),
        excluded("studio.onRecordingOpen", .bool(true), "Whether the Recording panel's \"On the recording\" section is folded open; view state of this Mac."),
        excluded("studio.inEveryoneOpen", .bool(true), "Whether the Recording panel's \"In Everyone\" section is folded open; view state of this Mac."),
        excluded("sessionsShow", .unset, "View state of this Mac's Sessions page."),
        excluded("sessionsSort", .unset, "View state of this Mac's Sessions page."),
        excluded("sessionsNeed", .unset, "View state of this Mac's Sessions page."),
        excluded("sessionsPlace", .unset, "View state of this Mac's Sessions page."),
        excluded("saveNewSessionsToCloud", .bool(true), "Per Mac: whether this Mac uploads its new sessions to the account's cloud (needs this Mac's own sign-in). On unless turned off."),
        excluded("updateSharedVideoOnSave", .bool(true), "Per Mac: whether a saved edit made on this Mac updates the shared video (needs this Mac's own sign-in and files). On unless turned off."),
        excluded("sessionsRecentlyDeleted", .unset, "View state of this Mac's Sessions page."),
        excluded("sessionsSidebarHidden", .unset, "View state of this Mac's window."),
        excluded("sessionPanelHidden", .unset, "View state of this Mac's window."),
        excluded("editorBlockHeight", .unset, "View state of this Mac's window."),
        excluded("NSWindow Frame *", .unset, "Window positions; screens differ per Mac. Keys are built at run time."),
        excluded("recordingControlBar.frame", .unset, "Window position; screens differ per Mac."),
        excluded("selfView.form", .string("bubble"), "Record's self view: this Mac's last choice of bubble or window."),
        excluded("selfView.hidden", .bool(false), "Record's self view: whether this Mac last hid it."),
        excluded("selfView.bubbleFrame", .unset, "Window position; screens differ per Mac."),
        excluded("meetingControlBar.collapsed", .unset, "Window state of this Mac's control bar."),
        excluded("meetingControlBar.pillFrame", .unset, "Window position; screens differ per Mac."),
        excluded("meetingControlBar.puckFrame", .unset, "Window position; screens differ per Mac."),
        excluded("meetingShrinkTip.done", .bool(false), "A tip each Mac shows once."),
        excluded("analysisSetupSeen", .bool(false), "A tip each Mac shows once."),
        excluded("screenroomStageTimings", .unset, "Measured on this Mac's hardware."),
        excluded("browserLastSessionTabs", .unset, "This Mac's open tabs."),
        excluded("browserLastSessionConfiguredIndex", .unset, "This Mac's open tabs."),
        excluded("browserLastSessionConfiguredURL", .unset, "This Mac's open tabs."),
        excluded("meetingSetup.leftWorkspaces", .unset, "One-time migration marker on this Mac."),
        excluded("meetingSetup.cameraState", .unset, "The camera starts on at every launch (R18.10); this Mac's last choice does not travel."),
        excluded("layoutLibrary.builtInsV2Migrated", .unset, "One-time migration marker on this Mac."),
        excluded("layoutLibrary.threeBuiltInsMigrated", .unset, "One-time migration marker on this Mac."),
        excluded("layoutLibrary.oneArrangementMigrated", .unset, "One-time migration marker on this Mac."),
        excluded("layoutLibrary.rajSanModeRenamed", .unset, "One-time migration marker on this Mac."),
        excluded("layoutLibrary.rajThreeDisplaysMigrated", .unset, "One-time migration marker on this Mac."),
        excluded("sessionNotesBarSpots", .unset, "Where the notes bar was dropped, per display: window positions stay on their Mac."),
        excluded("sessionNotesBarLastDisplay", .unset, "Which display the notes bar was last on: window positions stay on their Mac."),
        excluded("meetingVideoRememberedOffer", .unset, "Internal, not a setting: the picture size Zoom last lowered this Mac\u{2019}s video to, kept so the next meeting starts at it (meeting-video-size R5)."),
        excluded("layoutLibrary.knownStarters", .unset, "Bookkeeping of which starter layouts this Mac has seen."),
        excluded("wifiCameraIdentityPassword", .unset, "The password of this Mac's own phone-over-wifi certificate; it never leaves the Keychain."),
        excluded("wifiCameraIdentityIP", .unset, "The address this Mac's own phone-over-wifi certificate was made for; it belongs to this Mac and its network."),
        excluded("wifiCameraIdentityIPs", .unset, "The last few addresses this Mac's own phone-over-wifi certificate names; they belong to this Mac and its networks."),
        excluded("roomScreenPlace", .string("presenterLaptop"), "Who drives the audience screen (the presenter laptop, this Mac, a hop device); it depends on the cables of the room this Mac is in."),
        excluded("stageRoomCode", .unset, "This Mac\u{2019}s Stage room: the code is its own, made on the first Stage visit."),
        excluded("stageRoomHostKey", .unset, "A key: it proves this Mac owns its Stage room, so it never travels."),
        excluded("youtubeChannel", .unset, "The legacy YouTube channel belongs to this Mac's desktop sign-in.", note: "Local"),
        excluded("youtubeTokenApp", .unset, "The Google desktop app that issued this Mac's legacy YouTube token.", note: "Local"),
        excluded("youtubeMoveToAccountOffered", .unset, "Whether this Mac offered to move its legacy YouTube sign-in.", note: "Local"),
        excluded("connections.keySharing.*", .unset, "Each service's choice about sharing this Mac's own-app keys with the account.", note: "Local"),
        excluded("editor.saveVersionUpgradeNoteDismissed", .bool(false), "Whether this Mac has shown the editor Save and Export upgrade note.", note: "Local"),
        excluded("youtubeMigrationNoticeShown", .unset, "Whether this Mac has told its person once that YouTube moved to the Greenroom account."),
        excluded("zoomUserRefreshToken", .unset, "A token: each Mac signs in itself."),
        excluded("pendingSessionCloses", .unset, "Keychain: session closes this Mac still has to deliver."),
        excluded("zoomUserProfile", .unset, "An account: each Mac signs in itself."),
        excluded("zoomUserGrantedScopes", .unset, "An account: each Mac signs in itself."),
        excluded("zoomUserClientID", .unset, "An account: each Mac signs in itself."),
        excluded("zoomS2SAccountIdentity", .unset, "Read from Zoom on this Mac: who sent a report."),
        excluded("greenroomDeviceToken", .unset, "A token: each Mac signs in to its own Greenroom account."),
        excluded("GreenroomRawVideoSpike", .bool(false), "A debug switch."),
        excluded("debug.*", .unset, "DEBUG-build switches; a Release build never reads or writes them."),
        excluded("secret_*", .unset, "Where secrets were kept before the Keychain; SecretStore's one-time migration moves and deletes them."),
        excluded("secretsInKeychainMigrated", .unset, "One-time migration marker on this Mac."),
    ]

    /// Transfer fields no setting stands behind any more: decoded so an old file
    /// still reads, then ignored.
    static let retiredTransferFields: [String: String] = [
        "participantPanelOnMainDisplay": "The setting was removed; old files still carry the key.",
        "visibleToRecorders": "The switch was removed: other apps always see Greenroom as you do. Old files carry the key; it is decoded and ignored, and nothing writes it.",
        "customUIMode": "Zoom's own meeting window was removed (2026-11-25); Greenroom's meeting window is the only mode. Old files carry the key; it is decoded and ignored, and nothing writes it.",
    ]

    /// Every key a file may contain, for the guard test.
    static var transferKeys: Set<String> {
        Set(entries.compactMap(\.transferKey)).union(retiredTransferFields.keys)
    }
}
