//
//  FollowPanel.swift
//  Greenroom
//
//  The Follow person switch of the inspector (docs/specs/editor-layers.md R20, R26): a plain view of a `FollowState`, so the
//  off-screen render (scripts/render/editor-follow.sh) can draw every state without the editor. The wiring is `FollowSection`
//  in EditorFollow.swift.
//
import SwiftUI

// MARK: - The panel

/// The Follow person switch and what is happening, as plain values: the inspector's section (and the off-screen render).
struct FollowPanel: View {
    let state: FollowState
    /// Why it cannot be switched on, or nil.
    var reason: String?
    var onToggle: (Bool) -> Void
    var onCancel: () -> Void

    var body: some View {
        InspectorSection(title: FollowWords.section) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(FollowWords.title).font(.system(size: 13, weight: .medium))
                        Text(FollowWords.detail(state)).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle(FollowWords.title, isOn: Binding(get: { FollowWords.isOn(state) }, set: onToggle))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .unavailable(because: reason)
                }
                if case .analysing(let p) = state {
                    ProgressView(value: min(max(p, 0), 1)).tint(Brand.green)
                        .accessibilityLabel("Following")
                }
                if FollowWords.canCancel(state) {
                    Button("Cancel", action: onCancel).controlSize(.small)
                }
                if let reason {
                    Text(reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if case .off = state {
                    Text(FollowWords.hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if case .onWithGaps = state {
                    Text(FollowWords.lost).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

