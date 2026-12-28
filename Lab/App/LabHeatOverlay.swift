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
struct LabHeatControl: View {
    @Binding var mode: LabHeatmapMode
    /// The window's own rows under the modes, in groups.
    var extra: () -> [(heading: String?, rows: [LabMenuRow])] = { [] }

    var body: some View {
        HStack(spacing: 6) {
            if mode.isExperimental { ExperimentalTag() }
            LabMenuButton(name: "Heatmap", above: true, rows: rows) {
                LabBarLabel("Heatmap: " + mode.title, symbol: "square.stack.3d.down.right", menu: true)
            }
            .buttonStyle(.plain).fixedSize()
            .accessibilityLabel("Heatmap: " + mode.title)
            .help("Heatmap over the picture: " + mode.title)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Heatmap over the picture")
    }

    private func rows() -> [LabMenuRow] {
        let modes = LabHeatmapMode.allCases.map { m in
            LabMenuRow.choice(m.isExperimental ? "\(m.title) (Experimental)" : m.title, id: "mode-\(m.title)", chosen: mode == m) { mode = m }
        }
        return LabMenuRules.groups([(heading: "Heatmap", rows: modes)] + extra())
    }
}

/// The player's heatmap control: Off, Live or Whole take, and what it is a map of.
struct LabPlayerHeatControl: View {
    @ObservedObject var player: LabPlayerModel
    /// In a narrow row: the symbol alone.
    var compact = false

    var body: some View {
        let on = player.heatMode != .off
        LabMenuButton(name: "Heatmap", above: true, rows: rows) {
            LabChipLabel(title: compact ? nil : on ? "Heatmap: \(player.heatMode.title)" : "Heatmap", symbol: "square.stack.3d.down.right")
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel("Heatmap: " + player.heatMode.title)
        .help("Heatmap over the video")
    }

    private func rows() -> [LabMenuRow] {
        let player = player, on = player.heatMode != .off
        let modes = LabPlayerHeatMode.allCases.map { m in
            LabMenuRow.choice(m.menuTitle, id: "mode-\(m.menuTitle)", chosen: player.heatMode == m) { player.heatMode = m }
        }
        let sources = !on ? [] : [LabHeatmapMode.clicks, .pointer, .gaze].map { m in
            LabMenuRow.choice(m.isExperimental ? "\(m.title) (Experimental)" : m.title, id: "source-\(m.title)",
                              chosen: player.heatSource == m) { player.heatSource = m }
        }
        let scopes = !on || player.screenFile == nil ? [] : LabHeatScope.allCases.map { scope in
            LabMenuRow.choice(scope.title, id: "scope-\(scope.title)", chosen: player.heatScope == scope) { player.heatScope = scope }
        }
        let times = player.heatMode != .live ? [] : LabHeatRange.choices.map { range in
            LabMenuRow.choice(range.title, id: "time-\(range.title)", chosen: player.heatRange == range) { player.heatRange = range }
        }
        return LabMenuRules.groups([(heading: "Heatmap", rows: modes), (heading: "Show", rows: sources),
                                    (heading: "Screens", rows: scopes), (heading: "Time", rows: times)])
    }
}
