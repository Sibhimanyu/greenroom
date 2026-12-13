//
//  CoordinatorController+FollowMe.swift
//  Greenroom
//
//  Follow me on stage (docs/specs/studio-recording.md, R59): the per-camera option, wired. For each followed camera it
//  picks the path (R59.4): Apple's Center Stage when the camera supports it, else our Vision crop (`FollowMeHub`,
//  applied wherever the camera picture is drawn). Pure choices: FollowMeRules. Main thread.
//

import AVFoundation
import Foundation

extension CoordinatorController {

    func isFollowingMe(camera id: String) -> Bool { followMeCameras.contains(id) }

    /// R59.3: the switch under a camera picker.
    func setFollowMe(_ on: Bool, camera id: String) {
        followMeCameras = FollowMeRules.setting(id, on: on, in: followMeCameras)
    }

    /// The cameras behind the picture's two slots now. In Auto-switch the first is the one the director has live.
    private var followSlots: (first: String, second: String) {
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        var first = mainCameraUID(available: ids) ?? ""
        let list = cameraDirectorSettings.cameraUIDs
        if cameraDirectorSettings.enabled, cameraDirector.isRunning, list.indices.contains(cameraDirector.liveSlot) {
            first = list[cameraDirector.liveSlot]
        }
        return (first, camera2UID.isEmpty ? "" : (effectiveCamera2UID ?? ""))
    }

    /// R59.4: does this device have Center Stage? A phone over wifi and most webcams do not.
    private func supportsCenterStage(_ id: String) -> Bool {
        guard !Camera2Rules.isWifiPhone(id), let device = AVCaptureDevice(uniqueID: id) else { return false }
        return device.formats.contains { $0.isCenterStageSupported }
    }

    /// Applies the saved choice: Center Stage for the cameras that have it (the system setting is on while any of them
    /// is followed), the Vision crop for the rest. Cheap; called on every camera change.
    func syncFollowMe() {
        var vision = Set<String>(), centerStage = false
        for id in followMeCameras {
            let path = FollowMeRules.path(centerStageSupported: supportsCenterStage(id))
            if followMePaths[id] != path {
                followMePaths[id] = path
                log(path == .centerStage ? "Follow me: \(LocalDeviceResolver.cameraName(uid: id) ?? "camera") uses Apple\u{2019}s Center Stage."
                                         : "Follow me: \(LocalDeviceResolver.cameraName(uid: id) ?? "camera") has no Center Stage, so Greenroom keeps you in frame itself.")
            }
            if path == .centerStage { centerStage = true } else { vision.insert(id) }
        }
        followMePaths = followMePaths.filter { followMeCameras.contains($0.key) }
        if centerStage {
            if !followMeOwnsCenterStage {
                AVCaptureDevice.centerStageControlMode = .app
                AVCaptureDevice.isCenterStageEnabled = true
                followMeOwnsCenterStage = true
            }
        } else if followMeOwnsCenterStage {
            AVCaptureDevice.isCenterStageEnabled = false
            followMeOwnsCenterStage = false
        }
        let slots = followSlots
        FollowMeHub.shared.configure(vision: vision, first: slots.first, second: slots.second)
    }
}
