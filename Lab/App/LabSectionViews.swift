//
//  LabSectionViews.swift
//
//  Sections on screen (docs/specs/lab-web.md LW9): one control for a recorded laptop, a row under the machine window's
//  bar and a floating capsule under the picture in full screen. "Add section", the current section's name and time, and
//  its menu (Lab's own card). The name is typed in a card too, which takes the keyboard from a tester's computer while
//  it is up and gives it back after. What it all does is `LabControlRoomModel`. All of it is on this Mac only.
//
import SwiftUI

/// Nothing at all unless this laptop is being recorded.
struct LabSectionsBar: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    var narrow = false
    var floating = false
    /// Inside a container that draws its own surface (the session window's row).
    var bare = false
    /// Add section as its picture only.
    var compact = false
    /// The session window has Add section in its controls and the current section on the picture (CR44).
    enum Part { case all, add, current }
    var part: Part = .all
    static let height: CGFloat = 56
    static let floatingHeight: CGFloat = 52
    @State private var surface = UUID()

    var body: some View {
        if fleet.showsSections(for: tile) {
            switch part {
            case .all: content
            case .add:
                addButton.labCardPopover(isPresented: naming, name: "Section name", above: true) { LabSectionNameCard(fleet: fleet) }
            case .current:
                if !run.isEmpty || fleet.sectionTiles.count > 1 {
                    HStack(spacing: 8) {
                        if let now = run.running { current(now) }
                        menu
                    }
                    .padding(.leading, 12).padding(.trailing, 4).frame(height: 40)
                    .background(LabColor.surface, in: Capsule())
                    .labCardPopover(isPresented: naming, name: "Section name") { LabSectionNameCard(fleet: fleet) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Sections for \(tile.label)")
                }
            }
        }
    }

    private var run: LabSectionRun { fleet.sectionRuns[tile.id] ?? LabSectionRun() }

    private var content: some View {
        HStack(spacing: narrow ? 10 : 14) {
            addButton
            if let now = run.running { current(now) }
            // Only when there is something in it.
            if !run.isEmpty || fleet.sectionTiles.count > 1 { menu }
        }
        .padding(.leading, floating ? 4 : narrow ? 20 : 22).padding(.trailing, floating ? 4 : 18)
        .frame(height: floating ? Self.floatingHeight : Self.height)
        .labCardPopover(isPresented: naming, name: "Section name", above: floating) { LabSectionNameCard(fleet: fleet) }
        .modifier(LabSectionsSurface(floating: floating, bare: bare))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections for \(tile.label)")
    }

    /// Closing the card any way but Escape keeps what was typed.
    private var naming: Binding<Bool> {
        Binding(get: { fleet.sectionNaming?.surface == surface },
                set: { up in
                    if !up, fleet.sectionNaming?.surface == surface { fleet.finishSectionNaming(keep: !LabMenus.shared.escaped) }
                })
    }

    /// Command Return, except while the tester has this Mac's keyboard: then every key is theirs.
    @ViewBuilder private var addButton: some View {
        let why = fleet.addSectionBlockReason(on: tile)
        let button = Button { fleet.addSection(on: tile, surface: surface) } label: {
            if compact {
                LabSessionControl(title: nil, symbol: "plus", round: true)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "plus").labIcon(12, .semibold)
                    Text("Add section")
                    if !tile.captured, part != .add { Text(LabShortcuts.section.keys).font(.lab(.caption, .medium)).opacity(0.65) }
                }
                .fixedSize()
            }
        }
        .modifier(LabAddSectionLook(compact: compact, size: part == .add ? .large : floating ? .medium : .large))
        .accessibilityLabel("Add section")
        .unavailable(because: why)
        .help(why ?? "Add section: begins one now, and you name it. Your tester does not see it.")
        if tile.captured || why != nil { button } else { button.keyboardShortcut(LabShortcuts.section.keyboard) }
    }

    private func current(_ now: LabSectionTime) -> some View {
        let time = LabConsoleRules.clock(ms: max(0, fleet.clockMs - Int((now.from * 1000).rounded())))
        return HStack(spacing: 10) {
            Button { fleet.renameSection(now.id, on: tile, surface: surface) } label: {
                Text(now.name).font(.lab(part == .current ? .small : floating ? .body : .title, .semibold)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: floating ? 360 : nil, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(now.name)\nPress to rename")
            .accessibilityHint("Renames the section")
            Text(time).font(.lab(part == .current ? .small : floating ? .body : .title, .semibold)).foregroundStyle(LabColor.muted).monospacedDigit()
                .lineLimit(1).fixedSize()
                .accessibilityLabel("Time in this section, \(time)")
        }
    }

    private var menu: some View {
        LabMenuButton(name: "Sections", above: floating && part != .current, rows: { fleet.sectionRows(on: tile, surface: surface) }) {
            Image(systemName: "chevron.down").labIcon(11, .bold).frame(width: 32, height: 32)
                .background(LabColor.quiet, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("This recording\u{2019}s sections")
        .accessibilityLabel("Sections")
    }
}

/// The name field. Return saves, Escape leaves the name as it was, a press outside saves.
struct LabSectionNameCard: View {
    @ObservedObject var fleet: LabControlRoomModel
    @FocusState private var focused: Bool

    var body: some View {
        if let naming = fleet.sectionNaming {
            VStack(alignment: .leading, spacing: 8) {
                Text(naming.isNew ? "New section" : "Rename section").font(.lab(.small, .semibold)).accessibilityAddTraits(.isHeader)
                TextField(naming.placeholder, text: Binding(get: { fleet.sectionNaming?.draft ?? "" },
                                                            set: { fleet.typeSectionName($0) }))
                    .textFieldStyle(.plain).font(.lab(.body, .semibold))
                    .focused($focused)
                    .onSubmit { fleet.finishSectionNaming() }
                    .onAppear { focused = true }
                    .padding(.horizontal, 12).frame(height: 40)
                    .overlay(RoundedRectangle(cornerRadius: LabRadius.field, style: .circular).strokeBorder(LabColor.act, lineWidth: 2))
                    .accessibilityLabel("Section name")
                Text(hint(naming)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 320, alignment: .leading)
            .labBase()
        }
    }

    private func hint(_ naming: LabSectionNaming) -> String {
        let escape = naming.isNew ? "Esc leaves the name as it is." : "Esc cancels."
        let all = naming.refs.count > 1 ? " Added to \(naming.refs.count) recordings." : ""
        return "Return saves. \(escape)\(all)"
    }
}

private struct LabSectionsSurface: ViewModifier {
    let floating: Bool
    var bare = false

    @ViewBuilder func body(content: Content) -> some View {
        if floating {
            content.fixedSize().labFloating()
        } else if bare {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content.frame(maxWidth: .infinity, alignment: .leading)
                .background(LabColor.surface)
                .overlay(alignment: .top) { Rectangle().fill(LabColor.line).frame(height: 1) }
        }
    }
}

/// One of the 52 pt controls under the screen.
struct LabSessionControl: View {
    enum Look { case quiet, main, on, stop }
    var title: String?
    var symbol: String?
    var look: Look = .quiet
    var round = false

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).labIcon(16) }
            if let title { Text(title).font(.lab(.body, .semibold)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(look == .main || look == .stop ? LabColor.onAct : look == .on ? LabColor.liveText : LabColor.ink)
        .padding(.horizontal, round ? 0 : look == .main ? 28 : 20)
        .frame(width: round ? 52 : nil, height: 52)
        .background(look == .main ? LabColor.act : look == .stop ? LabColor.red : look == .on ? LabColor.liveSoft : LabColor.quiet, in: Capsule())
        .contentShape(Capsule())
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
