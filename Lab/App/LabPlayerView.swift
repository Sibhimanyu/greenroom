//
//  LabPlayerView.swift
//
//  The multi-track player (docs/specs/lab.md R30): the picked device's screen with its camera in the corner, the transport
//  and seek bar with the tester's speech lane under it, voices on or off, and beside it the timeline of notes and events.
//  Click a line to jump there. The marks the observer drew are replayed over the picture with Greenroom's own painter.
//
import AVFoundation
import AppKit
import SwiftUI

struct LabPlayerView: View {
    @ObservedObject var player: LabPlayerModel
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { player.player.pause(); back() } label: { Label(player.session.title, systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                Spacer()
                Text(player.takeName).font(.system(size: 15, weight: .bold))
                Spacer()
                if player.deviceChoices.count > 1 {
                    Picker("Device", selection: Binding(get: { player.selected }, set: { id in Task { await player.select(id) } })) {
                        ForEach(player.deviceChoices) { Text($0.folderName).tag($0.folderName) }
                    }
                    .pickerStyle(.menu).fixedSize()
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    picture
                    transport
                    heatmapBar
                }
                timeline.frame(width: 300)
            }
            .padding(.horizontal, 24).padding(.bottom, 16)
        }
    }

    private var picture: some View {
        GeometryReader { proxy in
            let fit = LabGeometryRules.fit(aspect: player.screenAspect, in: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black
                if let message = player.message {
                    Text(message).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if player.heatMode != .off, let heat = player.heatmap, let image = heat.image {
                    Image(decorative: image, scale: 1)
                        .resizable().interpolation(.high)
                        .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    if let words = heat.emptyWords {
                        Text(words).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6).background(Color.black.opacity(0.7), in: Capsule())
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    }
                    if heat.mode.isExperimental { ExperimentalTag().padding(10).offset(x: fit.minX, y: fit.minY) }
                } else {
                    LabPlayerLayer(player: player.player)
                        .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    LabMarksOverlay(marks: player.marks, aspect: player.screenAspect)
                        .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY).allowsHitTesting(false)
                }
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var transport: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Button { player.togglePlay() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 20) }
                    .buttonStyle(.plain).help(player.isPlaying ? "Pause" : "Play")
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Text(player.timeLabel).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Toggle("Tester", isOn: $player.hearTester).toggleStyle(.checkbox)
                    .unavailable(because: player.contents.devices.first { $0.folderName == player.selected }?.micFile == nil ? "This device has no voice in this take." : nil)
                Toggle("Control room", isOn: $player.hearControlRoom).toggleStyle(.checkbox)
                    .unavailable(because: player.contents.controlRoomVoice == nil ? "Nobody used the talk button in this take." : nil)
            }
            Slider(value: Binding(get: { Double(player.currentMs) }, set: { player.seek(toMs: Int($0)) }),
                   in: 0...Double(max(player.totalMs, 1)))
                .tint(Brand.green)
            speechLane
        }
    }

    /// Heatmap: Off, Clicks, Pointer or Gaze (Experimental), the part of the take, and Export. The picture above becomes the first
    /// frame of that part with the heat over it; Off brings the video back. One device at a time: the one picked at the top.
    private var heatmapBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Heatmap").font(.system(size: 12, weight: .semibold))
                ForEach(LabHeatmapMode.allCases) { mode in
                    Button { player.heatMode = mode } label: {
                        HStack(spacing: 5) {
                            Text(mode.title)
                            if mode.isExperimental { ExperimentalTag() }
                        }
                        .font(.system(size: 12, weight: player.heatMode == mode ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(player.heatMode == mode ? Color.primary.opacity(0.12) : Color.clear))
                        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.isExperimental ? "\(mode.title) heatmap, experimental" : "\(mode.title) heatmap")
                    .accessibilityAddTraits(player.heatMode == mode ? .isSelected : [])
                }
                Spacer()
                if player.heatMode != .off {
                    Picker("Range", selection: $player.heatRangeID) {
                        ForEach(player.heatRanges) { Text($0.title).tag($0.id) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                    Button("Export PNG\u{2026}") { player.exportHeatmap() }
                        .disabled(player.heatmap?.image == nil)
                        .help(player.heatMode.isExperimental ? "Saves the picture with \"Experimental\" in its name and caption" : "Saves the picture as a PNG")
                }
            }
            if let note = player.heatmap?.note, player.heatMode == .gaze {
                Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle" : "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = player.heatmapError { Text(error).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Where the tester was talking (the spans of the `tester.speech` events).
    private var speechLane: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                ForEach(Array(player.speech.enumerated()), id: \.offset) { _, span in
                    Capsule().fill(Brand.green.opacity(0.8))
                        .frame(width: max(2, g.size.width * (span.upperBound - span.lowerBound)))
                        .offset(x: g.size.width * span.lowerBound)
                }
            }
        }
        .frame(height: 6)
        .help("Where the tester was talking")
        .accessibilityLabel("Where the tester was talking")
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let items = player.visibleItems
                    if items.isEmpty { Text("Nothing was logged in this take.").font(.callout).foregroundStyle(.secondary).padding(8) }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button { player.seek(toMs: max(0, item.ms - 1000)) } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text(ChatLogRules.clock(ms: item.ms)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                    .frame(width: 42, alignment: .leading)
                                Image(systemName: item.symbol).font(.system(size: 11)).foregroundStyle(item.isNote ? Brand.text : .secondary).frame(width: 14)
                                Text(item.text).font(.system(size: 12, weight: item.isNote ? .semibold : .regular))
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(player.currentIndex == index ? Color.primary.opacity(0.08) : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(item.id)
                    }
                }
            }
            .onChange(of: player.currentIndex) { _, index in
                if let index, player.visibleItems.indices.contains(index) { withAnimation { proxy.scrollTo(player.visibleItems[index].id, anchor: .center) } }
            }
        }
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

