//
//  EditorVoicesView.swift
//  Greenroom
//
//  The voices in the editor's side panel and lanes (docs/specs/editor-voice-tracks.md R1,
//  docs/specs/editor-redesign.md R15 to R17, R24). The per-person lanes, Mute, Solo and volume
//  live in the lane timeline now (TimelineLanesView.swift); what stays here is the switch for
//  "use separate voices" with its one-line fallback, and the waveform drawing. The rules are in
//  VoiceTracksRules.swift and TimelineLaneRules.swift; the facts come from EditorVoices.
//
import SwiftUI

/// The switch as the side panel shows it: nothing when the take has no voices.
struct EditorVoicesSection: View {
    @ObservedObject var voices: EditorVoices

    var body: some View {
        if voices.availability != .none {
            EditorVoicesContent(people: voices.entries.count,
                                availability: voices.availability,
                                settings: $voices.settings)
        }
    }
}

/// The switch from plain values, so it can be drawn off screen in each state.
struct EditorVoicesContent: View {
    let people: Int
    let availability: VoiceAvailability
    @Binding var settings: VoiceMixSettings

    private var usable: Bool { availability.isUsable }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            if case .fallback(let line) = availability {
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            } else if usable {
                Text(settings.useSeparate
                     ? "The Voices lane under the video has one lane for everyone. Open it for \(people == 1 ? "the person" : "each of \(people) people"): M mutes, S plays only them."
                     : "The recording's own mixed sound is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quinary)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)))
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
