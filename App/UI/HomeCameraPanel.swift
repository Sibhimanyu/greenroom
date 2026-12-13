//
//  HomeCameraPanel.swift
//
//  The Camera tile's popover (R18.5, R18.10, R45): no on/off switch (nothing selected is Off, R45.8); one mode choice: One
//  camera, Two cameras (the meeting sees both) or Auto-switch (two cameras, the meeting sees the one you face), then
//  what that mode needs. The mode is read from settings that already exist (auto-switch on, the arrangement) and
//  choosing one writes them back (CameraModeRules). The drawing is HomeCameraModeContent.swift; this file is the
//  adapter to the coordinator. The camera picture's look (background, removal, mirror) is set in Settings > Devices > Camera (R49.3).
//
import SwiftUI

struct HomeCameraPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    /// Every connected camera; the pop-out lists `usable` (R45.2: no Desk View unless it is really in use).
    let allCameras: [LocalDeviceResolver.Camera]
    /// R42.7: "+ Add a phone" opens the pairing sheet (Home presents it, the pop-out closes first).
    let addPhone: () -> Void
    let more: () -> Void
    /// R49.4: Record mode has no meeting, so the caption says what the camera shows.
    let recordMode: Bool

    init(coordinator: CoordinatorController, cameras: [LocalDeviceResolver.Camera], recordMode: Bool = false,
         addPhone: @escaping () -> Void, more: @escaping () -> Void) {
        self.coordinator = coordinator
        self.recordMode = recordMode
        self.allCameras = cameras
        self.addPhone = addPhone
        self.more = more
    }

    private var settings: CameraDirectorSettings { coordinator.cameraDirectorSettings }
    private var single: String? { coordinator.sceneCameraUIDs(limit: 1).first }
    private var everySource: [CameraSource] { allCameras.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) } }
    private var livePhones: Set<String> { coordinator.wifiCamera.liveUID.map { [$0] } ?? [] }
    /// R49.5: Home lists only what can be used now: a paired phone that is away is not here (Settings > Devices lists it).
    private var allSources: [CameraSource] { CameraInUseRules.listable(everySource, livePhoneIDs: livePhones) }
    /// R49.5: the camera in use now, and the quiet line when the saved main camera is a phone that is away.
    private var inUse: CameraInUseRules.Result {
        CameraInUseRules.resolve(saved: settings.cameraUIDs.first, sources: everySource, livePhoneIDs: livePhones)
    }

    private var state: CameraModeRules.State {
        CameraModeRules.State(main: single, second: coordinator.camera2UID, switchList: settings.cameraUIDs,
                              arrangement: coordinator.cameraArrangement)
    }

    /// R45.5: the mode as saved. R45.2: what is listed depends on it, because only the cameras it really uses count.
    private var mode: CameraMode {
        CameraModeRules.mode(autoSwitchOn: settings.enabled, arrangement: state.arrangement)
    }

    private var usable: [CameraSource] {
        CameraModeRules.usable(allSources, inUse: CameraModeRules.inUse(mode: mode, state: state))
    }

    private func missingName(_ uid: String) -> String? {
        Camera2Rules.isWifiPhone(uid) ? "Phone" : LocalDeviceResolver.cameraName(uid: uid)
    }

    private func picker(_ pair: (first: String, second: String), slot: Int) -> CameraModeRules.Picker {
        let selected = slot == 0 ? pair.first : pair.second
        let other = slot == 0 ? pair.second : pair.first
        return CameraModeRules.picker(sources: usable, selected: selected, other: other, deviceOnly: mode == .auto,
                                      missingName: missingName(selected))
    }

    var body: some View {
        let sources = usable
        let pair = CameraModeRules.pair(mode: mode, state: state)
        let noDevice = allCameras.isEmpty
        let off = coordinator.cameraIsOff
        HomeCameraModeContent(
            headerValue: CameraModeRules.headerValue(mode: mode, mainName: sources.first { $0.id == single }?.name ?? inUse.name,
                                                     off: off),
            art: DockHintVisual.camera(off: coordinator.cameraIsOff),
            off: off, noCameraNote: noDevice ? CameraModeRules.noCameraNote : nil,
            modes: CameraModeRules.available(usable: sources, saved: mode), mode: mode,
            rows: PhoneCameraRules.mainRows(sources, main: single),
            offersAddPhone: PhoneCameraRules.homeOffersAddPhone(phoneConnected: coordinator.wifiCamera.isPhoneConnected),
            first: picker(pair, slot: 0), second: picker(pair, slot: 1),
            notice: coordinator.cameraSlotNotice, awayNote: mode == .one ? inUse.awayNote : nil,
            fallback: mode == .two ? CameraPictureRules.sentence(coordinator.cameraPicture.fallback) : nil,
            arrangement: coordinator.cameraArrangement, recordMode: recordMode,
            setArrangement: { coordinator.cameraArrangement = $0 },
            setMode: { apply(CameraModeRules.change(to: $0, state: state, usable: sources)) },
            // R45.8: off, the list is One camera's (a pick turns the camera on with that camera, in One camera).
            pickRow: { tap($0, slot: 0, mode: off ? .one : mode) },
            pickFirst: { tap($0, slot: 0, mode: mode) },
            pickSecond: { tap($0, slot: 1, mode: mode) },
            addPhone: addPhone, more: more)
    }

    /// R45.8: the checked camera tapped again is deselected; with nothing left selected the camera goes off.
    private func tap(_ uid: String, slot: Int, mode: CameraMode) {
        switch CameraModeRules.tap(uid, slot: slot, mode: mode, state: state) {
        case .cameraOff: coordinator.setLiveCameraState(.off)
        case .change(let change): apply(change)
        }
    }

    /// R45.5: writes what a mode or a pick says, in one go: the switch list and auto-switch, the slots (R36.1: never
    /// the same camera in both), the camera picture's arrangement (R49.1); changes apply live as they did before.
    private func apply(_ change: CameraModeRules.Change) {
        var next = coordinator.cameraDirectorSettings
        next.enabled = change.autoSwitchOn
        next.cameraUIDs = change.cameraUIDs
        coordinator.cameraDirectorSettings = next
        if let first = change.cameraUIDs.first { coordinator.camera1Picked(first) }
        if let second = change.camera2UID { coordinator.pickCamera2(second) }
        if coordinator.cameraArrangement != change.arrangement { coordinator.cameraArrangement = change.arrangement }
        // Choosing a camera is asking for it: if this meeting has the camera off, that goes back to what everyone
        // sees. The saved default is not touched.
        coordinator.turnCameraOnFromHome()
        coordinator.previewCamerasChanged()
    }
}
