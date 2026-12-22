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
            Button("Stop") { fleet.stop() }.keyboardShortcut(".", modifiers: .command).disabled(!fleet.state.isRunning)
        }
        CommandGroup(after: .help) {
            Button("Lab Setup Guide") { model.showingGuide = true }
        }
    }
}
