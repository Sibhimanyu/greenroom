//
//  LabRootView.swift
//
//  The main window (docs/specs/lab-machines.md, "Structure"): no sidebar. The window toolbar (Machines | Sessions, search,
//  Record all and Add machine on Machines) over the Machines grid or the Sessions grid. The Trash's Undo floats at the bottom.
//
import SwiftUI

struct LabRootView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: NSWindow?

    var body: some View {
        Group {
            switch model.tab {
            case .machines: LabMachinesView(model: model, fleet: fleet, hub: model.hub, actions: model.actions)
            case .sessions:
                if let session = model.openSession { LabSessionPage(model: model, session: session) }
                else { LabSessionsView(model: model) }
            }
        }
        .overlay(alignment: .bottom) { undoBar }
        .overlay(alignment: .top) { VStack(spacing: 6) { LabTalkPill(fleet: fleet); if model.tab != .machines { LabMarkPill(fleet: fleet) } }.padding(.top, 8) }
        .onChange(of: window) { _, new in registerTalkKey(new); registerMarkKeys(new) }
        .frame(minWidth: 960, minHeight: 620)
        .toolbar { toolbar }
        .navigationTitle("Greenroom Lab")
        .background(LabWindowReader(window: $window, visibility: { model.setMainWindowVisible($0) }))
        .sheet(isPresented: $model.showingAddMachine) { LabAddMachineSheet(hub: model.hub) { model.showingAddMachine = false } }
        .sheet(isPresented: $model.showingGuide) {
            VStack(spacing: 0) {
                LabSetupGuide().padding([.horizontal, .top], 24)
                HStack { Spacer(); Button("Done") { model.showingGuide = false }.keyboardShortcut(.defaultAction) }.padding(16)
            }
            .frame(width: 520)
        }
    }

    /// 1 to 4 and 0 in the main window mean the selected machines, or every recorded one.
    private func registerMarkKeys(_ window: NSWindow?) {
        guard let window else { return }
        LabMarkKeys.shared.register(window, fleet: fleet) { [weak model] in
            MainActor.assumeIsolated { .grid(model?.tab == .machines ? model?.selection ?? [] : []) }
        }
    }

    /// The talk key in the main window means the selected machines, or all of them.
    private func registerTalkKey(_ window: NSWindow?) {
        guard let window else { return }
        LabTalkKey.shared.register(window) { [weak model, weak fleet] in
            MainActor.assumeIsolated {
                guard let model, let fleet else { return [] }
                return model.selection.isEmpty ? fleet.tiles.map(\.id) : fleet.tiles.map(\.id).filter(model.selection.contains)
            }
        }
    }

    /// Standard toolbar items; the system gives them their size, padding and glass.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        // The switcher and the recording pill draw their own capsules, so the system's background is hidden on macOS 26.
        if #available(macOS 26, *) {
            ToolbarItem(placement: .principal) { pageSwitcher }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { pageSwitcher }
        }
        // While something records, its clock, Pause and Stop are one group; otherwise Record all.
        if fleet.state != .idle {
            ToolbarItemGroup(placement: .primaryAction) {
                inputWarning
                recPill
                Button { fleet.pauseOrResume() } label: { Label(fleet.state == .paused ? "Resume" : "Pause", systemImage: fleet.state == .paused ? "play.fill" : "pause.fill") }
                    .unavailable(because: fleet.state.isRunning ? nil : fleet.state == .starting ? "The recording is starting." : "The recording is being saved.")
                    .help("Pause or resume the recording (\u{2318}P)")
                Button { fleet.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .unavailable(because: fleet.state.canStop ? nil : "The recording is being saved.")
                    .help("Stop the recording (\u{2318}.)")
            }
        } else if model.tab == .machines, !fleet.tiles.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                let why = fleet.recordAllBlockReason
                Button { model.record(fleet.tiles.map(\.id)) } label: {
                    Label { Text("Record all") } icon: { Image(systemName: "record.circle").foregroundStyle(Color.red) }
                        .labelStyle(.titleAndIcon)
                }
                .unavailable(because: why).help(why ?? "Record every connected machine (\u{2318}R)")
            }
        }
        // Machines' own actions; the Sessions pages have theirs (the menus and ⌘R, ⌘N still work there).
        if model.tab == .machines {
            // A capsule of its own, not one shared with the recording controls.
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showingAddMachine = true } label: { Label("Add machine", systemImage: "plus").labelStyle(.titleAndIcon) }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill).help("Add a machine (\u{2318}N)")
            }
        }
        // The search field belongs to the two grids, not to a session being watched.
        if model.tab == .machines || model.openSession == nil {
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                LabToolbarSearch(text: $model.search, prompt: "Search", label: model.tab == .machines ? "Search machines" : "Search sessions")
            }
        }
    }

    private var pageSwitcher: some View {
        GreenroomSegmented("Page", selection: $model.tab, options: LabTab.allCases, toolbar: true) { Text($0.title) }
    }

    /// A recorded machine that sends no clicks or pointer: said now, while it can still be fixed.
    @ViewBuilder private var inputWarning: some View {
        let missing = fleet.recordedWithoutInput
        if !missing.isEmpty {
            let names = missing.map(\.label).formatted(.list(type: .and))
            Button {
                fleet.askForInput(missing)
            } label: {
                LabInputWarningLabel(names: names)
            }
            .help("\(names): clicks and pointer are not being recorded. Click to ask there for Input Monitoring.")
        }
    }

    private var recPill: some View { LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused, starting: fleet.state == .starting, plain: true) }

    @ViewBuilder private var undoBar: some View {
        if let t = model.trashed {
            LabFloatingBar(text: "\u{201C}\(t.session.title)\u{201D} moved to the Trash", actionTitle: "Undo",
                           action: { model.undoTrash() }, dismiss: { model.dismissTrashBar() })
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Beside the recording clock.
struct LabInputWarningLabel: View {
    let names: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.labAmber)
            Text("No clicks from \(names)").foregroundStyle(Color.labAmberText).lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 8)
    }
}

/// Search as a magnifier until it is wanted (a click or ⌘F), so it does not crowd the buttons. It stays open while it
/// holds words; Esc clears and closes it. The grids and the session page use the same one.
struct LabToolbarSearch: View {
    @Binding var text: String
    let prompt: String
    let label: String
    @State private var open = false
    @FocusState private var focused: Bool

    var body: some View {
        if open || !text.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onExitCommand(perform: close)
                    .accessibilityLabel(label)
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear and close search")
            }
            .padding(.horizontal, 8)
            .frame(width: 180)
            // ⌘F again, with the field open but not typed into.
            .background { Button("") { focused = true }.keyboardShortcut(LabShortcuts.search.keyboard).opacity(0).accessibilityHidden(true) }
            .onAppear { focused = true }
            .onChange(of: focused) { _, now in if !now, text.isEmpty { open = false } }
        } else {
            Button { open = true } label: { Label(label, systemImage: "magnifyingglass") }
                .keyboardShortcut(LabShortcuts.search.keyboard).help("\(label) (\(LabShortcuts.search.keys))")
        }
    }

    private func close() {
        text = ""
        open = false
    }
}
