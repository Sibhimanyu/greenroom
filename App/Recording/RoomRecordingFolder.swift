//
//  RoomRecordingFolder.swift
//  Greenroom Rooms
//
//  Where a room's recordings are kept (plans/rooms/briefs/step14-recordings.md): every Record to Stop has a folder
//  of its own, so it has its own library entry, recovery, cloud copy and sharing. Folders from before, with several
//  takes in one, stay as they are (deleting one of those is `RoomSessions.removal`).
//  Foundation only; compiled by the tests.
//
import Foundation

enum RoomRecordingFolder {

    /// Folders a clip with no recording above it is being written into: not yet listed as a session with no video.
    @MainActor static var beingMade: Set<URL> = []

    /// A recording's picture: not a clip cut from one, and not the clip buffer's save.
    static func isRecording(_ file: URL) -> Bool {
        ["mp4", "mov", "m4v", "mkv"].contains(file.pathExtension.lowercased())
            && !file.lastPathComponent.hasPrefix("Clip ") && !file.lastPathComponent.hasPrefix("Replay ")
    }

    static func recordings(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return files.filter(isRecording)
    }

    static func holdsRecording(_ folder: URL) -> Bool { !recordings(in: folder).isEmpty }

    /// The folder the next recording goes into: the one held while nothing is recorded in it yet, else a new one.
    /// Never a folder that already holds a recording.
    static func next(held: URL?, name: String, now: Date, in root: URL) -> URL {
        if let held, !holdsRecording(held) { return held }
        return SessionFolders.uniqueSessionFolder(
            named: SessionFolders.sessionFolderName(className: name, started: now, fallback: "Recording"), in: root)
    }
}
