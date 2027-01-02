//
//  GreenroomLabApp.swift
//
//  Greenroom Lab: the host app of the UX-testing sibling of Greenroom (docs/specs/lab.md, docs/specs/lab-machines.md).
//  Its own bundle id, defaults domain, Keychain services and folders (LabIdentity). Scenes: the main window (Laptops,
//  Recordings and Admin), the session window, Settings and the menu bar extra; the app stays up with every window closed.
//
import SwiftUI

final class LabAppDelegate: NSObject, NSApplicationDelegate {
    /// Lab is light only; the dark places are drawn dark by name.
    /// The unit tests run inside the app: then it shows nothing and takes no focus.
    static let underTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua)
        if Self.underTest { NSApp.setActivationPolicy(.prohibited) }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.underTest { NSApp.windows.forEach { $0.orderOut(nil) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct GreenroomLabApp: App {
    @NSApplicationDelegateAdaptor(LabAppDelegate.self) private var delegate
    @StateObject private var model = LabModel()

    var body: some Scene {
        Window("Greenroom Lab", id: LabModel.mainWindowID) {
            if LabAppDelegate.underTest { Color.clear } else {
                LabRootView(model: model, fleet: model.fleet)
                    .onAppear { LabFieldFocusRelease.install(); LabTalkKey.shared.install(model.fleet) }
            }
        }
        .windowStyle(.hiddenTitleBar)   // the window draws its own bar (LabTopBar)
        .defaultSize(width: 1512, height: 884)
        .commands { LabCommands(model: model, fleet: model.fleet, laptops: model.laptops); LabAppUpdateCommands(model: LabAppUpdater.shared.model) }

        // One session window: two laptops are switched at its top.
        Window("Session", id: LabModel.machineWindowID) { LabMachineWindow(model: model) }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1512, height: 884)
        .commandsRemoved()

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
