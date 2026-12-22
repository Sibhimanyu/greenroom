//
//  LabCommands.swift
//
//  The menu bar (docs/specs/lab-ux.md, "Keyboard"): File's ⌘N is New Session, and a Session menu lists every action of a running
//  session with its key and state. Titles, keys and reasons come from `LabShortcutRules`, the same table the buttons read; a
//  dimmed item carries its reason as help text. Keys without ⌘ (M, D, Space) are listed in the title and handled by the room.
//
import SwiftUI

struct LabCommands: Commands {
    @ObservedObject var model: LabModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            item(.newSession, context: context, run: { model.beginNewSession() }, reason: model.newSessionBlockReason)
        }
        CommandMenu("Session") {
            ForEach(Array(LabShortcutRules.menuGroups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group.filter { $0 != .newSession }) { command in
                    item(command, context: context, run: { run(command) }, reason: LabShortcutRules.reason(command, context))
                }
            }
        }
        CommandGroup(after: .help) {
            Button("Lab Setup Guide") { model.showingGuide = true }
        }
    }

    private var context: LabCommandContext {
        model.controlRoom?.commandContext ?? {
            var c = LabCommandContext(); c.roomOpen = false; return c
        }()
    }

    private func run(_ command: LabCommand) {
        if command == .endSession { model.endSession(); return }
        model.controlRoom?.perform(command)
    }

    @ViewBuilder private func item(_ command: LabCommand, context: LabCommandContext, run: @escaping () -> Void, reason: String?) -> some View {
        let title = LabShortcutRules.title(command, context) + (command.isMenuKey ? "" : command.keyHint)
        if let shortcut = command.menuShortcut {
            Button(title, action: run).keyboardShortcut(shortcut).disabled(reason != nil).help(reason ?? "")
        } else {
            Button(title, action: run).disabled(reason != nil).help(reason ?? "")
        }
    }
}
