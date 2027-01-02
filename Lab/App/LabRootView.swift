//
//  LabRootView.swift
//
//  The main window (docs/specs/lab-web.md LW10): no sidebar. The top bar (the lab, Today | Recordings | Admin) over the
//  chosen place. The Trash's Undo floats at the bottom.
//
import SwiftUI

struct LabRootView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: NSWindow?

    var body: some View {
        LabRootContent(model: model, fleet: fleet, labs: model.labs, window: $window)
            .overlay(alignment: .bottom) { undoBar }
            .overlay(alignment: .top) { VStack(spacing: 6) { LabTalkPill(fleet: fleet); LabMarkPill(fleet: fleet) }.padding(.top, LabSpace.topBar) }
            .onChange(of: window) { _, new in registerTalkKey(new); registerMarkKeys(new) }
            .onAppear { LabNewbie.shared.showMachine = { [openWindow, model] id in openWindow.machine(id, model: model) } }
            .frame(minWidth: 960, minHeight: 620)
            .labStopQuestion(fleet, in: .main)
            .navigationTitle("Greenroom Lab")
            .background(LabWindowReader(window: $window, visibility: { model.setMainWindowVisible($0) }, willClose: {}))
            .labBase()
            .labWindowChrome()
            .labCloudSheets(model.cloud)
    }

    /// 1 to 4 and 0 in the main window mean the selected machines, or every recorded one.
    private func registerMarkKeys(_ window: NSWindow?) {
        guard let window else { return }
        LabMarkKeys.shared.register(window, fleet: fleet) { [weak model] in
            MainActor.assumeIsolated { .grid(model?.selection ?? []) }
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

    @ViewBuilder private var undoBar: some View {
        if let t = model.trashed {
            LabFloatingBar(text: "\u{201C}\(t.session.title)\u{201D} moved to the Trash on this Mac", actionTitle: "Undo",
                           action: { model.undoTrash() }, dismiss: { model.dismissTrashBar() })
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// The top bar and the chosen place.
private struct LabRootContent: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var labs: LabLabsStore
    @Binding var window: NSWindow?
    @State private var labSettings = false

    private var isAdmin: Bool { labs.current?.role.isAdmin == true }
    private var tab: LabTab { model.tab == .admin && !isAdmin ? .today : model.tab }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            LabTakeEndedBanner(model: model, fleet: fleet)
            switch tab {
            case .today:
                LabLaptopsView(model: model, labs: labs, laptops: model.laptops, account: model.cloud.account, cloud: model.cloud,
                               recordings: model.recordings)
            case .recordings:
                if let session = model.openSession { LabSessionPage(model: model, session: session) }
                else if let opened = model.openCloud.flatMap({ id in model.recordingRows().first { $0.id == id } }) {
                    LabCloudRecordingPage(model: model, recording: opened).id(opened.id)
                } else { LabRecordingsView(model: model) }
            case .admin:
                if let org = labs.current { LabAdminView(lab: org, client: labs.client, events: adminEvents, settings: $labSettings,
                                 goTo: $model.adminGoTo).id(org.place)
                        // Today is not on screen to read what this Mac may start on.
                        .task { while !Task.isCancelled { await model.laptops.refresh(); await labs.refresh(); try? await Task.sleep(nanoseconds: 30_000_000_000) } } }
            }
        }
        .background(LabColor.surface)
        .sheet(item: $model.sheet) { LabAppSheetView(sheet: $0, model: model, labs: labs) }
        .environment(\.labAccountExtras, accountExtras)
    }

    /// This Mac and the paired laptops are in the account menu, not on a page (LA14).
    private var accountExtras: [LabAccountExtra] {
        var rows: [LabAccountExtra] = []
        if let state = model.hub.thisMac?.state, state != .notIncluded {
            rows.append(LabAccountExtra(title: "Test on this Mac", symbol: "laptopcomputer") { [openWindow, model] in
                openWindow.machine(LabThisMac.id, model: model)
            })
        }
        if !model.pairedLaptops.isEmpty {
            rows.append(LabAccountExtra(title: "Paired laptops", symbol: "dot.radiowaves.left.and.right") { [model] in model.sheet = .paired })
        }
        return rows
    }

    /// What Admin changes that the top bar shows.
    private var adminEvents: LabAdminEvents {
        LabAdminEvents(requestCount: { [labs] in labs.setWaiting($0) },
                       renamed: { [labs] _ in Task { await labs.refresh() } },
                       left: { [labs] in labs.willLeave($0) },
                       gone: { [labs, model] in model.tab = .today; Task { await labs.refresh() } },
                       start: { [openWindow, model] laptop in model.startLabLaptop(laptop, open: openWindow) },
                       startWhy: { [model] laptop in model.startWhy(laptop) },
                       lookAgain: { [model] in model.hub.lookAgain() },
                       takenLater: { [model] laptop in model.takenLater(laptop) })
    }

    private var topBar: some View {
        LabTopBar {
            HStack(spacing: 14) {
                LabBrandMark().accessibilityElement().accessibilityLabel("Greenroom Lab")
                // In a narrow window the mark stands alone.
                ViewThatFits(in: .horizontal) {
                    Text("Greenroom Lab").font(.lab(.title, .semibold)).tracking(-0.5).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                labPicker
            }
        } center: {
            LabPageSwitcher(model: model)
        } trailing: {
            LabRecordingControls(model: model, fleet: fleet)
            LabAccountButton(cloud: model.cloud)
        }
    }

    @ViewBuilder private var labPicker: some View {
        if labs.signedIn, let current = labs.current {
            LabMenuButton(name: "Lab", rows: {
                let choices = labs.orgs.map { org in
                    LabMenuRow.choice(org.name, id: org.place, chosen: org.place == current.place) { labs.select(org.place) }
                }
                var rows: [LabMenuRow] = []
                if current.role.isAdmin { rows.append(LabMenuRow("Lab settings\u{2026}") { model.tab = .admin; labSettings = true }) }
                if current.role == .host || current.role == .admin { rows.append(LabMenuRow("Leave lab\u{2026}") { model.sheet = .leaveLab }) }
                return LabMenuRules.groups([choices, rows])
            }) {
                HStack(spacing: 6) {
                    Text(current.name).font(.lab(.body, .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").labIcon(9, .semibold)
                }
                .foregroundStyle(LabColor.muted)
                .padding(.leading, 12).frame(height: 34)
                .overlay(alignment: .leading) { Rectangle().fill(LabColor.line).frame(width: 1) }
                .frame(maxWidth: 200, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }
}

/// Today | Recordings | Admin.
struct LabPageSwitcher: View {
    @ObservedObject var model: LabModel

    var body: some View { Switcher(model: model, labs: model.labs) }

    private struct Switcher: View {
        @ObservedObject var model: LabModel
        @ObservedObject var labs: LabLabsStore

        var body: some View {
            let admin = labs.current?.role.isAdmin == true
            LabSegmented("Page", selection: $model.tab, options: admin ? LabTab.allCases : [.today, .recordings]) { tab in
                HStack(spacing: 6) {
                    Text(tab.title)
                    if tab == .admin, labs.waiting > 0 {
                        Text("\(labs.waiting)").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.onAct)
                            .padding(.horizontal, 6).background(LabColor.act, in: Capsule())
                            .accessibilityLabel("\(labs.waiting) waiting")
                    }
                }
            }
        }
    }
}

/// A laptop left during a recording (M8): what happened, that it was saved, and the way to it.
struct LabTakeEndedBanner: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel

    var body: some View {
        if let ended = fleet.ended {
            HStack(spacing: 12) {
                Image(systemName: "info.circle.fill").foregroundStyle(LabColor.amber).accessibilityHidden(true)
                Text(ended.sentence).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if ended.saved, let session = ended.session {
                    Button("Show recording") {
                        model.openCloud = nil
                        model.openSession = session
                        model.tab = .recordings
                        openWindow(id: LabModel.mainWindowID)
                        fleet.ended = nil
                    }
                    .buttonStyle(.labPill(.white, .small))
                }
                Button { fleet.ended = nil } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                    .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Close")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
            .padding(.horizontal, 20).padding(.bottom, 10)
        }
    }
}

/// The one question every Stop recording asks (M9), wherever it was pressed.
struct LabStopQuestion: View {
    @ObservedObject var fleet: LabControlRoomModel
    var width: CGFloat = 430

    var body: some View {
        LabAskDialog(title: "Stop the recording?", message: "It is saved, and you can record again.", confirm: "Stop recording",
                     destructive: true, width: width, cancel: { fleet.answerStop(false) }) { fleet.answerStop(true) }
    }
}

extension View {
    /// Shows the question as a sheet of this window when Stop was pressed there.
    func labStopQuestion(_ fleet: LabControlRoomModel, in place: LabStopPlace) -> some View {
        modifier(LabStopSheet(fleet: fleet, place: place))
    }
}

private struct LabStopSheet: ViewModifier {
    @ObservedObject var fleet: LabControlRoomModel
    let place: LabStopPlace

    func body(content: Content) -> some View {
        content.background(Color.clear.sheet(isPresented: Binding(get: { fleet.stopQuestion == place },
                                                                  set: { if !$0, fleet.stopQuestion == place { fleet.answerStop(false) } })) {
            LabStopQuestion(fleet: fleet)
        })
    }
}

/// While something records: its clock, Pause and Stop.
struct LabRecordingControls: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    var place = LabStopPlace.main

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
            Button { fleet.askToStop(in: place) } label: { Text("Stop") }
                .buttonStyle(.labPill(.stop))
                .unavailable(because: fleet.state.canStop ? nil : "The recording is being saved.")
                .help("Stop the recording (\u{2318}.)")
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
