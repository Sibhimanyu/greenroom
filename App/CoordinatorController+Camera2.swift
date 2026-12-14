//
//  CoordinatorController+Camera2.swift
//  Greenroom
//
//  Camera 2 (docs/specs/studio-recording.md, R34): a second local Mac camera that shows in the recording's
//  program only. It is never a Stage slot, never in the camera-switch list, never seen by `CameraDirector`, and
//  never in what Zoom gets (`ChannelCompositor.cameraOnly`). R66: `SecondCamera` owns it (App/Stage/SecondCamera.swift); this
//  file is the coordinator's glue: the slot rules, `cameraSetupChanged` and the preview's want/let go.
//  R49.1: it is the second camera of the one camera picture (two cameras). It is open only while the picture is Two and
//  Zoom's picture, the program or Home's preview draws it, and it closes when none does or when Camera 2 becomes None.
//  The rules are pure (`Camera2Rules`, `SecondCameraRules`).
//

import AVFoundation
import Foundation

extension CoordinatorController {

    /// The camera the Stage films as the main one: the first connected camera of the camera list, else the Mac's own.
    func mainCameraUID(available: [String]) -> String? {
        cameraDirectorSettings.cameraUIDs.first { available.contains($0) } ?? LocalDeviceResolver.physicalCameraUID()
    }

    /// R34.1: the cameras Settings > Studio lists for Camera 2. R42: a connected phone is among `availableCameras()`.
    var camera2Choices: [LocalDeviceResolver.Camera] {
        let cameras = LocalDeviceResolver.availableCameras()
        let ids = Camera2Rules.choiceIDs(available: cameras.map(\.id), main: mainCameraUID(available: cameras.map(\.id)),
                                         switchList: cameraDirectorSettings.cameraUIDs, switchEnabled: cameraDirectorSettings.enabled)
        return cameras.filter { ids.contains($0.id) }
    }

    /// R39.1: the Mac user's first name, for "Sibhi's iPhone (Wi-Fi)"; empty when unknown.
    static var ownerFirstName: String { NSFullUserName().split(separator: " ").first.map(String.init) ?? "" }

    /// R36.1, R47.1: the providers of camera sources beyond the Mac's own devices: every paired phone or browser, connected or not.
    var cameraSourceProviders: [CameraSourceProvider] {
        wifiCamera.pairedCount == 0 ? [] : [wifiCamera.provider()]
    }

    /// R34.1: the saved Camera 2 as it counts now; nil (None) when it is unset, unplugged, or has become the main
    /// camera or a switch camera.
    var effectiveCamera2UID: String? {
        guard !camera2UID.isEmpty else { return nil }
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        return Camera2Rules.effectiveUID(saved: camera2UID, available: ids, main: mainCameraUID(available: ids),
                                         switchList: cameraDirectorSettings.cameraUIDs, switchEnabled: cameraDirectorSettings.enabled,
                                         wifiConnected: wifiCamera.isLive(uid: camera2UID))
    }

    /// R36.1: the slot rules for picking Camera 2 ("" is None): the same device never fills both slots.
    func pickCamera2(_ uid: String) {
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        let pick = CameraSourceRules.pick(uid, for: .camera2, camera1: mainCameraUID(available: ids) ?? "", camera2: camera2UID,
                                          nameOf: { LocalDeviceResolver.cameraName(uid: $0) })
        cameraSlotNotice = pick.notice
        camera2UID = pick.camera2
    }

    /// R36.1: Home's Camera 1 picks go through here after the choice is saved: if the camera just chosen is Camera 2, Camera 2
    /// becomes None and one line says so.
    func camera1Picked(_ uid: String) {
        let phoneWasMain = PhoneCameraFeed.shared.route == .stage
        defer {
            // R42.2: choosing the phone as the main camera, or leaving it, takes effect at once (the Stage opens or lets go
            // of its input), even mid-meeting. Other cameras keep their own rule (a change waits for the next Start).
            if Camera2Rules.isWifiPhone(uid) || phoneWasMain {
                if stage != nil, sceneInUse || isRunning { applyCameraStateLive() }
                cameraSetupChanged()
            }
        }
        let pick = CameraSourceRules.pick(uid, for: .camera1, camera1: uid, camera2: camera2UID,
                                          nameOf: { LocalDeviceResolver.cameraName(uid: $0) })
        cameraSlotNotice = pick.notice
        if pick.camera2 != camera2UID { camera2UID = pick.camera2 }
    }

