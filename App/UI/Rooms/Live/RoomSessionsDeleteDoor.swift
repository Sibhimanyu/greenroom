//
//  RoomSessionsDeleteDoor.swift
//  Greenroom Rooms
//
//  The app's side of Delete (`RoomDeleteDoor`).
//

import Foundation

/// The app's side of Delete.
@MainActor final class RoomDeleteAppDoor: RoomDeleteDoor {
    private let coordinator: CoordinatorController
    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    func use(of folder: URL) -> RoomFolderUse {
        let path = folder.path
        let held = coordinator.sessionFolder?.path == path
        // A copy waiting its turn counts: run against a folder that is gone, it would empty the cloud copy.
        let copying = ShareController.loaded?.uploadFraction(for: path) != nil
            || JobCenter.shared.isActive(ShareController.jobID(path)) || (held && coordinator.isUploadingToYouTube)
            || Self.goingToYouTube(path)
        return RoomFolderUse(held: held, roomIsOpen: coordinator.roomIsOpen, busy: coordinator.roomSessionIsBusy,
                             copying: copying)
    }

    static func goingToYouTube(_ folder: String) -> Bool {
        JobCenter.shared.items.contains { $0.kind == .youtube && $0.isActive && $0.sessionPath == folder }
    }

    let clipFiles: @Sendable (URL) -> [URL] = { take in
        SessionClipStore.load(for: take).map { SessionClipExporter.exportURL(for: $0, from: take) }
    }

    func hasCloudCopy(_ folder: String) -> Bool { ShareController.loaded?.record(for: folder)?.lastUpdated != nil }

    func isSavingCopy(of file: URL) -> Bool { RoomSaveCopy.app.words(file) != nil }
    func stopSavingCopy(of file: URL) { RoomSaveCopy.app.stop(file) }

    func trash(folder: URL) {
        coordinator.letGoOfRoomSession(folder)
        // The app's own "to the Trash" for a session folder; nothing is unlinked.
        ShareController.shared.removeFromThisMac(folder: folder, deleting: true)
        if !FileManager.default.fileExists(atPath: folder.path) { coordinator.log("Moved to Trash: \(folder.lastPathComponent)") }
    }

    func trash(files: [URL]) {
        do {
            try RoomSessions.trash(files)
            if let take = files.first { coordinator.log("Moved to Trash: \(take.lastPathComponent)") }
        } catch { coordinator.log("Could not move to Trash: \(error.localizedDescription)") }
    }
}
