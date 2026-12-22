//
//  LabRootView.swift
//
//  The window (docs/specs/lab-ux.md, "Window"): a system sidebar (Live, Sessions, Devices) beside one page. New Session is in the
//  window toolbar on every page and ⌘N in the menu. Sheets: New Session and the setup guide. The Trash's Undo floats at the bottom.
//  No painted background; the system draws the sidebar and the title bar.
//
import SwiftUI

struct LabRootView: View {
    @ObservedObject var model: LabModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(model.screen) }, set: { model.screen = $0 ?? .sessions })) {
                ForEach(LabScreen.allCases) { screen in
                    row(screen).tag(screen)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            detail
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.beginNewSession() } label: { Label("New Session", systemImage: "plus") }
                            .unavailable(because: model.newSessionBlockReason)
                            .help(model.newSessionBlockReason ?? "New Session (\u{2318}N)")
                            .accessibilityHint("Opens the New Session sheet")
                    }
                }
                .overlay(alignment: .bottom) { undoBar }
        }
        .frame(minWidth: 960, minHeight: 620)
        .searchableIfSessions(model)
        .sheet(isPresented: $model.showingNewSession) {
            LabSessionSetupSheet(model: model, hub: model.hub) { model.showingNewSession = false }
        }
        .sheet(isPresented: $model.showingGuide) {
            VStack(spacing: 0) {
                LabSetupGuide().padding([.horizontal, .top], 24)
                HStack { Spacer(); Button("Done") { model.showingGuide = false }.keyboardShortcut(.defaultAction) }.padding(16)
            }
            .frame(width: 520)
        }
    }

    @ViewBuilder private func row(_ screen: LabScreen) -> some View {
        let unavailable = screen == .live && model.controlRoom == nil
        Label(screen.title, systemImage: screen.symbol)
            .badge(badge(screen))
            .disabled(unavailable)
            .help(unavailable ? "Nothing is live. Click a laptop in Devices, or start a New Session." : "")
            .accessibilityValue(screen == .live && model.isRecording ? "Recording" : "")
    }

    private func badge(_ screen: LabScreen) -> Text? {
        switch screen {
        case .live where model.isRecording: return Text("\u{25CF} REC").foregroundColor(.red)
        case .devices where model.hub.nearbyCount > 0: return Text("\(model.hub.nearbyCount)")
        default: return nil
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.screen {
        case .devices: LabDevicesView(model: model, hub: model.hub)
        case .sessions:
            if let session = model.openSession, model.controlRoom == nil || model.controlRoom?.session?.folderName != session.folderName {
                LabSessionPage(model: model, session: session)
            } else { LabSessionsView(model: model) }
        case .live:
            if let room = model.controlRoom { ControlRoomView(model: room, session: model).id(ObjectIdentifier(room)) }
            else { liveEmpty }
        }
    }

    private var liveEmpty: some View {
        VStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No session is running").font(.system(size: 15, weight: .bold))
            Text("Click a laptop in Devices to see it live, or start a session.").font(.callout).foregroundStyle(.secondary)
            Button("New Session\u{2026}") { model.beginNewSession() }.buttonStyle(.borderedProminent).tint(Brand.buttonFill)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationSubtitle("Live")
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

private extension View {
    /// The search field belongs to the Sessions browse only.
    @ViewBuilder func searchableIfSessions(_ model: LabModel) -> some View {
        if model.screen == .sessions && model.openSession == nil {
            self.searchable(text: Binding(get: { model.search }, set: { model.search = $0 }), prompt: "Search sessions")
        } else { self }
    }
}
