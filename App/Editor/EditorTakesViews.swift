//
//  EditorTakesViews.swift
//  Greenroom
//
//  The views for takes and clips in the editor (docs/specs/editor-redesign.md P6, mockups m9 and m10): the
//  take switcher under the title, the "Add a take..." list, the joined take's page ("In this edit", "What
//  this take has", Take out of this edit), a marked clip's page and "Mark as a clip" on a picked stretch.
//  The deciding is in TakeJoinRules.swift; the actions are EditorViewModel's (EditorTakes.swift).
//
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The take switcher (R77, R78)

/// The line under the title while editing. With more than one take it is a button that opens the list of the
/// session's takes below it; picking one opens it (asking first when edits would be lost).
struct EditorTakeSwitcher: View {
    let line: String
    let rows: [TakeSwitch.Row]
    var onPick: (URL) -> Void = { _ in }
    @State private var open = false

    var body: some View {
        if TakeSwitch.offersSwitch(takeCount: rows.count) {
            Button { open.toggle() } label: {
                HStack(spacing: 3) {
                    Text(line).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Edit another take of this session")
            .accessibilityLabel("Take")
            .accessibilityValue(line)
            .accessibilityHint("Opens the list of this session's takes")
            .greenroomPopover(isPresented: $open) {
                TakeSwitcherList(rows: rows) { url in
                    open = false
                    onPick(url)
                }
            }
        } else {
            Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// The switcher's list: each take with its name (as renamed on the Watch page), time and length; the open one ticked.
struct TakeSwitcherList: View {
    let rows: [TakeSwitch.Row]
    var onPick: (URL) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Edit a take")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(rows) { row in
                Button { onPick(row.url) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "film").foregroundStyle(row.current ? Brand.text : Color.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(.system(size: 13, weight: row.current ? .semibold : .regular)).lineLimit(1)
                            Text(row.detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        if row.current {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.text)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(row.current ? Brand.green.opacity(0.12) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(row.current ? .isSelected : [])
            }
        }
        .padding(8)
        .frame(width: 280, alignment: .leading)
    }
}

// MARK: - Add a take (R79, R80)

/// "Add a take...": this session's takes and clips (the Watch page's list, same names), "Add all takes in order"
/// at the top, other recordings, then Browse files.
struct JoinListView: View {
    @EnvironmentObject private var vm: EditorViewModel
    var onDone: () -> Void = {}

    var body: some View {
        let plan = vm.joinPlan
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !plan.addAll.isEmpty {
                        Button {
                            vm.addTakes(plan.addAll)
                            onDone()
                        } label: {
                            Label("Add all takes in order", systemImage: "square.stack.3d.down.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Brand.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Join this session's other takes after this one, in the order they were recorded")
                    }
                    ForEach(plan.sections, id: \.title) { section in
                        Text(section.title.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(1)
                            .foregroundStyle(Brand.text)
                            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                        ForEach(section.entries) { entry in row(entry) }
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 380)
            Divider()
            Button {
                onDone()
                vm.addMergeClipPanel()
            } label: {
                Label("Browse files\u{2026}", systemImage: "folder")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: 360)
    }

    private func row(_ entry: JoinList.Entry) -> some View {
        let source = entry.source
        let addable = entry.state == .addable
        return Button {
            vm.addTakes([source.url])
            onDone()
        } label: {
            HStack(spacing: 10) {
                if source.depth > 0 {
                    Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 2, height: 26).padding(.leading, 6)
                }
                Image(systemName: source.kind == .clip ? "scissors" : "film")
                    .foregroundStyle(addable ? Brand.text : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    if !source.stamp.isEmpty {
                        Text(source.stamp).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                switch entry.state {
                case .editing: tag("Editing")
                case .inEdit: tag("In this edit")
                case .addable:
                    EditorRecordingDuration(url: source.url)
                        .font(.system(size: 12, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .contentShape(Rectangle())
            .opacity(addable ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .disabled(!addable)
        .accessibilityLabel(source.name)
        .accessibilityValue(entry.state == .editing ? "Editing" : entry.state == .inEdit ? "In this edit" : source.stamp)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
    }
}

// MARK: - A joined take's page (R81 to R84)

struct JoinedTakeSections: View {
    @EnvironmentObject private var vm: EditorViewModel
    @State private var dropTarget: Int?

    var body: some View {
        if let index = vm.mergeClips.firstIndex(where: { $0.id == vm.selectedMergeID }) {
            let clip = vm.mergeClips[index]
            let source = vm.joinSource(for: clip.url)
            InspectorSection(title: "In this edit") {
                VStack(spacing: 6) {
                    if let main = vm.sourceURL {
                        editRow(row: 0, source: vm.joinSource(for: main), length: vm.trimEnd - vm.trimStart,
                                selected: false, tag: "Edited take")
                    }
                    ForEach(Array(vm.mergeClips.enumerated()), id: \.element.id) { offset, joined in
                        editRow(row: offset + 1, source: vm.joinSource(for: joined.url), length: joined.trimmedDuration,
                                selected: offset == index, tag: nil)
                    }
                }
                Button("Add a take or clip\u{2026}") { vm.joinListOpen = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Brand.text)
                    .padding(.top, 2)
            }
            InspectorSection(title: "What this take has") {
                let marks = (vm.marksByURL[clip.url] ?? []).map { m in
                    vm.placedMarks.first { $0.id == m.id }?.label ?? "Clip"
                }
                let icons = ["square.stack.3d.up.slash", "waveform", "bookmark"]
                ForEach(Array(JoinStretches.hasLines(hasLayers: source.hasLayers, voices: source.voiceCount,
                                                      markedClips: marks).enumerated()), id: \.offset) { i, line in
                    Label {
                        Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: icons[min(i, icons.count - 1)]).foregroundStyle(Brand.text)
                    }
                }
            }
            InspectorSection(title: "Order") {
                InspectorRow(icon: "chevron.up", title: "Move earlier", enabled: index > 0) {
                    vm.moveJoin(index: index, earlier: true)
                }
                InspectorRow(icon: "chevron.down", title: "Move later", enabled: index < vm.mergeClips.count - 1) {
                    vm.moveJoin(index: index, earlier: false)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                DestructiveRow(title: "Take out of this edit", icon: "minus.circle") { vm.takeOutJoin(index: index) }
                Text("The take itself is not deleted.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// One row of "In this edit". The joins can be dragged into a new order; the edited take is first and stays.
    private func editRow(row: Int, source: JoinSource, length: Double, selected: Bool, tag: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(row == 0 ? Color.clear : Color.secondary)
            Image(systemName: "film").foregroundStyle(Brand.text).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(source.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text([source.stamp, TimeFormatting.clock(length)].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if let tag { Text(tag).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? Brand.green.opacity(0.14) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(selected ? Brand.green : (dropTarget == row ? Color.primary.opacity(0.4) : Color.clear), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { if row > 0 { vm.selectJoin(index: row - 1) } }
        .onDrag {
            NSItemProvider(object: String(row) as NSString)
        }
        .onDrop(of: [UTType.text], isTargeted: Binding(get: { dropTarget == row },
                                                       set: { dropTarget = $0 ? row : (dropTarget == row ? nil : dropTarget) })) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { item, _ in
                guard let text = item as? String, let from = Int(text) else { return }
                DispatchQueue.main.async { vm.dragJoin(fromRow: from, toRow: row) }
            }
            return true
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - A marked clip's page (R86)

struct MarkedClipSections: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let marked = vm.selectedMarked {
            let state = vm.clipSaves[marked.clip.id]
            let exported: Bool = {
                if case .saved = state { return true }
                return SessionClipExporter.isExported(marked.clip, from: marked.take)
            }()
            InspectorSection(title: "This clip") {
                ForEach(ClipRow.actions, id: \.self) { action in
                    switch action {
                    case .saveAsVideo:
                        InspectorRow(icon: exported ? "folder" : "square.and.arrow.down",
                                     title: exported ? "Show in Finder" : ClipRow.title(.saveAsVideo),
                                     detail: saveDetail(state, exported: exported),
                                     enabled: state != .saving) { vm.saveMarkedClip() }
                    case .removeStretch:
                        DestructiveRow(title: ClipRow.title(.removeStretch), icon: "minus.square") { vm.removeSelection() }
                    }
                }
            }
            Text("The mark is a note on the take. Removing the stretch changes this edit only.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveDetail(_ state: ClipSaveState?, exported: Bool) -> String {
        switch state {
        case .saving: "Saving\u{2026}"
        case .failed(let why): "Could not save: \(why)"
        default: ClipRow.detail(.saveAsVideo, exported: exported)
        }
    }
}

// MARK: - Mark as a clip, on a picked stretch (R87)

struct MarkAsClipSection: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        if let check = vm.markCheck {
            let reason = ClipRow.markReason(check)
            InspectorSection(title: "Clip") {
                InspectorRow(icon: "bookmark", title: "Mark as a clip",
                             detail: reason ?? "A note on its take. Not undone with \u{2318}Z.",
                             enabled: reason == nil) { vm.markSelectionAsClip() }
                    .help(reason ?? "Mark this stretch as a clip of its take")
            }
        }
    }
}
