//
//  AppIdentity.swift
//  Greenroom
//
//  Who this app is on this Mac: its id, folders, Keychain item, ports and links. Two sets of them, both plain
//  values so one test run checks both: `everyday` is Greenroom, what Release builds are, and `development` is
//  Greenroom Rooms, what Debug builds are, so a development build never touches real data. Nothing else in
//  App/ spells these out; Tests/AppIdentityTests.swift checks it. project.yml sets the same name, id and link
//  scheme per configuration. Foundation only.
//
import Foundation

enum AppIdentity {

    struct Values: Equatable {
        let appName, bundleID, linkScheme: String
        let recordingsFolderName, supportFolderName, logFolderName, temporaryFolderName, workDriveFolderName: String
        let secretsService: String
        /// App/Debug/ZoomDomDump.swift's own backup item.
        let e2eBackupService: String
        /// The old Zoom sign-in item that `SecretVault` moves into the one item. Nil: never looked for.
        let legacyZoomService: String?
        let httpPort, httpsPort, deckPort: UInt16
        let debugTourName: String
        /// Sparkle and the required-update screen, Heresay, and shortcuts that work in other apps.
        let updatesEnabled, heresayEnabled, globalShortcutsEnabled: Bool
        /// Off: a presenter's screen is shown whole, exactly as shared. A `crop` from a page is not applied
        /// (the page does not ask for it in a room, rules.js `cropAllowed`).
        let edgeRemovalEnabled: Bool
        /// Takes over from the Greenroom before rooms: brings Greenroom Rooms' data along once
        /// (`RoomsImport`) and shows the first-run pages once to somebody updating.
        let takesOver: Bool
    }

    static let everyday = Values(
        appName: "Greenroom", bundleID: "com.sibhimanyu.greenroom", linkScheme: "greenroom",
        recordingsFolderName: "Greenroom", supportFolderName: "Greenroom", logFolderName: "Greenroom",
        temporaryFolderName: "Greenroom", workDriveFolderName: "Greenroom",
        secretsService: "com.sibhimanyu.greenroom.secrets", e2eBackupService: "com.sibhimanyu.greenroom.e2e-backup",
        legacyZoomService: "com.sibhimanyu.greenroom.zoom",
        httpPort: 8742, httpsPort: 8743, deckPort: 8744, debugTourName: "com.sibhimanyu.greenroom.debug.tour",
        updatesEnabled: true, heresayEnabled: true, globalShortcutsEnabled: false, edgeRemovalEnabled: false,
        takesOver: true)

    static let development = Values(
        appName: "Greenroom Rooms", bundleID: "com.sibhimanyu.greenroom.rooms", linkScheme: "greenroom-rooms",
        recordingsFolderName: "Greenroom Rooms", supportFolderName: "Greenroom Rooms", logFolderName: "Greenroom Rooms",
        temporaryFolderName: "GreenroomRooms", workDriveFolderName: "Greenroom Rooms",
        secretsService: "com.sibhimanyu.greenroom.rooms.secrets",
        e2eBackupService: "com.sibhimanyu.greenroom.rooms.e2e-backup", legacyZoomService: nil,
        httpPort: 8752, httpsPort: 8753, deckPort: 8754, debugTourName: "com.sibhimanyu.greenroom.rooms.debug.tour",
        updatesEnabled: false, heresayEnabled: false, globalShortcutsEnabled: false, edgeRemovalEnabled: false,
        takesOver: false)

    #if DEBUG
    static let current = development
    #else
    static let current = everyday
    #endif

    static var appName: String { current.appName }
    static var bundleID: String { current.bundleID }
    /// The links macOS delivers to this app (App/Info.plist).
    static var linkScheme: String { current.linkScheme }
    /// What the website's pages send people back to after a sign-in, in either build. In the everyday one it is
    /// also the registered `linkScheme`; a development build never registers it, so only an
    /// ASWebAuthenticationSession catches it there.
    static let webCallbackScheme = "greenroom"

    static var recordingsFolderName: String { current.recordingsFolderName }
    static var supportFolderName: String { current.supportFolderName }
    static var logFolderName: String { current.logFolderName }
    static var temporaryFolderName: String { current.temporaryFolderName }
    static var workDriveFolderName: String { current.workDriveFolderName }

    static var secretsService: String { current.secretsService }
    static var e2eBackupService: String { current.e2eBackupService }

    static var httpPort: UInt16 { current.httpPort }
    static var httpsPort: UInt16 { current.httpsPort }
    static var deckPort: UInt16 { current.deckPort }

    static var debugTourName: String { current.debugTourName }

    static var updatesEnabled: Bool { current.updatesEnabled }
    static var heresayEnabled: Bool { current.heresayEnabled }
    static var globalShortcutsEnabled: Bool { current.globalShortcutsEnabled }
    static var edgeRemovalEnabled: Bool { current.edgeRemovalEnabled }

    /// The folder chosen in Settings; absent means the one in Documents.
    static let recordingsFolderKey = "rooms.recordingsFolder"
    /// Folders recordings were saved in before: they stay where they are and are still listed.
    static let earlierRecordingsKey = "rooms.earlierRecordingsFolders"

    /// ~/Documents/Greenroom (Greenroom Rooms in a development build). Not created here.
    static var defaultRecordingsFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(recordingsFolderName, isDirectory: true)
    }

    /// Where new recordings go.
    static var recordingsFolder: URL { recordingsFolder(UserDefaults.standard) }

    static func recordingsFolder(_ defaults: UserDefaults) -> URL {
        guard let path = defaults.string(forKey: recordingsFolderKey), !path.isEmpty else { return defaultRecordingsFolder }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Every folder that may hold recordings, the one in use first.
    static var allRecordingsFolders: [URL] { allRecordingsFolders(UserDefaults.standard) }

    static func allRecordingsFolders(_ defaults: UserDefaults) -> [URL] {
        var seen: Set<String> = []
        let earlier = (defaults.stringArray(forKey: earlierRecordingsKey) ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
        // Documents is always one: a recording goes there while the chosen folder can't take it.
        return ([recordingsFolder(defaults)] + earlier + [defaultRecordingsFolder]).filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Application Support/Greenroom (or Greenroom Rooms). Not created here.
    static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(supportFolderName, isDirectory: true)
    }

    /// Where this app's logs live. The path only; `logURL` creates it.
    static var logFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
            .appendingPathComponent(logFolderName, isDirectory: true)
    }

    /// A log file in `logFolder`, which this creates.
    static func logURL(_ name: String) -> URL {
        try? FileManager.default.createDirectory(at: logFolder, withIntermediateDirectories: true)
        return logFolder.appendingPathComponent(name)
    }

    /// A folder under this app's one temporary folder. Not created here.
    static func temporaryFolder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(temporaryFolderName, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }
}
