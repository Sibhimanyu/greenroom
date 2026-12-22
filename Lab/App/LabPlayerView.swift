//
//  LabPlayerView.swift
//
//  The watch page (docs/specs/lab-ux.md, "The session page"): a tester switcher over the picture, transport, and timeline
//  lanes (Speech, Mac sound, Moments; hover for detail, click to seek); beside it an inspector with Moments, Transcript and
//  Heatmaps. The heatmap draws over the player. `LabWatchView` takes a `LabPlayerModel`, which a render can fill by hand.
//  This file also keeps the two AppKit layers the picture is made of: the player layer and the replayed marks.
//
import AVFoundation
import AppKit
import SwiftUI

enum LabWatchTab: String, CaseIterable, Hashable {
    case moments = "Moments", transcript = "Transcript", heatmaps = "Heatmaps"
}

struct LabWatchView: View {
    @ObservedObject var player: LabPlayerModel
    @Binding var tab: LabWatchTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            if player.deviceChoices.count > 1 {
                GreenroomSegmented("Tester", selection: Binding(get: { player.selected }, set: { id in Task { await player.select(id) } }),
                                   options: player.deviceChoices.map(\.folderName)) { Text(player.testerLabels[$0] ?? $0) }
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            picture
            transport
            layerToggles
            LabLanesView(player: player)
        }
        .padding(16)
        .inspector(isPresented: .constant(true)) {
            inspector.inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
    }

    // MARK: Picture

    private var picture: some View {
        GeometryReader { proxy in
            let fit = LabGeometryRules.fit(aspect: player.screenAspect, in: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black
                if let message = player.message {
                    Text(message).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Group {
                        if let still = player.stillImage { Image(decorative: still, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                        else { LabPlayerLayer(player: player.player) }
                    }
                    .frame(width: fit.width, height: fit.height).clipped().offset(x: fit.minX, y: fit.minY)
                    if screenShown, let words = LabPlayerRules.screenStartsNote(currentMs: player.currentMs, screenStartMs: player.screenStartMs) {
                        Text(words).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6).background(Color.black.opacity(0.7), in: Capsule())
                            .padding(.top, 10).frame(width: fit.width, height: fit.height, alignment: .top).offset(x: fit.minX, y: fit.minY)
                            .allowsHitTesting(false)
                    }
                    if !screenShown, player.cameraHidden {
                        Text("Screen and camera are hidden. The sound still plays.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if screenShown, player.overlayMode != .off {
                        LabPlayerHeatLayer(player: player)
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    }
                    LabMarksOverlay(marks: screenShown ? player.marks : [], aspect: player.screenAspect)
                        .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY).allowsHitTesting(false)
                    if screenShown, player.showObserverPointer, !player.observerPointer.isEmpty {
                        LabObserverPointerOverlay(track: player.observerPointer, offs: player.pointerOffs, ms: { player.playheadMs }, playing: player.isPlaying)
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    }
                    if screenShown, player.heatMode != .off, let heat = player.heatmap, let image = heat.image {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high)
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY).allowsHitTesting(false)
                            .transition(.opacity)
                        if let words = heat.emptyWords {
                            Text(words).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 6).background(Color.black.opacity(0.7), in: Capsule())
                                .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                        }
                        if heat.mode.isExperimental { ExperimentalTag().padding(10).offset(x: fit.minX, y: fit.minY) }
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if player.message == nil, screenShown {
                    LabHeatControl(mode: $player.overlayMode, range: $player.overlayRange) { EmptyView() }.padding(10)
                }
            }
        }
        .aspectRatio(player.screenAspect, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: player.heatMode)
        .accessibilityLabel("Recording of \(player.testerLabels[player.selected] ?? player.selected)")
    }

    private var screenShown: Bool { !player.screenHidden(player.selected) }

    // MARK: Layers

