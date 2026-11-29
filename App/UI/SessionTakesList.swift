//
//  SessionTakesList.swift
//  Greenroom
//
//  The Watch page's one "Takes and clips" list (docs/specs/editor-redesign.md
//  R7 to R14): takes in time order, each take's clips nested under it. A click
//  plays a row; double-click the name or press Return to rename it in place,
//  Esc cancels. Plain values and closures, like SessionsContent.swift, so it
//  can be drawn off screen (scripts/render/editor-p0.sh).
//
import SwiftUI

/// What a row's menu can do. Each is optional work for the page to run.
struct TakeRowActions {
    var onPick: (URL) -> Void = { _ in }
    /// The typed name (cleaned by the rules on the way in); empty means the default.
    var onRename: (URL, String) -> Void = { _, _ in }
    var onReveal: (URL) -> Void = { _ in }
    var onTrash: (URL) -> Void = { _ in }
    /// A take with marks: cut its marked clips to files.
    var onExportClips: (URL) -> Void = { _ in }
}

struct SessionTakesList: View {
    let rows: [TakeClipRow]
    var playing: URL?
    /// Takes whose marks can be exported (they have marks not yet cut).
    var exportable: Set<URL> = []
    var actions = TakeRowActions()
    /// Render-only: start with this row's name being edited.
    var initialRenaming: URL?

    @State private var renaming: URL?
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    @FocusState private var listFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(rows) { row in
                    rowView(row)
                }
            }
            .padding(.top, 2)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(phases: .down) { press in
            guard press.modifiers.isEmpty,
                  let key = TakeRename.listKey(keyCode: Self.keyCode(press.key), renaming: renaming != nil) else {
                return .ignored
            }
            switch key {
            case .previous, .next:
                if let target = TakesAndClips.moved(in: rows, from: playing, by: key == .next ? 1 : -1) {
                    actions.onPick(target)
                }
            case .rename:
                guard let playing, let row = rows.first(where: { $0.id == playing }) else { return .ignored }
                begin(row)
            }
            return .handled
        }
        .onAppear { if let initialRenaming, let row = rows.first(where: { $0.id == initialRenaming }) { begin(row) } }
    }

    private static func keyCode(_ key: KeyEquivalent) -> UInt16 {
        switch key {
        case .upArrow: return 126
        case .downArrow: return 125
        case .return: return 36
        default: return 0
        }
    }

    // MARK: Rows

    @ViewBuilder private func rowView(_ row: TakeClipRow) -> some View {
        let on = row.id == playing
        let isClip = row.item.kind == .clip
        HStack(spacing: 0) {
            if row.depth > 0 {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 1.5)
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
            }
            HStack(spacing: 10) {
                Image(systemName: isClip || row.item.editedFrom != nil ? "scissors" : "film")
                    .font(.system(size: 14))
                    .foregroundStyle(on ? Brand.text : Color.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    if renaming == row.id {
                        TextField("Name", text: $draft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, weight: .semibold))
                            .focused($fieldFocused)
                            .onSubmit { commit(row) }
                            .onExitCommand { cancel() }
                            .onChange(of: fieldFocused) { _, focused in
                                if !focused, renaming == row.id { commit(row) }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(Brand.green, lineWidth: 1.5))
                            .accessibilityLabel("Name")
                    } else {
                        Text(row.name)
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { begin(row) })
                    }
                    if let subtitle = row.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let length = row.item.length {
                    Text(SessionDetailRules.clock(length))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(on ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
            .onTapGesture {
                if renaming == nil { actions.onPick(row.id) }
                listFocused = true
            }
        }
        .contextMenu {
            Button("Rename\u{2026}") { begin(row) }
            Button("Show in Finder") { actions.onReveal(row.id) }
            if exportable.contains(row.id) {
                Button("Export marked clips") { actions.onExportClips(row.id) }
            }
            Divider()
            Button("Move to Trash\u{2026}", role: .destructive) { actions.onTrash(row.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(row.item.fileName)
    }

    // MARK: Renaming

    private func begin(_ row: TakeClipRow) {
        draft = TakeRename.initialDraft(shownName: row.name)
        renaming = row.id
        DispatchQueue.main.async { fieldFocused = true }
    }

    private func commit(_ row: TakeClipRow) {
        guard renaming == row.id else { return }
        renaming = nil
        listFocused = true
        if case .set(let name) = TakeRename.commit(draft: draft, current: row.isCustomName ? row.name : nil) {
            actions.onRename(row.id, name ?? "")
        }
    }

    private func cancel() {
        renaming = nil
        listFocused = true
    }
}
