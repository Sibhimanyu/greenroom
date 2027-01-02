//
//  LabRecordingsView.swift
//
//  Recordings (docs/specs/lab-web.md LW10, LW12): one list of a person's recordings wherever they are, in rows as on the
//  website. One in WorkDrive says nothing; one still on a laptop or on its way says so; one only on this Mac can be
//  uploaded. Today's cards are `LabRecordingCardView`. `LabRecordingsPage` takes
//  plain values so it can be drawn off-screen; `LabRecordingsView` joins the model's sessions to the server's list.
//
import SwiftUI

struct LabRecordingCard: Equatable, Identifiable {
    var id: String
    var recording: LabRecording
    var subtitle: String
    var images: [CGImage] = []
    var deviceCount = 1
    var loaded = true
    var duration: String?

    static func == (a: LabRecordingCard, b: LabRecordingCard) -> Bool {
        a.recording == b.recording && a.subtitle == b.subtitle && a.images.count == b.images.count && a.loaded == b.loaded && a.duration == b.duration
    }
}

struct LabRecordingsPage: View {
    /// What the scope and the search leave, in the list's order.
    var rows: [LabRecordingCard]
    /// Whether there is anything at all, whatever the scope and search show.
    var any: Bool
    @Binding var scope: LabRecordingScope
    @Binding var query: String
    /// A line over the list: why the WorkDrive part is missing.
    var problem: String?
    var showsDeleted = false
    var now = Date()
    var open: (String) -> Void = { _ in }
    var upload: (String) -> Void = { _ in }
    var delete: (String) -> Void = { _ in }
    var allow: () -> Void = {}
    var menu: (String) -> [LabMenuRow] = { _ in [] }
    var retry: (() -> Void)?
    var showDeleted: () -> Void = {}
    var appear: (String) -> Void = { _ in }
    @State private var width: CGFloat = 1200

    /// The website's widest: the heading and the rows keep it.
    private static let widest: CGFloat = 1120
    private var narrow: Bool { width < 900 }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let problem { problemLine(problem) }
            if !any { empty } else { list }
        }
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { width = geo.size.width }.onChange(of: geo.size.width) { _, new in width = new }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Recordings").labHeading(.page).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if any {
                LabSegmented("Whose", selection: $scope, options: LabRecordingScope.allCases, size: .small) { Text($0.rawValue) }
                    .fixedSize()
                if narrow {
                    LabToolbarSearch(text: $query, prompt: "Search names and notes", label: "Search names and notes")
                } else {
                    LabSearchField(text: $query, prompt: "Search names and notes")
                }
            }
        }
        .frame(maxWidth: Self.widest)
        .padding(.horizontal, LabSpace.page).padding(.top, 4).padding(.bottom, 6)
        .frame(maxWidth: .infinity, minHeight: 60)
    }

    private func problemLine(_ words: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "icloud.slash").labIcon(13, .semibold).accessibilityHidden(true)
            Text(words).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let retry { Button("Try Again", action: retry).buttonStyle(.labPill(.white, .small)) }
        }
        .foregroundStyle(LabColor.ink2)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
        .frame(maxWidth: Self.widest)
        .padding(.horizontal, LabSpace.page).padding(.bottom, 8)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if rows.isEmpty {
                    let none = LabRecordingsRules.none(scope: scope, query: query)
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").labIcon(30, .regular).foregroundStyle(LabColor.muted)
                        Text(none.heading).labHeading(.section)
                        Text(none.words).font(.lab(.small)).foregroundStyle(LabColor.muted).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 60)
                }
                ForEach(rows) { card in
                    LabRecordingRow(card: card, narrow: narrow, now: now, open: { open(card.id) }, upload: { upload(card.id) },
                                    delete: { delete(card.id) }, allow: allow, menu: { menu(card.id) })
                        .onAppear { appear(card.id) }
                }
                if showsDeleted { deleted.padding(.top, 16) }
            }
            .frame(maxWidth: Self.widest)
            .padding(.horizontal, LabSpace.page).padding(.top, 6).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private var deleted: some View {
        Button(action: showDeleted) { Text("Recently deleted").font(.lab(.small, .semibold)) }
            .buttonStyle(.plain).foregroundStyle(LabColor.ink2)
    }

    private var empty: some View {
        VStack(spacing: 16) {
            LabEmptyScreens().padding(.bottom, 12)
            Text("No Lab recordings").labHeading(.page)
            Text("A recording you make, or one that is shared with you, is listed here.")
                .foregroundStyle(LabColor.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if showsDeleted { deleted.padding(.top, 8) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.panel, style: .continuous))
        .padding(.horizontal, LabSpace.page).padding(.bottom, 24)
    }
}