    /// What the picture is made of. Turning one off leaves the files alone.
    private var layerToggles: some View {
        HStack(spacing: 14) {
            Text("Show").font(.system(size: 12)).foregroundStyle(.secondary)
            if player.deviceChoices.count > 1 {
                Toggle("Screen", isOn: Binding(get: { screenShown }, set: { player.setScreenHidden(!$0) }))
                    .help("Show this machine\u{2019}s screen. Off also leaves it out of the exported zip.")
            }
            let cameraWhy = player.contents.devices.first { $0.folderName == player.selected }?.cameraFile == nil ? "This take has no camera from this tester." : nil
            Toggle("Camera", isOn: Binding(get: { !player.cameraHidden }, set: { player.setCameraHidden(!$0) }))
                .unavailable(because: cameraWhy)
                .help("Show the tester\u{2019}s camera in this take. Off also leaves it out of the exported zip.")
            if let error = player.viewError { Text(error).font(.system(size: 12)).foregroundStyle(Color.labAmberText) }
        }
        .toggleStyle(.checkbox).font(.system(size: 14))
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 14) {
            Button { player.seek(toMs: LabLaneRules.skipped(currentMs: player.currentMs, bySeconds: -5, totalMs: player.totalMs)) } label: { Image(systemName: "gobackward.5") }
                .help("Back 5 seconds").accessibilityLabel("Back 5 seconds")
            Button { player.togglePlay() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 18) }
                .keyboardShortcut(.space, modifiers: [])
                .help(player.isPlaying ? "Pause (Space)" : "Play (Space)").accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.seek(toMs: LabLaneRules.skipped(currentMs: player.currentMs, bySeconds: 5, totalMs: player.totalMs)) } label: { Image(systemName: "goforward.5") }
                .help("Forward 5 seconds").accessibilityLabel("Forward 5 seconds")
            Text(player.timeLabel).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).monospacedDigit()
            Slider(value: Binding(get: { Double(player.currentMs) }, set: { player.seek(toMs: Int($0)) }), in: 0...Double(max(player.totalMs, 1)))
                .tint(Brand.green).accessibilityLabel("Position")
            Menu {
                ForEach(LabLaneRules.speeds, id: \.self) { s in
                    Button { player.rate = s } label: { if s == player.rate { Label(LabLaneRules.speedTitle(s), systemImage: "checkmark") } else { Text(LabLaneRules.speedTitle(s)) } }
                }
            } label: { Text(LabLaneRules.speedTitle(player.rate)).font(.system(size: 12, weight: .medium)).monospacedDigit() }
                .menuStyle(.borderlessButton).fixedSize().help("Playback speed").accessibilityLabel("Speed")
            let testerWhy = player.contents.devices.first { $0.folderName == player.selected }?.micFile == nil ? "This tester has no voice in this take." : nil
            Toggle("Observer pointer", isOn: $player.showObserverPointer)
                .unavailable(because: player.observerPointer.isEmpty ? "The pointer was not used on this tester in this take." : nil)
            Toggle("Tester", isOn: $player.hearTester).toggleStyle(.checkbox).unavailable(because: testerWhy)
            let soundWhy = player.contents.devices.first { $0.folderName == player.selected }?.soundFile == nil ? "This take has no sound from this tester\u{2019}s Mac." : nil
            Toggle("Mac sound", isOn: $player.hearMacSound).toggleStyle(.checkbox).unavailable(because: soundWhy)
            let roomWhy = player.contents.controlRoomVoice == nil ? "Nobody used the talk button in this take." : nil
            Toggle("Control room", isOn: $player.hearControlRoom).toggleStyle(.checkbox).unavailable(because: roomWhy)
        }
        .buttonStyle(.plain).font(.system(size: 14))
        .toggleStyle(.checkbox)
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(spacing: 0) {
            GreenroomUnderlineTabs("Inspector", selection: $tab, options: LabWatchTab.allCases) { Text($0.rawValue) }
                .padding(.horizontal, 16).padding(.top, 10)
            Divider().padding(.top, 2)
            switch tab {
            case .moments: momentsList
            case .transcript: transcript
            case .heatmaps: heatmaps
            }
        }
    }

    private var momentFilter: some View {
        HStack {
            Menu {
                ForEach(player.categories, id: \.self) { c in
                    Toggle(c.title, isOn: Binding(get: { !player.hiddenCategories.contains(c) },
                                                 set: { if $0 { player.hiddenCategories.remove(c) } else { player.hiddenCategories.insert(c) } }))
                }
                Divider()
                Button("Show all") { player.hiddenCategories = [] }
            } label: {
                Label(player.hiddenCategories.isEmpty ? "All types" : "Filtered", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Filter moments by type")
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 6)
    }

    private var momentsList: some View {
        VStack(spacing: 0) {
            momentFilter
            momentRows
        }
    }

    private var momentRows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let items = player.visibleItems
                    if items.isEmpty { Text(player.hiddenCategories.isEmpty ? "Nothing was logged in this take." : "Nothing of the types shown.").font(.callout).foregroundStyle(.secondary).padding(12) }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button { player.seek(toMs: max(0, item.ms - 1000)) } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text(ChatLogRules.clock(ms: item.ms)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                                Image(systemName: item.symbol).font(.system(size: 11)).foregroundStyle(item.isNote ? Brand.text : .secondary).frame(width: 14)
                                Text(item.text).font(.system(size: 12, weight: item.isNote ? .semibold : .regular)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(player.currentIndex == index ? Color.primary.opacity(0.08) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(item.id)
                        .accessibilityHint("Jumps to this moment")
                    }
                }
                .padding(8)
            }
            .onChange(of: player.currentIndex) { _, index in
                if let index, player.visibleItems.indices.contains(index) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(player.visibleItems[index].id, anchor: .center) } }
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("The words are not written down yet. These are the times each side spoke; a click plays from there.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 6)
                let bars = player.speechBars
                if bars.isEmpty { Text("Nobody spoke in this take.").font(.callout).foregroundStyle(.tertiary) }
                ForEach(bars) { bar in
                    Button { player.seek(toMs: max(0, bar.startMs - 500)) } label: {
                        HStack(spacing: 8) {
                            Text(ChatLogRules.clock(ms: bar.startMs)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                            Circle().fill(bar.source == .tester ? Brand.green : Color.secondary).frame(width: 6, height: 6)
                            Text(LabLaneRules.barDetail(bar)).font(.system(size: 12))
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heatmaps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GreenroomSegmented("Heatmap", selection: $player.heatMode, options: LabHeatmapMode.allCases) { mode in
                    HStack(spacing: 4) { Text(mode.title); if mode.isExperimental { ExperimentalTag() } }
                }
                if player.heatMode == .off {
                    Text("Pick Clicks, Pointer or Gaze for one picture of the whole take. For a map that follows the video, use Heatmap on the picture.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    if player.heatmapBusy { ProgressView().controlSize(.small) }
                    if let note = player.heatmap?.note, player.heatMode == .gaze {
                        Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle" : "info.circle")
                            .font(.system(size: 12)).foregroundStyle(note.isWarning ? Color.labAmberText : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = player.heatmapError { Text(error).font(.system(size: 12)).foregroundStyle(Color.labAmberText) }
                    Button("Export PNG\u{2026}") { player.exportHeatmap() }
                        .unavailable(because: player.heatmap?.image == nil ? "There is no map to save yet." : nil)
                        .help(player.heatMode.isExperimental ? "Saves the picture with \"Experimental\" in its name and caption" : "Saves the picture as a PNG")
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Lanes under the transport: Speech (bars: tester above, control room below), Mac sound (where the tester's Mac played
/// something, when the take has that track), Moments (glyphs).
/// Hover names what is under the pointer; a click seeks there.
struct LabLanesView: View {
    @ObservedObject var player: LabPlayerModel
    var body: some View {
        let total = player.totalMs
        VStack(spacing: 6) {
            lane("Speech") { w in
                ForEach(player.speechBars) { b in
                    let x = w * LabLaneRules.fraction(ms: b.startMs, totalMs: total)
                    let bw = max(2, w * (LabLaneRules.fraction(ms: b.endMs, totalMs: total) - LabLaneRules.fraction(ms: b.startMs, totalMs: total)))
                    Capsule().fill(b.source == .tester ? AnyShapeStyle(Brand.green.opacity(0.8)) : AnyShapeStyle(Color.secondary.opacity(0.6)))
                        .frame(width: bw, height: 7).offset(x: x, y: b.source == .tester ? -5 : 5)
                }
            } detail: { ms in LabLaneRules.bar(player.speechBars, atMs: ms).map(LabLaneRules.barDetail) }
            if hasSound {
                lane("Mac sound") { w in
                    ForEach(player.soundSpans, id: \.start) { span in
                        let x = w * LabLaneRules.fraction(ms: span.start, totalMs: total)
                        Capsule().fill(Color.secondary.opacity(0.6))
                            .frame(width: max(2, w * LabLaneRules.fraction(ms: span.end, totalMs: total) - x), height: 7).offset(x: x)
                    }
                } detail: { ms in
                    player.soundSpans.first { ($0.start...$0.end).contains(ms) }
                        .map { "\(player.testerLabels[player.selected] ?? player.selected) sound \(ChatLogRules.clock(ms: $0.start))" }
                }
            }
            if !player.observerPointer.isEmpty {
                lane("Observer pointer") { w in
                    ForEach(player.observerPointerSpans, id: \.start) { span in
                        let x = w * LabLaneRules.fraction(ms: span.start, totalMs: total)
                        Capsule().fill(Brand.green.opacity(0.8))
                            .frame(width: max(2, w * LabLaneRules.fraction(ms: span.end, totalMs: total) - x), height: 7).offset(x: x)
                    }
                } detail: { ms in
                    player.observerPointerSpans.first { ($0.start...$0.end).contains(ms) }.map { "The pointer was on their screen at \(ChatLogRules.clock(ms: $0.start))" }
                }
            }
            lane("Moments") { w in
                ForEach(player.moments) { m in
                    Image(systemName: m.symbol).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(m.isWarning ? Color.labAmber : m.kind == .note ? Brand.text : Color.secondary)
                        .offset(x: w * LabLaneRules.fraction(ms: m.ms, totalMs: total) - 6)
                }
            } detail: { ms in
                LabLaneRules.nearestMoment(player.moments, atFraction: LabLaneRules.fraction(ms: ms, totalMs: total), totalMs: total).map { ChatLogRules.clock(ms: $0.ms) + "  " + $0.text }
            }
        }
        .frame(height: CGFloat(lanes) * 26 + CGFloat(lanes - 1) * 6)
    }

    private var lanes: Int { 2 + (hasSound ? 1 : 0) + (player.observerPointer.isEmpty ? 0 : 1) }

    private var hasSound: Bool { player.contents.devices.first { $0.folderName == player.selected }?.soundFile != nil }

    private func lane<C: View>(_ title: String, @ViewBuilder content: @escaping (CGFloat) -> C, detail: @escaping (Int) -> String?) -> some View {
        LabLane(title: title, player: player, content: content, detail: detail)
    }
}

private struct LabLane<C: View>: View {
    let title: String
    @ObservedObject var player: LabPlayerModel
    @ViewBuilder let content: (CGFloat) -> C
    let detail: (Int) -> String?
    @State private var hover: (text: String, x: CGFloat)?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).frame(width: 92, alignment: .trailing)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.05))
                    content(g.size.width).frame(maxHeight: .infinity, alignment: .center)
                    Rectangle().fill(Color.primary.opacity(0.7)).frame(width: 1.5)
                        .offset(x: g.size.width * LabLaneRules.fraction(ms: player.currentMs, totalMs: player.totalMs))
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        let ms = LabLaneRules.ms(atFraction: Double(p.x / max(1, g.size.width)), totalMs: player.totalMs)
                        hover = detail(ms).map { ($0, p.x) }
                    case .ended: hover = nil
                    }
                }
                .gesture(SpatialTapGesture().onEnded { value in
                    player.seek(toMs: LabLaneRules.ms(atFraction: Double(value.location.x / max(1, g.size.width)), totalMs: player.totalMs))
                })
                .overlay(alignment: .topLeading) {
                    if let h = hover {
                        Text(h.text).font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 4)
                            .greenroomGlass(in: Capsule()).fixedSize()
                            .offset(x: min(max(0, h.x - 20), max(0, g.size.width - 160)), y: -28).allowsHitTesting(false)
                    }
                }
            }
            .frame(height: 26)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) lane")
        .accessibilityHint("Click to jump to that time")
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

/// The player's map, following the playhead.
struct LabPlayerHeatLayer: View {
    @ObservedObject var player: LabPlayerModel

    var body: some View {
        LabHeatLayerView(mode: player.overlayMode, points: player.overlayPoints(), aspect: Double(player.screenAspect))
    }
}
