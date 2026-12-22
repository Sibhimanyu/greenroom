//
//  LabCommands.swift
//
//  The menu bar: File's ⌘N is Add Machine, and a Recording menu carries Record All, Pause and Stop. In a machine window
//  while its keyboard is captured, these keys go to the tester instead.
//
import SwiftUI

struct LabCommands: Commands {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Machine\u{2026}") { model.showingAddMachine = true }.keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("Recording") {
            Button("Record All") { model.record(fleet.tiles.map(\.id)) }
                .keyboardShortcut("r", modifiers: .command).disabled(fleet.recordAllBlockReason != nil)
            Button(fleet.state == .paused ? "Resume" : "Pause") { fleet.pauseOrResume() }
                .keyboardShortcut("p", modifiers: .command).disabled(!fleet.state.isRunning)
            Button("Stop") { fleet.stop() }.keyboardShortcut(".", modifiers: .command).disabled(!fleet.state.canStop)
            Divider()
            Button("Mark Moment") { mark(.moment) }.keyboardShortcut("m", modifiers: .command).disabled(!fleet.state.isRunning)
            Menu("Tag Moment") {
                ForEach(LabTag.named, id: \.self) { tag in
                    Button("\(LabTagNames.shared.name(tag))   \(tag.keyLabel)") { mark(tag) }
                }
            }
            .disabled(!fleet.state.isRunning)
            Divider()
            // A hint, not a command: a menu cannot hold a key down.
            Button("Hold to Talk   right \u{2325}") {}.disabled(true)
        }
        CommandGroup(after: .help) {
            Button("Lab Setup Guide") { model.showingGuide = true }
        }
    }

    private func mark(_ tag: LabTag) {
        fleet.mark(tag, scope: LabMarkKeys.shared.keyScope() ?? .grid(model.selection))
    }
}
