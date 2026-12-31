//
//  LabSessionsView.swift
//
//  Sessions: the browse grid (docs/specs/lab-ux.md, "Sessions"). Each session is a tile: a mosaic of its testers' first screens
//  (one, two or 2 x 2), the name, "22 Dec 2026, 10:30 · 12 min", and the testers' labels. The toolbar search looks in names, tester labels
//  and notes. A click opens the watch page; Rename in the context menu edits the name in place. `LabSessionsPage` takes plain values so it can be drawn off-screen.
//
import SwiftUI

struct LabSessionTile: Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var testers: String
    var images: [CGImage]
    var deviceCount: Int
    /// False while the first screens are still being read.
    var loaded = true
    /// Where its copy in WorkDrive stands; empty when it was never uploaded.
    var cloud = ""

    static func == (a: LabSessionTile, b: LabSessionTile) -> Bool {
        a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.testers == b.testers && a.images.count == b.images.count && a.loaded == b.loaded && a.cloud == b.cloud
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
    var rename: (String, String) -> Void = { _, _ in }
    /// Upload and share, for one card (`LabCloudRules.actions`).
    var cloudItems: (String) -> [LabCloudMenuItem] = { _ in [] }
    var perform: (String, LabCloudAction) -> Void = { _, _ in }
    @State private var renaming: String?

    var body: some View {
        VStack(spacing: 0) {
            if recorded > 0 { header }
            grid
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Sessions").labHeading(.page).accessibilityAddTraits(.isHeader)
            Text("\(recorded) recorded").foregroundStyle(LabColor.muted).padding(.top, 6)
            Spacer()
        }
        .padding(.horizontal, LabSpace.page).padding(.top, 12).padding(.bottom, 2)
    }

    private var grid: some View {
        ScrollView {
            if tiles.isEmpty {
                empty.frame(maxWidth: .infinity).padding(.top, 80)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270, maximum: 390), spacing: LabSpace.gap, alignment: .top)], alignment: .leading, spacing: LabSpace.gap) {
                    ForEach(tiles) { tile in
                        if renaming == tile.id {
                            LabSessionTileView(tile: tile, rename: { name in
                                if let name { rename(tile.id, name) }
                                if renaming == tile.id { renaming = nil }
                            })
                            .labCard()
                        } else {
                            Button { open(tile.id) } label: { LabSessionTileView(tile: tile) }
                                .labCardButton()
                                .labContextMenu(name: tile.title) {
                                    var bin = LabMenuRow("Move to Trash") { trash(tile.id) }
                                    bin.destructive = true
                                    let upload = cloudItems(tile.id).map { item in
                                        LabMenuRow(item.title, unavailable: item.reason) { perform(tile.id, item.action) }
                                    }
                                    return LabMenuRules.groups([[LabMenuRow("Open") { open(tile.id) },
                                                                 LabMenuRow("Rename") { renaming = tile.id },
                                                                 LabMenuRow("Show in Finder") { showInFinder(tile.id) }], upload, [bin]])
                                }
                                .accessibilityLabel("\(tile.title), \(tile.subtitle)")
                                .accessibilityHint("Opens the session to watch it")
                        }
                    }
                }
                .padding(.horizontal, LabSpace.page).padding(.vertical, 16)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if query.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.stack").labIcon(30, .regular).foregroundStyle(LabColor.muted)
                Text("No sessions yet").labHeading(.section)
                Text("A session is what you record from your machines. Press Record on a machine, or Record all.")
                    .foregroundStyle(LabColor.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button("Show Machines", action: showMachines).buttonStyle(.labPill(.main))
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass").labIcon(30, .regular).foregroundStyle(LabColor.muted)
                Text(LabSessionBrowseRules.noResults(query: query)).labHeading(.section)
                Text("Search looks in session names, testers and notes.").font(.lab(.small)).foregroundStyle(LabColor.muted)
            }
        }
    }
}

struct LabSessionTileView: View {
    let tile: LabSessionTile
    /// Set while the name is being edited; called with nil when the edit is dropped.
    var rename: ((String?) -> Void)? = nil
    @State private var typed = ""
    @State private var edit = LabRenameEdit()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LabMosaic(images: tile.images, count: LabSessionBrowseRules.mosaicCount(devices: tile.deviceCount), loaded: tile.loaded)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
                .padding(10)
            VStack(alignment: .leading, spacing: 2) {
                if let rename {
                    TextField("Name", text: $typed).textFieldStyle(.lab(fill: LabColor.surface, height: 34))
                        .focused($focused)
                        .onAppear { typed = tile.title; focused = true }
                        .onSubmit { finish(typed, rename) }
                        .onExitCommand { finish(nil, rename) }
                        .onChange(of: focused) { _, on in if !on { finish(typed, rename) } }
                        .accessibilityLabel("Session name")
                } else {
                    Text(tile.title).font(.lab(.heading, .semibold)).lineLimit(2).truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                }
                Text(tile.subtitle).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                if !tile.testers.isEmpty {
                    Text(tile.testers).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                }
                if !tile.cloud.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "icloud").labIcon(11, .semibold).accessibilityHidden(true)
                        Text(tile.cloud).lineLimit(1)
                    }
                    .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func finish(_ name: String?, _ rename: (String?) -> Void) {
        if edit.finish() { rename(name) }
    }
}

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

struct LabSessionsView: View {
    @ObservedObject var model: LabModel
    @ObservedObject private var cloud: LabCloud

    init(model: LabModel) {
        self.model = model
        cloud = model.cloud
    }

    private func session(_ id: String) -> LabSessionSummary? { model.sessions.first { $0.folderName == id } }
    private func path(_ s: LabSessionSummary) -> String { model.sessionFolder(s).path }

    var body: some View {
        LabSessionsPage(
            tiles: model.visibleSessions.map { s in
                let d = model.details[s.folderName]
                return LabSessionTile(id: s.folderName, title: s.title,
                                      subtitle: LabSessionBrowseRules.subtitle(date: s.createdAt, seconds: d?.seconds ?? s.lengthSeconds),
                                      testers: LabSessionBrowseRules.testersWords(labels: s.testerLabels),
                                      images: d?.images ?? [], deviceCount: s.deviceCount, loaded: d != nil,
                                      cloud: LabCloudRules.line(cloud.uploads.state(path(s)), onCard: true))
            },
            query: model.search,
            recorded: model.sessions.count,
            open: { id in model.openSession = model.sessions.first { $0.folderName == id } },
            showInFinder: { id in if let s = model.sessions.first(where: { $0.folderName == id }) { model.showInFinder(s) } },
            trash: { id in if let s = model.sessions.first(where: { $0.folderName == id }) { model.trash(s) } },
            showMachines: { model.tab = .machines },
            rename: { id, name in if let s = model.sessions.first(where: { $0.folderName == id }) { model.rename(s, to: name) } },
            cloudItems: { id in
                guard let s = session(id) else { return [] }
                return LabCloudRules.actions(cloud.uploads.state(path(s)), hasCopy: cloud.uploads.hasCopy(path(s)),
                                             recording: cloud.uploads.recording, hasTakes: !model.takeNames(s).isEmpty,
                                             available: cloud.available)
            },
            perform: { id, action in
                if let s = session(id) { cloud.perform(action, folder: model.sessionFolder(s), title: s.title) }
            })
        .task(id: cloud.uploads.records.map(\.lastUpdated)) {
            for r in cloud.uploads.records { await cloud.uploads.checkChanged(r.folderPath) }
        }
    }
}
