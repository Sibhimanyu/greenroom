//
//  LabScreenStrip.swift
//
//  The screens in the Heatmaps tab (docs/specs/lab.md R51): a card for each with its picture, its map, clicks, time and
//  visits. The one under the playhead is outlined; choosing one goes there.
//
import SwiftUI

struct LabScreenStrip: View {
    @ObservedObject var player: LabPlayerModel

    var body: some View {
        if !player.screenHidden(player.selected) {
            switch player.screens.state {
            case .none: EmptyView()
            case .waiting:
                section { note("Screens are found after the recording ends.") }
            case .finding(let done):
                section {
                    let words = "Finding screens\u{2026} \(Int((done * 100).rounded()))%"
                    Text(words).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    ProgressView(value: done).controlSize(.small).accessibilityLabel(words)
                }
            case .failed(let why):
                section {
                    Label(why, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12)).foregroundStyle(Color.labAmberText).fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { player.screens.retry() }.controlSize(.small)
                }
            case .ready:
                section {
                    let current = player.currentScreen
                    LazyVStack(spacing: 4) {
                        ForEach(player.screenCards) { card in
                            // Everything a row draws is handed to it: a row holding only the player would not redraw when its
                            // picture arrives.
                            LabScreenCardRow(card: card, current: card.id == current, still: player.screens.stills[card.id], mode: player.heatSource,
                                             points: player.cardPoints(card.id), aspect: Double(player.screenAspect),
                                             choose: { player.showScreen(card) },
                                             load: { await player.screens.loadStill(screen: card.id, atMs: card.stillMs) })
                        }
                    }
                    .padding(.horizontal, -8)
                }
            }
        }
    }

    private func section<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Screens").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct LabScreenCardRow: View {
    let card: LabScreenCard
    let current: Bool
    let still: CGImage?
    let mode: LabHeatmapMode
    let points: [LabHeatPoint]
    let aspect: Double
    let choose: () -> Void
    let load: () async -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                LabScreenThumb(still: still, mode: mode, points: points, aspect: aspect)
                    .equatable()
                    .frame(width: 128, height: 128 / max(aspect, 1.2))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(current ? Brand.green : Color.primary.opacity(0.14), lineWidth: current ? 2 : 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(card.countWords).font(.system(size: 11)).monospacedDigit()
                    Text("\(card.timeWords) \u{00B7} \(card.visitWords)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(current ? 0.10 : hovering ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Go to \(card.title.prefix(1).lowercased() + card.title.dropFirst())")
        .accessibilityLabel(card.spoken)
        .accessibilityHint("Goes to this screen")
        .accessibilityAddTraits(current ? .isSelected : [])
        .task(id: card.id) { await load() }
    }
}

/// The still with its map. Equal inputs are not drawn again, though the page redraws with the playhead.
private struct LabScreenThumb: View, Equatable {
    let still: CGImage?
    let mode: LabHeatmapMode
    let points: [LabHeatPoint]
    let aspect: Double

    static func == (a: Self, b: Self) -> Bool { a.still === b.still && a.mode == b.mode && a.points == b.points && a.aspect == b.aspect }

    var body: some View {
        ZStack {
            Color.black
            if let still { Image(decorative: still, scale: 1).resizable().interpolation(.medium) }
            // The same veil as an exported map, so a bright screen does not wash the heat out.
            Color.black.opacity(points.isEmpty ? 0 : 0.28)
            LabHeatLayerView(mode: mode, points: points, aspect: aspect)
        }
        .accessibilityHidden(true)
    }
}
