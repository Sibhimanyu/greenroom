//
//  LabLevelsView.swift
//
//  A tile's volume, brightness and Bluetooth popover (docs/specs/lab.md R49): what the device reports, and sliders that set it. While a
//  slider is held its own value shows, so the device's reports do not pull it back.
//
import SwiftUI

struct LabLevelsView: View {
    enum Part { case volume, brightness, bluetooth }
    @ObservedObject var tile: LabTile
    let model: LabControlRoomModel
    /// The machine window splits them between its Sound (volume, Bluetooth) and Display popovers.
    var parts: Set<Part> = [.volume, .brightness, .bluetooth]
    @State private var volume: Double?
    @State private var brightness: Double?
    @State private var lastSent = Date.distantPast

    var body: some View {
        let levels = tile.levels ?? LabDeviceLevels()
        VStack(alignment: .leading, spacing: 10) {
            Text(tile.device.name).font(.lab(.heading, .semibold))
            if parts.contains(.volume) {
                row("Volume", symbol: "speaker.wave.2", value: volume ?? levels.volume, reason: levels.volume == nil ? LabLevelRules.noVolume : nil,
                    changed: { v, commit in volume = commit ? nil : v; send(commit) { model.setVolume(v, muted: false, on: tile, commit: commit) } })
                Toggle("Mute", isOn: Binding(get: { tile.levels?.muted ?? false },
                                             set: { model.setVolume(tile.levels?.volume ?? 0, muted: $0, on: tile, commit: true) }))
                    .toggleStyle(.labSwitch).font(.lab(.small)).disabled(levels.volume == nil)
            }
            if parts.contains(.brightness) {
                row("Brightness", symbol: "sun.max", value: brightness ?? levels.brightness,
                    reason: levels.brightness == nil ? LabLevelRules.noBrightness : nil,
                    changed: { v, commit in brightness = commit ? nil : v; send(commit) { model.setBrightness(v, on: tile, commit: commit) } })
            }
            if parts.contains(.bluetooth), let on = model.bluetooth(of: tile) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                        Spacer()
                        Toggle("Bluetooth on \(tile.device.name)", isOn: Binding(get: { on }, set: { model.setBluetooth($0, on: tile) }))
                            .toggleStyle(.switch).labelsHidden()
                    }
                    .font(.lab(.small))
                    Text(LabBluetoothRules.caution).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16).frame(width: 290, alignment: .leading)
        .labPopover()
    }

    private func send(_ commit: Bool, _ action: () -> Void) {
        guard commit || Date().timeIntervalSince(lastSent) >= LabLevelRules.sendInterval else { return }
        lastSent = Date()
        action()
    }

    private func row(_ title: String, symbol: String, value: Double?, reason: String?,
                     changed: @escaping (Double, Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text(value.map(LabLevelRules.percent) ?? "").font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
            }
            .font(.lab(.small))
            LabLevelSlider(value: value ?? 0, changed: changed).disabled(reason != nil).accessibilityLabel("\(title) of \(tile.device.name)")
            if let reason { Text(reason).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A slider that says when it is being dragged and when it is let go.
struct LabLevelSlider: View {
    let value: Double
    let changed: (Double, Bool) -> Void
    @State private var dragging: Double?

    @Environment(\.isEnabled) private var enabled

    /// Drawn here: the system's slider is grey in a window that is not in front, and the drawing's is the brand green.
    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 16
            let x = CGFloat(min(1, max(0, dragging ?? value))) * max(0, geo.size.width - knob)
            ZStack(alignment: .leading) {
                Capsule().fill(LabColor.quietDeep).frame(height: 5)
                Capsule().fill(enabled ? LabColor.act : LabColor.muted).frame(width: x + knob / 2, height: 5)
                Circle().fill(LabColor.surface).frame(width: knob, height: knob).shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let v = at(drag.location.x, width: geo.size.width, knob: knob)
                dragging = v
                changed(v, false)
            }.onEnded { drag in
                let v = at(drag.location.x, width: geo.size.width, knob: knob)
                dragging = nil
                changed(v, true)
            })
        }
        .frame(height: 18)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityElement()
        .accessibilityValue("\(Int(((dragging ?? value) * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            changed(min(1, max(0, value + (direction == .increment ? 0.1 : -0.1))), true)
        }
    }

    private func at(_ x: CGFloat, width: CGFloat, knob: CGFloat) -> Double {
        Double(min(1, max(0, (x - knob / 2) / max(1, width - knob))))
    }
}
