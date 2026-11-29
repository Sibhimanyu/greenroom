//
//  EditorVoicesView.swift
//  Greenroom
//
//  The Voices section under the editor's timeline (docs/specs/editor-voice-tracks.md R1):
//  a switch, then one lane per person with a small waveform, Mute, Solo and a
//  volume slider. The rules (what each setting means for sound) are in
//  VoiceTracksRules.swift; the facts come from EditorVoices.
//
import SwiftUI

/// The section as the editor shows it: nothing when the take has no voices.
struct EditorVoicesSection: View {
    @ObservedObject var voices: EditorVoices

    var body: some View {
        if voices.availability != .none {
            EditorVoicesContent(entries: voices.entries,
                                waveforms: voices.waveforms,
                                availability: voices.availability,
                                settings: $voices.settings)
        }
    }
}

/// The section from plain values, so it can be drawn off screen with sample lanes.
struct EditorVoicesContent: View {
    let entries: [VoiceEntry]
    let waveforms: [String: [Float]]
    let availability: VoiceAvailability
    @Binding var settings: VoiceMixSettings

    private var usable: Bool { availability.isUsable }
    private var lanesShown: Bool { usable && settings.useSeparate }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if case .fallback(let line) = availability {
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            }
            if lanesShown {
                let volumes = settings.volumes(for: entries.map(\.file))
                VStack(spacing: 4) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        VoiceLaneRow(name: entry.name,
                                     peaks: waveforms[entry.file],
                                     heard: volumes[index] > 0,
                                     lane: laneBinding(entry.file))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quinary)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)))
        .animation(Collapse.animation, value: lanesShown)
        .padding(.top, 8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("VOICES")
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(Brand.text)
            Spacer(minLength: 8)
            Toggle("Use separate voices", isOn: Binding(
                get: { usable && settings.useSeparate },
                set: { settings.useSeparate = $0 }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!usable)
                .help("On: each person is their own sound, so you can mute, solo or turn one up. Off: the recording's own mixed sound.")
        }
    }

    private func laneBinding(_ file: String) -> Binding<VoiceLaneSetting> {
        Binding(get: { settings.lane(file) },
                set: { new in
                    var next = settings
                    let old = next.lane(file)
                    // Mute and Solo go through the rules so they never both stay on.
                    if new.mute != old.mute { next.setMute(new.mute, for: file) }
                    if new.solo != old.solo { next.setSolo(new.solo, for: file) }
                    if new.volume != old.volume { next.setVolume(new.volume, for: file) }
                    settings = next
                })
    }
}

/// One person: name, waveform, Mute, Solo, volume.
struct VoiceLaneRow: View {
    let name: String
    let peaks: [Float]?
    /// False when Mute or someone else's Solo makes this lane silent.
    let heard: Bool
    @Binding var lane: VoiceLaneSetting

    var body: some View {
        HStack(spacing: 12) {
            Text(name)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 132, alignment: .leading)
                .foregroundStyle(heard ? Color.primary : Color.secondary)
            VoiceWaveform(peaks: peaks, heard: heard)
                .frame(height: 28)
                .frame(maxWidth: .infinity)
            VoiceLaneToggle(title: "Mute", isOn: lane.mute, tint: Color(nsColor: .systemRed)) {
                lane.mute.toggle()
            }
            .help("Silence \(name)")
            VoiceLaneToggle(title: "Solo", isOn: lane.solo, tint: Brand.buttonFill) {
                lane.solo.toggle()
            }
            .help("Hear only \(name) (and anyone else soloed)")
            Slider(value: $lane.volume, in: 0...VoiceLaneSetting.maxVolume)
                .controlSize(.small)
                .frame(width: 120)
                .accessibilityLabel("\(name) volume")
            Text("\(Int((lane.volume * 100).rounded()))%")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .frame(minHeight: 32)
    }
}

/// A small text toggle: Mute or Solo.
private struct VoiceLaneToggle: View {
    let title: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.85))
                .frame(width: 44, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isOn ? tint : Color.primary.opacity(hovering ? 0.12 : 0.06)))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Peaks as mirrored bars. A flat line until the peaks arrive (R1.4).
struct VoiceWaveform: View {
    let peaks: [Float]?
    let heard: Bool

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            guard let peaks, !peaks.isEmpty else {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: mid))
                line.addLine(to: CGPoint(x: size.width, y: mid))
                context.stroke(line, with: .color(Color.primary.opacity(0.18)), lineWidth: 1)
                return
            }
            let step = size.width / CGFloat(peaks.count)
            let barWidth = max(1, step - 1)
            let colour: GraphicsContext.Shading = heard ? .color(Brand.green) : .color(Color.primary.opacity(0.22))
            for (index, peak) in peaks.enumerated() {
                let half = max(0.75, CGFloat(peak) * (size.height / 2 - 1))
                let rect = CGRect(x: CGFloat(index) * step, y: mid - half, width: barWidth, height: half * 2)
                context.fill(Path(roundedRect: rect, cornerRadius: min(1, barWidth / 2)), with: colour)
            }
        }
        .accessibilityHidden(true)
    }
}
