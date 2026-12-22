//
//  LabShortcutsView.swift
//
//  Help ▸ Keyboard Shortcuts (⌘/): a small window over `LabShortcuts`, two columns of keys grouped by where they work.
//  A window, not a sheet, so it can be opened from any window and left beside the work. Esc closes it.
//
import SwiftUI

struct LabShortcutsView: View {
    static let windowID = "shortcuts"
    static let width: CGFloat = 760

    @ObservedObject var names = LabTagNames.shared
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            column([.everywhere, .recording, .grid, .fullScreen])
            column([.machine, .drawing, .player])
        }
        .padding(24)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { dismissWindow(id: Self.windowID) }
    }

    private func column(_ groups: [LabShortcutGroup]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(groups, id: \.self, content: section)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func section(_ group: LabShortcutGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group.rawValue).font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, group.note == nil ? 4 : 2)
            if let note = group.note {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
            }
            ForEach(LabShortcuts.rows(group)) { row($0) }
        }
    }

    private func row(_ shortcut: LabShortcut) -> some View {
        let title = title(shortcut)
        return HStack(spacing: 12) {
            Text(title).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            caps(shortcut)
        }
        .padding(.vertical, 2)
        .frame(minHeight: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(shortcut.spokenKeys)")
    }

    /// The observer's own tag names.
    private func title(_ shortcut: LabShortcut) -> String {
        guard shortcut.id == LabShortcuts.tags.id else { return shortcut.title }
        return "Tag: " + LabTag.named.map(names.name).joined(separator: ", ")
    }

    /// Arrows and the number keys sit side by side; two ways to do one thing are joined by "or".
    private func caps(_ shortcut: LabShortcut) -> some View {
        let together = shortcut.chords.count > 2
        let shift = together && shortcut.chords.allSatisfy { $0.modifiers == [.shift] }
        let chords = shift ? shortcut.chords.map { LabChord(key: $0.key) } : shortcut.chords
        return HStack(spacing: 4) {
            if shortcut.hold { word("hold") }
            if shift { cap("\u{21E7}") }
            ForEach(Array(chords.enumerated()), id: \.offset) { i, chord in
                if i > 0 && !together { word("or") }
                cap(chord.cap)
            }
        }
        .fixedSize()
    }

    private func word(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }

    private func cap(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}
