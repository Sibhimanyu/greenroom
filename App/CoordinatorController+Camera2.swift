//
//  CoordinatorController+Camera2.swift
//  Greenroom
//
//  Camera 2 (docs/specs/studio-recording.md, R34): a second local Mac camera that shows in the recording's
//  program only. It is never a Stage slot, never in the camera-switch list, never seen by `CameraDirector`, and
//  never in what Zoom gets (`ChannelCompositor.cameraOnly`): the coordinator owns its own `CutoutPublisher`
//  (background removal off, so no Vision runs) and hands each frame to `ProgramCompositor.offerCamera2`.
//  It is open only while the live shot, or a shot preview in the open Studio panel, draws the camera2 role
//  (`Camera2Rules.needsCamera2`), and it closes with the program (the meeting or the Record take ending) or when
//  Camera 2 becomes None. The rules are pure (`Camera2Rules`); this file only does the opening and closing.
//

import AVFoundation
import Foundation

extension CoordinatorController {

    /// The camera the Stage films as the main one: the first connected camera of the camera list, else the Mac's own.
    private func mainCameraUID(available: [String]) -> String? {
        cameraDirectorSettings.cameraUIDs.first { available.contains($0) } ?? LocalDeviceResolver.physicalCameraUID()
    }

    /// R34.1: the cameras Settings > Studio lists for Camera 2.
    var camera2Choices: [LocalDeviceResolver.Camera] {
        let cameras = LocalDeviceResolver.availableCameras()
        let ids = Camera2Rules.choiceIDs(available: cameras.map(\.id), main: mainCameraUID(available: cameras.map(\.id)),
                                         switchList: cameraDirectorSettings.cameraUIDs, switchEnabled: cameraDirectorSettings.enabled)
        return cameras.filter { ids.contains($0.id) }
    }

    /// R34.1: the saved Camera 2 as it counts now; nil (None) when it is unset, unplugged, or has become the main
    /// camera or a switch camera.
    var effectiveCamera2UID: String? {
        guard !camera2UID.isEmpty else { return nil }
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        return Camera2Rules.effectiveUID(saved: camera2UID, available: ids, main: mainCameraUID(available: ids),
                                         switchList: cameraDirectorSettings.cameraUIDs, switchEnabled: cameraDirectorSettings.enabled)
    }

    /// R34.6: opens or closes Camera 2 to match what the program and the open panel draw. Main thread; cheap to
    /// call again.
    func syncCamera2() {
        syncWifiCamera()
        program?.setFollowSpeaker(followSpeaker && effectiveCamera2UID != nil)   // R36.1
        let wifi = Camera2Rules.isWifiPhone(camera2UID)
        guard let program, !camera2UID.isEmpty else {
            if wifi { reportWifiCameraInUse(live: shot, previewed: []) }
            stopCamera2(); return
        }
        let uid = effectiveCamera2UID
        var previewed: [Shot] = []
        if directorPanelOpen {
            previewed = (Camera2Rules.offeredBuiltIns(library: shotLibrary, chosen: uid != nil) + shotLibrary.panelDesigns).map { .design($0) }
        }
        if wifi {
            // R35: no capture device to open; the phone's pictures arrive by `wifiCamera`.
            if camera2Capture != nil { stopCamera2() }
            reportWifiCameraInUse(live: shot, previewed: previewed)
            return
        }
        guard let uid, Camera2Rules.needsCamera2(chosen: true, live: shot, previewed: previewed) else { stopCamera2(); return }
        if camera2Capture?.uid == uid { return }
        stopCamera2()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            log("Camera access is off for Greenroom, so Camera 2 can\u{2019}t open. System Settings \u{2192} Privacy & Security \u{2192} Camera.")
            return
        default: break
        }
        guard let capture = CutoutPublisher(uid: uid, slot: 0, removesBackground: false) else {
            let name = LocalDeviceResolver.cameraName(uid: uid) ?? "Camera 2"
            log("Couldn\u{2019}t open \u{201C}\(name)\u{201D} as Camera 2. It may be unplugged or in use by another app.")
            return
        }
        capture.onFrame = { [weak program] frame in program?.offerCamera2(frame.raw) }
        camera2Capture = capture
        capture.start()
    }

    /// Closes Camera 2 and lets its last picture go. The stop blocks on the capture session, so it runs off the main thread.
    func stopCamera2() {
        guard let capture = camera2Capture else { program?.clearCamera2(); return }
        camera2Capture = nil
        capture.onFrame = nil
        program?.clearCamera2()
        DispatchQueue.global(qos: .userInitiated).async { capture.stop() }
    }
}
