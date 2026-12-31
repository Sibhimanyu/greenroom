//
//  EditorLayerEditViews.swift
//  Greenroom
//
//  The inspector's side of the layer edits (P4, docs/specs/editor-redesign.md R57, R58, R63 to R65): the screen and
//  camera actions of a picked stretch (with the reason when one is off), and the page of a selected Screen or
//  Camera block (its settings, its times, Delete). Every change calls the editor's methods, so it is one undo step.
//  The deciding is in LayerEditUIRules.swift.
//
import SwiftUI

// MARK: - A picked stretch: the screen and the camera

struct LayerPickSections: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var compose: EditorTakeCompose

    var body: some View {
        // A take with no layers at all shows nothing (the line under the timeline says so); one that has layers it cannot use
        // shows the actions off, with the one reason.
        if compose.showsLayerControls {
            InspectorSection(title: LayerPickRules.screenTitle) {
                actionRow(.blurScreen, icon: VisibilitySymbol.blur.name) { vm.beginScreenBlur() }
                actionRow(.zoomScreen, icon: "plus.magnifyingglass") { vm.applyLayerAction(.zoomScreen) }
            }
            InspectorSection(title: LayerPickRules.cameraTitle) {
                actionRow(.hideCamera, icon: VisibilitySymbol.everyoneSees(false).name) { vm.applyLayerAction(.hideCamera) }
            }
        }
    }

    private func actionRow(_ action: LayerPickAction, icon: String, run: @escaping () -> Void) -> some View {
        let state = vm.layerActionState(action)
        return VStack(alignment: .leading, spacing: 4) {
            InspectorRow(icon: icon, title: LayerPickRules.name(action),
                         detail: LayerPickRules.detail(action, access: compose.access),
                         key: LayerPickRules.key(action), enabled: state.enabled, action: run)
            // Not usable: the one reason is shown once, under the first row.
            if compose.access.isUsable || action == .blurScreen { reasonLine(state.reason) }
        }
    }

    private func rowTitle(_ action: LayerPickAction) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(LayerPickRules.name(action)).font(.system(size: 13, weight: .medium))
            Text(LayerPickRules.detail(action, access: compose.access)).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func reasonLine(_ text: String?) -> some View {
        if let text {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - A selected block

struct LayerEditSections: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var compose: EditorTakeCompose

    var body: some View {
        if let change = vm.selectedCameraChange {
            CameraChangeSections(change: change, compose: compose)
        } else if let edit = vm.selectedLayerEdit, let block = vm.layerBlocks.first(where: { $0.id == edit.id }) {
            settings(edit, block)
            if let note = LayerBlocks.overlapLine(id: edit.id, in: compose.edits) { footnote(note) }
            if block.cutAway { footnote(LayerWords.cutAwayNote) }
            InspectorSection(title: "Times") {
                InspectorTimes(start: block.start, end: block.end, duration: vm.duration, minLength: LayerEditTimes.minLength) { s, e in
                    vm.commitLayerEditRange(id: edit.id, start: s, end: e)
                }
                footnote("Drag the ends of the block on the \(block.lane == .screen ? "Screen" : LayerBlocks.cameraLaneTitle(meeting: vm.isMeetingTake)) lane, or type a time.")
            }
            InspectorSection(title: "Remove") {
                DestructiveRow(title: deleteTitle(edit), icon: "trash") { vm.removeLayerEdit(id: edit.id) }
            }
        }
    }

    private func deleteTitle(_ edit: LayerEdit) -> String {
        switch edit.kind {
        case .blurRegion: "Delete blur"
        case .hideCamera: "Delete, show the camera"
        case .followPerson: "Delete, show the whole camera"
        case .hideBox: "Delete, show the box"
        case .showInBox: "Delete, as recorded"
        case .leaveOut: "Delete, show everyone"
        default: "Delete this change"
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func settings(_ edit: LayerEdit, _ block: LayerBlock) -> some View {
        switch edit.kind {
        case .hideCamera:
            InspectorSection(title: "Camera") { footnote(LayerWords.hiddenNote) }
        case .blurRegion:
            InspectorSection(title: "Strength") {
                GreenroomSegmented("Strength", selection: Binding(get: { LayerBlurLevel.nearest(to: edit.strength) },
                                                                  set: { level in vm.editLayerEdit(id: edit.id) { $0.strength = level.strength } }),
                                   options: LayerBlurLevel.allCases) { Text($0.label) }
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                footnote(LayerWords.blurNote)
            }
            InspectorSection(title: "Box") {
                InspectorRow(icon: "square.dashed", title: "Draw the box again", detail: LayerWords.blurBoxNote) {
                    vm.redrawSelectedLayerBlur()
                }
            }
        case .screenZoom:
            InspectorSection(title: "Screen zoom") {
                zoomSlider("Closer", value: zoomFactor(edit), in: 1...5, format: { String(format: "%.1fx", $0) }) { factor in
                    vm.editLayerEdit(id: edit.id) { $0.setZoom(factor: factor) }
                }
                zoomSlider("Left to right", value: zoomCentre(edit).x, in: 0...1, format: { "\(Int(($0 * 100).rounded())) %" }) { x in
                    vm.editLayerEdit(id: edit.id) { $0.setZoom(centreX: x) }
                }
                zoomSlider("Top to bottom", value: zoomCentre(edit).y, in: 0...1, format: { "\(Int(($0 * 100).rounded())) %" }) { y in
                    vm.editLayerEdit(id: edit.id) { $0.setZoom(centreY: y) }
                }
                footnote(LayerWords.zoomNote)
            }
        case .followPerson:
            FollowSection(follow: vm.follow, piece: edit.target.piece ?? .camera1)
        case .hideBox, .showInBox, .leaveOut:
            // The box's own controls, so who it shows can be changed from its block too.
            SceneBoxSection(compose: compose, box: edit.target)
        case .cameraPlacement, .boxPlacement:
            EmptyView()
        }
    }

    private func zoomFactor(_ edit: LayerEdit) -> Double { 1 / max(0.1, LayerEditMath.zoomRect(edit.rect(at: edit.start) ?? NormRect(x: 0, y: 0, width: 0.5, height: 0.5)).width) }
    private func zoomCentre(_ edit: LayerEdit) -> (x: Double, y: Double) {
        let r = edit.rect(at: edit.start) ?? NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        return (r.midX, r.midY)
    }

    private func zoomSlider(_ title: String, value: Double, in range: ClosedRange<Double>, format: @escaping (Double) -> String,
                            set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Slider(value: Binding(get: { value }, set: set), in: range).controlSize(.small).accessibilityLabel(title)
            Text(format(value)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - A camera change (P5, R72)

/// The page of a diamond on the Camera lane: where the camera goes (Place tiles, Size), how it gets there (Jump or
/// Glide and its length), Go to, Remove. The keyboard and VoiceOver path for everything a drag does.
struct CameraChangeSections: View {
    @EnvironmentObject private var vm: EditorViewModel
    let change: CameraChange
    @ObservedObject var compose: EditorTakeCompose

    private enum Way: String, CaseIterable { case jump = "Jump", glide = "Glide" }

    var body: some View {
        let info = (change.piece != .screen ? vm.cameraInfo(atRecording: change.time, piece: change.piece) : nil).map { i -> CameraViewerInfo in var o = i; o.rect = change.rect; return o }
        // The word for it in the tips: a camera is a camera, anything else is a box.
        let what = change.piece.isCamera ? "camera" : "box"
        let span = CameraChanges.spanLine(change, takeEnd: vm.takeEndRecording, videoStart: compose.videoStart, clock: LaneWords.clock)
        // A box in the picture has its controls under its name, the stretch first; otherwise the name and the stretch alone.
        if vm.sceneBoxesAtPlayhead.contains(change.piece) {
            SceneBoxSection(compose: compose, box: change.piece, note: span)
        } else {
            InspectorSection(title: vm.boxTitle(change.piece)) { footnote(span) }
        }
        if let info {
            InspectorSection(title: "Place") {
                HStack(spacing: 5) {
                    ForEach(CameraPlace.spotNames, id: \.self) { name in
                        let on = CameraPlace.rect(spot: name, for: info) != nil
                        Button { vm.placeCameraChange(id: change.id, spot: name) } label: {
                            Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!on)
                        .opacity(on ? 1 : 0.4)
                        .help(on ? "Put the \(what) in the \(name.lowercased()) spot" : "A cutout stands on the bottom edge")
                        .accessibilityLabel(name)
                    }
                }
                HStack {
                    Text("Size").font(.system(size: 12))
                    Slider(value: Binding(get: { CameraPlace.sizeValue(info) },
                                          set: { vm.sizeCameraChange(id: change.id, widthFraction: $0) }),
                           in: CameraPlace.sizeRange(info))
                        .controlSize(.small)
                        .accessibilityLabel("Size")
                    Text("\(CameraWords.pixels(CameraPlace.sizeValue(info), canvas: info.canvas)) px")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
        }
        if let camera = change.piece.piece, camera.isCamera, compose.showsLayerControls { FollowSection(follow: vm.follow, piece: camera) }
        InspectorSection(title: "How it moves") {
            GreenroomSegmented("How it moves", selection: Binding(get: { change.glide ? Way.glide : Way.jump },
                                                                   set: { vm.setCameraChangeStyle(id: change.id, glide: $0 == .glide, duration: change.duration) }),
                               options: Way.allCases) { Text($0.rawValue) }
                .controlSize(.small)
                .help("A change starts at the playhead and lasts until the next diamond on the \(LayerBlocks.cameraLaneTitle(meeting: vm.isMeetingTake)) lane. Jump is instant; Glide moves over the time you choose.")
                .frame(maxWidth: .infinity, alignment: .leading)
            if change.glide {
                HStack {
                    Text("Takes").font(.system(size: 12))
                    Slider(value: Binding(get: { change.duration },
                                          set: { vm.setCameraChangeStyle(id: change.id, glide: true, duration: $0) }),
                           in: CameraChanges.glideRange)
                        .controlSize(.small)
                        .accessibilityLabel("Glide length")
                    Text(CameraChanges.seconds(change.duration)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
        }
        InspectorSection(title: "Remove") {
            DestructiveRow(title: "Remove this change", icon: "trash") { vm.removeCameraChange(id: change.id) }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
