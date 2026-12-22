//
//  LabSessionsView.swift
//
//  Sessions: the browse grid (docs/specs/lab-ux.md, "Sessions"). Each session is a tile: a mosaic of its testers' first screens
//  (one, two or 2 x 2), the name, "22 Dec 2026, 10:30 · 12 min", and the testers' labels. The toolbar search looks in names, tester labels
//  and notes. A click opens the watch page. `LabSessionsPage` takes plain values so it can be drawn off-screen.
//
import SwiftUI

struct LabSessionTile: Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var testers: String
    var images: [CGImage]
    var deviceCount: Int

    static func == (a: LabSessionTile, b: LabSessionTile) -> Bool {
        a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.testers == b.testers && a.images.count == b.images.count
    }
}

struct LabSessionsPage: View {
    var tiles: [LabSessionTile]
    var query = ""
    /// Every session on disk, whatever the search shows.
    var recorded = 0
    var open: (String) -> Void = { _ in }
    var showInFinder: (String) -> Void = { _ in }
    var trash: (String) -> Void = { _ in }
    var showMachines: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            if recorded > 0 { header }
            grid
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Sessions").font(.system(size: 20, weight: .heavy)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Text("\(recorded) recorded").font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4)
    }

    private var grid: some View {
        ScrollView {
            if tiles.isEmpty {
                empty.frame(maxWidth: .infinity).padding(.top, 80)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 340), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(tiles) { tile in
                        Button { open(tile.id) } label: { LabSessionTileView(tile: tile) }
                            .greenroomTile(role: .browse, radius: 12)
                            .contextMenu {
                                Button("Open") { open(tile.id) }
                                Button("Show in Finder") { showInFinder(tile.id) }
                                Divider()
                                Button("Move to Trash", role: .destructive) { trash(tile.id) }
                            }
                            .accessibilityLabel("\(tile.title), \(tile.subtitle)")
                            .accessibilityHint("Opens the session to watch it")
                    }
                }
                .padding(20)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if query.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.stack").font(.system(size: 30)).foregroundStyle(.tertiary)
                Text("No sessions yet").font(.system(size: 15, weight: .bold))
                Text("A session is what you record from your machines. Press Record on a machine, or Record all.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button("Show Machines", action: showMachines).buttonStyle(.borderedProminent).tint(Brand.buttonFill)
            }
        } else {
            Text(LabSessionBrowseRules.noResults(query: query)).font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct LabSessionTileView: View {
    let tile: LabSessionTile

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LabMosaic(images: tile.images, count: LabSessionBrowseRules.mosaicCount(devices: tile.deviceCount))
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(8)
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.title).font(.system(size: 14, weight: .bold)).foregroundStyle(.primary).lineLimit(2).truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                Text(tile.subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if !tile.testers.isEmpty {
                    Text(tile.testers).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// One, two (side by side) or four (2 x 2) first screens, each whole (letterboxed on dark, never cropped); a quiet block where a picture is not there yet.
struct LabMosaic: View {
    let images: [CGImage]
    let count: Int

    var body: some View {
        GeometryReader { g in
            let columns = count >= 3 ? 2 : count
            let rows = count >= 3 ? 2 : 1
            let w = (g.size.width - CGFloat(columns - 1) * 2) / CGFloat(columns)
            let h = (g.size.height - CGFloat(rows - 1) * 2) / CGFloat(rows)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.9)
                ForEach(0..<count, id: \.self) { i in
                    cell(i).frame(width: w, height: h).clipped()
                        .offset(x: CGFloat(i % columns) * (w + 2), y: CGFloat(i / columns) * (h + 2))
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func cell(_ i: Int) -> some View {
        if images.indices.contains(i) {
            Image(decorative: images[i], scale: 1).resizable().aspectRatio(contentMode: .fit)
        } else {
            ZStack { Color.white.opacity(0.06); Image(systemName: "display").foregroundStyle(.white.opacity(0.25)) }
        }
    }
}

struct LabSessionsView: View {
    @ObservedObject var model: LabModel

    var body: some View {
        LabSessionsPage(
            tiles: model.visibleSessions.map { s in
                let d = model.details[s.folderName]
                return LabSessionTile(id: s.folderName, title: s.title,
                                      subtitle: LabSessionBrowseRules.subtitle(date: s.createdAt, seconds: d?.seconds ?? s.lengthSeconds),
                                      testers: LabSessionBrowseRules.testersWords(labels: s.testerLabels),
                                      images: d?.images ?? [], deviceCount: s.deviceCount)
            },
            query: model.search,
            recorded: model.sessions.count,
            open: { id in model.openSession = model.sessions.first { $0.folderName == id } },
            showInFinder: { id in if let s = model.sessions.first(where: { $0.folderName == id }) { model.showInFinder(s) } },
            trash: { id in if let s = model.sessions.first(where: { $0.folderName == id }) { model.trash(s) } },
            showMachines: { model.tab = .machines })
    }
}
