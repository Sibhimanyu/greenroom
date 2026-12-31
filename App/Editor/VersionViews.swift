//
//  VersionViews.swift
//  Greenroom
//
//  The version screens: the history sheet in the editor (watch, restore as the working draft, rename, delete and undo), Watch's
//  version picker with its Export button, and the Export sheet Watch uses. Thin: every decision is `VersionRules`; the files
//  are `TakeVersionStore`. Calm on purpose: plain rows, secondary text, no colour except the one primary button (DESIGN.md).
//
//  Spec: editor-redesign R142 to R146
//
import AppKit
import SwiftUI

private enum VersionFormat {
    static func when(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "Today 10:15 \u{B7} Sibhi \u{B7} 4 min 12 s \u{B7} 3 cuts".
    static func line(_ entry: VersionEntry) -> String {
        [when(entry.created), entry.author, entry.summary.line].filter { !$0.isEmpty }.joined(separator: " \u{B7} ")
    }
}

/// A version picked for Export on the Watch page.
struct VersionExportRequest: Identifiable {
    let entry: VersionEntry
    let take: URL
    var id: String { entry.id }
}

// MARK: - History (editor)

struct VersionHistorySheet: View {
    @EnvironmentObject private var vm: EditorViewModel
    var onWatch: (String) -> Void = { _ in }

    var body: some View {
        VersionHistoryContent(list: vm.versions, hasUnsaved: vm.hasUnsavedEdits, close: { vm.showVersionHistory = false },
                              saveNow: { vm.saveVersion() },
                              watch: { id in vm.showVersionHistory = false; onWatch(id) },
                              restore: { entry in Task { await vm.restoreVersionAsDraft(entry); vm.showVersionHistory = false } })
            .newerVersionAsk(vm, when: true)
    }
}

struct VersionHistoryContent: View {
    @ObservedObject var list: VersionList
    let hasUnsaved: Bool
    var close: () -> Void = {}
    var saveNow: () -> Void = {}
    var watch: (String) -> Void = { _ in }
    var restore: (VersionEntry) -> Void = { _ in }

    @State private var renaming: VersionEntry?
    @State private var deleting: VersionEntry?
    @State private var restoring: VersionEntry?
    @State private var showDeleted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Versions").font(.title3.weight(.bold))
            Text("Save keeps your edits as a version. Watch plays the latest one. Your recording is never changed.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if hasUnsaved {
                HStack {
                    Text("Your working draft has changes that are not in a version.").font(.callout)
                    Spacer()
                    Button("Save as a Version", action: saveNow).buttonStyle(EditorButtonStyle(kind: .primary, height: 28))
                }
            }

            if list.visible.isEmpty {
                Text("No versions yet. Press Save when you want to keep the edits as one.")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(list.visible.reversed()) { entry in
                            row(entry)
                            Divider()
                        }
                        let gone = VersionRules.deleted(list.entries)
                        if !gone.isEmpty {
                            DisclosureGroup("Recently deleted (\(gone.count))", isExpanded: $showDeleted) {
                                ForEach(gone.reversed()) { entry in
                                    HStack {
                                        Text(VersionRules.titleWithName(entry)).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Undo Delete") { TakeVersionStore.undelete(id: entry.id, take: list.take!); list.refresh() }
                                            .buttonStyle(.link)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(.top, 10)
                        }
                    }
                }
                .frame(minHeight: 160, maxHeight: 380)
            }

            HStack { Spacer(); Button("Done", action: close).buttonStyle(EditorButtonStyle(kind: .secondary, height: 34)).keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 520)
        .sheet(item: $renaming) { entry in
            VersionRenameSheet(entry: entry) { name, note in
                if let take = list.take { TakeVersionStore.setMeta(id: entry.id, name: name, note: note, take: take) }
                list.refresh()
                renaming = nil
            } cancel: { renaming = nil }
        }
        .confirmationDialog(deleting.map(VersionRules.deleteTitle) ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let entry = deleting, let take = list.take { TakeVersionStore.delete(id: entry.id, take: take); list.refresh() }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text(deleting.map { VersionRules.deleteMessage($0, remaining: list.visible.count) } ?? "")
        }
        .confirmationDialog(VersionRules.restoreAskTitle, isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Replace My Changes", role: .destructive) { if let entry = restoring { restore(entry) }; restoring = nil }
            Button("Cancel", role: .cancel) { restoring = nil }
        } message: { Text(VersionRules.restoreAskMessage) }
    }

