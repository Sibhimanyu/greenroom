//
//  CoordinatorController+Camera2.swift
//  Greenroom
//
//  Camera 2 (docs/specs/studio-recording.md, R34): a second local Mac camera that shows in the recording's
//  program only. It is never a Stage slot, never in the camera-switch list, never seen by `CameraDirector`, and
//  never in what Zoom gets (`ChannelCompositor.cameraOnly`). R66: `SecondCamera` owns it (App/Stage/SecondCamera.swift); this
//  file is the coordinator's glue: the slot rules (now `CameraSetup`, R74), `cameraSetupChanged` and the preview's want/let go.
//  R49.1: it is the second camera of the one camera picture (two cameras). It is open only while the picture is Two and
//  Zoom's picture, the program or Home's preview draws it, and it closes when none does or when Camera 2 becomes None.
//  The rules are pure (`Camera2Rules`, `SecondCameraRules`).
//

import AVFoundation
import Foundation

extension CoordinatorController {

    /// R74: the cameras that are connected now, as the camera setup reads them. Made once per decision, from one look at the system.
    func cameraDevices() -> CameraSetup.Devices { cameraDevices(from: LocalDeviceResolver.availableCameras()) }

    func cameraDevices(from cameras: [LocalDeviceResolver.Camera]) -> CameraSetup.Devices {
        CameraSetup.Devices(available: cameras.map(\.id), fallback: (cameras.first { $0.isBuiltIn } ?? cameras.first)?.id,
                            liveWifi: wifiCamera.liveUID.map { [$0] } ?? [])
    }

    /// R74.1: the camera the Stage films as the main one (the one answer; see `CameraSetup.main`).
    var mainCameraUID: String? { cameraSetup.main(cameraDevices()) }

    /// R34.1: the cameras Settings > Studio lists for Camera 2. R42: a connected phone is among `availableCameras()`.
    var camera2Choices: [LocalDeviceResolver.Camera] {
        let cameras = LocalDeviceResolver.availableCameras()
        let ids = cameraSetup.secondChoices(cameraDevices(from: cameras))
        return cameras.filter { ids.contains($0.id) }
    }

    /// R36.1, R47.1: the providers of camera sources beyond the Mac's own devices: every paired phone or browser, connected or not.
    var cameraSourceProviders: [CameraSourceProvider] {
        wifiCamera.pairedCount == 0 ? [] : [wifiCamera.provider()]
    }

    /// R34.1: the saved Camera 2 as it counts now; nil (None) when it is unset, unplugged, or has become the main
    /// camera or a switch camera.
    /// R83.2: the second camera's own name (a phone's card name, else the Mac camera's), for its card.
    var secondCameraName: String? {
        guard let uid = effectiveCamera2UID else { return nil }
        return wifiCamera.name(ofUID: uid) ?? LocalDeviceResolver.cameraName(uid: uid)
    }
    var effectiveCamera2UID: String? { countedSecond(cameraDevices()) }
    /// A room of the new interface has its own second camera (`CoordinatorController+RoomSecondCamera.swift`).
    private func countedSecond(_ devices: CameraSetup.Devices) -> String? {
        roomOwnsSecondCamera ? roomSecondUID(devices) : cameraSetup.effectiveSecond(devices)
    }

    /// R74: the ONE way the camera setup changes. Home, Settings > Devices and > Studio, the Wi-Fi cameras and the settings
    /// file all come through here; `CameraSetup.apply` keeps the slot rule (R36.1: one device never fills both slots)
    /// and the setup's `didSet` saves it and tells the Stage. A pick says its line (`cameraSlotNotice`).
    @discardableResult
    func applyCameraSetup(_ change: CameraSetup.Change) -> String? {
        let phoneWasMain = PhoneCameraFeed.shared.route == .stage
        let before = cameraSetup
        var next = before
        let devices = cameraDevices()
        let notice = next.apply(change, devices: devices, nameOf: { LocalDeviceResolver.cameraName(uid: $0) })
        if change.isPick { cameraSlotNotice = notice }
        cameraSetup = next
        rememberCameraBeforePhone(was: before.main(devices), now: next.main(devices))
        // R113: a new main camera is filmed at once, mid-meeting too (the Stage re-reads the setup), whatever camera it is.
        // This used to hold only for a phone ("other cameras wait for the next Start") while the pick was ticked and named
        // everywhere as if it had taken effect.
        if before.main(devices) != next.main(devices) { applyMainCameraLive() }
        // R42.2: the phone's pictures go to the Stage while it is the main camera.
        let newMain = next.director.cameraUIDs.first
        if newMain != before.director.cameraUIDs.first, Camera2Rules.isWifiPhone(newMain) || phoneWasMain {
            cameraSetupChanged()
        }
        return notice
    }

