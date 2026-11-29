//
//  EditorViewerDirect.swift
//  Greenroom
//
//  The editor's direct manipulation in the viewer (P5, docs/specs/editor-redesign.md R67 to R76): the camera bubble and
//  a selected blur box dragged on the picture. A camera drag makes a CAMERA CHANGE at the playhead (a diamond on the
//  Camera lane: a `cameraPlacement` `LayerEdit` with keyframes, `CameraChanges`); a blur drag changes the edit's region.
//  Each drag is one undo step (the view commits once, on release); a key nudge or a slider burst coalesces. The
//  deciding is in ViewerDirectRules.swift.
//
import CoreGraphics
import Foundation

extension EditorViewModel {
    // MARK: where things are

    /// The take's end on the recording clock (a camera change lasts at most until then).
    var takeEndRecording: Double { max(LayerEditTimes.minLength, duration - layers.videoStart) }

    /// The crop as the viewer shows it (nil while the crop preview is off).
    var shownCrop: NormRect? {
        guard cropPreviewActive, let crop = cropRect else { return nil }
        return NormRect(x: Double(crop.minX), y: Double(crop.minY), width: Double(crop.width), height: Double(crop.height))
    }

    /// R67: the viewer's picture and its map to the canvas, for a viewer frame of `container` points.
    func viewerSpace(container: CGSize) -> ViewerSpace {
        ViewerSpace(container: container, shown: displayVideoSize, crop: shownCrop)
    }

    /// The camera as the viewer needs it at a recording time: the recorded scene with the edits laid over it, so it is
    /// what the picture shows. Nil with no layers in use, no camera drawn, or no scene there.
    func cameraInfo(atRecording t: Double) -> CameraViewerInfo? {
        guard layerAccess.lanesShown, let source = layers.activeSource, let index = layers.sceneIndex,
              let recorded = index.scene(forFrameAt: t) else { return nil }
        let resolved = layers.activeOverrides.resolve(recorded, at: t).scene
        let screen = recorded.screenSourceSize.map { CGSize(width: $0.width, height: $0.height) }
        return CameraViewerInfo.make(scene: resolved, screenSize: screen, canvas: source.canvas)
    }

    /// The camera at the playhead. Nil in a joined video (it has no layers).
    var cameraInfo: CameraViewerInfo? {
        guard playhead <= duration else { return nil }
        return cameraInfo(atRecording: LayerEditTimes.recording(playhead, videoStart: layers.videoStart))
    }

    var cameraChanges: [CameraChange] { layers.access.isUsable ? CameraChanges.changes(in: layers.edits) : [] }

    /// What the Camera lane draws as diamonds.
    var cameraMarks: [CameraMark] {
        guard layerAccess.lanesShown else { return [] }
        return cameraChanges.map { c in
            CameraMark(id: c.id, time: LayerEditTimes.timeline(c.time, videoStart: layers.videoStart),
                       duration: c.glide ? c.duration : 0, glide: c.glide,
                       value: CameraChanges.accessibilityValue(c, videoStart: layers.videoStart, clock: LaneWords.clock),
                       selected: selectedLayerEditID == c.id)
        }
    }

    var selectedCameraChange: CameraChange? {
        selectedLayerEditID.flatMap { layers.edits.edit(id: $0) }.flatMap(CameraChanges.change(from:))
    }

    /// The camera's box just before a recording time (a Glide starts there).
    private func cameraRect(justBefore t: Double) -> NormRect? {
        cameraInfo(atRecording: max(0, t - 0.001))?.rect
    }

    // MARK: the camera

    /// A click on the camera in the viewer: selected, the keyboard is the viewer's, and the camera change in force at
    /// the playhead (if any) is the inspector's page.
    func selectCameraBox() {
        selection = nil
        clearObjectSelections()
        cameraBoxSelected = true
        viewerHasFocus = true
        let now = LayerEditTimes.recording(playhead, videoStart: layers.videoStart)
        selectedLayerEditID = CameraChanges.inForce(at: now, in: layers.edits)?.id
    }

    /// R71: the camera was dragged, resized, nudged or placed: it ends up at `rect` (fractions of the canvas) from the
    /// playhead on. One undo step (`coalesce`: a burst of nudges is one).
    func commitCameraMove(_ rect: NormRect, coalesce: Bool = false) {
        guard layerAccess.isUsable, let info = cameraInfo, info.movable else { return }
        let t = LayerEditTimes.recording(playhead, videoStart: layers.videoStart)
        if coalesce { pushUndoCoalesced() } else { pushUndo() }
        if !layers.editFromLayers { layers.editFromLayers = true }
        let result = CameraChanges.placing(rect, at: t, glide: lastChangeGlide, from: cameraRect(justBefore: t) ?? info.rect,
                                           in: layers.edits, takeEnd: takeEndRecording)
        layers.setEdits(result.set)
        selection = nil
        clearObjectSelections()
        selectedLayerEditID = result.id
        cameraBoxSelected = true
        viewerHasFocus = true
    }

