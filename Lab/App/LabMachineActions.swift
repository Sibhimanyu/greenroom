//
//  LabMachineActions.swift
//
//  What the grid, the machine window and the menu bar share: a card's state, opening a machine's window (with or without
//  taking control) and the faded items that wait for a newer agent.
//
import AppKit
import SwiftUI

extension LabModel {
    static let machineWindowID = "machine"
    static let mainWindowID = "main"

    func state(of tile: LabTile) -> LabMachineState {
        let status = hub.statuses[tile.id]
        var i = LabMachineState.Input()
        i.reachable = status?.reachable ?? false
        i.linked = tile.isConnected
        i.starting = tile.recorded && fleet.state == .starting
        i.recordingMs = tile.recorded && !i.starting ? fleet.clockMs : nil
        i.controlling = tile.inControl || tile.controlPending
        i.facts = tile.facts
        i.permissionNotice = hub.permissionNotice(for: tile.id)
        i.problem = tile.problem
        if case .available = hub.updateDisplay(for: tile.id) { i.updateAvailable = true }
        i.waking = actions.isWaking(tile.id)
        i.ready = actions.ready.contains(tile.id)
        return LabMachineState.resolve(i)
    }

    func lastSeenWords(_ tile: LabTile) -> String {
        let seen = hub.paired.first { $0.id == tile.id }?.lastSeen
        return LabDeviceViewRules.lastSeenWords(lastSeen: seen, now: Date().timeIntervalSince1970)
    }

    /// The tiles in the order the grid shows them, as sections.
    func sections() -> [(title: String?, tiles: [LabTile])] {
        let shown = fleet.tiles.filter { tile in
            let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || tile.label.localizedCaseInsensitiveContains(q)
                || (arrangement.rooms[tile.id]?.localizedCaseInsensitiveContains(q) ?? false)
        }
        let machines = shown.map { LabArrangement.Machine(id: $0.id, name: $0.label, rank: state(of: $0).rank) }
        return arrangement.sections(machines).map { s in (s.title, s.ids.compactMap(fleet.tile)) }
    }
}

extension OpenWindowAction {
    /// Opens (or brings forward) a machine's window; `control` takes control once it is up. Holding ⌥ picks the other of
    /// full screen and the window.
    @MainActor
    func machine(_ id: String, control: Bool = false, model: LabModel) {
        model.noteUsed(id)
        if control {
            let preference = LabControlOpens(rawValue: UserDefaults.standard.string(forKey: LabControlOpens.key) ?? "") ?? .fullScreen
            model.fleet.controlRequests[id] = LabControlOpens.opensFullScreen(preference, optionHeld: NSEvent.modifierFlags.contains(.option))
        }
        callAsFunction(id: LabModel.machineWindowID, value: id)
        NSApp.activate()
    }
}

/// A menu item that waits for a newer agent: there, faded, and saying what it needs.
struct LabFadedItem: View {
    let title: String
    var reason = LabAgentNeeds.reason
    var body: some View { Button(title) {}.disabled(true).help(reason) }
}

/// The dot before a machine's state word.
struct LabStateDot: View {
    let dot: LabMachineState.Dot
    var size: CGFloat = 8

    var body: some View {
        Group {
            switch dot {
            case .running: Circle().fill(Brand.green)
            case .ring: Circle().strokeBorder(Brand.green, lineWidth: 2)
            case .recording: Circle().fill(Color.red)
            case .lock, .sleep, .waiting: Circle().fill(Color.secondary.opacity(0.6))
            case .warning: Circle().fill(Color.labAmber)
            case .offline: Circle().strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.25)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Press and hold to speak.
struct LabHoldToTalk<Content: View>: View {
    let fleet: LabControlRoomModel
    let ids: [String]
    let reason: String?
    @ViewBuilder var label: () -> Content

    var body: some View {
        label()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if reason == nil { fleet.beginTalk(to: ids) } }
                .onEnded { _ in fleet.endTalk() })
            .unavailable(because: reason)
            .help(reason ?? "Hold to talk")
            .accessibilityLabel("Hold to talk")
            .accessibilityHint("Press and hold to speak")
            .accessibilityAddTraits(.isButton)
    }
}
