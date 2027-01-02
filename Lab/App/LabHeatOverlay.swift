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

extension LabHeatTint {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

/// A live machine's maps, one over another in their own colours with a key (CR47), and the live gaze dot.
struct LabLiveHeatLayer: View {
    let fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if !tile.heat.kinds.isEmpty {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        ZStack {
                            ForEach(tile.heat.ordered) { kind in map(kind) }
                        }
                    }
                    key.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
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

private extension LabLiveHeatLayer {
    @ViewBuilder func map(_ kind: LabHeatmapMode) -> some View {
        let grid = LabHeatmapRules.grid(points: fleet.liveHeatPoints(tile, kind), aspect: Double(tile.screenAspect),
                                        sigma: LabHeatmapRules.sigma(kind))
        if !grid.isEmpty, let image = LabHeatmapRender.heatImage(LabHeatmapRules.upsample(grid, by: 6), tint: LabHeatShow.tint(kind)) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
        }
    }

    var key: some View {
        HStack(spacing: 12) {
            ForEach(tile.heat.ordered) { kind in
                HStack(spacing: 5) {
                    Circle().fill(LabHeatShow.tint(kind).color).frame(width: 9, height: 9)
                    Text(kind.title).font(.lab(.caption, .semibold))
                }
            }
        }
        .labPill()
    }
}
