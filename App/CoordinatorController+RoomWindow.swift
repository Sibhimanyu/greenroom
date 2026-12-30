//
//  CoordinatorController+RoomWindow.swift
//  Greenroom Rooms
//
//  Share in a room, narrowed to one window. The window is held by its own number (`ShareTarget.onlyWindowID`): nothing else is ever
//  shown in its place.
//

import Foundation

extension Notification.Name {
    /// The window a room was sharing closed, or its app quit. The share is off by now.
    static let roomSharedWindowClosed = Notification.Name("rooms.sharedWindowClosed")
    static let roomShareStoppedBySystem = Notification.Name("rooms.shareStoppedBySystem")
}

extension CoordinatorController {
    /// The room window is on a screen where it can be seen: it says what there is to say itself.
    var roomPictureIsSeen: Bool {
        guard roomIsOpen, let window = MainWindow.current else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    /// "Show it": the slide show's window, and the one to go back to if it is still there. The person's choice only.
    func showRoomSlides(_ window: CGWindowID) -> Bool {
        let all = ShareTarget.windows()
        let first = shareTarget.kind == .window ? all.first { $0.id == roomSharedWindow } : nil
        guard let show = all.first(where: { $0.id == window }),
              startRoomWindowShare(windowID: show.id, appID: show.bundleID, app: show.appName, title: show.title) else { return false }
        roomShowReturn = first
        return true
    }

    /// The show is over: back to the window that was shared before it. False when there is none.
    func returnFromRoomShow() -> Bool {
        guard let back = roomShowReturn else { return false }
        roomShowReturn = nil
        guard roomIsOpen, shareTarget.kind == .window,
              ShareTarget.windows().contains(where: { $0.id == back.id }) else { return false }
        return startRoomWindowShare(windowID: back.id, appID: back.bundleID, app: back.appName, title: back.title)
    }

    /// An extra microphone turned on or off while the room records counts at once.
    /// The open room\u{2019}s own extra microphones, borrowed like its main one: the Mac\u{2019}s list comes back at Close.
    func chooseRoomExtraMics(_ uids: [String]) {
        guard roomIsOpen else { return }
        extraMicUIDs = uids
        RoomSettingsSnapshot.mark(["extraMicUIDs"], in: defaults)
        applyRoomExtraMics()
    }

    var appCountdown: Int { recordingCountdownSeconds }
    var appBackground: RoomBackground { RoomBackground(kind: look.background.rawValue, picture: look.backgroundImage) }
    /// There is one picture of your own on this Mac.
    var ownBackgroundPicture: String? {
        CameraBackgroundLibrary.customFileURL == nil ? nil
            : CameraBackgroundPreset.isCustomPicture(cameraBackgroundImage) ? cameraBackgroundImage : "custom"
    }

    /// The open room\u{2019}s countdown, borrowed: the app\u{2019}s own comes back at Close.
    func chooseRoomCountdown(_ seconds: Int) {
        guard roomIsOpen else { return }
        recordingCountdownSeconds = seconds
        RoomSettingsSnapshot.mark(["recordingCountdownSeconds"], in: defaults)
    }

    /// What is behind you in the open room: the room\u{2019}s own, over the Mac\u{2019}s until it closes.
    func chooseRoomBackground(_ background: RoomBackground) {
        guard roomIsOpen, let kind = CameraBackground(roomKind: background.kind) else { return }
        Self.findRoomPictures()
        // One write, so Image never shows an empty picture.
        roomLook = CameraLook.RoomChoice(background: kind,
                                         picture: background.picture.isEmpty ? cameraBackgroundImage : background.picture)
    }

    func applyRoomExtraMics() {
        guard roomIsOpen, isRecording else { return }
        recorder?.changeExtraMics(extraMicPicks())
    }

    /// The screen a room shared before, for the share about to start; the app\u{2019}s own choice comes back at Close.
    func chooseRoomDisplay(_ uuid: String) {
        // Against the saved choice itself: a screen only stood in for it is still to be made the room\u{2019}s own.
        guard roomIsOpen, !uuid.isEmpty, uuid != screenCaptureDisplayUUID else { return }
        screenCaptureDisplayUUID = uuid
        RoomSettingsSnapshot.mark(["screenCaptureDisplayUUID"], in: defaults)
    }

    /// False, after asking macOS, when Screen Recording is not allowed.
    func startRoomWindowShare(windowID: CGWindowID, appID: String, app: String, title: String) -> Bool {
        guard roomIsLive, !roomIsHushed else { return false }
        guard StageCompositor.screenRecordingGranted else {
            StageCompositor.requestScreenRecordingAccess()
            return false
        }
        if shareTarget.kind != .window || roomSharedWindow != windowID { stopRoomDrawing() }
        roomShowReturn = nil
        roomSharedWindow = windowID   // before the target, so no configuration pairs the new app with the old number
        var target = shareTarget
        target.kind = .window
        target.appBundleID = appID
        target.appName = app
        target.windowTitle = title
        if target != shareTarget { shareTarget = target } else { refreshStagePicture() }
        if !roomIsCall {
            setStageScreenOn(true)
            RoomSettingsSnapshot.mark(["stageLayoutState"], in: defaults)
        }
        return true
    }
}