/// One recording in the list (LW12, as on the website): picture, name, where it is, and what can be done.
struct LabRecordingRow: View {
    let card: LabRecordingCard
    var narrow = false
    var now = Date()
    var open: () -> Void = {}
    var upload: () -> Void = {}
    var delete: () -> Void = {}
    var allow: () -> Void = {}
    var menu: () -> [LabMenuRow] = { [] }

    private var recording: LabRecording { card.recording }

    private var status: LabUploadStatus? {
        if recording.local == nil, let cloud = recording.cloud {
            if cloud.ready { return nil }
            let owner = recording.from?.split(separator: " ").first.map(String.init) ?? ""
            return LabRecordingsRules.uploadStatus(cloud.upload, device: recording.device, mine: recording.mine, owner: owner, now: now)
        }
        guard let words = LabRecordingsRules.stateLine(recording.place) else { return nil }
        switch recording.place {
        case .uploading(let percent): return LabUploadStatus(title: words, percent: percent)
        case .stopped: return LabUploadStatus(title: words, warn: true)
        default: return LabUploadStatus(title: words)
        }
    }

    var body: some View {
        let status = status
        HStack(alignment: .center, spacing: narrow ? 12 : 18) {
            Button(action: open) {
                HStack(spacing: narrow ? 12 : 18) {
                    picture
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recording.title).font(.lab(.heading, .semibold)).lineLimit(2)
                        Text(LabRecordingsRules.rowLine(recording, now: now)).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(2)
                        if narrow, let status { statusView(status).padding(.top, 6) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(recording.onlyOnLaptop)
            .accessibilityLabel([recording.title, LabRecordingsRules.rowLine(recording, now: now), status?.title].compactMap { $0 }.joined(separator: ", "))
            if !narrow {
                Group { if let status { statusView(status) } else { Color.clear.frame(height: 1) } }
                    .frame(width: 280, alignment: .leading)
            }
            actions(status).frame(width: narrow ? nil : 140, alignment: .trailing)
        }
        .padding(.vertical, 12).padding(.leading, 12).padding(.trailing, 16)
        .frame(minHeight: 106)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
        .labContextMenu(name: recording.title, rows: recording.onlyOnLaptop ? { [] } : menu)
    }

    private var picture: some View {
        let size = CGSize(width: narrow ? 100 : 132, height: narrow ? 62 : 82)
        return ZStack {
            LabColor.surface
            if !card.images.isEmpty {
                LabMosaic(images: card.images, count: LabSessionBrowseRules.mosaicCount(devices: card.deviceCount), loaded: card.loaded)
            } else {
                Image(systemName: "film").labIcon(18, .regular).foregroundStyle(LabColor.muted)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(recording.playable ? 1 : 0.55)
        .accessibilityHidden(true)
    }

    private func statusView(_ status: LabUploadStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(status.title).font(.lab(.small, .semibold)).monospacedDigit()
                .foregroundStyle(status.warn ? LabColor.amber : LabColor.ink)
            if let percent = status.percent { LabThinBar(value: Double(percent) / 100, track: LabColor.surface) }
            if !status.line.isEmpty { Text(status.line).font(.lab(.small)).foregroundStyle(LabColor.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func actions(_ status: LabUploadStatus?) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if recording.mine, let need = status?.need, !need.isEmpty {
                Button(need == "permission" ? "Allow uploads" : "Connect", action: allow)
                    .buttonStyle(.labPill(.white)).help("Opens Greenroom Lab in your browser.")
            }
            if let word = uploadWord { Button(word, action: upload).buttonStyle(.labPill(.white)) }
            if recording.playable {
                Button(action: open) { LabIconLabel(title: "Watch", symbol: "play", iconSize: 11) }
                    .buttonStyle(.labPill(.main)).accessibilityLabel("Watch \(recording.title)")
            }
            if recording.onlyOnLaptop, recording.mine {
                Button("Delete", action: delete).buttonStyle(.labPill(.white)).accessibilityLabel("Delete \(recording.title)")
            }
        }
        .fixedSize()
    }

    /// A session on this Mac that is not in WorkDrive as it is now.
    private var uploadWord: String? {
        guard recording.local != nil else { return nil }
        switch recording.place {
        case .thisMac, .changedHere: return "Upload"
        case .stopped: return "Try Again"
        default: return nil
        }
    }
}

/// A search field that is always open.
struct LabSearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(LabColor.muted).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused).onExitCommand { text = ""; focused = false }
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(LabColor.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 300, height: 44)
        .background(LabColor.quiet, in: Capsule())
        .overlay { if focused { Capsule().strokeBorder(LabColor.act, lineWidth: 2) } }
        .background { Button("") { focused = true }.keyboardShortcut(LabShortcuts.search.keyboard).opacity(0).accessibilityHidden(true) }
    }
}

struct LabRecordingCardView: View {
    let card: LabRecordingCard
    var narrow = false
    var open: () -> Void = {}
    var upload: () -> Void = {}
    var menu: () -> [LabMenuRow] = { [] }

    private var recording: LabRecording { card.recording }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recording.title).font(.lab(narrow ? .body : .heading, .semibold)).lineLimit(1)
                        Text(card.subtitle).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                    }
                    .padding(.horizontal, narrow ? 6 : 10).padding(.top, narrow ? 6 : 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([recording.title, card.subtitle, LabRecordingsRules.stateLine(recording.place)].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint("Opens the recording")
            state.padding(.horizontal, narrow ? 6 : 10)
            Spacer(minLength: narrow ? 2 : 4)
        }
        .padding(narrow ? 6 : 8)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: narrow ? 18 : LabRadius.card, style: .continuous))
        .labContextMenu(name: recording.title, rows: menu)
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: narrow ? 12 : 16, style: .continuous)
        return Color.clear
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                if !card.images.isEmpty {
                    LabMosaic(images: card.images, count: LabSessionBrowseRules.mosaicCount(devices: card.deviceCount), loaded: card.loaded)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: symbol).labIcon(narrow ? 20 : 26, .regular)
                        Text(card.loaded ? LabRecordingsRules.pictureWords(recording) : "Loading\u{2026}").font(.lab(.caption)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(LabColor.muted).padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LabColor.quietDeep)
                    .accessibilityHidden(true)
                }
            }
            .clipShape(shape)
            .overlay(alignment: .bottomTrailing) {
                if let duration = card.duration {
                    Text(duration).font(.lab(.caption, .semibold)).monospacedDigit().foregroundStyle(LabColor.onAct)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(LabColor.tagScrim, in: Capsule())
                        .padding(8)
                }
            }
    }

    private var symbol: String {
        switch recording.place {
        case .uploading: return "arrow.up.circle"
        case .onLaptop, .queued, .stopped: return "laptopcomputer"
        default: return "film"
        }
    }

    @ViewBuilder private var state: some View {
        let line = LabRecordingsRules.stateLine(recording.place)
        switch recording.place {
        case .workDrive: EmptyView()
        case .uploading(let percent):
            HStack(spacing: 8) {
                Text(line ?? "").monospacedDigit().fixedSize()
                if let percent { LabThinBar(value: Double(percent) / 100) }
            }
            .modifier(LabCardState(amber: false))
        case .onLaptop: words(line ?? "", "clock", amber: true)
        case .queued: words(line ?? "", "clock", amber: false)
        case .stopped: uploadRow(line ?? "", "exclamationmark.triangle", button: recording.local != nil ? "Try Again" : nil)
        case .thisMac: uploadRow(line ?? "", "laptopcomputer", button: "Upload")
        case .changedHere: uploadRow(line ?? "", "arrow.triangle.2.circlepath", button: "Upload")
        }
    }

    private func words(_ text: String, _ symbol: String, amber: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).labIcon(13, .semibold).accessibilityHidden(true)
            Text(text).lineLimit(2)
        }
        .modifier(LabCardState(amber: amber))
    }

    private func uploadRow(_ text: String, _ symbol: String, button: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).labIcon(13, .semibold).accessibilityHidden(true)
            Text(text).lineLimit(1)
            Spacer(minLength: 4)
            if let button {
                Button(action: upload) { LabIconLabel(title: button, symbol: "arrow.up", iconSize: 11) }
                    .buttonStyle(.labPill(.white, .mini)).fixedSize()
            }
        }
        .modifier(LabCardState(amber: true))
    }
}

