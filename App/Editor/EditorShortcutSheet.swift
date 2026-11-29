//
//  EditorShortcutSheet.swift
//
//  The editor's shortcut list (docs/specs/editor-redesign.md R46): opened by ? or the keyboard button in the
//  transport. Every row comes from `EditorShortcuts.rows`, the same table the key tests read, so the sheet cannot
//  name a key the editor does not have. Esc or Return closes it.
//
import SwiftUI

struct EditorShortcutSheet: View {
    var done: () -> Void = {}

    private let left = ["Playing", "Picking", "The page"]
    private let right = ["Editing", "The timeline"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keyboard shortcuts")
                .font(.title3.weight(.bold))
            HStack(alignment: .top, spacing: 32) {
                column(left)
                column(right)
            }
            HStack {
                Text("Keys do nothing while you are typing in a field.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: done)
                    .buttonStyle(EditorButtonStyle(kind: .primary, height: 34))
                    .keyboardShortcut(.defaultAction)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 700)
    }

    private func column(_ groups: [String]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 8) {
                    EditorPanelHeader(title: group)
                    ForEach(EditorShortcuts.rows(in: group), id: \.keys) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            HStack(spacing: 4) {
                                ForEach(row.keys, id: \.self) { KeyCap(text: $0) }
                            }
                            .frame(width: 96, alignment: .leading)
                            Text(row.does)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// One key as a small keycap.
struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .frame(minWidth: 18)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Color.primary.opacity(0.14), lineWidth: 1))
    }
}
