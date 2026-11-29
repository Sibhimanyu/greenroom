//
//  EditorLayers.swift
//  Greenroom
//
//  The editor's view of a take's layers (docs/specs/editor-layers.md R1, R2): whether they can be used,
//  one plain line when they cannot, and the "Edit from layers" switch. The rules are in
//  LayerRecomposeRules.swift; this object gathers the facts off the main thread and holds the answer.
//  The switch is not saved (R2.1): every take opens with it off.
//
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
    }

    func close() {
        let previous = onChange
        onChange = nil
        editFromLayers = false
        onChange = previous
        availability = .none
    }
}
