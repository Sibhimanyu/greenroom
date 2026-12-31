//
//  RoomSessionsPlaces.swift
//  Greenroom Rooms
//
//  Where a recording is, decided from what the app already holds. Test-compiled.
//

import Foundation

enum RoomRecordingPlaces {
    /// The sharing records by folder, as `ShareController.record(for:)` gives them, without reading a file for each.
    static func records(_ all: [ShareRecord], owner: String?, deletedLinks: [String: String]) -> [String: ShareRecord] {
        var found: [String: ShareRecord] = [:]
        for record in all where found[record.folderPath] == nil
            && AccountRules.visible(owner: record.ownerID, current: owner)
            && !LibrarySyncRules.ignoresDeletedShare(deletedLinkID: deletedLinks[record.folderPath],
                                                     recordID: record.sessionID) {
            found[record.folderPath] = record
        }
        return found
    }

    /// The person's own rows that say something was deleted, by their id and by the folder's key. Almost always none.
    struct GoneRows {
        private var byID: [String: RoomGone] = [:]
        private var byKey: [String: RoomGone] = [:]
        var isEmpty: Bool { byID.isEmpty }

        init(_ rows: [AccountRules.Row] = []) {
            for row in rows where row.mine && (row.cloud?.gone == true || row.youtubeGone) {
                let gone = RoomGone(video: row.cloud?.gone == true, youtube: row.youtubeGone)
                byID[row.id] = gone
                if let key = row.cloud?.key, !key.isEmpty { byKey[key] = gone }
            }
        }

        func of(folder: URL, libraryID: String?, recordID: String?) -> RoomGone {
            guard !isEmpty else { return .init() }
            return libraryID.flatMap { byID[$0] } ?? recordID.flatMap { byID[$0] }
                ?? byKey[CarrierRules.packageKey(folderName: folder.lastPathComponent)] ?? .init()
        }
    }

    /// Why this file can't be used.
    static func problem(of file: URL, saving: Bool, bytes: Int64, seconds: Double?) -> RoomWatchProblem? {
        // On a drive that is not there, nothing is looked for.
        if !RoomsFolderRules.awayDrives([file.deletingLastPathComponent()]).isEmpty { return .away }
        let there = FileManager.default.fileExists(atPath: file.path)
        // Whole or not, the player does not open it.
        if there && !saving && bytes > 0 && !RoomHeld.opens(file) { return .otherPlayer }
        return RoomShownRules.recordingProblem(there: there, saving: saving, bytes: bytes, seconds: seconds)
    }

    /// `marker`: the folder's take marker. `recording`: the app is recording. `received`: a download here.
    static func place(_ file: RoomRecordingFile, marker: TakeMarker?, recording: Bool, received: Bool,
                      copying: Double?, record: ShareRecord?, gone: RoomGone = .init()) -> RoomRecordingPlace {
        // This run's own marker: the file is still being written.
        if let marker, marker.pid == ProcessInfo.processInfo.processIdentifier, marker.file == file.file.lastPathComponent {
            return recording ? .recordingNow : .saving
        }
        if received || file.folder.deletingLastPathComponent().lastPathComponent == "Shared" { return .sharedWithYou }
        if let copying { return .copying(percent: Int(copying * 100)) }
        let again = record.map {
            RoomGoneRules.newCopyUnderWay(newCopy: $0.newCopy, stopped: $0.stopped, jobOpen: $0.jobOpen, failed: $0.lastProblem != nil)
        } ?? false
        if !again {
            if gone.video { return .deletedFromCloud }
            if gone.youtube { return .deletedFromYouTube }
        }
        guard let record else { return .thisMac }
        if record.jobOpen && !record.stopped { return .waitingToCopy }
        if record.lastProblem != nil { return .copyStopped }
        if !record.sharedWith.isEmpty { return .shared(people: record.sharedWith.count) }
        return record.sessionID != nil && record.lastUpdated != nil ? .cloud : .thisMac
    }
}
