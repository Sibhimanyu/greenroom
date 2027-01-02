//
//  LabMenuBar.swift
//
//  The menu bar extra (docs/specs/lab-machines.md, "Menu bar extra"): the machines with state dots and Open, Control,
//  Record; Record all, Add machine, Open Greenroom Lab. A red dot on the icon while anything records.
//
import AppKit
import SwiftUI

struct LabMenuBarIcon: View {
    @ObservedObject var fleet: LabControlRoomModel

    var body: some View {
        Image(nsImage: Self.image(recording: fleet.state.isRunning))
            .accessibilityLabel(fleet.state.isRunning ? "Greenroom Lab, recording" : "Greenroom Lab")
    }

    /// A template image while idle; while recording, the same glyph with a red dot (which a template would lose).
    static func image(recording: Bool) -> NSImage {
        let symbol = NSImage(systemSymbolName: "laptopcomputer", accessibilityDescription: nil) ?? NSImage()
        guard recording else { symbol.isTemplate = true; return symbol }
        let size = NSSize(width: symbol.size.width + 7, height: symbol.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            let tinted = NSImage(size: symbol.size, flipped: false) { rect in
                symbol.draw(in: rect)
                NSColor.labelColor.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(origin: .zero, size: symbol.size))
            NSColor(LabColor.timeDot).setFill()
            NSBezierPath(ovalIn: NSRect(x: size.width - 7, y: size.height - 7, width: 7, height: 7)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct LabMenuBarView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            // Asked in the menu itself, so it is there with no window open (M9).
            if fleet.stopQuestion == .menu { LabStopQuestion(fleet: fleet, width: 370) } else { menu }
        }
        .onDisappear { if fleet.stopQuestion == .menu { fleet.answerStop(false) } }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                LabBrandMark(height: 20)
                Text("Greenroom Lab").font(.lab(.heading, .semibold)).tracking(-0.4)
                Spacer()
                if fleet.state.canStop { LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused, starting: fleet.state == .starting) }
            }
            .frame(minHeight: 30)
            Rectangle().fill(LabColor.line).frame(height: 1).padding(.vertical, 4)
            if fleet.tiles.isEmpty { Text("No machine is paired.").font(.lab(.small)).foregroundStyle(LabColor.muted) }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(model.sections().flatMap(\.tiles)) { LabMenuBarRow(model: model, fleet: fleet, tile: $0) }
                }
            }
            .frame(maxHeight: 360)
            .scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(LabColor.line).frame(height: 1).padding(.vertical, 4)
            if fleet.state.canStop {
                entry("Stop recording", "stop.fill") { fleet.askToStop(in: .menu) }
            } else {
                entry("Record all", "record.circle", reason: model.recordAllBlockReason) { model.record(model.recordAllIDs) }
            }
            if let org = model.labs.current, !org.role.isAdmin {
                entry("Ask for a laptop\u{2026}", "calendar") { showMain(); model.tab = .today; model.sheet = .book(nil) }
            }
            entry("Open Greenroom Lab", "macwindow") { showMain() }
        }
        .padding(14)
        .frame(width: 370)
        .labPopover()
    }

    private func showMain() {
        openWindow(id: LabModel.mainWindowID)
        NSApp.activate()
    }

    private func entry(_ title: String, _ symbol: String, reason: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.labPill(.plain, .small, fullWidth: true)).unavailable(because: reason)
    }
}

private struct LabMenuBarRow: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let state = model.state(of: tile)
        HStack(spacing: 8) {
            LabStateDot(dot: state.dot)
            VStack(alignment: .leading, spacing: 0) {
                Text(tile.label).font(.lab(.small, .semibold)).lineLimit(1)
                Text(word(state)).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if case .settingUp = state {
                Button("Show setup") { fleet.showSetup(on: tile) }.unavailable(because: fleet.showSetupBlockReason(for: tile))
            } else if state == .notStarted {
                Button("Start") { fleet.startThisMac() }.help(LabThisMac.askLine)
            } else if tile.isConnected {
                Button("Open") { openWindow.machine(tile.id, model: model) }
                if model.hub.offers(.control, on: tile.id) { Button("Control") { openWindow.machine(tile.id, control: true, model: model) } }
                if tile.recorded { Button("Stop") { fleet.askToStop(in: .menu) } }
                else { Button("Record") { model.record([tile.id]) }.unavailable(because: fleet.recordBlockReason([tile.id])) }
            }
        }
        .buttonStyle(.labPill(.quiet, .mini))
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tile.label), \(state.word)")
    }

    private func word(_ state: LabMachineState) -> String {
        if case .recording(let ms) = state { return "Recording \(LabConsoleRules.clock(ms: ms))" }
        return state.word
    }
}
