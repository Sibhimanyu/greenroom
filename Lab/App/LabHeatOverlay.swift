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
    let aspect: Double

    var body: some View {
        let grid = LabHeatmapRules.grid(points: points, aspect: aspect, sigma: LabHeatmapRules.sigma(mode))
        ZStack {
            if !grid.isEmpty, let image = LabHeatmapRender.heatImage(grid) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
            if mode == .clicks {
                Canvas { context, size in
                    let r = max(2.5, size.width * 0.0055)
                    for p in points {
                        let dot = Path(ellipseIn: CGRect(x: p.x * size.width - r, y: p.y * size.height - r, width: r * 2, height: r * 2))
                        context.fill(dot, with: .color(.white.opacity(0.95)))
                        context.stroke(dot, with: .color(.black.opacity(0.7)), lineWidth: max(1, r * 0.3))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The player's map, following the playhead.
struct LabPlayerHeatLayer: View {
    @ObservedObject var player: LabPlayerModel

    var body: some View {
        LabHeatLayerView(mode: player.overlayMode, points: player.overlayPoints(), aspect: Double(player.screenAspect))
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
                        LabHeatLayerView(mode: tile.heatMode, points: fleet.liveHeatPoints(tile), aspect: Double(tile.screenAspect))
                    }
                }
                if tile.showGazeDot, tile.gaze.isReady, let p = tile.gazePoint {
                    Circle().strokeBorder(Color.white, lineWidth: 2).background(Circle().fill(Color.white.opacity(0.25)))
                        .shadow(color: .black.opacity(0.6), radius: 3)
                        .frame(width: 28, height: 28)
                        .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The pill on a picture: which map and, in the player, over what time.
struct LabHeatControl<Extra: View>: View {
    @Binding var mode: LabHeatmapMode
    var range: Binding<LabHeatRange>?
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 6) {
            if mode.isExperimental { ExperimentalTag() }
            Menu {
                Picker("Heatmap", selection: $mode) {
                    ForEach(LabHeatmapMode.allCases) { m in Text(m.isExperimental ? "\(m.title) (Experimental)" : m.title).tag(m) }
                }
                .pickerStyle(.inline)
                if let range, mode != .off {
                    Picker("Time", selection: range) {
                        ForEach(LabHeatRange.choices, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                extra()
            } label: {
                Text("Heatmap: " + mode.title + (range.map { mode == .off ? "" : " \u{00B7} \($0.wrappedValue.title)" } ?? ""))
                    .font(.system(size: 11.5))
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 6).greenroomGlass(in: Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Heatmap over the picture")
    }
}
