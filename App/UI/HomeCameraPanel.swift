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
    /// Every connected camera; the pop-out shows `cameras` (R42.7: no Desk View unless it is in use).
    let allCameras: [LocalDeviceResolver.Camera]
    /// R42.7: "+ Add a phone" opens the pairing sheet (Home presents it, the pop-out closes first).
    let addPhone: () -> Void
    let more: () -> Void

    init(coordinator: CoordinatorController, cameras: [LocalDeviceResolver.Camera],
         addPhone: @escaping () -> Void, more: @escaping () -> Void) {
        self.coordinator = coordinator
        self.allCameras = cameras
        self.addPhone = addPhone
        self.more = more
    }

    private var cameras: [LocalDeviceResolver.Camera] {
        var inUse = Set(settings.cameraUIDs)
        if let single { inUse.insert(single) }
        inUse.insert(coordinator.effectiveCamera2UID ?? "")
        let keep = Set(PhoneCameraRules.quickList(allCameras.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) },
                                                  inUse: inUse).map(\.id))
        return allCameras.filter { keep.contains($0.id) }
    }

    private struct Row: Identifiable {
        var id: String
        var name: String
        var symbol: String
    }

    /// Rows shown before the camera list scrolls on its own (34pt rows, 2pt apart).
    private static let visibleCameraRows = 6

    private var settings: CameraDirectorSettings { coordinator.cameraDirectorSettings }
    private var single: String? { coordinator.sceneCameraUIDs(limit: 1).first }
    private var chosenCount: Int {
        CameraPanelRules.chosen(order: settings.cameraUIDs, available: cameras.map(\.id)).count
    }

    private var sources: [CameraSource] { cameras.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) } }

    /// R42.6: the Second camera section shows when another camera could fill the slot, or one is saved. One camera
    /// only: no section at all.
    private var showsCamera2: Bool {
        PhoneCameraRules.showsSecondSection(sources: sources, main: single, savedSecond: coordinator.camera2UID)
    }

    /// R42.6: the saved look the meeting sees instead of the plain main camera, only when there is one.
    private var meetingSeesLine: String? {
        let id = coordinator.meetingCameraID
        guard !id.isEmpty else { return nil }
        return PhoneCameraRules.meetingSeesLine(lookName: coordinator.shotLibrary.design(id)?.name ?? "a scene that is gone")
    }

    private var missingCamera2: String? {
        let id = coordinator.camera2UID
        guard !id.isEmpty, !cameras.contains(where: { $0.id == id }) else { return nil }
        return Camera2Rules.isWifiPhone(id) ? "Phone" : (LocalDeviceResolver.cameraName(uid: id) ?? "Saved camera")
    }

    private var secondRows: [PhoneCameraRules.ListRow] {
        var rows = PhoneCameraRules.secondRows(sources, main: single, second: coordinator.effectiveCamera2UID)
        // A saved second camera that is not available: shown (and checked), so the section is never blank.
        if let gone = missingCamera2 {
            rows = rows.map { PhoneCameraRules.ListRow(id: $0.id, name: $0.name, kind: $0.kind, selected: false) }
            rows.append(PhoneCameraRules.ListRow(id: coordinator.camera2UID, name: "\(gone) (not available)", kind: nil, selected: true))
        }
        return rows
    }

    private var rows: [Row] {
        cameras.map { Row(id: $0.id, name: $0.name, symbol: $0.kind.symbol) }
    }

    var body: some View {
        let switchOn = settings.enabled
        let noDevice = allCameras.isEmpty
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
                    if PhoneCameraRules.homeOffersAddPhone(phoneConnected: coordinator.wifiCamera.isPhoneConnected) {
                        Button(action: addPhone) {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").font(.system(size: 13)).frame(width: 24)
                                Text(CameraCardRules.addPhoneTitle).font(.system(size: 12))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(Brand.link)
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(CameraCardRules.addPhoneHelp)
                    }
                }

                // R42.6: the second camera, listed like the main camera: "None" first, never the main camera.
                HomeTileDependents(hidden: !showsCamera2) {
                    HomeTileSection(title: "Second camera") {
                        VStack(spacing: 2) {
                            ForEach(secondRows) { row in
                                HomeTileListRow(
                                    symbol: row.kind?.symbol ?? "nosign", title: row.name, detail: nil, selected: row.selected,
                                    keyFocused: false) { coordinator.pickCamera2(row.id) }
                            }
                        }
                        if let notice = coordinator.cameraSlotNotice {
                            Text(notice).font(.system(size: 11)).foregroundStyle(Brand.netText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                // R42.6: no "The meeting sees" picker on Home: the meeting sees the main camera. A saved look (set in
                // Settings > Studio) is said in one quiet line, only then.
                if let line = meetingSeesLine {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let why = MeetingCameraRules.sentence(coordinator.meetingCamera.fallback) {
                            Text(why).font(.system(size: 11)).foregroundStyle(Brand.netText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if PhoneCameraRules.showsFacingSwitch(sources: sources) {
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
