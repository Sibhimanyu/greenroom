//
//  LabHeatOverlay.swift
//
//  Heatmaps drawn over a moving picture (the player, and a live machine's window) and the control that picks them. The map
//  is this Mac's own drawing: nothing of it is sent to the tester or written into a recording. It redraws with the playhead
//  (10 a second) in the player, and at least 4 times a second on a live machine. The numbers are `LabHeatLiveRules.swift` and `LabHeatmapRules.swift`.
//
import SwiftUI

/// One map over a picture of the screen's shape: the blurred grid and, for clicks, a dot at each.
struct LabHeatLayerView: View {
    let mode: LabHeatmapMode
    let points: [LabHeatPoint]
    /// The clicks, marked over the click map and the pointer map.
    var clicks: [LabHeatPoint] = []
    let aspect: Double

    var body: some View {
        let grid = LabHeatmapRules.grid(points: points, aspect: aspect, sigma: LabHeatmapRules.sigma(mode))
        ZStack {
            if !grid.isEmpty, let image = LabHeatmapRender.heatImage(LabHeatmapRules.upsample(grid, by: 6)) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
            if mode == .clicks || mode == .pointer {
                Canvas { context, size in
                    let r = max(2.5, size.width * 0.0055)
                    for p in mode == .clicks ? points : clicks {
                        let c = LabHeatPlace.point(x: p.x, y: p.y, in: CGRect(origin: .zero, size: size))
                        let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        context.fill(dot, with: .color(LabColor.surface.opacity(0.95)))
                        context.stroke(dot, with: .color(LabColor.black.opacity(0.7)), lineWidth: max(1, r * 0.3))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A live machine's map (and the live gaze dot).
struct LabLiveHeatLayer: View {
    let fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if tile.heatMode != .off {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        LabHeatLayerView(mode: tile.heatMode, points: fleet.liveHeatPoints(tile),
                                         clicks: tile.heatMode == .pointer ? fleet.liveHeatClicks(tile) : [], aspect: Double(tile.screenAspect))
                    }
                }
                if tile.showGazeDot, tile.gaze.isReady, let p = tile.gazePoint {
                    Circle().strokeBorder(LabColor.surface, lineWidth: 2).background(Circle().fill(LabColor.surface.opacity(0.25)))
                        .shadow(color: LabColor.black.opacity(0.6), radius: 3)
                        .frame(width: 28, height: 28)
                        .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Which map over a live machine's picture.
struct LabHeatControl<Extra: View>: View {
    @Binding var mode: LabHeatmapMode
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 6) {
            if mode.isExperimental { ExperimentalTag() }
            Menu {
                Picker("Heatmap", selection: $mode) {
                    ForEach(LabHeatmapMode.allCases) { m in Text(m.isExperimental ? "\(m.title) (Experimental)" : m.title).tag(m) }
                }
                .pickerStyle(.inline)
                extra()
            } label: {
                LabBarLabel("Heatmap: " + mode.title, symbol: "square.stack.3d.down.right", menu: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Heatmap: " + mode.title)
            .help("Heatmap over the picture: " + mode.title)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Heatmap over the picture")
    }
}

/// The player's heatmap control: Off, Live or Whole take, and what it is a map of.
struct LabPlayerHeatControl: View {
    @ObservedObject var player: LabPlayerModel
    /// In a narrow row: the symbol alone.
    var compact = false

    var body: some View {
        let on = player.heatMode != .off
        Menu {
            Picker("Heatmap", selection: $player.heatMode) {
                ForEach(LabPlayerHeatMode.allCases) { Text($0.menuTitle).tag($0) }
            }
            .pickerStyle(.inline)
            if on {
                Picker("Show", selection: $player.heatSource) {
                    ForEach([LabHeatmapMode.clicks, .pointer, .gaze]) { m in Text(m.isExperimental ? "\(m.title) (Experimental)" : m.title).tag(m) }
                }
                .pickerStyle(.inline)
            }
            if on, player.screenFile != nil {
                Picker("Screens", selection: $player.heatScope) {
                    ForEach(LabHeatScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
            if player.heatMode == .live {
                Picker("Time", selection: $player.heatRange) {
                    ForEach(LabHeatRange.choices, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            LabChipLabel(title: compact ? nil : on ? "Heatmap: \(player.heatMode.title)" : "Heatmap", symbol: "square.stack.3d.down.right")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Heatmap: " + player.heatMode.title)
        .help("Heatmap over the video")
    }
}
