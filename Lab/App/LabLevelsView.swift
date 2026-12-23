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
            Text(tile.device.name).font(.system(size: 13, weight: .semibold))
            if parts.contains(.volume) {
                row("Volume", symbol: "speaker.wave.2", value: volume ?? levels.volume, reason: levels.volume == nil ? LabLevelRules.noVolume : nil,
                    changed: { v, commit in volume = commit ? nil : v; send(commit) { model.setVolume(v, muted: false, on: tile, commit: commit) } })
                Toggle("Mute", isOn: Binding(get: { tile.levels?.muted ?? false },
                                             set: { model.setVolume(tile.levels?.volume ?? 0, muted: $0, on: tile, commit: true) }))
                    .toggleStyle(.switch).controlSize(.small).disabled(levels.volume == nil)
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
                            .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    }
                    .font(.system(size: 12))
                    Text(LabBluetoothRules.caution).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Brand.green)
        .padding(14).frame(width: 260, alignment: .leading)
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
                Text(value.map(LabLevelRules.percent) ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            LabLevelSlider(value: value ?? 0, changed: changed).disabled(reason != nil).accessibilityLabel("\(title) of \(tile.device.name)")
            if let reason { Text(reason).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A slider that says when it is being dragged and when it is let go.
private struct LabLevelSlider: View {
    let value: Double
    let changed: (Double, Bool) -> Void
    @State private var dragging: Double?

    var body: some View {
        Slider(value: Binding(get: { dragging ?? value }, set: { v in
            dragging = v
            changed(v, false)
        }), in: 0...1) { editing in
            if !editing, let v = dragging { dragging = nil; changed(v, true) }
        }
    }
}
