//
//  EditorLayerEdits.swift
//  Greenroom
//
//  The editor's layer edits (P4, docs/specs/editor-redesign.md R55 to R66): range edits on the take's screen and
//  camera layers with no new gesture. A picked stretch gets Hide the camera, Change the shape, Camera background and
//  Blur on the screen; each edit is a `LayerEdit` in `EditorLayers.edits` (saved as `layers-edit.json` by
//  `LayerEditStore`), a block on the Screen or Camera lane, and its own inspector page. Every change goes through
//  `pushUndo` first, so the P0 history keeps one step per change (the edit list is a value in `Snapshot`). The
//  deciding is in LayerEditUIRules.swift.
//
import Foundation
import CoreGraphics

extension EditorViewModel {
    var layerAccess: LayerAccess { layers.access }

    /// An enabled layer edit in a take whose layers are in use: Save has something to save.
    var hasLayerEdits: Bool {
        layers.activeSource != nil && layers.edits.edits.contains { $0.enabled }
    }

    // MARK: the picked stretch

    /// The stretch an action works on, in recording time: the pick; else from the playhead for `defaultLength`
    /// (nil: no stretch without a pick). Nil also when it lies in a joined video.
    func layerStretch(defaultLength: Double? = nil) -> (start: Double, end: Double)? {
        let range: (Double, Double)
        if let selection {
            range = (selection.lowerBound, selection.upperBound)
        } else if let defaultLength {
            range = (playhead, playhead + defaultLength)
        } else {
            return nil
        }
        return LayerEditTimes.recordingRange(start: range.0, end: range.1, takeDuration: duration, videoStart: layers.videoStart)
    }

    /// What an action offers on the picked stretch, and why not (R57).
    func layerActionState(_ action: LayerPickAction, defaultLength: Double? = nil) -> LayerActionState {
        LayerPickRules.state(action, access: layerAccess, stretch: layerStretch(defaultLength: defaultLength),
                             index: layers.sceneIndex, duration: max(0, duration - layers.videoStart))
    }

    // MARK: making and changing edits (each one undo step)

    /// Adds an edit: remembers the state, turns "Edit from layers" on when it is off (the first layer edit needs it),
    /// saves through `LayerEditStore` and selects the new block.
    func addLayerEdit(_ edit: LayerEdit) {
        guard layerAccess.isUsable else { return }
        pushUndo()
        if !layers.editFromLayers { layers.editFromLayers = true }
        var set = layers.edits
        set.add(edit)
        layers.setEdits(set)
        selection = nil
        clearObjectSelections()
        selectedLayerEditID = edit.id
    }

    /// The picked stretch gets this edit (Hide, a shape or a background). The edit is selected afterwards, so its
    /// settings are next to it.
    func applyLayerAction(_ action: LayerPickAction, image: String = "") {
        guard layerActionState(action).enabled, let stretch = layerStretch(),
              let edit = LayerPickRules.edit(for: action, start: stretch.start, end: stretch.end, image: image) else { return }
        addLayerEdit(edit)
    }

    /// H: hides the camera for the picked stretch, or four seconds from the playhead when nothing is picked.
    /// Returns false (and says why) when it cannot.
    @discardableResult
    func hideCameraForPick() -> Bool {
        let state = layerActionState(.hideCamera, defaultLength: LayerPickRules.defaultLength)
        guard state.enabled, let stretch = layerStretch(defaultLength: LayerPickRules.defaultLength) else {
            errorMessage = state.reason ?? LayerPickRules.joinedReason
            return false
        }
        addLayerEdit(.hideCamera(start: stretch.start, end: stretch.end))
        return true
    }

    /// Shift-B on a take with editable layers, or the inspector's row: draw a box on the picture, applied to the
    /// SCREEN layer (`placeLayerBlur`).
    func beginScreenBlur() {
        let state = layerActionState(.blurScreen, defaultLength: LayerPickRules.defaultLength)
        guard state.enabled else { errorMessage = state.reason; return }
        isCropping = false
        pendingAnnotationKind = .blur
        pendingLayerBlur = true
        redrawLayerBlurID = nil
    }

    /// Draw the selected blur's box again: the next box replaces its region.
    func redrawSelectedLayerBlur() {
        guard let id = selectedLayerEditID, layers.edits.edit(id: id)?.kind == .blurRegion else { return }
        isCropping = false
        pendingAnnotationKind = .blur
        pendingLayerBlur = true
        redrawLayerBlurID = id
    }

