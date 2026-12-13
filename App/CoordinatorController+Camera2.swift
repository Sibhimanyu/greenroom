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

    /// R36.1: the providers of camera sources beyond the Mac's own devices: the phone over Wi-Fi, only while connected.
    var cameraSourceProviders: [CameraSourceProvider] {
        wifiCamera.sourceForList(owner: Self.ownerFirstName) == nil ? [] : [wifiCamera.provider(owner: Self.ownerFirstName)]
    }

    /// R34.1: the saved Camera 2 as it counts now; nil (None) when it is unset, unplugged, or has become the main
    /// camera or a switch camera.
    var effectiveCamera2UID: String? {
        guard !camera2UID.isEmpty else { return nil }
        let ids = LocalDeviceResolver.availableCameras().map(\.id)
        return Camera2Rules.effectiveUID(saved: camera2UID, available: ids, main: mainCameraUID(available: ids),
                                         switchList: cameraDirectorSettings.cameraUIDs, switchEnabled: cameraDirectorSettings.enabled,
                                         wifiConnected: wifiCamera.isPhoneConnected)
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
            if uid == Camera2Rules.wifiPhoneUID || phoneWasMain {
                if stage != nil, sceneInUse || isRunning { applyCameraStateLive() }
                syncCamera2()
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
                MainActor.assumeIsolated { self?.syncCamera2() }
            }
        }
    }

    /// R36.2: what the meeting camera counts as right now. Sets the arrangement on the camera-only picture, says once
    /// (log and toast in a meeting) when it falls back to Camera 1 alone, and returns the answer.
    @discardableResult
    func updateMeetingCamera(camera2Available: Bool) -> MeetingCameraRules.Resolved {
        let resolved = MeetingCameraRules.resolve(saved: meetingCameraID, library: shotLibrary, camera2Available: camera2Available)
        if let note = MeetingCameraRules.notice(old: meetingCamera.fallback, new: resolved.fallback) {
            log(note)
            if phase.isInMeeting { ToastController.show(note, kind: .info, dismissAfter: 8) }
        }
        if resolved != meetingCamera { meetingCamera = resolved }
        cameraOnlyCompositor?.setArrangement(resolved.plan.design)
        return resolved
    }

    /// R34.6, R36: opens or closes Camera 2 to match what needs it: the live shot or a shown shot preview (the open
    /// Studio panel) that draws the camera2 role, or the meeting camera while it is an arrangement with Camera 2.
    /// Main thread; cheap to call again.
    func syncCamera2() {
        syncWifiCamera()
        let uid = camera2UID.isEmpty ? nil : effectiveCamera2UID
        let resolved = updateMeetingCamera(camera2Available: uid != nil)
        camera2Relay.set(program: program, meeting: cameraOnlyCompositor)
        // R40.1: the follower runs only while a look with a following second-camera box can be drawn.
        program?.setFollowSpeaker(uid != nil && shotLibrary.hasFollowingSecondCamera)
        // R42.2: where the phone's pictures go: the Stage while it is the main camera, else the second-camera relay.
        PhoneCameraFeed.shared.setRoute(PhoneCameraRules.route(mainIsPhone: phoneIsMainCamera, secondIsPhone: Camera2Rules.isWifiPhone(uid)))
        guard let uid else { reportWifiCameraInUse(false); stopCamera2(); return }
        var previewed: [Shot] = []
        if program != nil, directorPanelOpen {
            previewed = (Camera2Rules.offeredBuiltIns(library: shotLibrary, chosen: true) + shotLibrary.panelDesigns).map { .design($0) }
        }
        let meetingNeeds = phase.isInMeeting && cameraOnlyCompositor != nil && MeetingCameraRules.needsCamera2(resolved.plan)
        let programNeeds = program != nil && Camera2Rules.needsCamera2(chosen: true, live: shot, previewed: previewed)
        if Camera2Rules.isWifiPhone(uid) {
            // R39: no capture device to open; the phone's pictures arrive through `camera2Relay`.
            if camera2Capture != nil { stopCamera2() }
            reportWifiCameraInUse(meetingNeeds || programNeeds)
            return
        }
        guard meetingNeeds || programNeeds else { stopCamera2(); return }
        if camera2Capture?.uid == uid { return }
        stopCamera2()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            log("Camera access is off for Greenroom, so the second camera can\u{2019}t open. System Settings \u{2192} Privacy & Security \u{2192} Camera.")
            return
        default: break
        }
        guard let capture = CutoutPublisher(uid: uid, slot: 0, removesBackground: false) else {
            let name = LocalDeviceResolver.cameraName(uid: uid) ?? "The second camera"
            log("Couldn\u{2019}t open \u{201C}\(name)\u{201D} as the second camera. It may be unplugged or in use by another app.")
            return
        }
        let relay = camera2Relay
        capture.onFrame = { frame in relay.send(frame.raw) }
        camera2Capture = capture
        capture.start()
    }

    /// Closes Camera 2 and lets its last picture go. The stop blocks on the capture session, so it runs off the main thread.
    func stopCamera2() {
        guard let capture = camera2Capture else { camera2Relay.clear(); return }
        camera2Capture = nil
        capture.onFrame = nil
        camera2Relay.clear()
        DispatchQueue.global(qos: .userInitiated).async { capture.stop() }
    }
}

/// R36.2: hands each Camera 2 frame to everything that draws it (the program, the meeting camera). The capture queue
/// calls `send`; the coordinator sets the targets on the main thread. Targets are held weakly.
final class Camera2Relay {
    private let lock = NSLock()
    private weak var program: ProgramCompositor?
    private weak var meeting: ChannelCompositor?

    func set(program: ProgramCompositor?, meeting: ChannelCompositor?) {
        lock.lock(); self.program = program; self.meeting = meeting; lock.unlock()
    }

    func send(_ buffer: CVPixelBuffer) {
        lock.lock(); let p = program, m = meeting; lock.unlock()
        p?.offerCamera2(buffer)
        m?.offerCamera2(buffer)
    }

    func clear() {
        lock.lock(); let p = program, m = meeting; lock.unlock()
        p?.clearCamera2()
        m?.clearCamera2()
    }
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
