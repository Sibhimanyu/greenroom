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
        .overlay(alignment: .top) { LabTalkPill(fleet: fleet).padding(.top, 8) }
        .onChange(of: window) { _, new in registerTalkKey(new) }
        .frame(minWidth: 960, minHeight: 620)
        .toolbar { toolbar }
        .navigationTitle("Greenroom Lab")
        .searchableUnlessWatching(model)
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
        if fleet.state != .idle {
            if #available(macOS 26, *) {
                ToolbarItem(placement: .primaryAction) { recPill }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { recPill }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { fleet.pauseOrResume() } label: { Label(fleet.state == .paused ? "Resume" : "Pause", systemImage: fleet.state == .paused ? "play.fill" : "pause.fill") }
                    .unavailable(because: fleet.state.isRunning ? nil : fleet.state == .starting ? "The recording is starting." : "The recording is being saved.")
                    .help("Pause or resume the recording (\u{2318}P)")
                Button { fleet.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .unavailable(because: fleet.state.canStop ? nil : "The recording is being saved.")
                    .help("Stop the recording (\u{2318}.)")
            }
        } else if model.tab == .machines {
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
    }

    private var pageSwitcher: some View {
        GreenroomSegmented("Page", selection: $model.tab, options: LabTab.allCases, toolbar: true) { Text($0.title) }
    }

    private var recPill: some View { LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused, starting: fleet.state == .starting) }

    @ViewBuilder private var undoBar: some View {
        if let t = model.trashed {
            LabFloatingBar(text: "\u{201C}\(t.session.title)\u{201D} moved to the Trash", actionTitle: "Undo",
                           action: { model.undoTrash() }, dismiss: { model.dismissTrashBar() })
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private extension View {
    /// The search field belongs to the two grids, not to a session being watched.
    @ViewBuilder func searchableUnlessWatching(_ model: LabModel) -> some View {
        if model.tab == .machines || model.openSession == nil {
            self.searchable(text: Binding(get: { model.search }, set: { model.search = $0 }), prompt: "Search")
        } else { self }
    }
}
