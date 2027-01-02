//
//  LabCommands.swift
//
//  The menu bar: File's ⌘N is Ask for a Laptop (the owner and admins book nothing), a Recording menu carries Record All, Stop, and Help has
//  Keyboard Shortcuts (the keys are `LabShortcuts`). In a machine window
//  while its keyboard is captured, these keys go to the tester instead.
//
import SwiftUI

struct LabCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var laptops: LabLaptopSessions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Ask for a Laptop\u{2026}") { openWindow(id: LabModel.mainWindowID); model.tab = .today; model.sheet = .book(nil) }.keyboardShortcut(LabShortcuts.book.keyboard)
                .disabled(model.labs.current == nil || model.labs.current?.role.isAdmin == true)
        }
        CommandMenu("Recording") {
            Button("Record All") { model.record(model.recordAllIDs) }
                .keyboardShortcut(LabShortcuts.recordAll.keyboard).disabled(model.recordAllBlockReason != nil)
            Button("Stop") { stop() }.keyboardShortcut(LabShortcuts.stop.keyboard).disabled(!fleet.state.canStop && !laptops.isRecording)
            Divider()
            Button("Mark Moment (\(LabShortcuts.mark.keys))") { mark(.moment) }.disabled(!fleet.state.isRunning)
            Menu("Tag Moment") {
                ForEach(LabTag.named, id: \.self) { tag in
                    Button("\(LabTagNames.shared.name(tag))   \(tag.keyLabel)") { mark(tag) }
                }
            }
            .disabled(!fleet.state.isRunning)
            Divider()
            // A hint, not a command: a menu cannot hold a key down.
            Button("Hold to Talk   \(LabShortcuts.talk.chords[0].cap)") {}.disabled(true)
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: LabShortcutsView.windowID) }.keyboardShortcut(LabShortcuts.help.keyboard)
        }
    }

    /// ⌘. is also how a dialog is dismissed: typed into a dialog, it does not end the recording behind it.
    private func stop() {
        if NSApp.currentEvent?.type == .keyDown, NSApp.keyWindow?.sheetParent != nil { NSSound.beep(); return }
        // Asked in the window in front; with neither on screen, the main window is opened to ask in.
        if NSApp.keyWindow?.identifier?.rawValue.contains(LabModel.machineWindowID) == true { model.askToStop(in: .session) }
        else { openWindow(id: LabModel.mainWindowID); fleet.askToStop(in: .main) }
    }

    private func mark(_ tag: LabTag) {
        fleet.mark(tag, scope: LabMarkKeys.shared.keyScope() ?? .grid(model.selection))
    }
}
