//
//  HomeRecordCameraPanel.swift
//
//  Record mode's Camera pop-out (studio-recording R78): a plain list of camera sources, each on or off. Selecting a
//  second one makes the recording two cameras (the Recording tile then offers layouts for two, R77); none selected is
//  the camera off; a third is not taken and one calm line says so. A selected row has a small "Look" button that opens
//  that camera's look controls (background, mirror), collapsed until asked. The look is one saved setting for the camera
//  picture, not one per camera, so the controls are the same wherever they open and a note says so with two cameras.
//  Meeting mode keeps `HomeCameraPanel`. Pure rules: `RecordCameraRules`.
//
import AppKit
import SwiftUI

struct HomeRecordCameraPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let allCameras: [LocalDeviceResolver.Camera]
    let addPhone: () -> Void
    let more: () -> Void

    @State private var looking: String?
    @State private var capNote: String?

    private var everySource: [CameraSource] { allCameras.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) } }
    private var livePhones: Set<String> { coordinator.wifiCamera.liveUID.map { [$0] } ?? [] }
    private var sources: [CameraSource] { CameraInUseRules.listable(everySource, livePhoneIDs: livePhones) }
    private var state: CameraModeRules.State { coordinator.cameraModeState }

    private var lookModel: HomeCameraLook {
        HomeCameraLook(background: coordinator.cameraBackground, image: coordinator.cameraBackgroundImage,
                       mirror: coordinator.cameraMirror,
                       setBackground: { coordinator.cameraBackground = $0 },
                       setImage: { coordinator.cameraBackgroundImage = $0 },
                       setMirror: { coordinator.cameraMirror = $0 },
                       choose: { coordinator.chooseCameraBackgroundImage() })
    }

    var body: some View {
        let off = coordinator.cameraIsOff
        let on = RecordCameraRules.selected(state, off: off)
        let names = on.compactMap { id in sources.first { $0.id == id }?.name }
        HomeTilePanel(
            title: "Camera", summary: RecordCameraRules.summary,
            value: RecordCameraRules.headerValue(selectedNames: names), art: DockHintVisual.camera(off: off),
            moreTitle: "More camera settings\u{2026}", onMore: more
        ) {
            if allCameras.isEmpty {
                Text(CameraModeRules.noCameraNote).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sources) { source in row(source, selected: on.contains(source.id), off: off, count: on.count) }
                    if PhoneCameraRules.homeOffersAddPhone(phoneConnected: coordinator.wifiCamera.isPhoneConnected) {
                        addPhoneRow
                    }
                }
                if let capNote {
                    Text(capNote).font(.system(size: 11)).foregroundStyle(Brand.netText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func row(_ source: CameraSource, selected: Bool, off: Bool, count: Int) -> some View {
        let canLook = RecordCameraRules.showsLook(rowSelected: selected, cameraOff: off)
        let open = canLook && looking == source.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                HomeTileListRow(symbol: source.kind.symbol, title: source.name, detail: nil, selected: selected) { tap(source.id) }
                    .help(selected ? CameraModeRules.clickAgainHelp : source.name)
                if canLook {
                    Button { withAnimation(.snappy(duration: 0.2)) { looking = open ? nil : source.id } } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 12))
                            .foregroundStyle(open ? Brand.link : Color.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Look: background and mirror")
                    .accessibilityLabel("Look for \(source.name)")
                    .accessibilityValue(open ? "Shown" : "Hidden")
                }
            }
            Collapsible(hidden: !open) {
                VStack(alignment: .leading, spacing: 8) {
                    HomeCameraBackgroundSection(look: lookModel, sessionMode: .record, mode: .one)
                    HomeTileToggleRow(title: HomeCameraLookRules.mirrorTitle,
                                      isOn: Binding(get: { coordinator.cameraMirror }, set: { coordinator.cameraMirror = $0 }),
                                      help: HomeCameraLookRules.mirrorHelp)
                    if let note = RecordCameraRules.lookNote(selectedCount: count) {
                        Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 8).padding(.vertical, 6)
            }
        }
    }

    private var addPhoneRow: some View {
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

    private func tap(_ uid: String) {
        capNote = nil
        switch RecordCameraRules.tap(uid, state: state, off: coordinator.cameraIsOff) {
        case .cameraOff:
            looking = nil
            coordinator.setLiveCameraState(.off)
        case .change(let change): coordinator.applyCameraChange(change)
        case .full(let note): withAnimation { capNote = note }
        }
    }
}
