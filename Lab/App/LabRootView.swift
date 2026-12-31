//
//  LabRootView.swift
//
//  The main window (docs/specs/lab-machines.md, "Structure"): no sidebar. The top bar (Machines | Sessions, search,
//  Record all and Add machine on Machines) over the Machines grid or the Sessions grid. The Trash's Undo floats at the bottom.
//
import SwiftUI

struct LabRootView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            // A session being watched draws its own bar.
            if model.tab == .machines || model.openSession == nil { topBar }
            switch model.tab {
            case .machines: LabMachinesView(model: model, fleet: fleet, hub: model.hub, actions: model.actions)
            case .sessions:
                if let session = model.openSession { LabSessionPage(model: model, session: session) }
                else { LabSessionsView(model: model) }
            }
        }
        .background(LabColor.surface)
        .overlay(alignment: .bottom) { undoBar }
        .overlay(alignment: .top) { VStack(spacing: 6) { LabTalkPill(fleet: fleet); if model.tab != .machines { LabMarkPill(fleet: fleet) } }.padding(.top, LabSpace.topBar) }
        .onChange(of: window) { _, new in registerTalkKey(new); registerMarkKeys(new) }
        // Leaving the machines ends what its card's Start began.
        .onChange(of: model.tab) { _, tab in if tab != .machines { fleet.stopThisMac() } }
        .onAppear { LabNewbie.shared.showMachine = { [openWindow, model] id in openWindow.machine(id, model: model) } }
        .frame(minWidth: 960, minHeight: 620)
        .navigationTitle("Greenroom Lab")
        .background(LabWindowReader(window: $window, visibility: { model.setMainWindowVisible($0) }, willClose: { fleet.stopThisMac() }))
        .labBase()
        .labWindowChrome()
        .labCloudSheets(model.cloud)
        .sheet(isPresented: $model.showingAddMachine) { LabAddMachineSheet(hub: model.hub) { model.showingAddMachine = false } }
        .sheet(isPresented: $model.showingGuide) {
            VStack(spacing: 0) {
                LabSetupGuide().padding([.horizontal, .top], 28)
                HStack { Spacer(); Button("Done") { model.showingGuide = false }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction) }.padding(20)
            }
            .frame(width: 540)
            .labPopover()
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

    private var topBar: some View {
        LabTopBar {
            // In a narrow window the mark stands alone.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    LabBrandMark()
                    Text("Greenroom Lab").font(.lab(.title, .semibold)).tracking(-0.5).fixedSize()
                }
                LabBrandMark().accessibilityElement().accessibilityLabel("Greenroom Lab")
            }
        } center: {
            LabPageSwitcher(model: model)
        } trailing: {
            LabRecordingControls(model: model, fleet: fleet)
            if model.tab == .machines {
                Button { model.showingAddMachine = true } label: { LabIconLabel(title: "Add machine", symbol: "plus") }
                    .buttonStyle(.labPill()).help("Add a machine (\u{2318}N)")
            }
            // The search field belongs to the two grids, not to a session being watched.
            LabToolbarSearch(text: $model.search, prompt: "Search", label: model.tab == .machines ? "Search machines" : "Search sessions")
            LabAccountButton(cloud: model.cloud)
        }
    }

    @ViewBuilder private var undoBar: some View {
        if let t = model.trashed {
            LabFloatingBar(text: "\u{201C}\(t.session.title)\u{201D} moved to the Trash", actionTitle: "Undo",
                           action: { model.undoTrash() }, dismiss: { model.dismissTrashBar() })
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Machines | Sessions.
struct LabPageSwitcher: View {
    @ObservedObject var model: LabModel

    var body: some View {
        LabSegmented("Page", selection: $model.tab, options: LabTab.allCases) { Text($0.title) }
    }
}

/// While something records: its clock, Pause and Stop. Otherwise, over the machines, Record all.
struct LabRecordingControls: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel

    var body: some View {
        if fleet.state != .idle {
            inputWarning
            LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused, starting: fleet.state == .starting, plain: true)
            Button { fleet.pauseOrResume() } label: {
                Label(fleet.state == .paused ? "Resume" : "Pause", systemImage: fleet.state == .paused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly).labIcon(14, .semibold)
            }
            .buttonStyle(.labPill(.quiet, .large, round: true))
            .unavailable(because: fleet.state.isRunning ? nil : fleet.state == .starting ? "The recording is starting." : "The recording is being saved.")
            .help("Pause or resume the recording (\u{2318}P)")
            Button { fleet.stop() } label: { Text("Stop") }
                .buttonStyle(.labPill(.stop))
                .unavailable(because: fleet.state.canStop ? nil : "The recording is being saved.")
                .help("Stop the recording (\u{2318}.)")
        } else if model.tab == .machines, !fleet.recordAllIDs.isEmpty {
            let why = fleet.recordAllBlockReason
            Button { model.record(fleet.recordAllIDs) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "record.circle").labIcon(15, .semibold).foregroundStyle(LabColor.red)
                    Text("Record all")
                }
            }
            .buttonStyle(.labPill())
            .unavailable(because: why).help(why ?? "Record every connected machine (\u{2318}R)")
        }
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
            .buttonStyle(.plain)
            .help("\(names): clicks and pointer are not being recorded. Click to ask there for Input Monitoring.")
        }
    }
}

/// Beside the recording clock.
struct LabInputWarningLabel: View {
    let names: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabColor.amber)
            Text("No clicks from \(names)").foregroundStyle(LabColor.amber).lineLimit(1)
        }
        .font(.lab(.small, .semibold))
        .padding(.horizontal, 12).frame(height: 36)
        .background(LabColor.amberSoft, in: Capsule())
        // Gives way first when the bar is full.
        .frame(maxWidth: 210)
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
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(LabColor.muted).accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onExitCommand(perform: close)
                    .accessibilityLabel(label)
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(LabColor.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear and close search")
            }
            .padding(.horizontal, 14)
            .frame(width: 210, height: 44)
            .background(LabColor.quiet, in: Capsule())
            .overlay { if focused { Capsule().strokeBorder(LabColor.act, lineWidth: 2) } }
            // ⌘F again, with the field open but not typed into.
            .background { Button("") { focused = true }.keyboardShortcut(LabShortcuts.search.keyboard).opacity(0).accessibilityHidden(true) }
            .onAppear { focused = true }
            .onChange(of: focused) { _, now in if !now, text.isEmpty { open = false } }
        } else {
            Button { open = true } label: { Label(label, systemImage: "magnifyingglass").labelStyle(.iconOnly).labIcon(15, .semibold) }
                .buttonStyle(.labPill(.quiet, .large, round: true))
                .keyboardShortcut(LabShortcuts.search.keyboard).help("\(label) (\(LabShortcuts.search.keys))")
        }
    }

    private func close() {
        text = ""
        open = false
    }
}