    /// R113: the main camera changed: the Stage films the new one now. A running picture reopens its cameras; Record's settled
    /// session and the idle preview take it the way they always took a camera change (`previewCamerasChanged`).
    func applyMainCameraLive() {
        if phase.isRecordSessionSettled { previewCamerasChanged() } else { applyCameraStateLive() }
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
    func updateCameraPicture(devices: CameraSetup.Devices) -> CameraPictureRules.Resolved {
        var resolved = cameraSetup.picture(devices)
        // In a room "My camera" is the first camera alone: the second has a tile of its own.
        if roomOwnsSecondCamera { resolved = .init(plan: cameraSetup.mode == .auto ? .auto : .one, fallback: nil) }
        if let note = CameraPictureRules.notice(old: cameraPicture.fallback, new: resolved.fallback) {
            log(note)
            if phase.isInMeeting { ToastController.show(note, kind: .info, dismissAfter: 8) }
        }
        if resolved != cameraPicture { cameraPicture = resolved }
        cameraOnlyCompositor?.setArrangement(meetingArrangement)
        applyProgramConfiguration()   // R62.3: the program reads the arrangement from `cameraPicture`
        previewCameraCompositor?.setArrangement(meetingArrangement)
        return resolved
    }

    /// R66.3: a fact about the cameras changed (a setting, a camera plugged or unplugged, a phone coming or going): resolves
    /// the camera picture and hands the plan and the source to `secondCamera`, which opens or closes itself. The wifi
    /// server and the picture are their own calls, not part of opening the camera. Main thread; cheap to call again.
    func cameraSetupChanged() {
        syncWifiCamera()
        let devices = cameraDevices()
        let uid = countedSecond(devices)
        let resolved = updateCameraPicture(devices: devices)
        // R42.2: where the phone's pictures go: the Stage while it is the main camera, else the second camera.
        PhoneCameraFeed.shared.setRoute(PhoneCameraRules.route(mainIsPhone: phoneIsMainCamera, secondIsPhone: Camera2Rules.isWifiPhone(uid)))
        // A room's second camera is open whatever the call sees of it: its own tile draws it.
        let plan = roomOwnsSecondCamera && uid != nil ? CameraPictureRules.Plan.two(.sideBySide) : resolved.plan
        secondCamera.update(plan: plan, source: SecondCameraRules.source(uid: uid))
        reportWifiCameraInUse(secondCamera.isOpen)
    }

    /// R66.3: the second camera told us it opened or closed: the phone learns whether it is on air.
    func secondCameraOpenChanged() { reportWifiCameraInUse(secondCamera.isOpen) }

    /// R57.3, R66.3: Home's live preview shows its camera picture (`target`) and draws two cameras like Zoom's picture does.
    func previewWantsSecondCamera(target: ChannelCompositor) {
        previewCameraCompositor = target
        target.setArrangement(meetingArrangement)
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
        secondCamera.setWantsPersonMask(roomCutouts.second || CameraShapeRules.wantsPersonMask(recordingCameraShape))
        requestShapeApply()
    }
}

// MARK: Settings > Studio's camera cards (R38.2)

extension CoordinatorController {

    /// R38.2: the two cameras in use: the main camera (slot 1) and the second camera (slot 2, as it counts now).
    var studioCameraSlots: CameraSlots { cameraSetup.slots(cameraDevices()) }

