//
//  EditorLayerEdits.swift
//  Greenroom
//
//  The editor's timed edits (P4, docs/specs/editor-redesign.md R55 to R66): range edits on the take's screen and
//  camera layers with no new gesture. A picked stretch gets Hide the camera, Blur on the screen and Zoom into the screen;
//  each edit is a `LayerEdit` in `EditorTakeCompose.edits` (inside the take's arrangement, saved beside the take), a block on
//  the Screen or Camera lane, and its own inspector page. Every change goes through
//  `pushUndo` first, so the P0 history keeps one step per change (the edit list is a value in `Snapshot`). The
//  deciding is in LayerEditUIRules.swift.
//
import Foundation
import CoreGraphics

extension EditorViewModel {
    var layerAccess: LayerAccess { takeCompose.access }

    /// An enabled layer edit in a take whose layers are in use: Save has something to save.
    var hasLayerEdits: Bool {
        takeCompose.activeSource != nil && takeCompose.edits.edits.contains { $0.enabled }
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
        return LayerEditTimes.recordingRange(start: range.0, end: range.1, takeDuration: duration, videoStart: takeCompose.videoStart)
    }

    /// What an action offers on the picked stretch, and why not (R57).
    func layerActionState(_ action: LayerPickAction, defaultLength: Double? = nil) -> LayerActionState {
        LayerPickRules.state(action, access: layerAccess, plan: takeCompose.plan, stretch: layerStretch(defaultLength: defaultLength))
    }

    // MARK: making and changing edits (each one undo step)

    /// Adds an edit: remembers the state, turns "Edit from layers" on when it is off (the first layer edit needs it),
    /// saves with the arrangement and selects the new block.
    func addLayerEdit(_ edit: LayerEdit) {
        guard layerAccess.isUsable else { return }
        pushUndo()
        if !takeCompose.isOn { takeCompose.isOn = true }
        var set = takeCompose.edits
        set.add(edit)
        takeCompose.setEdits(set)
        selection = nil
        clearObjectSelections()
        selectedLayerEditID = edit.id
    }

    /// The picked stretch gets this edit (Hide the camera, Zoom into the screen). The edit is selected afterwards, so its
    /// settings are next to it.
    func applyLayerAction(_ action: LayerPickAction) {
        guard layerActionState(action).enabled, let stretch = layerStretch(),
              let edit = LayerPickRules.edit(for: action, start: stretch.start, end: stretch.end) else { return }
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
        guard let id = selectedLayerEditID, takeCompose.edits.edit(id: id)?.kind == .blurRegion else { return }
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
        if let again, takeCompose.edits.edit(id: again) != nil {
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
        guard let edit = takeCompose.edits.edit(id: id) else { return }
        // A diamond on the Camera lane: the playhead goes to it and its box shows its ring in the viewer.
        if let change = CameraChanges.change(from: edit) {
            selectedLayer = change.piece
            seek(to: LayerEditTimes.timeline(change.time, videoStart: takeCompose.videoStart))
        } else if edit.kind == .hideBox || edit.kind == .showInBox || edit.kind == .leaveOut {
            // A change of a box: the box is selected and the playhead is where the change shows.
            selectedLayer = edit.target
            if !(edit.start..<edit.end).contains(composeRecordingTime) {
                seek(to: LayerEditTimes.timeline(edit.start, videoStart: takeCompose.videoStart))
            }
        }
    }

    /// An inspector control that changes a value many times (the strength, a tile): one undo step per burst.
    func editLayerEdit(id: UUID, _ change: (inout LayerEdit) -> Void) {
        guard takeCompose.edits.edit(id: id) != nil else { return }
        pushUndoCoalesced()
        mutateLayerEdit(id: id, change)
    }

    /// Moves or resizes an edit on the editor's clock. The lane pushes undo once at the start of a drag; the
    /// inspector's time fields call `commitLayerEditRange`.
    func setLayerEditRange(id: UUID, start: Double, end: Double) {
        let range = LayerEditTimes.clamped(start: start, end: end, takeDuration: duration, videoStart: takeCompose.videoStart)
        mutateLayerEdit(id: id) { edit in
            // A placement or zoom keeps its stops where they are in time relative to the edit.
            let shift = range.start - edit.start
            if edit.kind.isPlacement || edit.kind == .screenZoom {
                edit.keyframes = edit.keyframes.map { RectKeyframe(t: $0.t + shift, rect: $0.rect) }
            }
            edit.start = range.start
            edit.end = range.end
        }
    }

    func commitLayerEditRange(id: UUID, start: Double, end: Double) {
        guard takeCompose.edits.edit(id: id) != nil else { return }
        pushUndo()
        setLayerEditRange(id: id, start: start, end: end)
    }

    func removeLayerEdit(id: UUID) {
        guard takeCompose.edits.edit(id: id) != nil else { return }
        pushUndo()
        var set = takeCompose.edits
        set.remove(id: id)
        takeCompose.setEdits(set)
        if selectedLayerEditID == id { selectedLayerEditID = nil }
    }

    private func mutateLayerEdit(id: UUID, _ change: (inout LayerEdit) -> Void) {
        guard var edit = takeCompose.edits.edit(id: id) else { return }
        change(&edit)
        var set = takeCompose.edits
        set.update(edit)
        takeCompose.setEdits(set)
    }

    // MARK: what the lanes draw

    /// Every layer edit as a block on its lane, in the editor's clock.
    var layerBlocks: [LayerBlock] {
        guard layerAccess.lanesShown else { return [] }
        return LayerBlocks.blocks(from: takeCompose.edits, videoStart: takeCompose.videoStart,
                                  cuts: cuts.map { (start: $0.start, end: $0.end) }, trimStart: trimStart, trimEnd: trimEnd,
                                  meeting: isMeetingTake, names: takeCompose.names)
    }

    var layerRecordedChanges: [Double] {
        layerAccess.lanesShown
            ? LayerBlocks.recordedChanges(index: takeCompose.sceneIndex, videoStart: takeCompose.videoStart, takeDuration: duration) : []
    }

    var selectedLayerEdit: LayerEdit? { selectedLayerEditID.flatMap { takeCompose.edits.edit(id: $0) } }
}
