//
//  EditorLayersView.swift
//  Greenroom
//
//  The Layers row under the editor's timeline (docs/specs/editor-layers.md R1, R2): one switch,
//  "Edit from layers", and one plain line when the take's layers cannot be used. Nothing when the take
//  saved no layers.
//
import SwiftUI

struct EditorLayersSection: View {
    @ObservedObject var layers: EditorLayers

    var body: some View {
        if layers.availability != .none {
            EditorLayersContent(usable: layers.availability.isUsable, line: layers.unavailableLine,
                                isOn: $layers.editFromLayers)
        }
    }
}

/// The row from plain values, so it can be drawn off screen in each state.
struct EditorLayersContent: View {
    let usable: Bool
    let line: String?
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Edit from layers", isOn: Binding(get: { usable && isOn }, set: { isOn = $0 }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!usable)
                .help("On: the picture is drawn again from the screen and camera files saved with this take. Off: the recording's own picture.")
            if let line {
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
