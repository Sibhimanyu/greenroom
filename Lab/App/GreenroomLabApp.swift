//
//  GreenroomLabApp.swift
//
//  Greenroom Lab: the host app of the UX-testing sibling of Greenroom (docs/specs/lab.md, docs/specs/lab-machines.md).
//  Its own bundle id, defaults domain, Keychain services and folders (LabIdentity). Scenes: the main window (Machines and
//  Sessions), one window per machine, Settings and the menu bar extra; the app stays up with every window closed.
//
import SwiftUI

final class LabAppDelegate: NSObject, NSApplicationDelegate {
    /// Lab is light only; the dark places are drawn dark by name.
    func applicationWillFinishLaunching(_ notification: Notification) { NSApp.appearance = NSAppearance(named: .aqua) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct GreenroomLabApp: App {
    @NSApplicationDelegateAdaptor(LabAppDelegate.self) private var delegate
    @StateObject private var model = LabModel()

    var body: some Scene {
        Window("Greenroom Lab", id: LabModel.mainWindowID) {
            LabRootView(model: model, fleet: model.fleet)
                .onAppear { LabFieldFocusRelease.install(); LabTalkKey.shared.install(model.fleet) }
        }
        .windowStyle(.hiddenTitleBar)   // the window draws its own bar (LabTopBar)
        .defaultSize(width: 1200, height: 760)
        .commands { LabCommands(model: model, fleet: model.fleet) }

        WindowGroup(id: LabModel.machineWindowID, for: String.self) { $id in
            LabMachineWindow(model: model, deviceID: id)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)

        Settings { LabSettingsView() }

        Window("Keyboard Shortcuts", id: LabShortcutsView.windowID) { LabShortcutsView() }
            .windowResizability(.contentSize)
            .commandsRemoved()

        MenuBarExtra {
            LabMenuBarView(model: model, fleet: model.fleet)
        } label: {
            LabMenuBarIcon(fleet: model.fleet)
        }
        .menuBarExtraStyle(.window)
    }
}
