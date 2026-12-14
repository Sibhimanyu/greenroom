//
//  SessionMoments.swift
//
//  The note box under the watch page's Timeline: adding a note while watching, stamped where the
//  picture was when the first character was typed. (The list itself is SessionTimelinePanel.swift;
//  it replaced the Notes tab's list, docs/specs/studio-recording.md R63.)
//
import SwiftUI

/// Adding a note while watching: stamped where the picture was when the first
/// character was typed, not when Return was pressed.
struct SessionNoteComposer: View {
    let enabled: Bool
    let placeholder: String
    let notePosition: () -> Int
    let onAdd: (String, Int) -> Void

    @State private var draft = ""
    @State private var draftAtMs: Int?
    @FocusState private var focused: Bool

    private var isEmpty: Bool { draft.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(SessionDetailRules.clock(Double(draftAtMs ?? notePosition()) / 1000))
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Brand.text))
                .frame(width: 44, alignment: .leading)
            TextField(placeholder, text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(1...4)
                .focused($focused)
                .disabled(!enabled)
                .onChange(of: draft) { old, new in
                    let wasEmpty = old.trimmingCharacters(in: .whitespaces).isEmpty
                    let nowEmpty = new.trimmingCharacters(in: .whitespaces).isEmpty
                    if wasEmpty && !nowEmpty { draftAtMs = notePosition() } else if nowEmpty { draftAtMs = nil }
                }
                .onSubmit(commit)
            Button("Add", action: commit)
                .controlSize(.small)
                .disabled(isEmpty || !enabled)
        }
        .padding(.top, 10)
    }

    private func commit() {
        guard !isEmpty else { return }
        onAdd(draft, draftAtMs ?? notePosition())
        draft = ""
        draftAtMs = nil
        focused = true
    }
}
