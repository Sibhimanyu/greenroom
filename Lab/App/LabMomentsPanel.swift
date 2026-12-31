//
//  LabMomentsPanel.swift
//
//  The watch page's side panel: Moments (chips by group, a types menu, rows that jump and can save a clip), Transcript
//  (`LabTranscriptPanel.swift`) and Heatmaps (one map of the whole take). It sits on the window's own backdrop.
//
import AppKit
import SwiftUI

struct LabWatchPanel: View {
    @ObservedObject var player: LabPlayerModel
    @Binding var tab: LabWatchTab
    @ObservedObject private var transcripts = LabTranscriptQueue.shared
    @ObservedObject private var gazeQueue = LabGazeQueue.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            LabSegmented("Panel", selection: $tab, options: LabWatchTab.allCases, size: .small, track: LabColor.quietDeep) { Text($0.rawValue) }
                .fullWidth()
                .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
            switch tab {
            case .moments: moments
            case .transcript: LabTranscriptPanel(player: player)
            case .heatmaps: heatmaps
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: player.takeURL) { transcripts.load(take: player.takeURL) }
    }

    // MARK: Moments

    private var moments: some View {
        VStack(spacing: 0) {
            if !player.deviceItems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    chips
                    if player.deviceItems.contains(where: { $0.mark != nil }) { tagChips }
                    HStack {
                        Text(countWords).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                        Spacer()
                        typesMenu
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            momentRows
            if !player.deviceItems.isEmpty {
                Rectangle().fill(LabColor.line).frame(height: 1).padding(.horizontal, 16)
                Text("\u{2190} \u{2192} jump between moments \u{00B7} J K L skip and play")
                    .font(.lab(.caption)).foregroundStyle(LabColor.muted).padding(.top, 8).padding(.bottom, 14).padding(.horizontal, 12)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var countWords: String {
        LabScreenShowRules.countWords(shown: player.visibleItems, all: player.deviceItems, filtered: player.isFiltered)
    }

    private var chips: some View {
        LabFlowRow(spacing: 6) {
            chip("All", group: nil)
            ForEach([LabMomentGroup.section, .note, .trouble, .control, .talk, .problem], id: \.self) { g in
                if player.deviceItems.contains(where: { $0.matches(g) }) { chip(g.title, group: g) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ title: String, group: LabMomentGroup?) -> some View {
        let on = player.focus == group
        let count = group.map { g in player.deviceItems.filter { $0.matches(g) }.count }
        return Button { player.focus = on ? nil : group } label: {
            HStack(spacing: 4) {
                if group == .tag { Image(systemName: "tag.fill").labIcon(9).foregroundStyle(on ? LabColor.onAct : LabColor.muted) }
                else if group == .trouble { Circle().strokeBorder(on ? LabColor.onAct : LabColor.ink.opacity(0.65), lineWidth: 1).frame(width: 8, height: 8) }
                else if let group { Circle().fill(on ? LabColor.onAct : group.color).frame(width: 7, height: 7) }
                Text(title).font(.lab(.caption, .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? LabColor.onAct : LabColor.ink)
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(on ? LabColor.act : LabColor.surface))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(count.map { "Show only \(title.lowercased()) (\($0))" + (group == .trouble ? ". Suggestions of where to look." : "") } ?? "Show every moment")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The Tags chip on a line of its own; while it is on, one chip beside it for each tag this tester has.
    private var tagChips: some View {
        let marks = player.deviceItems.compactMap(\.mark)
        let present = LabTag.allCases.compactMap { tag in marks.last { $0.tag == tag } }
        return LabFlowRow(spacing: 6) {
            chip(LabMomentGroup.tag.title, group: .tag)
            ForEach(player.focus == .tag ? present : [], id: \.tag) { mark in
                let on = player.tagFocus == mark.tag
                let count = marks.filter { $0.tag == mark.tag }.count
                Button { player.tagFocus = on ? nil : mark.tag } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mark.tag.symbol).labIcon(11).foregroundStyle(on ? LabColor.onAct : mark.tag.color)
                        Text(mark.name).font(.lab(.caption, .semibold)).lineLimit(1)
                        Text("\(count)").font(.lab(.caption)).monospacedDigit().foregroundStyle(on ? LabColor.onAct : LabColor.muted)
                    }
                    .foregroundStyle(on ? LabColor.onAct : LabColor.ink)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(Capsule().fill(on ? LabColor.act : LabColor.surface))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var typesMenu: some View {
        LabMenuButton(name: "Filter moments by type", rows: typeRows) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                Text(player.hiddenCategories.isEmpty ? "All types" : "\(player.hiddenCategories.count) types hidden")
            }
            .font(.lab(.caption, .semibold)).foregroundStyle(LabColor.ink2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().accessibilityLabel("Filter moments by type")
    }

    private func typeRows() -> [LabMenuRow] {
        let player = player
        let types = player.categories.map { c in
            LabMenuRow.toggle(c.title, id: "type-\(c.title)", isOn: !player.hiddenCategories.contains(c)) { on in
                if on { player.hiddenCategories.remove(c) } else { player.hiddenCategories.insert(c) }
            }
        }
        var all = LabMenuRow("Show all") { player.hiddenCategories = [] }
        all.isStaying = true
        return LabMenuRules.groups([types, [all]])
    }

    private var momentRows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let items = player.visibleItems
                    let current = player.currentIndex
                    // The search also looks in what was said.
                    let said = player.search.isEmpty ? [] : player.transcriptLines(transcripts.transcript(for: player.takeURL))
                    if items.isEmpty, said.isEmpty { momentsEmpty }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        LabMomentRow(item: item, current: current == index,
                                     jump: { player.jump(to: item) }, clip: { player.saveClip(aroundMs: item.ms) },
                                     clipWhy: player.clipBlockReason)
                            .id(item.id)
                    }
                    if !said.isEmpty {
                        Text("In the transcript").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
                            .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                        ForEach(Array(said.enumerated()), id: \.offset) { _, line in
                            LabTranscriptRow(player: player, line: line, current: false)
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .onChange(of: player.currentIndex) { _, index in
                if let index, player.visibleItems.indices.contains(index) {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(player.visibleItems[index].id, anchor: .center) }
                }
            }
        }
    }

    private var gazeBusy: Bool {
        switch gazeQueue.state(for: player.takeURL) {
        case .waiting, .running: return true
        default: return false
        }
    }

    /// The pass over the camera recording with the larger gaze model (R44), the way the transcript shows its own.
    @ViewBuilder private var gazeProgress: some View {
        switch gazeQueue.state(for: player.takeURL) {
        case .idle: EmptyView()
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.triangle")
                .font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
        case .waiting: gazeRunning(value: nil)
        case .running(let value): gazeRunning(value: value)
        }
    }

    private func gazeRunning(value: Double?) -> some View {
        let words = gazeQueue.isHeld ? "Gaze waits until the recording stops"
            : value.map { "Reading gaze\u{2026} \(Int($0 * 100))%" } ?? "Gaze is waiting its turn"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(words).font(.lab(.small, .semibold)).monospacedDigit()
                Spacer(minLength: 8)
                Button("Cancel") { gazeQueue.cancel(take: player.takeURL) }.buttonStyle(.labPill(.white, .mini))
                    .help("Stops reading gaze from this take. What is there now stays.")
            }
            if let value { ProgressView(value: value).controlSize(.small) }
        }
    }

    private var momentsEmpty: some View {
        let nothing = player.deviceItems.isEmpty
        let words = nothing ? "Clicks, talk, notes, tags and lost contact show up here."
            : player.search.isEmpty ? "No moment of this kind for this tester." : "No moment matches \u{201C}\(player.search)\u{201D}."
        return VStack(spacing: 8) {
            LabPanelEmpty(symbol: nothing ? "clock" : "magnifyingglass", title: nothing ? "Nothing was logged" : "Nothing to show", words: words)
            if !nothing { Button("Show all moments") { player.clearFilters() }.buttonStyle(.labPill(.white, .small)) }
        }
    }

    // MARK: Heatmaps

    private var heatmaps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LabSegmented("Heatmap", selection: $player.heatMode, options: LabPlayerHeatMode.allCases, size: .small, track: LabColor.quietDeep) { mode in
                    Text(mode.title)
                }
                .fullWidth()
                gazeProgress
                if player.heatMode == .off {
                    Text("Live builds the map as the video plays. Whole take shows everything at once. Both are drawn over the video.")
                        .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 8) {
                        ForEach([LabHeatmapMode.clicks, .pointer, .gaze], id: \.self) { source in
                            Button(source.title) { player.heatSource = source }
                                .buttonStyle(.labPill(player.heatSource == source ? .main : .white, .small))
                                .accessibilityAddTraits(player.heatSource == source ? .isSelected : [])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Show")
                    if player.screenFile != nil {
                        LabSegmented("Screens", selection: $player.heatScope, options: LabHeatScope.allCases, size: .small, track: LabColor.quietDeep) { Text($0.title) }
                            .fullWidth()
                    }
                    if player.heatSource.isExperimental { ExperimentalTag() }
                    // While the recording is still being read, "no gaze" would not be true.
                    if let why = player.heatNoData, !(player.heatSource == .gaze && gazeBusy) {
                        Label(why, systemImage: "exclamationmark.triangle")
                            .font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                    } else if player.heatData != nil {
                        Text(player.heatBadge).font(.lab(.small)).monospacedDigit().foregroundStyle(LabColor.muted)
                    }
                    if let note = player.gazeNote, player.heatNoData == nil {
                        Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle" : "info.circle")
                            .font(.lab(.small)).foregroundStyle(note.isWarning ? LabColor.amber : LabColor.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = player.heatmapError { Text(error).font(.lab(.small)).foregroundStyle(LabColor.amber) }
                    Button("Export PNG\u{2026}") { player.exportHeatmap() }
                        .buttonStyle(.labPill(.white, .small))
                        .unavailable(because: player.canExportHeatmap ? nil : "There is no map to save yet.")
                        .help(player.heatSource.isExperimental ? "Saves the picture with \"Experimental\" in its name and caption" : "Saves the picture as a PNG")
                }
                LabScreenStrip(player: player)
            }
            .onReceive(gazeQueue.$written.dropFirst()) { _ in player.reloadGaze() }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Items left to right, on a new line when they do not fit.
struct LabFlowRow: Layout {
    var spacing: CGFloat = 4

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let s = view.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

struct LabPanelEmpty: View {
    let symbol: String
    let title: String
    let words: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).labIcon(24, .regular).foregroundStyle(LabColor.muted)
            Text(title).font(.lab(.heading, .semibold))
            Text(words).font(.lab(.small)).foregroundStyle(LabColor.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.top, 32)
    }
}

private struct LabMomentRow: View {
    let item: LabTimelineItem
    let current: Bool
    let jump: () -> Void
    let clip: () -> Void
    let clipWhy: String?
    @State private var hovering = false

    private var suggested: Bool { item.group == .trouble }

    var body: some View {
        Button(action: jump) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ChatLogRules.clock(ms: item.ms)).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted).frame(width: 40, alignment: .leading)
                Image(systemName: item.symbol).labIcon(12, .semibold).foregroundStyle(item.color).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text).font(.lab(.small, item.isNote ? .semibold : .regular)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if suggested { Text("Suggested").font(.lab(.caption)).foregroundStyle(LabColor.muted) }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10).padding(.trailing, 30).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous).fill(LabColor.surface.opacity(current ? 1 : hovering ? 0.6 : 0)))
            .overlay(alignment: .leading) {
                if current { Capsule().fill(LabColor.live).frame(width: 3).padding(.vertical, 8) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering {
                Button(action: clip) { Image(systemName: "scissors").labIcon(12) }
                    .buttonStyle(.labPill(.quiet, .mini, round: true)).padding(.trailing, 4).unavailable(because: clipWhy).help(clipWhy ?? "Save a clip of this moment").accessibilityLabel("Save a clip")
            }
        }
        .onHover { hovering = $0 }
        .labContextMenu(name: "Moment") {
            [LabMenuRow("Jump Here", action: jump),
             LabMenuRow("Save Clip\u{2026}", unavailable: clipWhy, action: clip),
             LabMenuRow("Copy") {
                 NSPasteboard.general.clearContents()
                 NSPasteboard.general.setString("\(ChatLogRules.clock(ms: item.ms))  \(item.text)" + (suggested ? " (suggested)" : ""), forType: .string)
             }]
        }
        .help(suggested ? "A suggestion of where to look, not a finding" : "")
        .accessibilityHint("Jumps to this moment")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