/// The small word that goes with everything gaze (R44): in the control, over the picture. Neutral, not amber (amber means "leaves this Mac").
struct ExperimentalTag: View {
    var body: some View {
        Text("Experimental")
            .font(.system(size: 9, weight: .bold)).textCase(.uppercase).tracking(0.4)
            .foregroundStyle(.primary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.10)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
            .accessibilityLabel("Experimental")
    }
}

struct LabPlayerLayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView.layer as? AVPlayerLayer)?.player = player }
}

/// The observer's strokes on the tester's screen at this moment, drawn with `AnnotationPainter` in the same reference
/// space the control room's canvas uses, so they look as they did.
struct LabMarksOverlay: NSViewRepresentable {
    let marks: [LabMarkRecord]
    let aspect: CGFloat

    func makeNSView(context: Context) -> MarksView { MarksView() }
    func updateNSView(_ view: MarksView, context: Context) { view.marks = marks; view.aspect = aspect; view.needsDisplay = true }

    final class MarksView: NSView {
        var marks: [LabMarkRecord] = []
        var aspect: CGFloat = 16.0 / 9
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, !marks.isEmpty else { return }
            let ref = LabMarkRules.referenceSize(aspect: aspect)
            context.saveGState()
            context.scaleBy(x: bounds.width / ref.width, y: bounds.height / ref.height)
            for record in marks {
                guard let tool = ScreenAnnotationModel.Tool(rawValue: record.tool) else { continue }
                let points = record.points.compactMap { $0.count == 2 ? CGPoint(x: $0[0] * ref.width, y: $0[1] * ref.height) : nil }
                MainActor.assumeIsolated {
                    AnnotationPainter.draw(.init(tool: tool, color: Self.color(hex: record.color), points: points))
                }
            }
            context.restoreGState()
        }

        static func color(hex: String) -> NSColor {
            let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            guard s.count == 6, let v = Int(s, radix: 16) else { return .red }
            return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
    }
}
