//
//  LabMomentsPanel.swift
//
//  The player's side panel: Notes (cards, narrowed by tag), Transcript (`LabTranscriptPanel.swift`), Activity (pages,
//  clicks, keys, page problems and what happened in the session; only for people who can edit) and Heatmap.
//
import AppKit
import SwiftUI

struct LabWatchPanel: View {
    @ObservedObject var player: LabPlayerModel
    @Binding var tab: LabWatchTab
    @ObservedObject private var transcripts = LabTranscriptQueue.shared
    @ObservedObject private var gazeQueue = LabGazeQueue.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tag the Notes tab is narrowed to.
    @State private var tag: LabTag?
    @State private var words = ""
    /// When the first letter was typed: the note is timed there, not at Enter.
    @State private var wordsAt: Int?
    /// Kept for a second try.
    @State private var noteID = UUID()
    @State private var saving = false
    @State private var removing: LabTimelineItem?

    private var shownTab: LabWatchTab { LabWatchTab.shown(canEdit: player.canEdit).contains(tab) ? tab : .notes }

    var body: some View {
        VStack(spacing: 0) {
            LabSegmented("Panel", selection: Binding(get: { shownTab }, set: { tab = $0 }), options: LabWatchTab.shown(canEdit: player.canEdit),
                         size: .small, track: LabColor.quietDeep) { Text($0.rawValue) }
                .fullWidth()
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
            switch shownTab {
            case .notes: notes
            case .transcript: LabTranscriptPanel(player: player)
            case .activity: activity
            case .heatmap: heatmaps
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task(id: player.takeURL) { if player.remote == nil { transcripts.load(take: player.takeURL) } }
        .sheet(item: $removing) { item in
            LabAskDialog(title: "Delete this note?", message: "It is removed from the recording for everybody.", confirm: "Delete", destructive: true,
                         cancel: { removing = nil }) { removing = nil; Task { await player.deleteNote(item) } }
        }
    }

    // MARK: Notes

    private var allNotes: [LabTimelineItem] { player.deviceItems.filter { $0.group == .note || $0.group == .tag } }

    private var shownNotes: [LabTimelineItem] {
        let words = player.search.lowercased().split(separator: " ")
        return allNotes.filter { item in
            (tag == nil || item.mark?.tag == tag) && words.allSatisfy { item.text.lowercased().contains($0) }
        }
    }

    private var notes: some View {
        let all = allNotes, shown = shownNotes
        let current = shown.lastIndex { $0.ms <= player.currentMs + LabSeekRules.leadMs }
        return VStack(spacing: 0) {
            if let section = player.sectionNow {
                Text(section).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
            }
            let marks = all.compactMap(\.mark)
            if !marks.isEmpty {
                LabFlowRow(spacing: 6) {
                    noteChip("All \(all.count)", nil)
                    ForEach(LabTag.allCases.filter { t in marks.contains { $0.tag == t } }, id: \.self) { t in
                        noteChip("\(marks.last { $0.tag == t }?.name ?? t.defaultName) \(marks.filter { $0.tag == t }.count)", t)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if shown.isEmpty {
                            LabPanelEmpty(symbol: all.isEmpty ? "note.text" : "magnifyingglass", title: all.isEmpty ? "No notes yet" : "Nothing to show",
                                          words: !all.isEmpty ? "No note matches."
                                              : player.canAddNotes ? "Notes written during the session show here, and you can add more now." : "Notes written during the session show here.")
                        }
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            LabNoteCard(item: item, current: current == index, jump: { player.jump(to: item) },
                                        clip: { player.saveClip(aroundMs: item.ms) }, clipWhy: player.clipBlockReason,
                                remove: player.mayDeleteNote(item) ? { removing = item } : nil)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
                .onChange(of: current) { _, index in
                    if let index, shown.indices.contains(index) {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { proxy.scrollTo(shown[index].id, anchor: .center) }
                    }
                }
            }
            if player.canAddNotes { composer }
        }
    }

    private var composer: some View {
        let at = wordsAt ?? player.currentMs
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("Add a note at \(ChatLogRules.clock(ms: at))", text: $words)
                    .textFieldStyle(.plain).font(.lab(.small))
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(LabColor.surface, in: Capsule())
                    .onSubmit(save)
                    .onChange(of: words) { _, new in
                        if new.isEmpty { wordsAt = nil; noteID = UUID() } else if wordsAt == nil { wordsAt = player.currentMs }
                        if new.count > 1000 { words = String(new.prefix(1000)) }
                    }
                    .accessibilityLabel("Add a note at \(ChatLogRules.clock(ms: at))")
                Button(action: save) { Image(systemName: "arrow.up").labIcon(13, .semibold) }
                    .buttonStyle(.labPill(.main, .small, round: true))
                    .disabled(saving || words.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Save the note").accessibilityLabel("Save the note")
            }
            if let problem = player.noteProblem {
                Text(problem).font(.lab(.caption)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
            } else if saving {
                Text("Saving\u{2026}").font(.lab(.caption)).foregroundStyle(LabColor.muted)
            } else if let wordsAt {
                Text("At \(ChatLogRules.clock(ms: wordsAt)).").font(.lab(.caption)).foregroundStyle(LabColor.muted)
            }
        }
        .padding(12)
    }

    private func save() {
        let text = words
        guard !saving, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        saving = true
        Task {
            if await player.addNote(text, atMs: wordsAt ?? player.currentMs, id: noteID) { words = ""; wordsAt = nil; noteID = UUID() }
            saving = false
        }
    }

    private func noteChip(_ words: String, _ value: LabTag?) -> some View {
        let on = tag == value
        return Button { tag = on ? nil : value } label: {
            Text(words).font(.lab(.caption, .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(on ? LabColor.onAct : LabColor.ink)
                .padding(.horizontal, 11).frame(height: 28)
                .background(Capsule().fill(on ? LabColor.act : LabColor.surface))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Activity

    /// The moments that are not notes: the sections, the control room, the talking, what went wrong.
    private var eventItems: [LabTimelineItem] { player.visibleItems.filter { $0.group != .note && $0.group != .tag && $0.category != .speech } }

    private var activity: some View {
        let found = player.activity.matching(player.search)
        let events = eventItems
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if found.isEmpty, events.isEmpty {
                    LabPanelEmpty(symbol: player.search.isEmpty ? "clock" : "magnifyingglass", title: player.search.isEmpty ? "Nothing was logged" : "Nothing to show",
                                  words: player.search.isEmpty ? "Pages, clicks, keys and what happened during the session show up here." : "Nothing matches.")
                }
                activitySection("Pages", found.pages)
                activitySection("Clicks and keys", found.inputs)
                activitySection("Page problems", found.problems)
                if !events.isEmpty {
                    HStack {
                        sectionTitle("In the session")
                        Spacer()
                        typesMenu.padding(.trailing, 8)
                    }
                    ForEach(events) { item in
                        LabMomentRow(item: item, current: false, jump: { player.jump(to: item) }, clip: { player.saveClip(aroundMs: item.ms) },
                                     clipWhy: player.clipBlockReason)
                    }
                }
                if !player.hiddenCategories.isEmpty, events.isEmpty {
                    Button("Show all moments") { player.clearFilters() }.buttonStyle(.labPill(.white, .small)).padding(8)
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 12)
        }
    }

    private func sectionTitle(_ words: String) -> some View {
        Text(words).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
    }

    @ViewBuilder private func activitySection(_ title: String, _ rows: [LabActivityRow]) -> some View {
        if !rows.isEmpty {
            sectionTitle(title)
            ForEach(rows) { row in
                Button { player.seek(toMs: LabSeekRules.target(forMomentAt: row.ms)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ChatLogRules.clock(ms: row.ms)).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted).frame(width: 40, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.text).font(.lab(.small)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            if !row.detail.isEmpty { Text(row.detail).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays from here")
            }
        }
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

    // MARK: Heatmaps

    private var heatmaps: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(spacing: 6) { ForEach(player.heatChoices) { heatSwitch($0) } }
                    gazeProgress
                    if player.heatOn.isEmpty {
                        if player.heatChoices.contains(where: \.ok) { heatSay("Switch on what to draw over the video.") }
                    } else {
                        LabSegmented("How much of the recording", selection: $player.heatLive, options: [true, false], size: .small,
                                     track: LabColor.quietDeep) { Text($0 ? "Live" : "Whole recording") }
                            .fullWidth()
                        heatSay(player.heatLive ? "Builds up as the video plays." : "Everything from start to end.")
                        if player.screenFile != nil {
                            LabSegmented("Screens", selection: $player.heatScope, options: LabHeatScope.allCases, size: .small, track: LabColor.quietDeep) { Text($0.title) }
                                .fullWidth()
                        }
                        if let note = player.gazeNote {
                            Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle" : "info.circle")
                                .font(.lab(.small)).foregroundStyle(note.isWarning ? LabColor.amber : LabColor.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if player.inputWasOff {
                        Label("Clicks and the pointer were not being read for part of this recording.", systemImage: "exclamationmark.triangle")
                            .font(.lab(.small)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                    }
                    // Names of clicked things: people who can edit only; the server gives nobody else the files.
                    if player.canEdit, !player.activity.clicked.isEmpty {
                        Text("Most clicked").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).padding(.top, 8).padding(.horizontal, 4)
                        VStack(spacing: 6) {
                            ForEach(player.activity.clicked) { one in
                                HStack {
                                    Text(one.name).font(.lab(.small)).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text("\(one.count)").font(.lab(.small, .semibold)).monospacedDigit()
                                }
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                            }
                        }
                    }
                    if let error = player.heatmapError { Text(error).font(.lab(.small)).foregroundStyle(LabColor.amber) }
                    LabScreenStrip(player: player)
                }
                .padding(.horizontal, 12).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !player.heatOn.isEmpty {
                HStack(spacing: 8) {
                    Button("Turn off") { player.heatOn = [] }.buttonStyle(.labPill(.white, .large))
                    Button { player.exportHeatmap() } label: { Text("Save picture").frame(maxWidth: .infinity) }
                        .buttonStyle(.labPill(.white, .large, fullWidth: true))
                        .unavailable(because: player.canExportHeatmap ? nil : "There is nothing on the map yet.")
                        .help(player.heatOn.contains(.gaze) ? "Saves the picture with \"Experimental\" in its name and caption" : "Saves the picture as a PNG")
                }
                .padding(12)
            }
        }
        .onReceive(gazeQueue.$written.dropFirst()) { _ in player.reloadGaze() }
    }

    private func heatSay(_ words: String) -> some View {
        Text(words).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// One of the three maps: its colour, what it is, and a switch. One with nothing says why and cannot be chosen.
    private func heatSwitch(_ choice: LabHeatChoice) -> some View {
        let on = player.heatOn.contains(choice.mode)
        return Button { player.switchHeat(choice.mode, on: !on) } label: {
            HStack(spacing: 10) {
                Circle().fill(LabHeatShow.tint(choice.mode).color).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(choice.mode.title).font(.lab(.small, .semibold))
                        if choice.mode.isExperimental { Text("Experimental").font(.lab(size: 10, .semibold)).foregroundStyle(LabColor.muted) }
                    }
                    Text(choice.hint).font(.lab(.caption)).foregroundStyle(LabColor.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if choice.ok || on {
                    Capsule().fill(on ? LabColor.act : LabColor.quietDeep).frame(width: 34, height: 20)
                        .overlay(alignment: on ? .trailing : .leading) { Circle().fill(LabColor.surface).padding(2) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!choice.ok && !on)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(choice.hint)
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

struct LabMomentRow: View {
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

/// One note: when, its tag, and the words. The one being watched is outlined.
struct LabNoteCard: View {
    let item: LabTimelineItem
    let current: Bool
    let jump: () -> Void
    let clip: () -> Void
    let clipWhy: String?
    /// Nil when this person may not take it out.
    var remove: (() -> Void)? = nil

    /// The words without the tag's name in front (the chip says it).
    private var words: String {
        guard let mark = item.mark else { return item.text }
        guard item.hasWords else { return "" }
        return item.text.hasPrefix(mark.name + ": ") ? String(item.text.dropFirst(mark.name.count + 2)) : item.text
    }

    var body: some View {
        Button(action: jump) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(ChatLogRules.clock(ms: item.ms)).font(.lab(.caption, .semibold)).monospacedDigit().foregroundStyle(LabColor.muted)
                    if let mark = item.mark {
                        HStack(spacing: 4) {
                            Image(systemName: mark.tag.symbol).labIcon(10).foregroundStyle(mark.tag.color)
                            Text(mark.name).font(.lab(.caption, .semibold)).lineLimit(1)
                        }
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(LabColor.quiet, in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if let author = item.author, !author.isEmpty { Text(author).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1) }
                }
                if !words.isEmpty { Text(words).font(.lab(.small)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.trailing, remove == nil ? 0 : 24) }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
            .overlay { if current { RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous).strokeBorder(LabColor.act, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            if let remove {
                Button(action: remove) { Image(systemName: "xmark").labIcon(10, .semibold) }
                    .buttonStyle(.labPill(.quiet, .mini, round: true)).padding(6)
                    .help("Delete this note").accessibilityLabel("Delete the note at \(ChatLogRules.clock(ms: item.ms))")
            }
        }
        .labContextMenu(name: "Note") {
            [LabMenuRow("Jump Here", action: jump),
             LabMenuRow("Save Clip\u{2026}", unavailable: clipWhy, action: clip),
             LabMenuRow("Copy") {
                 NSPasteboard.general.clearContents()
                 NSPasteboard.general.setString("\(ChatLogRules.clock(ms: item.ms))  \(item.text)", forType: .string)
             }] + (remove.map { [LabMenuRow("Delete\u{2026}", action: $0)] } ?? [])
        }
        .accessibilityHint("Jumps to this note")
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