    /// R36: keeps the camera slots in step with what is plugged in: a camera that goes (Camera 2 mid-meeting, a
    /// Continuity iPhone that drops) is seen at once, and one that comes back opens again. Called once at start-up.
    func observeCameraDevices() {
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cameraSetupChanged() }
            }
        }
    }

    /// R49.1: what the camera picture counts as right now. Sets the arrangement on what Zoom gets and on the program
    /// (the "My camera" box), says once (log and toast in a meeting) when Two falls back to One, and returns the answer.
    @discardableResult
    func updateCameraPicture(secondAvailable: Bool) -> CameraPictureRules.Resolved {
        let mode = CameraModeRules.mode(autoSwitchOn: cameraDirectorSettings.enabled, arrangement: cameraArrangement)
        let resolved = CameraPictureRules.resolve(mode: mode, arrangement: cameraArrangement, secondAvailable: secondAvailable)
        if let note = CameraPictureRules.notice(old: cameraPicture.fallback, new: resolved.fallback) {
            log(note)
            if phase.isInMeeting { ToastController.show(note, kind: .info, dismissAfter: 8) }
        }
        if resolved != cameraPicture { cameraPicture = resolved }
        cameraOnlyCompositor?.setArrangement(resolved.plan.arrangement)
        applyProgramConfiguration()   // R62.3: the program reads the arrangement from `cameraPicture`
        previewCameraCompositor?.setArrangement(resolved.plan.arrangement)
        return resolved
    }

    /// R66.3: a fact about the cameras changed (a setting, a camera plugged or unplugged, a phone coming or going): resolves
    /// the camera picture and hands the plan and the source to `secondCamera`, which opens or closes itself. The wifi
    /// server, Follow me and the picture are their own calls, not part of opening the camera. Main thread; cheap to call again.
    func cameraSetupChanged() {
        syncWifiCamera()
        let uid = camera2UID.isEmpty ? nil : effectiveCamera2UID
        let resolved = updateCameraPicture(secondAvailable: uid != nil)
        syncFollowMe()
        // R42.2: where the phone's pictures go: the Stage while it is the main camera, else the second camera.
        PhoneCameraFeed.shared.setRoute(PhoneCameraRules.route(mainIsPhone: phoneIsMainCamera, secondIsPhone: Camera2Rules.isWifiPhone(uid)))
        secondCamera.update(plan: resolved.plan, source: SecondCameraRules.source(uid: uid))
        reportWifiCameraInUse(secondCamera.isOpen)
    }

    /// R66.3: the second camera told us it opened or closed: the phone learns whether it is on air.
    func secondCameraOpenChanged() { reportWifiCameraInUse(secondCamera.isOpen) }

    /// R57.3, R66.3: Home's live preview shows its camera picture (`target`) and draws two cameras like Zoom's picture does.
    func previewWantsSecondCamera(target: ChannelCompositor) {
        previewCameraCompositor = target
        target.setArrangement(cameraPicture.plan.arrangement)
        secondCamera.want(.preview, target: target)
    }

    /// R66.3: the preview's camera picture is gone (hidden, or the stage went).
    func previewReleasedSecondCamera() {
        previewCameraCompositor = nil
        secondCamera.letGo(.preview)
    }

    /// R60: the camera shape changed (or was loaded): the program draws with it, the Stage and the second camera find the
    /// person only while it is a Cutout.
    func applyRecordingCameraShape() {
        applyProgramConfiguration()   // R62.3
        secondCamera.setWantsPersonMask(CameraShapeRules.wantsPersonMask(recordingCameraShape))
        requestShapeApply()
    }

    /// Temporary: `setShot` in +Director still calls this (another change is rewriting it). The shot never decided whether the
    /// second camera is open (R66.4); delete this and that call together.
    @available(*, deprecated, message: "R66.4: the shot does not decide the second camera; delete the call in setShot")
    func syncCamera2() {}
}

// MARK: Settings > Studio's camera cards (R38.2)

extension CoordinatorController {

    /// R38.2: the two cameras in use: the main camera (slot 1) and the second camera (slot 2, as it counts now).
    var studioCameraSlots: CameraSlots {
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        return CameraSlots(main: mainCameraUID(available: ids), second: effectiveCamera2UID)
    }

    /// R38.2: makes `next` the cameras in use. The main camera goes through the same pick as Home's list (the same device
    /// never fills both slots); the second camera through `pickCamera2` ("" is none).
    func applyStudioCameraSlots(_ next: CameraSlots) {
        let now = studioCameraSlots
        if let main = next.main, main != now.main {
            var settings = cameraDirectorSettings
            settings.cameraUIDs = settings.enabled ? [main] + settings.cameraUIDs.filter { $0 != main } : [main]
            cameraDirectorSettings = settings
            camera1Picked(main)
            previewCamerasChanged()
        }
        let second = next.second ?? ""
        if second != (now.second ?? "") || (second.isEmpty && !camera2UID.isEmpty) { pickCamera2(second) }
    }
}

// MARK: The camera picture's mode, shared by Home's pop-out and Settings > Devices (R49.3)

extension CoordinatorController {
    /// The saved settings as the mode rules read them.
    var cameraModeState: CameraModeRules.State {
        CameraModeRules.State(main: sceneCameraUIDs(limit: 1).first, second: camera2UID, switchList: cameraDirectorSettings.cameraUIDs,
                              arrangement: cameraArrangement)
    }

    /// R45.5, R49.1: the mode as saved.
    var cameraMode: CameraMode { CameraModeRules.mode(autoSwitchOn: cameraDirectorSettings.enabled, arrangement: cameraArrangement) }

    /// R45.5: writes what a mode or a pick says, in one go: the switch list and auto-switch, the slots (R36.1: never the
    /// same camera in both) and the arrangement (R49.1); changes apply live.
    func applyCameraChange(_ change: CameraModeRules.Change) {
        var next = cameraDirectorSettings
        next.enabled = change.autoSwitchOn
        next.cameraUIDs = change.cameraUIDs
        cameraDirectorSettings = next
        if let first = change.cameraUIDs.first { camera1Picked(first) }
        if let second = change.camera2UID { pickCamera2(second) }
        if cameraArrangement != change.arrangement { cameraArrangement = change.arrangement }
        // Choosing a camera is asking for it: if this meeting has the camera off, that goes back to what everyone sees.
        turnCameraOnFromHome()
        previewCamerasChanged()
    }
}

