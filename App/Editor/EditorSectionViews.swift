//
//  EditorSectionViews.swift
//  Greenroom
//
//  The inspector's page for a clicked section (docs/specs/sections.md SC10, SC11): rename, who it is for, Share this section…, Remove. Every
//  change goes through `EditorViewModel+Sections`. Assigning shares nothing; Share opens the Share modal with the section ticked.
//
import SwiftUI

struct SectionInspectorPage: View {
    @EnvironmentObject private var vm: EditorViewModel
    @State private var name = ""
    @State private var email = ""

    var body: some View {
        if let s = vm.selectedSection {
            InspectorSection(title: "This section") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    TextField(SectionLane.renameTitle, text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitName(s) }
                        .onChange(of: name) { name = String(name.prefix(SectionRules.maxName)) }
                        .accessibilityLabel("Section name")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(SectionLane.assignTitle).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        PeopleField(text: $email, placeholder: SectionLane.assignPrompt, label: "Who this section is for", size: 12, radius: 6,
                                    onSubmit: { vm.assignSection(id: s.id, email: email) })
                        Button("Set") { vm.assignSection(id: s.id, email: email) }
                            .controlSize(.small)
                            .unavailable(because: email == (s.assignee?.email ?? "") ? "Already set." : nil)
                    }
                    .zIndex(1)
                    Text(SectionLane.assignNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                InspectorRow(icon: "person.badge.plus", title: SectionLane.shareTitle,
                             detail: s.assignee.map { "Pre-fills \($0.email)" } ?? "Choose who sees only this part") {
                    vm.shareSection(id: s.id, title: vm.sourceURL?.deletingLastPathComponent().lastPathComponent ?? s.name)
                }
                DestructiveRow(title: SectionLane.removeTitle, icon: "minus.square") { vm.removeSection(id: s.id) }
            }
            Text(SectionLane.removeNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .onAppear { name = s.name; email = s.assignee?.email ?? "" }
                .onChange(of: s.id) { name = s.name; email = s.assignee?.email ?? "" }
                // Changed elsewhere: show it, unless something is being typed over the old value.
                .onChange(of: s.name) { old, new in if name == old { name = new } }
                .onChange(of: s.assignee?.email ?? "") { old, new in if email == old { email = new } }
        }
    }

    private func commitName(_ s: SectionRules.Section) {
        let n = SectionRules.clean(name)
        guard !n.isEmpty, n != s.name else { return }
        vm.renameSection(id: s.id, to: n)
    }
}

/// "New section here" for the page with nothing selected: a section at the playhead.
struct AddSectionRow: View {
    @EnvironmentObject private var vm: EditorViewModel
    var body: some View {
        InspectorSection(title: SectionLane.laneTitle) {
            InspectorRow(icon: "rectangle.split.1x2", title: SectionLane.addTitle,
                         detail: "At the playhead, \(LaneWords.clock(vm.playhead))") { vm.addSectionAtPlayhead() }
        }
    }
}
