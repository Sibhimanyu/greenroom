//
//  CoordinatorController+RoomPictures.swift
//  Greenroom Rooms
//
//  A room's own pictures, on this Mac: where they are, the app's own picture to copy, and the file chooser.
//

import AppKit
import UniformTypeIdentifiers

extension CoordinatorController {
    var ownBackgroundFile: URL? { CameraBackgroundLibrary.customFileURL }
    var roomAppData: URL? { AppIdentity.supportFolder }

    /// The camera and the editor find a room\u{2019}s picture by its key from here on.
    static func findRoomPictures() {
        // Set once: the camera\u{2019}s queue reads it.
        guard CameraBackgroundLibrary.roomPicture == nil else { return }
        let store = RoomPictureStore(appData: AppIdentity.supportFolder)
        CameraBackgroundLibrary.roomPicture = { store.url(forKey: $0) }
    }

    /// A sheet of the room\u{2019}s window. It is this app\u{2019}s own window, which a screen share leaves out.
    func chooseRoomPictureFile(_ done: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .heif, .tiff, .webP]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            MainActor.assumeIsolated {
                if response == .OK, let url = panel.url { done(url) }
            }
        }
        if let window = MainWindow.current, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: answer)
        } else {
            panel.begin(completionHandler: answer)
        }
    }
}
