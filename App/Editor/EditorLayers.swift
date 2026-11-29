//
//  EditorLayers.swift
//  Greenroom
//
//  The editor's view of a take's layers (docs/specs/editor-layers.md R1, R2): whether they can be used,
//  one plain line when they cannot, and the "Edit from layers" switch. The rules are in
//  LayerRecomposeRules.swift; this object gathers the facts off the main thread and holds the answer.
//  The switch is not saved (R2.1): every take opens with it off.
//
import AVFoundation
import Foundation

@MainActor
final class EditorLayers: ObservableObject {
    @Published private(set) var availability: LayerAvailability = .none
    /// R2.1: off every time a take opens.
    @Published var editFromLayers = false {
        didSet { if editFromLayers != oldValue { onChange?() } }
    }

    /// Called after the switch changes.
    var onChange: (() -> Void)?

    /// Stage 3 (R10 to R17): the take's per-layer edits, from `layers-edit.json`. They act only while the switch is on.
    /// The editor's UI changes them through `setEdits`.
    @Published private(set) var edits = LayerEditSet()
    /// One line when the saved edits could not be used (R17.3).
    @Published private(set) var editsNote: String?
    /// Editing facts (P4), read when a take opens: where the take's first picture sits on the MP4's clock (the gap
    /// between the editor's clock and the layers' clock, `LayerEditTimes`), and the scenes the recording went
    /// through (for "no person cut-out here" and the ticks on the Camera lane).
    private(set) var videoStart = 0.0
    private(set) var sceneIndex: LayerSceneIndex?

    /// What the editor's controls see: no layers, not usable, or usable with the switch on or off.
    var access: LayerAccess { LayerAccess(availability, on: editFromLayers) }

    /// Called after the edits changed (the preview's video composition is made again).
    var onEditsChange: (() -> Void)?

    /// R11: what the preview and the export lay over the recorded scenes; `.none` with the switch off.
    var activeOverrides: LayerOverrides {
        guard let source = activeSource else { return .none }
        return edits.overrides(canvas: source.canvas)
    }

    /// Replaces the edit list (an undo or redo passes the older value) and saves it beside the layers. Only
    /// `layers-edit.json` is written; the layer files are never touched (R17.1).
    func setEdits(_ new: LayerEditSet) {
        guard new != edits else { return }
        edits = new
        if let folder = availability.source?.folder { LayerEditStore.save(new, in: folder) }
        onEditsChange?()
    }

    /// R2.3: the layers the editor draws from, or nil (the recording's own picture).
    var activeSource: LayerSource? { editFromLayers ? availability.source : nil }

    /// R1.3: the line shown beside the disabled switch.
    var unavailableLine: String? {
        if case .unavailable(let line) = availability { return line }
        return nil
    }

    func open(take: URL, recordingSize: CGSize) async {
        close()
        let found = await Task.detached(priority: .userInitiated) {
            LayerSourceRules.inspect(take: take, recordingSize: recordingSize)
        }.value
        availability = found
        if let folder = found.source?.folder {
            let loaded = await Task.detached(priority: .userInitiated) { LayerEditStore.load(in: folder) }.value
            edits = loaded.set
            editsNote = loaded.note
            sceneIndex = LayerSceneIndex(events: found.source?.document.events ?? [])
            videoStart = await Self.firstPictureTime(of: take)
            // P4: a take that already has layer edits shows them (the lanes are on), without a rebuild of its own:
            // `load` builds the preview item right after.
            if !loaded.set.isEmpty {
                let previous = onChange
                onChange = nil
                editFromLayers = true
                onChange = previous
            }
        }
#if DEBUG
        // Debug only: GREENROOM_SAMPLE_LAYER_EDITS=1 shows the sample edit set (memory only, never saved).
        if found.isUsable, ProcessInfo.processInfo.environment["GREENROOM_SAMPLE_LAYER_EDITS"] == "1" { edits = .sample }
#endif
    }

    /// Off-screen renders only (scripts/render/editor-p4.sh): shows the editor's layer controls for a take that has no
    /// layer files, by setting what `open(take:)` would have found. Calls no callbacks, writes nothing, never read by the app.
    func stageForRender(_ found: LayerAvailability, on: Bool, edits staged: LayerEditSet = LayerEditSet(),
                        sceneIndex staged_index: LayerSceneIndex? = nil, videoStart start: Double = 0) {
        availability = found
        editFromLayers = on
        edits = staged
        sceneIndex = staged_index
        videoStart = start
    }

    private static func firstPictureTime(of take: URL) async -> Double {
        guard let track = try? await AVURLAsset(url: take).loadTracks(withMediaType: .video).first else { return 0 }
        return await EditComposition.firstVideoTime(of: track)
    }

    func close() {
        let previous = onChange
        onChange = nil
        editFromLayers = false
        onChange = previous
        availability = .none
        edits = LayerEditSet()
        editsNote = nil
        videoStart = 0
        sceneIndex = nil
    }
}
