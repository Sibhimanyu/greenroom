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
    @ObservedObject var layers: EditorLayers

    var body: some View {
        let access = layers.access
        if access != .none {
            InspectorSection(title: LayerPickRules.screenTitle) {
                actionRow(.blurScreen, icon: VisibilitySymbol.blur.name) { vm.beginScreenBlur() }
            }
            InspectorSection(title: LayerPickRules.cameraTitle) {
                actionRow(.hideCamera, icon: VisibilitySymbol.everyoneSees(false).name) { vm.applyLayerAction(.hideCamera) }
                VStack(alignment: .leading, spacing: 8) {
                    rowTitle(.shape(.circle))
                    LayerShapeTiles(selected: nil, state: { vm.layerActionState(.shape($0)) },
                                    choose: { vm.applyLayerAction(.shape($0)) })
                    reasonLine(shapeReason)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quinary))
                VStack(alignment: .leading, spacing: 8) {
                    rowTitle(.background(.blur))
                    LayerBackdropChoices(selected: nil, state: { vm.layerActionState(.background($0)) },
                                         choose: { vm.applyLayerAction(.background($0), image: $1) })
                    reasonLine(backgroundReason)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quinary))
            }
        }
    }

    private var shapeReason: String? {
        guard layers.access.isUsable else { return nil }   // one reason, under the screen row
        let states = LayerPickRules.shapes.map { vm.layerActionState(.shape($0)) }
        return states.compactMap(\.reason).first ?? states.compactMap(\.note).first
    }

    private var backgroundReason: String? {
        guard layers.access.isUsable else { return nil }
        let states = LayerPickRules.backdrops.map { vm.layerActionState(.background($0)) }
        return states.compactMap(\.reason).first ?? states.compactMap(\.note).first
    }

    private func actionRow(_ action: LayerPickAction, icon: String, run: @escaping () -> Void) -> some View {
        let state = vm.layerActionState(action)
        return VStack(alignment: .leading, spacing: 4) {
            InspectorRow(icon: icon, title: LayerPickRules.name(action),
                         detail: LayerPickRules.detail(action, access: layers.access),
                         key: LayerPickRules.key(action), enabled: state.enabled, action: run)
            // Not usable: the one reason is shown once, under the first row.
            if layers.access.isUsable || action == .blurScreen { reasonLine(state.reason ?? state.note) }
        }
    }

    private func rowTitle(_ action: LayerPickAction) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(LayerPickRules.name(action)).font(.system(size: 13, weight: .medium))
            Text(LayerPickRules.detail(action, access: layers.access)).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func reasonLine(_ text: String?) -> some View {
        if let text {
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The shapes the engine can draw as tiles. `selected` marks the one an edit already has.
struct LayerShapeTiles: View {
    let selected: WebcamShape?
    let state: (WebcamShape) -> LayerActionState
    let choose: (WebcamShape) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(LayerPickRules.shapes) { shape in
                let st = state(shape)
                let on = selected == shape
                Button { choose(shape) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: shape.symbol).font(.system(size: 15))
                        Text(shape.label).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(on ? Brand.text : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(on ? Brand.green : Color.clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!st.enabled)
                .opacity(st.enabled ? 1 : 0.4)
                .help(st.reason ?? st.note ?? shape.label)
                .accessibilityLabel(shape.label)
                .accessibilityValue(on ? "Selected" : (st.reason ?? ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Original, Blur, or a picture behind the person.
struct LayerBackdropChoices: View {
    let selected: CameraBackground?
    var selectedImage = ""
    let state: (CameraBackground) -> LayerActionState
    /// The mode, and the picture's name for `.image` ("" otherwise).
    let choose: (CameraBackground, String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(LayerPickRules.backdrops) { mode in
                let st = state(mode)
                let on = selected == mode
                Group {
                    if mode == .image {
                        Menu {
                            ForEach(CameraBackgroundPreset.allCases) { preset in
                                Button(preset.label) { choose(.image, preset.rawValue) }
                            }
                        } label: { tile(mode, on: on) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    } else {
                        Button { choose(mode, "") } label: { tile(mode, on: on) }.buttonStyle(.plain)
                    }
                }
                .disabled(!st.enabled)
                .opacity(st.enabled ? 1 : 0.4)
                .help(st.reason ?? st.note ?? LayerPickRules.backdropName(mode))
                .accessibilityLabel(LayerPickRules.backdropName(mode))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func tile(_ mode: CameraBackground, on: Bool) -> some View {
        Text(LayerPickRules.backdropName(mode) + (mode == .image && on && !selectedImage.isEmpty ? ": \(selectedImage.capitalized)" : ""))
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(on ? Brand.text : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(on ? Brand.green : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
    }
}

// MARK: - A selected block

struct LayerEditSections: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var layers: EditorLayers

    var body: some View {
        if let edit = vm.selectedLayerEdit, let block = vm.layerBlocks.first(where: { $0.id == edit.id }) {
            settings(edit, block)
            if let note = LayerBlocks.overlapLine(id: edit.id, in: layers.edits) { footnote(note) }
            if block.cutAway { footnote(LayerWords.cutAwayNote) }
            InspectorSection(title: "Times") {
                InspectorTimes(start: block.start, end: block.end, duration: vm.duration, minLength: LayerEditTimes.minLength) { s, e in
                    vm.commitLayerEditRange(id: edit.id, start: s, end: e)
                }
                footnote("Drag the ends of the block on the \(block.lane == .screen ? "Screen" : "Camera") lane, or type a time.")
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
        case .cameraShape:
            InspectorSection(title: "Shape") {
                LayerShapeTiles(selected: edit.shape.flatMap(WebcamShape.init(rawValue:)),
                                state: { shape in
                                    // Whether this stretch can take the shape: the same rule as a new edit.
                                    LayerPickRules.state(.shape(shape), access: layers.access,
                                                         stretch: (edit.start, edit.end), index: layers.sceneIndex,
                                                         duration: max(0, vm.duration - layers.videoStart))
                                },
                                choose: { shape in vm.editLayerEdit(id: edit.id) { $0.shape = shape.rawValue } })
                if block.partial { footnote("Part of this stretch has no person cut-out and stays as recorded.") }
            }
        case .cameraBackground:
            InspectorSection(title: "Behind you") {
                LayerBackdropChoices(selected: edit.background.flatMap(CameraBackground.init(rawValue:)),
                                     selectedImage: edit.backgroundImage,
                                     state: { mode in
                                         LayerPickRules.state(.background(mode), access: layers.access,
                                                              stretch: (edit.start, edit.end), index: layers.sceneIndex,
                                                              duration: max(0, vm.duration - layers.videoStart))
                                     },
                                     choose: { mode, image in
                                         vm.editLayerEdit(id: edit.id) {
                                             $0.background = mode.rawValue
                                             $0.backgroundImage = mode == .image ? image : ""
                                         }
                                     })
                if block.partial { footnote("Part of this stretch has no person cut-out and stays as recorded.") }
                footnote("Cutout and Presenter take the background away themselves, so this does not change them.")
            }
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
        case .cameraPlacement, .screenZoom:
            InspectorSection(title: block.kind == .cameraPlacement ? "Camera moved" : "Screen zoom") {
                footnote(LayerWords.unusedNote)
            }
        }
    }
}