private struct LabCardState: ViewModifier {
    var amber: Bool
    func body(content: Content) -> some View {
        content.font(.lab(.caption, .semibold)).foregroundStyle(amber ? LabColor.amber : LabColor.ink)
            .frame(minHeight: 28).padding(.top, 4)
    }
}

/// A thin progress bar: lime fill, never text.
struct LabThinBar: View {
    var value: Double
    var track: Color = LabColor.quietDeep

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(LabColor.live).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Three made-up screens, tilted, for the empty list.
struct LabEmptyScreens: View {
    var body: some View {
        ZStack {
            screen(LabColor.sage).rotationEffect(.degrees(-6)).offset(x: -140, y: 14)
            screen(LabColor.wheat).rotationEffect(.degrees(6)).offset(x: 140, y: 14)
            screen(LabColor.terracotta)
        }
        .frame(width: 560, height: 230)
        .accessibilityHidden(true)
    }

    private func screen(_ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) { ForEach(0..<3, id: \.self) { _ in Circle().fill(LabColor.quietDeep).frame(width: 7, height: 7) } }
            RoundedRectangle(cornerRadius: 4).fill(LabColor.quietDeep).frame(width: 130, height: 10)
            HStack(spacing: 10) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(accent).frame(height: 62) } }
            RoundedRectangle(cornerRadius: 4).fill(LabColor.quiet).frame(height: 10)
            Capsule().fill(LabColor.act).frame(width: 74, height: 18)
        }
        .padding(14)
        .frame(width: 260)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: LabColor.shadow, radius: 14, y: 10)
    }
}

