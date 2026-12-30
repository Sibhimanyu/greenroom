//
//  RoomsFolderRules.swift
//  Greenroom Rooms
//
//  Changing where recordings are saved. Nothing is moved: the folders used before are kept and still listed.
//  Foundation only, test-compiled.
//

import Foundation

enum RoomsFolderRules {
    static let busy = "Stop recording first."
    static let cannotWrite = "\(AppIdentity.appName) can\u{2019}t save into that folder. Choose another."

    /// Why this folder is not taken; nil when it can be.
    static func refusal(_ folder: URL, isRecording: Bool, fileManager fm: FileManager = .default) -> String? {
        if isRecording { return busy }
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return cannotWrite }
        // Only writing says for sure: a read-only disk or a locked folder can look fine.
        let probe = folder.appendingPathComponent(".greenroom-\(UUID().uuidString)")
        do {
            try Data("ok".utf8).write(to: probe)
            try? fm.removeItem(at: probe)
            return nil
        } catch {
            return cannotWrite
        }
    }

    /// New recordings go to `folder`; the one in use until now is remembered.
    static func use(_ folder: URL, defaults: UserDefaults) {
        let before = AppIdentity.allRecordingsFolders(defaults) + [AppIdentity.defaultRecordingsFolder]
        let path = folder.standardizedFileURL.path
        if path == AppIdentity.defaultRecordingsFolder.standardizedFileURL.path {
            defaults.removeObject(forKey: AppIdentity.recordingsFolderKey)
        } else {
            defaults.set(path, forKey: AppIdentity.recordingsFolderKey)
        }
        var seen: Set<String> = [path]
        defaults.set(before.map(\.standardizedFileURL.path).filter { seen.insert($0).inserted },
                     forKey: AppIdentity.earlierRecordingsKey)
    }

    // MARK: A chosen folder that can't be used

    enum Trouble: Equatable { case missing, readOnly, full }

    /// What is asked of a folder; tests put made-up answers here.
    struct Probe {
        var exists: (URL) -> Bool
        var canWrite: (URL) -> Bool
        var freeBytes: (URL) -> Int64?

        static let real = Probe(
            exists: { folder in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue
            },
            canWrite: { refusal($0, isRecording: false) == nil },
            freeBytes: { folder in
                let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
                let values = try? folder.resourceValues(forKeys: keys)
                return freeAnswer(important: values?.volumeAvailableCapacityForImportantUsage,
                                  plain: values?.volumeAvailableCapacity.map(Int64.init))
            })
    }

    /// Some drives and servers answer only the plain question, with 0 for the other. Nil: neither is known, which
    /// is never "full". The recorder asks through `Probe.real` too.
    static func freeAnswer(important: Int64?, plain: Int64?) -> Int64? {
        if let important, important > 0 { return important }
        return plain
    }

    // MARK: "Later" on the low space line

    static let lastSpaceWarningMinutes = 3

    /// Whether the line shows. "Later" is kept until about 3 minutes are left; then it is said once more.
    static func spaceShows(minutes: Int, dismissed: inout Bool, saidNearEnd: inout Bool) -> Bool {
        if minutes <= lastSpaceWarningMinutes && !saidNearEnd {
            saidNearEnd = true
            dismissed = false
        }
        return !dismissed
    }

    // MARK: Room on the disk, at Record

    /// Under this nothing is recorded: what a chosen folder is refused at (`CoordinatorController.roomPlace`).
    static let fullBelow: Int64 = 600_000_000
    /// Under this the room says from the start how long the disk will last.
    static let lowBelow = SessionFolders.SpaceLevel.criticalBytes
    static let fullAtRecord = "This Mac is full. Free up space to record."

    /// Free bytes on the disk a recording in `folder` goes to. The folder may not be made yet, so the nearest one
    /// that is there answers. Nil: it could not be read.
    static func freeBytes(for folder: URL, probe: Probe = .real) -> Int64? {
        var at = folder.standardizedFileURL
        while !probe.exists(at) && at.path != "/" { at.deleteLastPathComponent() }
        return probe.freeBytes(at)
    }

    /// The minutes the low space line says as a take starts, before there is a rate to measure: from what the
    /// recorder is set to write, up to where it stops itself. Nil with room enough.
    static func lowAtStart(freeBytes: Int64, stopsAt: Int64, bytesPerSecond: Double) -> Int? {
        guard freeBytes < lowBelow, bytesPerSecond > 0 else { return nil }
        return max(1, Int(Double(max(0, freeBytes - stopsAt)) / bytesPerSecond / 60))
    }

    static func isDefault(_ folder: URL) -> Bool {
        folder.standardizedFileURL.path == AppIdentity.defaultRecordingsFolder.standardizedFileURL.path
    }

    /// What stops a chosen folder from taking a recording; nil when nothing does.
    static func trouble(_ folder: URL, needs: Int64, probe: Probe = .real) -> Trouble? {
        if !probe.exists(folder) { return .missing }
        // A full drive can't be written to either, so space is asked first.
        if let free = probe.freeBytes(folder), free < needs { return .full }
        return probe.canWrite(folder) ? nil : .readOnly
    }

    /// The drive's name for a folder on one, else the folder's own.
    static func name(_ folder: URL) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? parts[2] : folder.lastPathComponent
    }

    private static func why(_ trouble: Trouble, _ folder: URL, probe: Probe) -> String {
        let name = name(folder)
        switch trouble {
        case .readOnly: return "\(name) can\u{2019}t be written to."
        case .full: return "\(name) is full."
        case .missing:
            let parts = folder.standardizedFileURL.pathComponents
            let unplugged = parts.count > 2 && parts[1] == "Volumes"
                && !probe.exists(URL(fileURLWithPath: "/Volumes/\(parts[2])", isDirectory: true))
            return unplugged ? "\(name) isn\u{2019}t connected." : "\(folder.lastPathComponent) can\u{2019}t be found."
        }
    }

    /// Where the next recording goes, and what the room says when it is not the chosen folder. The choice stays.
    static func place(chosen: URL, needs: Int64, probe: Probe = .real) -> (folder: URL, words: String?) {
        // The one in Documents is made as it is needed, and has nowhere to fall back to.
        guard !isDefault(chosen), let trouble = trouble(chosen, needs: needs, probe: probe) else { return (chosen, nil) }
        return (AppIdentity.defaultRecordingsFolder,
                "\(why(trouble, chosen, probe: probe)) This recording is saved in Documents.")
    }

    /// What the Settings page says about the chosen folder as it is now.
    static func troubleWords(chosen: URL, needs: Int64, probe: Probe = .real) -> String? {
        guard !isDefault(chosen), let trouble = trouble(chosen, needs: needs, probe: probe) else { return nil }
        return "\(why(trouble, chosen, probe: probe)) New recordings are saved in Documents."
    }

    static let recordInDocuments = "Record to Documents"

    /// A recording that stopped by itself in a chosen folder. Nil: nothing is wrong with the folder.
    static func stoppedWords(folder: URL, needs: Int64, saved: Bool, probe: Probe = .real) -> String? {
        guard !isDefault(folder), let trouble = trouble(folder, needs: needs, probe: probe) else { return nil }
        let why = why(trouble, folder, probe: probe)
        // Out of reach: the file can't be looked at, and it is written in pieces, so what got there plays.
        if trouble == .missing { return "Recording stopped: \(why) What was recorded until then is on it." }
        return "Recording stopped: \(why) \(saved ? "What you recorded is saved." : "Nothing usable was saved.")"
    }

    /// A folder that may be slow to write: on a server, or one a service keeps in step with the cloud.
    static func slowWords(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                          isLocal: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal ?? true },
                          isCloud: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem ?? false })
        -> String? {
        guard !isDefault(folder) else { return nil }
        let path = folder.standardizedFileURL.path
        let kept = ["Library/CloudStorage", "Library/Mobile Documents", "Dropbox", "OneDrive", "Google Drive"]
            .map { home.appendingPathComponent($0).standardizedFileURL.path }
        let tail = "Saving may be slow. A folder on this Mac is safer."
        if kept.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) || isCloud(folder) {
            return "This folder syncs to the cloud. \(tail)"
        }
        return isLocal(folder) ? nil : "This folder is on a network drive. \(tail)"
    }

    /// False when the drive or server a folder is on has gone: nothing is concluded from what can't be seen.
    static func canLookAt(_ folder: URL, fileManager fm: FileManager = .default) -> Bool {
        fm.fileExists(atPath: folder.deletingLastPathComponent().path)
    }

    // MARK: Recordings on a drive that is not there

    /// Only whether the drive is there is asked: nothing on one that is away is looked for.
    static func awayDrives(_ folders: [URL], probe: Probe = .real) -> [String] {
        var seen: Set<String> = []
        return folders.compactMap { folder in
            let parts = folder.standardizedFileURL.pathComponents
            guard parts.count > 2, parts[1] == "Volumes",
                  !probe.exists(URL(fileURLWithPath: "/Volumes/\(parts[2])", isDirectory: true)),
                  seen.insert(parts[2]).inserted else { return nil }
            return parts[2]
        }
    }

    /// The drives that are away, when one of these session folders is on none of the others.
    static func awayDrives(holding names: [String], in folders: [URL], probe: Probe = .real) -> [String] {
        let away = awayDrives(folders, probe: probe)
        guard !away.isEmpty, names.contains(where: { name in
            !folders.contains { probe.exists($0.appendingPathComponent(name, isDirectory: true)) }
        }) else { return [] }
        return away
    }

    /// What the Settings page calls the folder.
    static func title(_ folder: URL) -> String {
        folder.standardizedFileURL.path == AppIdentity.defaultRecordingsFolder.standardizedFileURL.path
            ? "Saved in Documents" : "Saved in \(folder.lastPathComponent)"
    }
}
