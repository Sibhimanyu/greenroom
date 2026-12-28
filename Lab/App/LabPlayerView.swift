//
//  LabPlayerView.swift
//
//  The watch page (docs/specs/lab-ux.md, "The session page"): a tester switcher over the picture, transport and the
//  timeline (`LabTimelineView.swift`); beside it, on the same backdrop, a panel with Moments, Transcript and Heatmaps
//  (`LabMomentsPanel.swift`). Space and J K L play and skip, the arrows jump between moments (`LabSeekRules`).
//  `LabWatchView` takes a `LabPlayerModel`, which a render can fill by hand.
//  This file also keeps the AppKit layers the picture is made of: the player layer and the replayed marks.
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
    var back: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 1200

    var body: some View {
        HStack(spacing: LabSpace.gap) {
            VStack(spacing: 12) {
                if player.deviceChoices.count > 1 {
                    LabSegmented("Tester", selection: Binding(get: { player.selected }, set: { id in Task { await player.select(id) } }),
                                 options: player.deviceChoices.map(\.folderName), size: .small) { Text(player.testerLabels[$0] ?? $0) }
                        .segmentHelp { testerHelp($0) }
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                picture
                transport
                LabTimelineView(player: player)
            }
            LabWatchPanel(player: player, tab: $tab).frame(width: width < 1150 ? 320 : 368)
                .labCard(corner: LabRadius.panel)
                .clipShape(RoundedRectangle(cornerRadius: LabRadius.panel, style: .continuous))
        }
        .padding(.horizontal, LabSpace.page).padding(.top, 8).padding(.bottom, 20)
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { width = geo.size.width }.onChange(of: geo.size.width) { _, new in width = new }
            }
        }
        .background(LabColor.surface)
        .background(LabKeyCatcher(handle: handle))
        .sheet(isPresented: Binding(get: { player.clipError != nil }, set: { if !$0 { player.clipError = nil } })) {
            LabMessageDialog(title: "Clip", message: player.clipError ?? "") { player.clipError = nil }
        }
    }

    private func testerHelp(_ folderName: String) -> String {
        let name = player.testerLabels[folderName] ?? folderName
        guard let i = player.deviceChoices.firstIndex(where: { $0.folderName == folderName }), i < LabShortcuts.tester.chords.count else { return "Show \(name)" }
        return "Show \(name) (\(LabShortcuts.tester.chords[i].cap))"
    }

    /// False: not taken, the key goes on.
    private func handle(_ key: LabSeekRules.Key) -> Bool {
        switch key {
        case .tester(let index):
            guard player.deviceChoices.indices.contains(index) else { return false }
            let name = player.deviceChoices[index].folderName
            if name != player.selected { Task { await player.select(name) } }
        case .playPause: player.togglePlay()
        case .skip(let seconds): player.skip(seconds: seconds)
        case .moment(let forward): player.jumpMoment(forward: forward)
        case .back: back()
        }
        return true
    }

    // MARK: Picture

    private var picture: some View {
        GeometryReader { proxy in
            let fit = LabGeometryRules.fit(aspect: player.screenAspect, in: proxy.size)
            ZStack(alignment: .topLeading) {
                LabColor.black
                if let message = player.message {
                    Text(message).foregroundStyle(LabColor.onAct.opacity(0.85)).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Group {
                        if let still = player.stillImage { Image(decorative: still, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                        else { LabPlayerLayer(player: player.player) }
                    }
                    .frame(width: fit.width, height: fit.height).clipped().offset(x: fit.minX, y: fit.minY)
                    if screenShown, let words = LabPlayerRules.screenStartsNote(currentMs: player.currentMs, screenStartMs: player.screenStartMs) {
                        Text(words)
                            .labPill()
                            .padding(.top, 10).frame(width: fit.width, height: fit.height, alignment: .top).offset(x: fit.minX, y: fit.minY)
                            .allowsHitTesting(false)
                    }
                    if !screenShown, player.cameraHidden {
                        Text("Screen and camera are hidden. The sound still plays.").font(.lab(.small)).foregroundStyle(LabColor.onAct.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if screenShown, player.heatMode != .off {
                        LabPlayerHeatLayer(player: player)
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    }
                    LabMarksOverlay(marks: screenShown ? player.marks : [], aspect: player.screenAspect)
                        .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY).allowsHitTesting(false)
                    if screenShown, player.showObserverPointer, !player.observerPointer.isEmpty {
                        LabObserverPointerOverlay(track: player.observerPointer, offs: player.pointerOffs, ms: { player.playheadMs }, playing: player.isPlaying)
                            .frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    }
                    if screenShown, player.heatMode != .off {
                        LabPlayerHeatWords(player: player)
                            .padding(10).frame(width: fit.width, height: fit.height, alignment: .topLeading).offset(x: fit.minX, y: fit.minY)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .aspectRatio(player.screenAspect, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel("Recording of \(player.testerLabels[player.selected] ?? player.selected)")
    }

    private var screenShown: Bool { !player.screenHidden(player.selected) }

    // MARK: Transport

    /// One row; the menus lose their words when the window is too narrow for them.
    private var transport: some View {
        ViewThatFits(in: .horizontal) {
            transportRow(compact: false)
            transportRow(compact: true)
        }
    }

    private func transportRow(compact: Bool) -> some View {
        HStack(spacing: 4) {
            transportButton("gobackward.5", "Back 5 seconds", "J") { player.skip(seconds: -5) }
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").labIcon(15, .semibold)
            }
            .buttonStyle(.labPill(.main, .large, round: true))
            .help(player.isPlaying ? "Pause (Space or K)" : "Play (Space or K)").accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            transportButton("goforward.5", "Forward 5 seconds", "L") { player.skip(seconds: 5) }
            Rectangle().fill(LabColor.line).frame(width: 1, height: 22).padding(.horizontal, 3)
            transportButton("backward.end.fill", "Previous moment", "\u{2190}", why: player.neighbourTarget(forward: false) == nil ? "There is no earlier moment." : nil) {
                player.jumpMoment(forward: false)
            }
            transportButton("forward.end.fill", "Next moment", "\u{2192}", why: player.neighbourTarget(forward: true) == nil ? "There is no later moment." : nil) {
                player.jumpMoment(forward: true)
            }
            Text(player.timeLabel).font(.lab(.small, .semibold)).monospacedDigit()
                .lineLimit(1).fixedSize().padding(.leading, 6)
            Spacer(minLength: 8)
            speedMenu
            soundMenu(compact)
            showMenu(compact)
            if player.message == nil, screenShown {
                LabPlayerHeatControl(player: player, compact: compact)
            }
            clipButton(compact)
        }
    }

    private func clipButton(_ compact: Bool) -> some View {
        Button { player.saveClip(aroundMs: player.currentMs) } label: {
            if compact { Image(systemName: "scissors").labIcon(13, .semibold) } else { LabIconLabel(title: "Clip", symbol: "scissors", iconSize: 12) }
        }
        .buttonStyle(.labPill(.quiet, .small, round: compact))
        .unavailable(because: player.clipBlockReason)
        .help(player.clipBlockReason ?? "Save a clip of this moment")
        .accessibilityLabel("Save a clip of this moment")
    }

    private func transportButton(_ symbol: String, _ title: String, _ key: String?, why: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).labIcon(14)
        }
        .buttonStyle(.labPill(.plain, .small, round: true))
        .unavailable(because: why)
        .help(why ?? (key.map { "\(title) (\($0))" } ?? title))
        .accessibilityLabel(title)
    }

    private func chipMenu(_ title: String?, _ symbol: String, help: String, rows: @escaping () -> [LabMenuRow]) -> some View {
        LabMenuButton(name: help, above: true, rows: rows) { LabChipLabel(title: title, symbol: symbol) }
            .buttonStyle(.plain).fixedSize()
            .help(help).accessibilityLabel(help)
    }

    private var speedMenu: some View {
        chipMenu(LabLaneRules.speedTitle(player.rate), "speedometer", help: "Playback speed") { [player] in
            LabMenuRules.groups([(heading: "Speed", rows: LabLaneRules.speeds.map { speed in
                .choice(LabLaneRules.speedTitle(speed), chosen: player.rate == speed) { player.rate = speed }
            })])
        }
    }

    private var device: LabTakeContents.DeviceTracks? { player.contents.devices.first { $0.folderName == player.selected } }

    private func soundMenu(_ compact: Bool) -> some View {
        let allOff = !player.hearTester && !player.hearMacSound && !player.hearControlRoom
        return chipMenu(compact ? nil : "Sound", allOff ? "speaker.slash" : "speaker.wave.2", help: "Which sounds you hear") {
            [soundToggle("Tester\u{2019}s voice", id: "tester", \.hearTester, missing: device?.micFile == nil),
             soundToggle(LabPlatformCopy.soundToggle(player.selectedFamily), id: "mac", \.hearMacSound, missing: device?.soundFile == nil),
             soundToggle("Control room", id: "control", \.hearControlRoom, missing: player.contents.controlRoomVoice == nil)]
        }
    }

    private func soundToggle(_ title: String, id: String, _ key: ReferenceWritableKeyPath<LabPlayerModel, Bool>,
                             missing: Bool) -> LabMenuRow {
        let player = player
        var row = LabMenuRow.toggle(missing ? "\(title) (not recorded)" : title, id: id, isOn: player[keyPath: key]) { player[keyPath: key] = $0 }
        row.off = missing
        return row
    }

    /// What the picture is made of. Turning one off leaves the files alone.
    private func showMenu(_ compact: Bool) -> some View {
        let hidden = !screenShown || player.cameraHidden
        return chipMenu(compact ? nil : hidden ? "Show (some off)" : "Show", hidden ? "eye.slash" : "eye", help: "What the picture shows") {
            var layers: [LabMenuRow] = []
            if player.deviceChoices.count > 1 {
                layers.append(.toggle("Screen", isOn: screenShown) { player.setScreenHidden(!$0) })
            }
            let noCamera = device?.cameraFile == nil
            var camera = LabMenuRow.toggle(noCamera ? "Camera (not recorded)" : "Camera", id: "camera", isOn: !player.cameraHidden) {
                player.setCameraHidden(!$0)
            }
            camera.off = noCamera
            var pointer = LabMenuRow.toggle(player.observerPointer.isEmpty ? "Your pointer (not used)" : "Your pointer", id: "pointer",
                                            isOn: player.showObserverPointer) { player.showObserverPointer = $0 }
            pointer.off = player.observerPointer.isEmpty
            layers += [camera, pointer]
            return LabMenuRules.groups([layers, [.note("A hidden screen or camera is also left out of the zip.")]])
        }
        .overlay(alignment: .bottomTrailing) {
            if let error = player.viewError { Text(error).font(.lab(.caption)).foregroundStyle(LabColor.amber).fixedSize().offset(y: 18) }
        }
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

/// The player's map: it follows the playhead in Live.
struct LabPlayerHeatLayer: View {
    @ObservedObject var player: LabPlayerModel

    var body: some View {
        LabHeatLayerView(mode: player.heatSource, points: player.heatPoints(player.heatSource),
                         clicks: player.heatSource == .pointer ? player.heatClicks() : [], aspect: Double(player.screenAspect))
    }
}

/// Over the picture while a map is on: what is being shown, or why there is nothing to show.
struct LabPlayerHeatWords: View {
    @ObservedObject var player: LabPlayerModel

    var body: some View {
        Group {
            if let why = player.heatNoData {
                Text(why)
                    .font(.lab(.small, .semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(LabColor.onAct)
                    .padding(16).frame(maxWidth: 360)
                    .background(LabColor.tagScrim, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if player.heatData != nil {
                Text(player.heatBadge).monospacedDigit()
                    .labPill()
            }
        }
        // The "screen starts at" note has the top line to itself.
        .padding(.top, LabPlayerRules.screenStartsNote(currentMs: player.currentMs, screenStartMs: player.screenStartMs) == nil ? 0 : 44)
    }
}