    /// The inspector's Jump / Glide and a Glide's length. One undo step per burst.
    func setCameraChangeStyle(id: UUID, glide: Bool, duration: Double) {
        guard let change = layers.edits.edit(id: id).flatMap(CameraChanges.change(from:)) else { return }
        pushUndoCoalesced()
        lastChangeGlide = glide
        let from = change.from ?? cameraRect(justBefore: change.time) ?? change.rect
        layers.setEdits(CameraChanges.styled(id: id, glide: glide, duration: duration, from: from, in: layers.edits,
                                             takeEnd: takeEndRecording))
    }

    /// The Place tiles: the change's box moves to a spot of the layout.
    func placeCameraChange(id: UUID, spot: String) {
        guard let change = layers.edits.edit(id: id).flatMap(CameraChanges.change(from:)),
              var info = cameraInfo(atRecording: change.time) else { return }
        info.rect = change.rect
        guard let rect = CameraPlace.rect(spot: spot, for: info) else { return }
        pushUndo()
        layers.setEdits(CameraChanges.moved(id: id, to: rect, in: layers.edits, takeEnd: takeEndRecording))
    }

    /// The Size slider.
    func sizeCameraChange(id: UUID, widthFraction: Double) {
        guard let change = layers.edits.edit(id: id).flatMap(CameraChanges.change(from:)),
              var info = cameraInfo(atRecording: change.time) else { return }
        info.rect = change.rect
        pushUndoCoalesced()
        layers.setEdits(CameraChanges.moved(id: id, to: CameraPlace.resized(info, widthFraction: widthFraction),
                                            in: layers.edits, takeEnd: takeEndRecording))
    }

    /// "Remove this change": the diamond goes, and the previous change (or the recorded box) runs on.
    func removeCameraChange(id: UUID) {
        guard layers.edits.edit(id: id) != nil else { return }
        pushUndo()
        layers.setEdits(CameraChanges.removing(id: id, from: layers.edits, takeEnd: takeEndRecording))
        if selectedLayerEditID == id { selectedLayerEditID = nil }
        cameraBoxSelected = false
    }

    /// VoiceOver's adjustable action: a little bigger or smaller.
    func resizeCamera(by step: Double) {
        guard let info = cameraInfo, info.movable else { return }
        commitCameraMove(CameraPlace.resized(info, widthFraction: CameraPlace.sizeValue(info) + step), coalesce: true)
    }

    // MARK: the blur box

    /// R73: a drag of the box (or one of its handles) ended: the edit's region is `region` (fractions of the canvas).
    func commitBlurRegion(id: UUID, region: NormRect, coalesce: Bool = false) {
        guard var edit = layers.edits.edit(id: id), edit.kind == .blurRegion else { return }
        if coalesce { pushUndoCoalesced() } else { pushUndo() }
        edit.region = region
        var set = layers.edits
        set.update(edit)
        layers.setEdits(set)
    }

    // MARK: the keyboard

    private enum NudgeTarget { case camera, blur(UUID) }

    private var nudgeTarget: NudgeTarget? {
        if cameraBoxSelected, let info = cameraInfo, info.movable { return .camera }
        if let id = selectedLayerEditID, layers.edits.edit(id: id)?.kind == .blurRegion { return .blur(id) }
        return nil
    }

    /// R74: the viewer has the keyboard and a movable box is selected in it.
    var isNudging: Bool { viewerHasFocus && nudgeTarget != nil && viewerContainerSize.width > 0 }

    /// An arrow key (R74): the selected camera or blur box moves 1 viewer point, 10 with Shift.
    func nudgeSelectedBox(dx: Int, dy: Int, big: Bool) {
        let space = viewerSpace(container: viewerContainerSize)
        switch nudgeTarget {
        case .camera?:
            guard let info = cameraInfo else { return }
            commitCameraMove(ViewerNudge.moved(info.rect, dx: dx, dy: dy, big: big, space: space, bounds: info.bounds,
                                               cutout: info.cutout), coalesce: true)
        case .blur(let id)?:
            guard let region = layers.edits.edit(id: id)?.region else { return }
            let whole = NormRect(x: 0, y: 0, width: 1, height: 1)
            commitBlurRegion(id: id, region: ViewerNudge.moved(region, dx: dx, dy: dy, big: big, space: space, bounds: whole),
                             coalesce: true)
        case nil:
            break
        }
    }

    /// VoiceOver's "Move left" and the like: a step of 10 points, whether or not the viewer has the keyboard.
    func moveCamera(dx: Int, dy: Int) {
        guard let info = cameraInfo, info.movable, viewerContainerSize.width > 0 else { return }
        let space = viewerSpace(container: viewerContainerSize)
        commitCameraMove(ViewerNudge.moved(info.rect, dx: dx, dy: dy, big: true, space: space, bounds: info.bounds,
                                           cutout: info.cutout), coalesce: true)
    }
}

/// A diamond on the Camera lane.
struct CameraMark: Identifiable, Equatable {
    var id: UUID
    /// Timeline time.
    var time: Double
    /// A Glide's length in seconds (0 for a Jump), drawn as a short tail.
    var duration: Double
    var glide: Bool
    var value: String
    var selected: Bool
}
