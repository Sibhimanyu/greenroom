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
    var takeEndRecording: Double { max(LayerEditTimes.minLength, duration - takeCompose.videoStart) }

    /// The crop as the viewer shows it (nil while the crop preview is off).
    var shownCrop: NormRect? {
        guard cropPreviewActive, let crop = cropRect else { return nil }
        return NormRect(x: Double(crop.minX), y: Double(crop.minY), width: Double(crop.width), height: Double(crop.height))
    }

    /// R67: the viewer's picture and its map to the canvas, for a viewer frame of `container` points.
    func viewerSpace(container: CGSize) -> ViewerSpace {
        ViewerSpace(container: container, shown: displayVideoSize, crop: shownCrop, zoom: viewerZoom)
    }

    /// The camera as the viewer needs it at a recording time: the recorded layout with the arrangement and the edits laid over
    /// it, so it is what the picture shows. Nil with the take not drawn from its layers, no camera drawn, or no layout there.
    func cameraInfo(atRecording t: Double, piece: SceneBox = .camera1) -> CameraViewerInfo? {
        guard layerAccess.lanesShown, let source = takeCompose.source,
              let frame = TakeEditRules.frame(at: t, timeline: source.timeline, arrangement: takeCompose.arrangement) else { return nil }
        return CameraViewerInfo.make(layout: frame.layout, piece: piece)
    }

    /// The camera at the playhead. Nil in a joined video (it has no layers).
    var cameraInfo: CameraViewerInfo? {
        guard playhead <= duration else { return nil }
        return cameraInfo(atRecording: LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart))
    }

    /// The layers (the screen and the cameras) at a recording time as the picture draws them: the recorded layout with the
    /// arrangement and the timed edits over it, back to front.
    func layerStates(atRecording t: Double) -> [LayerEditRules.LayerState] {
        guard layerAccess.lanesShown, let source = takeCompose.source,
              let frame = TakeEditRules.frame(at: t, timeline: source.timeline, arrangement: takeCompose.arrangement) else { return [] }
        return LayerEditRules.states(in: frame.layout)
    }

    /// The layers at the playhead. Empty in a joined video.
    var layerStatesAtPlayhead: [LayerEditRules.LayerState] {
        playhead <= duration ? layerStates(atRecording: composeRecordingTime) : []
    }

    var cameraChanges: [CameraChange] { takeCompose.access.isUsable ? CameraChanges.changes(in: takeCompose.edits) : [] }

    /// What the Camera lane draws as diamonds.
    var cameraMarks: [CameraMark] {
        guard layerAccess.lanesShown else { return [] }
        return cameraChanges.map { c in
            CameraMark(id: c.id, time: LayerEditTimes.timeline(c.time, videoStart: takeCompose.videoStart),
                       duration: c.glide ? c.duration : 0, glide: c.glide,
                       value: CameraChanges.accessibilityValue(c, videoStart: takeCompose.videoStart, clock: LaneWords.clock),
                       selected: selectedLayerEditID == c.id, label: "\(boxTitle(c.piece)): moved")
        }
    }

    var selectedCameraChange: CameraChange? {
        selectedLayerEditID.flatMap { takeCompose.edits.edit(id: $0) }.flatMap(CameraChanges.change(from:))
    }

    /// The camera's box just before a recording time (a Glide starts there).
    private func cameraRect(justBefore t: Double, piece: SceneBox = .camera1) -> NormRect? {
        cameraInfo(atRecording: max(0, t - 0.001), piece: piece)?.rect
    }

    // MARK: the camera

    /// A click on a layer in the viewer (or its chip): selected, the keyboard is the viewer's, and the change of that layer in
    /// force at the playhead (if any) is the inspector's page.
    func selectLayer(_ piece: SceneBox) {
        selection = nil
        clearObjectSelections()
        selectedLayer = piece
        viewerHasFocus = true
        let now = LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart)
        selectedLayerEditID = CameraChanges.inForce(at: now, in: takeCompose.edits, piece: piece)?.id
    }

    func selectCameraBox() { selectLayer(selectedLayer ?? .camera1) }

    /// Where a layer is at a recording time, as the picture draws it.
    private func layerRect(_ piece: SceneBox, atRecording t: Double) -> NormRect? {
        layerStates(atRecording: t).first { $0.piece == piece }?.rect
    }

    /// The layer was dragged, resized, nudged or placed: it ends up at `rect` (fractions of the canvas) from the playhead on,
    /// until its next change; with the scope on "For the whole take" it sits there all through. One undo step (`coalesce`: a
    /// burst of nudges is one). Its shape and stacking place stay as they were.
    func commitCameraMove(_ rect: NormRect, piece: SceneBox = .camera1, coalesce: Bool = false, requireMovable: Bool = true) {
        guard layerAccess.isUsable, layerRect(piece, atRecording: composeRecordingTime) != nil else { return }
        let t = LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart)
        if coalesce { pushUndoCoalesced() } else { pushUndo() }
        if !takeCompose.isOn { takeCompose.isOn = true }
        let result = CameraChanges.moving(piece, to: TakeComposeRules.clampedNorm(rect), at: t, scope: takeCompose.moveScope,
                                          glide: lastChangeGlide, from: layerRect(piece, atRecording: max(0, t - 0.001)) ?? rect,
                                          in: takeCompose.edits, takeEnd: takeEndRecording)
        takeCompose.setEdits(result.set)
        selection = nil
        clearObjectSelections()
        selectedLayerEditID = result.id
        selectedLayer = piece
        viewerHasFocus = true
    }

    /// The floating bar: the shape of a layer, from the playhead on or for the whole take.
    func setLayerShape(_ piece: SceneBox, _ shape: LayerShape) {
        guard layerAccess.isUsable, let state = layerStatesAtPlayhead.first(where: { $0.piece == piece }),
              LayerEditRules.allowedShapes(piece, plan: takeCompose.plan).contains(shape) else { return }
        applyLayerStyle(piece, state: state) { CameraChanges.styling(piece, shape: shape.rawValue, rect: state.rect, at: $0, scope: takeCompose.moveScope,
                                                                       from: state.rect, in: takeCompose.edits, takeEnd: takeEndRecording) }
    }

    /// Bring to front, or send to back.
    func stackLayer(_ piece: SceneBox, toFront: Bool) {
        guard layerAccess.isUsable, let state = layerStatesAtPlayhead.first(where: { $0.piece == piece }),
              let source = takeCompose.source,
              let base = source.timeline.layout(at: composeRecordingTime) else { return }
        var explicit: [SceneBox: Int] = [:]
        for p in Set(CameraChanges.changes(in: takeCompose.edits).map(\.piece)) {
            if let n = CameraChanges.inForce(at: composeRecordingTime, in: takeCompose.edits, piece: p)?.stack { explicit[p] = n }
        }
        let stacks = LayerEditRules.stacks(in: base, explicit: explicit)
        let number = LayerEditRules.stack(of: piece, toFront: toFront, among: stacks)
        applyLayerStyle(piece, state: state) { CameraChanges.styling(piece, stack: number, rect: state.rect, at: $0, scope: takeCompose.moveScope,
                                                                       from: state.rect, in: takeCompose.edits, takeEnd: takeEndRecording) }
    }

    private func applyLayerStyle(_ piece: SceneBox, state: LayerEditRules.LayerState,
                                 _ make: (Double) -> (set: LayerEditSet, id: UUID)) {
        let t = LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart)
        pushUndo()
        if !takeCompose.isOn { takeCompose.isOn = true }
        let result = make(t)
        takeCompose.setEdits(result.set)
        selectedLayerEditID = result.id
        selectedLayer = piece
    }

    /// A pre-made layout of the take's own sources: every layer goes to its place at the playhead (or for the whole take, by the
    /// Applies control). One undo step.
    func applyLayoutCard(_ id: String) {
        guard layerAccess.isUsable, let plan = takeCompose.plan else { return }
        let placements = LayerEditRules.placements(layoutID: id, plan: plan)
        guard !placements.isEmpty else { return }
        let t = LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart)
        var current: [SceneBox: NormRect] = [:]
        for s in layerStates(atRecording: max(0, t - 0.001)) { current[s.piece] = s.rect }
        pushUndo()
        if !takeCompose.isOn { takeCompose.isOn = true }
        takeCompose.layoutCardID = id
        takeCompose.setEdits(LayerEditRules.applying(placements, at: t, scope: takeCompose.moveScope, current: current,
                                                     in: takeCompose.edits, takeEnd: takeEndRecording))
    }

    /// The inspector's Jump / Glide and a Glide's length. One undo step per burst.
    func setCameraChangeStyle(id: UUID, glide: Bool, duration: Double) {
        guard let change = takeCompose.edits.edit(id: id).flatMap(CameraChanges.change(from:)) else { return }
        pushUndoCoalesced()
        lastChangeGlide = glide
        let from = change.from ?? cameraRect(justBefore: change.time, piece: change.piece) ?? change.rect
        takeCompose.setEdits(CameraChanges.styled(id: id, glide: glide, duration: duration, from: from, in: takeCompose.edits,
                                             takeEnd: takeEndRecording))
    }

    /// The Place tiles: the change's box moves to a spot of the layout.
    func placeCameraChange(id: UUID, spot: String) {
        guard let change = takeCompose.edits.edit(id: id).flatMap(CameraChanges.change(from:)),
              var info = cameraInfo(atRecording: change.time, piece: change.piece) else { return }
        info.rect = change.rect
        guard let rect = CameraPlace.rect(spot: spot, for: info) else { return }
        pushUndo()
        takeCompose.setEdits(CameraChanges.moved(id: id, to: rect, in: takeCompose.edits, takeEnd: takeEndRecording))
    }

    /// The Size slider.
    func sizeCameraChange(id: UUID, widthFraction: Double) {
        guard let change = takeCompose.edits.edit(id: id).flatMap(CameraChanges.change(from:)),
              var info = cameraInfo(atRecording: change.time, piece: change.piece) else { return }
        info.rect = change.rect
        pushUndoCoalesced()
        takeCompose.setEdits(CameraChanges.moved(id: id, to: CameraPlace.resized(info, widthFraction: widthFraction),
                                            in: takeCompose.edits, takeEnd: takeEndRecording))
    }

    /// "Remove this change": the diamond goes, and the previous change (or the recorded box) runs on.
    func removeCameraChange(id: UUID) {
        guard takeCompose.edits.edit(id: id) != nil else { return }
        pushUndo()
        takeCompose.setEdits(CameraChanges.removing(id: id, from: takeCompose.edits, takeEnd: takeEndRecording))
        if selectedLayerEditID == id { selectedLayerEditID = nil }
        cameraBoxSelected = false
    }

    /// VoiceOver's adjustable action: a little bigger or smaller.
    func resizeCamera(by step: Double) {
        guard let info = cameraInfo else { return }
        commitCameraMove(CameraPlace.resized(info, widthFraction: CameraPlace.sizeValue(info) + step), coalesce: true)
    }

    // MARK: the blur box

    /// R73: a drag of the box (or one of its handles) ended: the edit's region is `region` (fractions of the canvas).
    func commitBlurRegion(id: UUID, region: NormRect, coalesce: Bool = false) {
        guard var edit = takeCompose.edits.edit(id: id), edit.kind == .blurRegion else { return }
        if coalesce { pushUndoCoalesced() } else { pushUndo() }
        edit.region = region
        var set = takeCompose.edits
        set.update(edit)
        takeCompose.setEdits(set)
    }

    // MARK: the keyboard

    private enum NudgeTarget { case layer(SceneBox), blur(UUID) }

    private var nudgeTarget: NudgeTarget? {
        if let piece = selectedLayer, layerStatesAtPlayhead.contains(where: { $0.piece == piece }) { return .layer(piece) }
        if let id = selectedLayerEditID, takeCompose.edits.edit(id: id)?.kind == .blurRegion { return .blur(id) }
        return nil
    }

    /// R74: the viewer has the keyboard and a movable box is selected in it.
    var isNudging: Bool { viewerHasFocus && nudgeTarget != nil && viewerContainerSize.width > 0 }

    /// An arrow key: the selected layer moves 1 pixel of the saved picture (10 with Shift); a blur box 1 viewer point (10).
    func nudgeSelectedBox(dx: Int, dy: Int, big: Bool) {
        let space = viewerSpace(container: viewerContainerSize)
        switch nudgeTarget {
        case .layer(let piece)?:
            guard let state = layerStatesAtPlayhead.first(where: { $0.piece == piece }) else { return }
            commitCameraMove(LayerEditRules.Nudge.moved(state.rect, dx: dx, dy: dy, big: big), piece: piece, coalesce: true)
        case .blur(let id)?:
            guard let region = takeCompose.edits.edit(id: id)?.region else { return }
            let whole = NormRect(x: 0, y: 0, width: 1, height: 1)
            commitBlurRegion(id: id, region: ViewerNudge.moved(region, dx: dx, dy: dy, big: big, space: space, bounds: whole),
                             coalesce: true)
        case nil:
            break
        }
    }

    /// VoiceOver's "Move left" and the like: a step of 10 points, whether or not the viewer has the keyboard.
    func moveCamera(dx: Int, dy: Int) {
        guard let info = cameraInfo, viewerContainerSize.width > 0 else { return }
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
    /// "Active speaker: moved".
    var label = "Camera move"
}