/// Recently deleted: what was deleted from WorkDrive, for thirty days.
struct LabRecentlyDeletedPage: View {
    var recordings: [LabCloudRecording]
    var back: () -> Void = {}
    var restore: (LabCloudRecording) -> Void = { _ in }
    var deleteForGood: (LabCloudRecording) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button(action: back) { Label("Recordings", systemImage: "chevron.left").labelStyle(.iconOnly).labIcon(15, .semibold) }
                    .buttonStyle(.labPill(.quiet, .large, round: true))
                    .keyboardShortcut(LabShortcuts.backToSessions.keyboard)
                    .help("Back to Recordings (Esc)").accessibilityLabel("Back to Recordings")
                Text("Recently deleted").labHeading(.page).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            Text("Recordings deleted from WorkDrive stay here for 30 days. Ones you moved to the Trash on this Mac are in the Finder\u{2019}s Trash.")
                .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    if recordings.isEmpty {
                        LabPanelEmpty(symbol: "trash", title: "Nothing here", words: "What you delete from WorkDrive shows up here.")
                    }
                    ForEach(recordings) { r in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).font(.lab(.body, .semibold)).lineLimit(1)
                                Text(LabRecordingsRules.purgeWords(r.purgeAt)).font(.lab(.small)).foregroundStyle(LabColor.muted)
                            }
                            Spacer(minLength: 8)
                            Button("Restore") { restore(r) }.buttonStyle(.labPill(.white, .small))
                            Button("Delete for Good\u{2026}") { deleteForGood(r) }.buttonStyle(.labPill(.white, .small))
                        }
                        .padding(14)
                        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal, LabSpace.page).padding(.top, 4).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
