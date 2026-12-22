//
//  EditorSceneBox.swift
//  Greenroom
//
//  The editor model's side of the boxes of a scene (docs/specs/studio-recording.md R148.10, R148.11): what a box is called, who
//  is in it at the playhead, and the three changes that are not a move (hide it, show someone else, leave people out). Each is
//  one undo step through `pushUndo`, like every layer edit. The deciding is `SceneBoxEdits` and `SceneBoxWords`.
//
import Foundation

extension EditorViewModel {
    var isMeetingTake: Bool { takeCompose.plan?.meeting == true }

    func boxTitle(_ box: SceneBox) -> String { box.title(meeting: isMeetingTake, names: takeCompose.names) }

    /// The recorded layout at the playhead, before any edit.
    private var recordedLayout: ProgramLayoutSnapshot? {
        guard layerAccess.lanesShown, playhead <= duration else { return nil }
        return takeCompose.source?.timeline.layout(at: composeRecordingTime)
    }

    /// The boxes the scene at the playhead has, hidden ones too, back to front.
    var sceneBoxesAtPlayhead: [SceneBox] {
        var seen: Set<SceneBox> = []
        return (recordedLayout?.boxes ?? []).compactMap(SceneBox.of).filter { seen.insert($0).inserted }
    }

    /// The box the inspector's box controls are about: the selected one, while the scene at the playhead has it.
    var selectedSceneBox: SceneBox? {
        selectedLayer.flatMap { sceneBoxesAtPlayhead.contains($0) ? $0 : nil }
    }

    // MARK: what a box has now

    func boxIsHidden(_ box: SceneBox) -> Bool {
        SceneBoxEdits.current(.hideBox, box, at: composeRecordingTime, in: takeCompose.edits) != nil
    }

    func boxShows(_ box: SceneBox) -> String? {
        SceneBoxEdits.current(.showInBox, box, at: composeRecordingTime, in: takeCompose.edits)?.show
    }

    func showChoices(_ box: SceneBox) -> [SceneShowChoice] {
        guard let plan = takeCompose.plan, plan.meeting, box.holdsOnePerson else { return [] }
        return SceneBoxWords.showChoices(plan: plan, presence: takeCompose.presence, names: takeCompose.names,
                                         at: composeRecordingTime, current: boxShows(box),
                                         youOn: SceneBoxWords.ownerHasPicture(takeCompose.sceneIndex, at: composeRecordingTime))
    }

    private var leftOut: [String] {
        SceneBoxEdits.current(.leaveOut, .everyone, at: composeRecordingTime, in: takeCompose.edits)?.left ?? []
    }

    var everyoneRows: [SceneEveryoneRow] {
        guard isMeetingTake, let box = recordedLayout?.boxes.first(where: { SceneBox.of($0) == .everyone }) else { return [] }
        return SceneBoxWords.everyoneRows(recorded: box.sources, left: leftOut, names: takeCompose.names)
    }

    // MARK: changing it (each one undo step)

    func setBoxShows(_ box: SceneBox, _ who: String?) {
        applyBoxEdit(box) { set, t in
            SceneBoxEdits.show(who, in: box, at: t, scope: takeCompose.moveScope, set: set, takeEnd: takeEndRecording).set
        }
    }

    func setBoxHidden(_ box: SceneBox, _ hidden: Bool) {
        applyBoxEdit(box) { set, t in
            SceneBoxEdits.hide(hidden, box, at: t, scope: takeCompose.moveScope, set: set, takeEnd: takeEndRecording).set
        }
    }

    func setPerson(_ who: String, inEveryone shown: Bool) {
        var left = Set(leftOut)
        if shown { left.remove(who) } else { left.insert(who) }
        applyBoxEdit(.everyone) { set, t in
            SceneBoxEdits.leaveOut(left.sorted(), at: t, scope: takeCompose.moveScope, set: set, takeEnd: takeEndRecording).set
        }
    }

    private func applyBoxEdit(_ box: SceneBox, _ make: (LayerEditSet, Double) -> LayerEditSet) {
        guard layerAccess.isUsable else { return }
        let next = make(takeCompose.edits, composeRecordingTime)
        guard next != takeCompose.edits else { return }
        pushUndo()
        if !takeCompose.isOn { takeCompose.isOn = true }
        takeCompose.setEdits(next)
        if let id = selectedLayerEditID, next.edit(id: id) == nil { selectedLayerEditID = nil }
        selectedLayer = box
    }

    // MARK: the list of edits

    /// The box changes for the "Edits" list, in the order they happen. A take with no meeting lists only the new kinds: its
    /// camera moves are on the lane, as before.
    var boxEditRows: [(id: UUID, icon: String, title: String, detail: String)] {
        guard layerAccess.lanesShown else { return [] }
        let listed = takeCompose.edits.edits.filter {
            switch $0.kind {
            case .boxPlacement, .hideBox, .showInBox, .leaveOut: return true
            case .cameraPlacement: return isMeetingTake
            case .hideCamera, .blurRegion, .screenZoom, .followPerson: return false
            }
        }
        return listed.sorted { $0.start < $1.start }.map { edit in
            let start = LayerEditTimes.timeline(edit.start, videoStart: takeCompose.videoStart)
            let end = LayerEditTimes.timeline(min(edit.end, takeEndRecording), videoStart: takeCompose.videoStart)
            return (edit.id, edit.kind.symbol, SceneBoxWords.label(edit, meeting: isMeetingTake, names: takeCompose.names),
                    InspectorRules.rangeLine(start, end))
        }
    }

    /// Delete from the list: a move goes the way a diamond does, a block the way a block does.
    func removeBoxEdit(id: UUID) {
        if takeCompose.edits.edit(id: id)?.kind.isPlacement == true { removeCameraChange(id: id) } else { removeLayerEdit(id: id) }
    }
}

extension LayerEditKind {
    /// One picture per kind, the same on the lane and in the edits list.
    var symbol: String {
        switch self {
        case .hideCamera, .hideBox: VisibilitySymbol.everyoneSees(false).name
        case .cameraPlacement, .boxPlacement: "arrow.up.left.and.arrow.down.right"
        case .blurRegion: VisibilitySymbol.blur.name
        case .screenZoom: "plus.magnifyingglass"
        case .followPerson: "figure.walk"
        case .showInBox: "person.crop.rectangle"
        case .leaveOut: "person.2.slash"
        }
    }
}
