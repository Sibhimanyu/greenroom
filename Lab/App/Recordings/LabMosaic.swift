//
//  LabMosaic.swift
//
//  The pictures on a recording's card.
//
import SwiftUI

/// One, two (side by side) or four (2 x 2) first screens, each whole (never cropped), on a quiet ground; a session with
/// no pictures says so.
struct LabMosaic: View {
    let images: [CGImage]
    let count: Int
    var loaded = true

    var body: some View {
        Group {
            if images.isEmpty { placeholder(loaded ? "No picture" : "Loading\u{2026}", symbol: loaded ? "film" : "clock") }
            else { screens }
        }
        .background(LabColor.quietDeep)
        .accessibilityHidden(true)
    }

    private var screens: some View {
        GeometryReader { g in
            let columns = count >= 3 ? 2 : count
            let rows = count >= 3 ? 2 : 1
            let w = (g.size.width - CGFloat(columns - 1) * 4) / CGFloat(columns)
            let h = (g.size.height - CGFloat(rows - 1) * 4) / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                ForEach(0..<count, id: \.self) { i in
                    cell(i).frame(width: w, height: h)
                        .offset(x: CGFloat(i % columns) * (w + 4), y: CGFloat(i / columns) * (h + 4))
                }
            }
        }
    }

    @ViewBuilder private func cell(_ i: Int) -> some View {
        if images.indices.contains(i) {
            Image(decorative: images[i], scale: 1).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            placeholder(nil, symbol: "display")
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LabColor.quiet))
        }
    }

    private func placeholder(_ words: String?, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).labIcon(words == nil ? 14 : 22, .regular).foregroundStyle(LabColor.muted)
            if let words { Text(words).font(.lab(.caption)).foregroundStyle(LabColor.muted) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
