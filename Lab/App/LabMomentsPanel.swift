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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            GreenroomUnderlineTabs("Panel", selection: $tab, options: LabWatchTab.allCases) { Text($0.rawValue) }
                .padding(.horizontal, 16).padding(.top, 12)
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
                        Text(countWords).font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        typesMenu
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            momentRows
            if !player.deviceItems.isEmpty {
                Divider()
                Text("\u{2190} \u{2192} jump between moments \u{00B7} J K L skip and play")
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 8)
            }
        }
    }

    private var countWords: String {
        LabScreenShowRules.countWords(shown: player.visibleItems, all: player.deviceItems, filtered: player.isFiltered)
    }

    private var chips: some View {
        LabFlowRow(spacing: 4) {
            chip("All", group: nil)
            ForEach([LabMomentGroup.note, .trouble, .control, .talk, .problem], id: \.self) { g in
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
                if group == .tag { Image(systemName: "tag.fill").font(.system(size: 8)).foregroundStyle(.secondary) }
                else if group == .trouble { Circle().strokeBorder(Color.primary.opacity(0.65), lineWidth: 1).frame(width: 7, height: 7) }
                else if let group { Circle().fill(group.color).frame(width: 6, height: 6) }
                Text(title).font(.system(size: 11, weight: on ? .semibold : .medium)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 8).frame(height: 22)
            .background(Capsule().fill(Color.primary.opacity(on ? 0.20 : 0.05)))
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
        return LabFlowRow(spacing: 4) {
            chip(LabMomentGroup.tag.title, group: .tag)
            ForEach(player.focus == .tag ? present : [], id: \.tag) { mark in
                let on = player.tagFocus == mark.tag
                let count = marks.filter { $0.tag == mark.tag }.count
                Button { player.tagFocus = on ? nil : mark.tag } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mark.tag.symbol).font(.system(size: 10)).foregroundStyle(mark.tag.color)
                        Text(mark.name).font(.system(size: 11, weight: on ? .semibold : .medium)).lineLimit(1)
                        Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(Color.primary.opacity(on ? 0.20 : 0)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(on ? 0 : 0.14), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var typesMenu: some View {
        Menu {
            ForEach(player.categories, id: \.self) { c in
                Toggle(c.title, isOn: Binding(get: { !player.hiddenCategories.contains(c) },
                                             set: { if $0 { player.hiddenCategories.remove(c) } else { player.hiddenCategories.insert(c) } }))
            }
            Divider()
            Button("Show all") { player.hiddenCategories = [] }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                Text(player.hiddenCategories.isEmpty ? "All types" : "\(player.hiddenCategories.count) types hidden")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Filter moments by type")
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
                        Text("In the transcript").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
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

    private var momentsEmpty: some View {
        let nothing = player.deviceItems.isEmpty
        let words = nothing ? "Clicks, talk, notes, tags and lost contact show up here."
            : player.search.isEmpty ? "No moment of this kind for this tester." : "No moment matches \u{201C}\(player.search)\u{201D}."
        return VStack(spacing: 8) {
            LabPanelEmpty(symbol: nothing ? "clock" : "magnifyingglass", title: nothing ? "Nothing was logged" : "Nothing to show", words: words)
            if !nothing { Button("Show all moments") { player.clearFilters() }.controlSize(.small) }
        }
    }

    // MARK: Heatmaps

    private var heatmaps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GreenroomSegmented("Heatmap", selection: $player.heatMode, options: LabPlayerHeatMode.allCases) { mode in
                    Text(mode.title)
                }
                if player.heatMode == .off {
                    Text("Live builds the map as the video plays. Whole take shows everything at once. Both are drawn over the video.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    GreenroomSegmented("Show", selection: $player.heatSource, options: [LabHeatmapMode.clicks, .pointer, .gaze]) { Text($0.title) }
                    if player.screenFile != nil {
                        GreenroomSegmented("Screens", selection: $player.heatScope, options: LabHeatScope.allCases) { Text($0.title) }
                    }
                    if player.heatSource.isExperimental { ExperimentalTag() }
                    if let why = player.heatNoData {
                        Label(why, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12)).foregroundStyle(Color.labAmberText).fixedSize(horizontal: false, vertical: true)
                    } else if player.heatData != nil {
                        Text(player.heatBadge).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if let note = player.gazeNote, player.heatNoData == nil {
                        Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle" : "info.circle")
                            .font(.system(size: 12)).foregroundStyle(note.isWarning ? Color.labAmberText : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = player.heatmapError { Text(error).font(.system(size: 12)).foregroundStyle(Color.labAmberText) }
                    Button("Export PNG\u{2026}") { player.exportHeatmap() }
                        .unavailable(because: player.canExportHeatmap ? nil : "There is no map to save yet.")
                        .help(player.heatSource.isExperimental ? "Saves the picture with \"Experimental\" in its name and caption" : "Saves the picture as a PNG")
                }
                LabScreenStrip(player: player)
            }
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
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 13, weight: .bold))
            Text(words).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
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
                Text(ChatLogRules.clock(ms: item.ms)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(item.color).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text).font(.system(size: 12, weight: item.isNote ? .semibold : .regular)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if suggested { Text("Suggested").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8).padding(.trailing, 28).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(current ? 0.10 : hovering ? 0.05 : 0)))
            .overlay(alignment: .leading) {
                if current { Capsule().fill(Brand.green).frame(width: 3).padding(.vertical, 4) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering {
                Button(action: clip) { Image(systemName: "scissors").font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).unavailable(because: clipWhy).help(clipWhy ?? "Save a clip of this moment").accessibilityLabel("Save a clip")
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Jump Here", action: jump)
            Button("Save Clip\u{2026}", action: clip).disabled(clipWhy != nil)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(ChatLogRules.clock(ms: item.ms))  \(item.text)" + (suggested ? " (suggested)" : ""), forType: .string)
            }
        }
        .help(suggested ? "A suggestion of where to look, not a finding" : "")
        .accessibilityHint("Jumps to this moment")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