    @ViewBuilder private func row(_ entry: VersionEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(VersionRules.titleWithName(entry)).font(.headline)
                if list.latest?.id == entry.id {
                    Text("Latest").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 1).background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer()
            }
            if entry.isReadable {
                Text(VersionFormat.line(entry)).font(.callout).foregroundStyle(.secondary)
                if let note = entry.note { Text(note).font(.callout).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 14) {
                    Button("Watch") { watch(entry.id) }
                    Button("Restore as Draft") {
                        if VersionRules.restoreNeedsAsk(hasUnsavedChanges: hasUnsaved) { restoring = entry } else { restore(entry) }
                    }
                    Menu("More") {
                        Button("Rename\u{2026}") { renaming = entry }
                        Divider()
                        Button("Delete\u{2026}", role: .destructive) { deleting = entry }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            } else {
                Text(VersionRules.cannotOpenLine).font(.callout)
                Text(VersionFormat.when(entry.created).isEmpty ? VersionRules.cannotOpenDetail(entry.cannotOpen)
                     : VersionFormat.when(entry.created) + ". " + VersionRules.cannotOpenDetail(entry.cannotOpen))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct VersionRenameSheet: View {
    let entry: VersionEntry
    var save: (String, String) -> Void
    var cancel: () -> Void
    @State private var name = ""
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Name this version").font(.title3.weight(.bold))
            TextField("Name, for example Final for YouTube", text: $name).textFieldStyle(.greenroom)
            TextField("Note (optional)", text: $note).textFieldStyle(.greenroom)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(EditorButtonStyle(kind: .secondary, height: 34)).keyboardShortcut(.cancelAction)
                Button("Save") { save(name.trimmingCharacters(in: .whitespacesAndNewlines), note.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .buttonStyle(EditorButtonStyle(kind: .primary, height: 34)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 400)
        .onAppear { name = entry.name ?? ""; note = entry.note ?? "" }
    }
}

// MARK: - Watch: the picker and Export

/// One quiet row above Watch's timeline: which version is on, and Export video. Drawn only when the take has versions.
struct WatchVersionBar: View {
    @ObservedObject var list: VersionList
    @Binding var choice: VersionRules.Choice
    var export: (VersionRules.Showing) -> Void = { _ in }

    var body: some View {
        if !list.visible.isEmpty {
            let showing = VersionRules.resolve(choice, in: list.entries)
            HStack(spacing: 12) {
                Menu {
                    ForEach(list.visible.reversed()) { entry in
                        Button {
                            choice = list.latest?.id == entry.id ? .latest : .version(entry.id)
                        } label: {
                            let label = VersionRules.titleWithName(entry) + (list.latest?.id == entry.id ? " \u{B7} Latest" : "")
                            let when = VersionFormat.when(entry.created)
                            Text(entry.isReadable ? "\(label)  \(when)" : "\(VersionRules.title(entry)) (can't be opened)")
                        }
                        .unavailable(because: entry.isReadable ? nil : VersionRules.cannotOpenLine)
                    }
                    Divider()
                    Button("Original recording") { choice = .original }
                } label: {
                    Label(VersionRules.pickerLabel(showing, in: list.entries), systemImage: "clock.arrow.circlepath")
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Watch another version of this edit")
                Spacer()
                if case .version = showing {
                    Button("Export Video\u{2026}") { export(showing) }
                        .buttonStyle(.link)
                        .help("Make a video file of this version to share")
                }
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
    }
}

/// The Export sheet for a version chosen on the Watch page: the same choices as the editor's (`ExportOptionsContent`).
struct VersionExportSheet: View {
    @EnvironmentObject private var vm: EditorViewModel
    let entry: VersionEntry
    let take: URL
    var done: () -> Void = {}
    @State private var byHand = false

    var body: some View {
        ExportOptionsContent(
            length: entry.summary.lengthSeconds.map(VersionWords.length) ?? "",
            name: $vm.exportName,
            choice: Binding(get: { vm.saveFor }, set: { vm.saveFor = $0 }),
            format: $vm.exportFormat, size: $vm.exportQuality,
            estimate: nil, byHand: $byHand,
            sendOffer: vm.renderOfferTitle, sendToSession: $vm.sendRenderToSession,
            cancel: done,
            save: {
                done()
                let name = VersionRules.safeName(vm.exportName, limit: 60)
                let format = vm.exportFormat
                DispatchQueue.main.async {
                    if let url = EditorViewModel.chooseExportURL(name: name, format: format) { vm.exportVersion(entry, take: take, to: url) }
                }
            })
    }
}

extension EditorViewModel {
    /// The file name an export of a version starts with.
    static func exportName(for entry: VersionEntry, take: URL, format: ExportFormat) -> String {
        let file = VersionRules.exportFileName(take: takeName(for: take), number: entry.number, ext: format.fileExtension)
        return String(file.dropLast(format.fileExtension.count + 1))
    }
}