    /// R38.2: makes `next` the cameras in use. The main camera and the second go through the setup's one slot rule (the
    /// same device never fills both slots); "" is no second camera.
    func applyStudioCameraSlots(_ next: CameraSlots) {
        // R113: only what moved is written (`CameraSetup.changes`): a saved second that is away is not erased by a new main.
        for change in CameraSetup.changes(from: studioCameraSlots, to: next) { applyCameraSetup(change) }
    }
}

// MARK: The camera picture's mode, shared by Home's pop-out and Settings > Devices (R49.3)

extension CoordinatorController {
    /// R74.1: the saved settings as the mode rules read them: one answer for Home and Settings. With the camera Off no main
    /// camera is selected (R45.8); the saved settings stay for when it is turned on again.
    var cameraModeState: CameraModeRules.State { cameraSetup.modeState(cameraDevices(), cameraRuns: cameraRuns) }

    /// R45.5, R49.1: the mode as saved.
    var cameraMode: CameraMode { cameraSetup.mode }

    /// R45.5: writes what a mode or a pick says, in one go (the setup keeps the slot rule, R36.1); changes apply live.
    func applyCameraChange(_ change: CameraModeRules.Change) {
        applyCameraSetup(.mode(change))
        // Choosing a camera is asking for it: if this meeting has the camera off, that goes back to what everyone sees.
        turnCameraOnFromHome()
        previewCamerasChanged()   // the preview redraws for a mode change that kept the same main camera
    }
}

// MARK: Record's camera list (Home's Camera pop-out and the Stage console draw the same one)

extension CoordinatorController {
    /// R113: the camera in use now, from a camera list a screen already holds (Home keeps one, away phones included):
    /// the same `CameraSetup.main` the Stage films, named. Home's chip, the camera panels and "is there a camera" read this.
    func cameraInUse(among cameras: [LocalDeviceResolver.Camera]) -> CameraInUseRules.Result {
        let sources = cameras.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) }
        let live: Set<String> = wifiCamera.liveUID.map { [$0] } ?? []
        let devices = CameraSetup.Devices(listing: sources, liveWifi: live)
        return CameraInUseRules.resolve(main: cameraSetup.main(devices), saved: cameraSetup.director.cameraUIDs.first,
                                        sources: sources, livePhoneIDs: live)
    }

    /// R113: a camera picked from the meeting toolbar's menu (Zoom's list). One the Mac knows becomes the main camera, like
    /// a pick on Home (the Stage films it now); one it does not know is only Zoom's, as before. Returns whether it was taken here.
    @discardableResult
    func pickMeetingCamera(id: String, name: String) -> Bool {
        let local = LocalDeviceResolver.availableCameras().map { (id: $0.id, name: $0.name) }
        guard let uid = MeetingCameraRules.localUID(forPickedID: id, name: name, among: local) else { return false }
        if uid != mainCameraUID || cameraIsOff {
            applyCameraChange(CameraModeRules.pick(uid, slot: 0, mode: cameraMode, state: cameraModeState))
        }
        return true
    }

    /// R113: the Zoom camera entry that is the camera in use, for the toolbar menu's tick.
    func meetingCameraSelectedID(zoom: [MeetingMenus.Device]) -> String? {
        let inUse = mainCameraUID.map { (id: $0, name: LocalDeviceResolver.cameraName(uid: $0) ?? "") }
        return MeetingCameraRules.selectedID(zoom: zoom.map { (id: $0.id, name: $0.name) }, inUse: inUse)
    }

    /// The cameras a recording can take: the ONE list Home's Camera pop-out and the Stage console both draw
    /// (`RecordCameraRules.sources`). The Mac's cameras come from `all`; paired phones come straight from the device book, so a
    /// phone is listed only while it is connected.
    func recordCameraSources(from all: [LocalDeviceResolver.Camera]) -> [CameraSource] {
        RecordCameraRules.sources(devices: all.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) },
                                  phones: wifiCamera.state.devices)
    }

    /// A camera pressed in Record's list (R81.2): applied here, and handed back so the caller can show the cap line.
    @discardableResult
    func tapRecordCamera(_ uid: String) -> RecordCameraRules.Tap {
        let away = Set(wifiCamera.state.devices.filter { $0.link == .notConnected }.map(\.uid))
        let tap = RecordCameraRules.tap(uid, state: cameraModeState, off: cameraIsOff, hidden: away, session: sessionMode)
        switch tap {
        case .cameraOff: setLiveCameraState(.off)
        case .change(let change): applyCameraChange(change)
        case .full: break
        }
        return tap
    }
}
