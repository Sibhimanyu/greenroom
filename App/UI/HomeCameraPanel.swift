//
//  HomeCameraPanel.swift
//
//  The Camera tile's popover (R18.5, R18.10): a Camera on/off switch and, while it is on, every connected camera
//  as a row, the switch to the camera you are facing, its tuning (only with two or more cameras chosen), and a
//  footer into Settings. The camera's look (shape, background, removal, mirror) is set in Settings > Studio
//  ("Your camera in the recording"), and "who sees my camera" is gone. Built only from settings that already exist
//  (the camera state, CameraDirectorSettings); what shows is decided by CameraPanelRules. Shell: HomeTilePanels.swift.
//
import SwiftUI

struct HomeCameraPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let cameras: [LocalDeviceResolver.Camera]
    let more: () -> Void

    private struct Row: Identifiable {
        var id: String
        var name: String
        var symbol: String
    }

    /// Rows shown before the camera list scrolls on its own (34pt rows, 2pt apart).
    private static let visibleCameraRows = 4

    private var settings: CameraDirectorSettings { coordinator.cameraDirectorSettings }
    private var single: String? { coordinator.sceneCameraUIDs(limit: 1).first }
    private var chosenCount: Int {
        CameraPanelRules.chosen(order: settings.cameraUIDs, available: cameras.map(\.id)).count
    }

    /// R36.1: Camera 2's rows show when another camera could fill the slot, or one is saved.
    private var showsCamera2: Bool {
        CameraSourceRules.showsCamera2(choices: coordinator.camera2Choices.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) })
            || !coordinator.camera2UID.isEmpty
    }

    private var showsMeetingCamera: Bool {
        MeetingCameraRules.showsRow(camera2Chosen: coordinator.effectiveCamera2UID != nil, saved: coordinator.meetingCameraID)
    }

    private var missingCamera2: String? {
        let id = coordinator.camera2UID
        guard !id.isEmpty, !coordinator.camera2Choices.contains(where: { $0.id == id }) else { return nil }
        return Camera2Rules.isWifiPhone(id) ? "Phone" : (LocalDeviceResolver.cameraName(uid: id) ?? "Saved camera")
    }

    private var missingArrangement: String? {
        let id = coordinator.meetingCameraID
        guard !id.isEmpty, !MeetingCameraRules.eligible(coordinator.shotLibrary).contains(where: { $0.id == id }) else { return nil }
        return coordinator.shotLibrary.design(id)?.name ?? "Saved look"
    }

    private var rows: [Row] {
        cameras.map { Row(id: $0.id, name: $0.name, symbol: CameraPanelRules.symbol(name: $0.name, isBuiltIn: $0.isBuiltIn)) }
    }

    var body: some View {
        let switchOn = settings.enabled
        let noDevice = cameras.isEmpty
        let cameraSwitch = CameraPanelRules.cameraSwitch(
            noDevice: noDevice, cameraOff: coordinator.cameraIsOff)
        let showsSources = CameraPanelRules.showsSources(noDevice: noDevice, cameraOff: coordinator.cameraIsOff)
        // No "Saved to ..." line (R18.10): the pop-out sets no layout value any more, only whether the camera is on and which one.
        HomeTilePanel(
            title: "Camera",
            summary: "Your camera for the meeting and the recording.",
            value: CameraPanelRules.headerValue(
                noCamera: coordinator.cameraIsOff, switchOn: switchOn, chosenCount: chosenCount,
                singleName: cameras.first { $0.id == single }?.name),
            art: DockHintVisual.camera(off: coordinator.cameraIsOff),
            moreTitle: "More camera settings\u{2026}", onMore: more
        ) {
            VStack(alignment: .leading, spacing: 4) {
                HomeTileToggleRow(
                    title: "Camera",
                    isOn: Binding(get: { cameraSwitch.isOn }, set: setCamera),
                    help: "Off: you join with your video off.")
                    .disabled(!cameraSwitch.enabled)
                if let note = cameraSwitch.note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HomeTileDependents(hidden: !showsSources) {
                HomeTileSection(title: showsCamera2 ? "Main camera" : "Cameras") {
                    cameraList(switchOn: switchOn)
                }

                // R36.1: Camera 2, a second camera slot. One camera only: no row at all.
                HomeTileDependents(hidden: !showsCamera2) {
                    HomeTileSection(title: "Second camera") {
                        Picker("Second camera", selection: Binding(get: { coordinator.camera2UID }, set: { coordinator.pickCamera2($0) })) {
                            Text("None").tag("")
                            ForEach(coordinator.camera2Choices) { Text($0.name).tag($0.id) }
                            if let saved = missingCamera2 { Text("\(saved) (not available)").tag(coordinator.camera2UID) }
                        }
                        .labelsHidden().pickerStyle(.menu)
                        if let notice = coordinator.cameraSlotNotice {
                            Text(notice).font(.system(size: 11)).foregroundStyle(Brand.netText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                // R36.2, R38.7: what the meeting sees: the main camera, or a look made of cameras. One compact row.
                HomeTileDependents(hidden: !showsMeetingCamera) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(MeetingCameraRules.rowTitle).font(.system(size: 12))
                            Spacer(minLength: 4)
                            Picker(MeetingCameraRules.rowTitle, selection: $coordinator.meetingCameraID) {
                                Text(MeetingCameraRules.aloneTitle).tag("")
                                ForEach(MeetingCameraRules.eligible(coordinator.shotLibrary)) { Text($0.name).tag($0.id) }
                                if let gone = missingArrangement { Text("\(gone) (not available)").tag(coordinator.meetingCameraID) }
                            }
                            .labelsHidden().pickerStyle(.menu).fixedSize()
                        }
                        if let line = MeetingCameraRules.sentence(coordinator.meetingCamera.fallback) {
                            Text(line).font(.system(size: 11)).foregroundStyle(Brand.netText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if CameraPanelRules.showsSwitchToggle(availableCount: cameras.count) {
                    HomeTileToggleRow(
                        title: "Switch to the camera you\u{2019}re facing",
                        isOn: Binding(get: { settings.enabled }, set: setSwitching),
                        help: "Put a camera on each monitor and everyone sees whichever one you face.")
                    HomeTileDependents(hidden: !switchOn) {
                        if CameraPanelRules.showsPickAnotherHint(switchOn: switchOn, chosenCount: chosenCount) {
                            Text("Tick a second camera above to switch between them.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }

                HomeTileDependents(hidden: !CameraPanelRules.showsSwitching(switchOn: switchOn, chosenCount: chosenCount)) {
                    HomeTileSection(title: "Switching") {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Switch after").font(.system(size: 12))
                                Spacer()
                                Text(String(format: "%.1f s", settings.dwellSeconds))
                                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Slider(value: Binding(get: { settings.dwellSeconds },
                                                  set: { coordinator.cameraDirectorSettings.dwellSeconds = $0 }),
                                   in: 0.5...6, step: 0.5)
                                .controlSize(.small)
                                .accessibilityLabel("Switch after")
                                .accessibilityValue(String(format: "%.1f seconds", settings.dwellSeconds))
                        }
                        .help("How long you must face another camera before the view cuts to it.")
                        HomeTileChoiceRow(
                            choices: CameraTransition.allCases.map {
                                HomeTileChoice(id: $0.rawValue, title: $0.label,
                                               symbol: $0 == .cut ? "arrow.left.arrow.right" : "circle.lefthalf.filled",
                                               selected: $0 == settings.transition)
                            },
                            pick: { coordinator.cameraDirectorSettings.transition = CameraTransition.allCases[$0] })
                    }
                }
            }
        }
    }

    /// The switch: on is Everyone & me, off is Off (the only two states left, R18.10).
    private func setCamera(_ on: Bool) {
        coordinator.setLiveCameraState(on ? .everyoneAndMe : .off)
    }

    /// Only the camera list scrolls, and only past four rows: every other row of the panel stays in view.
    @ViewBuilder private func cameraList(switchOn: Bool) -> some View {
        let list = HomeTileList(rows: rows, selected: isSelected, autofocus: true, pick: pickRow) { row, keyed in
            HomeTileListRow(
                symbol: row.symbol, title: row.name,
                detail: CameraPanelRules.position(of: row.id, switchOn: switchOn, order: settings.cameraUIDs)
                    .map { "\($0)" },
                selected: isSelected(row),
                keyFocused: keyed) { pickRow(rows.firstIndex { $0.id == row.id } ?? 0) }
        }
        if rows.count > Self.visibleCameraRows {
            ScrollView(.vertical) { list }.frame(height: CGFloat(Self.visibleCameraRows) * 36)
        } else {
            list
        }
    }

    private func isSelected(_ row: Row) -> Bool {
        return CameraPanelRules.isSelected(uid: row.id, switchOn: settings.enabled, order: settings.cameraUIDs,
                                           single: single, noCamera: coordinator.cameraIsOff)
    }

    private func pickRow(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        var next = coordinator.cameraDirectorSettings
        next.cameraUIDs = CameraPanelRules.tapped(uid: row.id, switchOn: next.enabled, order: next.cameraUIDs)
        coordinator.cameraDirectorSettings = next
        if next.cameraUIDs.contains(row.id) { coordinator.camera1Picked(row.id) }   // R36.1: not both slots
        // Choosing a camera is asking for it: if this meeting has the camera off,
        // that goes back to what everyone sees. The saved default is not touched.
        coordinator.turnCameraOnFromHome()
        coordinator.previewCamerasChanged()
    }

    private func setSwitching(_ on: Bool) {
        var next = coordinator.cameraDirectorSettings
        if on {
            next.cameraUIDs = CameraPanelRules.orderWhenSwitchingOn(order: next.cameraUIDs, single: single)
        }
        next.enabled = on
        coordinator.cameraDirectorSettings = next
        if on { coordinator.turnCameraOnFromHome() }
        coordinator.previewCamerasChanged()
    }
}
