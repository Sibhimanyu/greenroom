//
//  LabLiveSections.swift
//
//  Sections of a recording made on the laptop (CR38, CR46): the server keeps them. Add section under the picture, and
//  the running one on it, to rename or remove.
//
import SwiftUI

struct LabLiveSectionsBar: View {
    enum Part { case add, current }
    let sessions: LabLaptopSessions
    let laptop: LabLiveLaptop
    let part: Part
    /// The tester has this Mac's keyboard: then every key is theirs.
    var captured = false
    var compact = false

    private struct Naming: Equatable { var take: Int; var id: Int; var n: Int }
    @State private var naming: Naming?
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var running: LabLiveSection? { laptop.rec?.state == "on" ? laptop.sections?.last : nil }

    var body: some View {
        switch part {
        case .add: add
        case .current: current
        }
    }

    @ViewBuilder private var add: some View {
        let button = Button {
            Task {
                guard let made = await sessions.addSection(laptop.laptop) else { return }
                draft = ""
                naming = Naming(take: made.take, id: made.id, n: made.n)
            }
        } label: {
            if compact {
                LabSessionControl(title: nil, symbol: "plus", round: true)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "plus").labIcon(12, .semibold)
                    Text("Add section")
                }
                .fixedSize()
            }
        }
        .modifier(LabAddSectionLook(compact: compact))
        .accessibilityLabel("Add section")
        .help("Add section: begins one now, and you name it. Your tester does not see it.")
        .labCardPopover(isPresented: showing, name: "Section name", above: true) { card }
        if captured { button } else { button.keyboardShortcut(LabShortcuts.section.keyboard) }
    }

    @ViewBuilder private var current: some View {
        if let section = running, let take = laptop.rec?.take {
            HStack(spacing: 8) {
                Button {
                    draft = section.name
                    naming = Naming(take: take, id: section.id, n: section.n)
                } label: {
                    Text(LabLiveRecordRules.sectionName(section)).font(.lab(.small, .semibold)).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 260).fixedSize()
                }
                .buttonStyle(.plain)
                .help("\(LabLiveRecordRules.sectionName(section))\nPress to rename")
                .accessibilityHint("Renames the section")
                LabMenuButton(name: "Section", above: false, rows: {
                    [LabMenuRow("Remove this section", symbol: "trash") {
                        Task { await sessions.changeSection(laptop.laptop, take: take, id: section.id, name: nil) }
                    }]
                }) {
                    Image(systemName: "chevron.down").labIcon(11, .bold).frame(width: 32, height: 32)
                        .background(LabColor.quiet, in: Circle()).contentShape(Circle())
                }
                .buttonStyle(.plain).help("This section").accessibilityLabel("Section")
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 40)
            .background(LabColor.surface, in: Capsule())
            .labCardPopover(isPresented: showing, name: "Section name") { card }
        }
    }

    private var showing: Binding<Bool> { Binding(get: { naming != nil }, set: { if !$0 { save() } }) }

    private func save() {
        guard let section = naming else { return }
        naming = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !LabMenus.shared.escaped else { return }
        Task { await sessions.changeSection(laptop.laptop, take: section.take, id: section.id, name: String(name.prefix(80))) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Section name").font(.lab(.small, .semibold)).accessibilityAddTraits(.isHeader)
            TextField("Section \(naming?.n ?? 1)", text: $draft)
                .textFieldStyle(.plain).font(.lab(.body, .semibold))
                .focused($focused)
                .onSubmit(save)
                .onAppear { focused = true }
                .padding(.horizontal, 12).frame(height: 40)
                .overlay(RoundedRectangle(cornerRadius: LabRadius.field, style: .circular).strokeBorder(LabColor.act, lineWidth: 2))
                .accessibilityLabel("Section name")
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .labBase()
    }
}

/// Under the picture in full screen while the laptop records itself: its clock and its sections.
struct LabLiveFullScreenBar: View {
    @ObservedObject var sessions: LabLaptopSessions
    let row: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let laptop = sessions.laptop(row: row), let chip = LabLiveRecordRules.chip(laptop, now: sessions.serverNow) {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Circle().fill(LabColor.red).frame(width: 8, height: 8)
                        Text(chip).font(.lab(.small, .semibold)).monospacedDigit().fixedSize()
                    }
                    LabLiveSectionsBar(sessions: sessions, laptop: laptop, part: .current)
                    if laptop.rec?.state == "on", sessions.mayRecord {
                        LabLiveSectionsBar(sessions: sessions, laptop: laptop, part: .add, captured: true)
                    }
                }
                .padding(.leading, 16).padding(.trailing, 4).frame(height: 52)
                .background(LabColor.surface, in: Capsule())
                .fixedSize()
            }
        }
        .labBase()
    }
}

/// Add section as a word, or as a round picture in a narrow window.
struct LabAddSectionLook: ViewModifier {
    let compact: Bool
    var size: LabPillStyle.Size = .large

    @ViewBuilder func body(content: Content) -> some View {
        if compact { content.buttonStyle(.plain) } else { content.buttonStyle(.labPill(.quiet, size)) }
    }
}