    /// The box the placement overlay drew (fractions of the picture, top-left): a new screen blur over the stretch, or
    /// the new region of the one being redrawn.
    func placeLayerBlur(rect: CGRect) {
        let again = redrawLayerBlurID
        pendingAnnotationKind = nil
        pendingLayerBlur = false
        redrawLayerBlurID = nil
        let box = rect.standardized
        guard box.width > 0.01, box.height > 0.01 else { return }
        // The overlay reports fractions of the picture as shown; with the crop on that is part of the canvas.
        let region = ViewerSpace.region(fromShown: box, crop: shownCrop)
        if let again, layers.edits.edit(id: again) != nil {
            pushUndo()
            mutateLayerEdit(id: again) { $0.region = region }
            selectedLayerEditID = again
            return
        }
        guard let stretch = layerStretch(defaultLength: LayerPickRules.defaultLength) else { return }
        addLayerEdit(LayerPickRules.blurEdit(region: region, start: stretch.start, end: stretch.end))
    }

    func selectLayerEdit(id: UUID) {
        selection = nil
        clearObjectSelections()
        selectedLayerEditID = id
        // A diamond on the Camera lane: the playhead goes to it and the camera shows its ring in the viewer.
        if let change = layers.edits.edit(id: id).flatMap(CameraChanges.change(from:)) {
            cameraBoxSelected = true
            seek(to: LayerEditTimes.timeline(change.time, videoStart: layers.videoStart))
        }
    }

    /// An inspector control that changes a value many times (the strength, a tile): one undo step per burst.
    func editLayerEdit(id: UUID, _ change: (inout LayerEdit) -> Void) {
        guard layers.edits.edit(id: id) != nil else { return }
        pushUndoCoalesced()
        mutateLayerEdit(id: id, change)
    }

    /// Moves or resizes an edit on the editor's clock. The lane pushes undo once at the start of a drag; the
    /// inspector's time fields call `commitLayerEditRange`.
    func setLayerEditRange(id: UUID, start: Double, end: Double) {
        let range = LayerEditTimes.clamped(start: start, end: end, takeDuration: duration, videoStart: layers.videoStart)
        mutateLayerEdit(id: id) { edit in
            // A placement or zoom keeps its stops where they are in time relative to the edit.
            let shift = range.start - edit.start
            if edit.kind == .cameraPlacement || edit.kind == .screenZoom {
                edit.keyframes = edit.keyframes.map { RectKeyframe(t: $0.t + shift, rect: $0.rect) }
            }
            edit.start = range.start
            edit.end = range.end
        }
    }

    func commitLayerEditRange(id: UUID, start: Double, end: Double) {
        guard layers.edits.edit(id: id) != nil else { return }
        pushUndo()
        setLayerEditRange(id: id, start: start, end: end)
    }

    func removeLayerEdit(id: UUID) {
        guard layers.edits.edit(id: id) != nil else { return }
        pushUndo()
        var set = layers.edits
        set.remove(id: id)
        layers.setEdits(set)
        if selectedLayerEditID == id { selectedLayerEditID = nil }
    }

    private func mutateLayerEdit(id: UUID, _ change: (inout LayerEdit) -> Void) {
        guard var edit = layers.edits.edit(id: id) else { return }
        change(&edit)
        var set = layers.edits
        set.update(edit)
        layers.setEdits(set)
    }

    // MARK: what the lanes draw

    /// Every layer edit as a block on its lane, in the editor's clock.
    var layerBlocks: [LayerBlock] {
        guard layerAccess.lanesShown else { return [] }
        return LayerBlocks.blocks(from: layers.edits, videoStart: layers.videoStart, index: layers.sceneIndex,
                                  duration: max(0, duration - layers.videoStart),
                                  cuts: cuts.map { (start: $0.start, end: $0.end) }, trimStart: trimStart, trimEnd: trimEnd)
    }

    var layerRecordedChanges: [Double] {
        layerAccess.lanesShown
            ? LayerBlocks.recordedChanges(index: layers.sceneIndex, videoStart: layers.videoStart, takeDuration: duration) : []
    }

    var selectedLayerEdit: LayerEdit? { selectedLayerEditID.flatMap { layers.edits.edit(id: $0) } }
}
