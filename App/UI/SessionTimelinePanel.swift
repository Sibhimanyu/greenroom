//
//  SessionTimelinePanel.swift
//
//  The watch page's Timeline tab (docs/specs/studio-recording.md R63): everything that
//  happened in the take in one time-ordered list, with one row of filter chips over it.
//  A click on a row moves the picture there; the row at the playhead is marked and kept
//  in view while playing. Clips play and export from their rows, notes keep add / edit /
//  delete, and chat and reaction rows can be taken out of the video (marked, dimmed,
//  undoable). Plain values and closures, so scripts/render/session-timeline.sh can draw it.
//  The rules are `SessionTimelineRules`; RecordingsView gathers the sources and does the saving.
//
import SwiftUI

/// The chosen chip, kept for the life of the app (R63.2), not saved.
enum SessionTimelineMemory {
    static var filter: SessionTimelineRules.Filter = .all
}

struct SessionTimelinePanel: View {
    typealias Filter = SessionTimelineRules.Filter

    let entries: [TimelineEntry]
    var filter: Binding<Filter> = .constant(.all)
    var exporting: (done: Int, total: Int)?
    /// Notes can be added only when a session folder and the analysed take are the ones on screen.
    var canAddNotes = true
    var disabledReason = "Add feedback here"
    /// Said when there is nothing to list; the Feedback tab says its own.
    var emptyLine = SessionTimelineRules.emptyLine
    var playhead: Double = 0
    var isPlaying = false
    /// Which clips are already cut to a file.
    var exportedClipIDs: Set<String> = []
    var notePosition: () -> Int = { 0 }
    var onSeek: (Double) -> Void = { _ in }
    var onAddNote: (String, Int) -> Void = { _, _ in }
    var onEditNote: (TimelineEntry, String) -> Void = { _, _ in }
    var onRetimeNote: (TimelineEntry, Int) -> Void = { _, _ in }
    /// A clip or a note deleted from the take.
    var onDelete: (TimelineEntry) -> Void = { _ in }
    var onUndoDelete: () -> Void = {}
    /// R63.4: a chat message or reaction marked hidden, or put back.
    var onRemoveFromVideo: (TimelineEntry) -> Void = { _ in }
    var onPutBack: (TimelineEntry) -> Void = { _ in }
    var onReveal: (TimelineEntry) -> Void = { _ in }
    var onExportAll: () -> Void = {}
    /// R63.6: a take from before the overlays were kept apart has its chat and reactions in the picture: they cannot be removed.
    var overlaysBurnedIn = false
    /// R63.6: said once, above the list, for a take whose chat and reactions are drawn on export.
    var exportNote: String?

    private enum Undo: Equatable { case deleted(String), removed(TimelineEntry) }

    @State private var editingID: String?
    @State private var editText = ""
    @State private var undo: Undo?
    @State private var hovering: String?
    @FocusState private var editFocused: Bool

    private var chips: [Filter] { SessionTimelineRules.chips(for: entries) }
    private var shownFilter: Filter { SessionTimelineRules.resolved(filter.wrappedValue, in: chips) }
    private var shown: [TimelineEntry] { SessionTimelineRules.filtered(entries, by: shownFilter) }
    /// The row at the playhead, among the rows shown.
    private var currentID: String? {
        SessionTimelineRules.currentIndex(shown, at: playhead).map { shown[$0].id }
    }
    private var clockWidth: CGFloat { (entries.last?.time ?? 0) >= 3600 ? 56 : 40 }

    var body: some View {
        VStack(spacing: 0) {
            if let exportNote {
                Text(exportNote)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6).padding(.bottom, 6)
            }
            if !chips.isEmpty { chipRow }
            if entries.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(shown) { entry in
                                row(entry, current: entry.id == currentID).id(entry.id)
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: currentID) { _, new in
                        // Follow the video while it plays; never fight a person who is reading.
                        guard isPlaying, let new else { return }
                        withAnimation(Collapse.animation) { proxy.scrollTo(new, anchor: .center) }
                    }
                }
            }
            if let undo { undoRow(undo) }
            if SessionTimelineRules.showsExportAll(filter: shownFilter, entries: entries) { exportRow }
            Divider().padding(.top, 4)
            SessionNoteComposer(enabled: canAddNotes,
                                placeholder: canAddNotes ? "Add feedback here" : disabledReason,
                                notePosition: notePosition,
                                onAdd: onAddNote)
        }
    }

    // MARK: Pieces

    private var chipRow: some View {
        // Wraps onto a second line at the side card's width; never scrolls sideways (R63.2).
        ChipWrap(spacing: 6, lineSpacing: 6) {
            ForEach(chips, id: \.self) { chip in
                let on = chip == shownFilter
                Button {
                    let next = SessionTimelineRules.tapped(chip, current: shownFilter)
                    filter.wrappedValue = next
                    SessionTimelineMemory.filter = next
                } label: {
                    Text(chip.rawValue)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(on ? AnyShapeStyle(Brand.labelFill)
                                                      : AnyShapeStyle(Color.primary.opacity(0.10))))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(chip.rawValue)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .help(on ? "Tap again to show everything" : "Show only \(chip.rawValue.lowercased())")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
    }

    private var empty: some View {
        Text(emptyLine)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .frame(maxHeight: .infinity, alignment: .top)
    }

    private func undoRow(_ action: Undo) -> some View {
        HStack(spacing: 8) {
            Text({ if case .deleted = action { return "Deleted" } else { return "Removed from the video" } }())
                .font(.caption).foregroundStyle(.secondary)
            Text("\u{00B7}").font(.caption).foregroundStyle(.tertiary)
            Button("Undo") {
                switch action {
                case .deleted: onUndoDelete()
                case .removed(let entry): onPutBack(entry)
                }
                undo = nil
            }
            .buttonStyle(.link)
            .font(.caption)
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .task(id: action) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, undo == action { undo = nil }
        }
    }

    private var exportRow: some View {
        HStack(spacing: 8) {
            if let exporting {
                ProgressView(value: Double(exporting.done), total: Double(max(1, exporting.total)))
                    .frame(maxWidth: 100)
                Text("\(exporting.done)/\(exporting.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Export all clips", action: onExportAll)
                .buttonStyle(.link)
                .font(.system(size: 12))
                .disabled(exporting != nil)
                .help("Cuts every marked clip into its own file, next to the recording.")
        }
        .padding(.top, 6)
    }

    // MARK: Rows

    private static func glyph(_ kind: TimelineKind) -> String {
        switch kind {
        case .clip: return "film"
        case .question: return "questionmark.bubble"
        case .note: return "note.text"
        case .chat: return "bubble.left"
        case .reaction: return "face.smiling"
        case .scene: return "rectangle.split.2x1"
        case .share: return "rectangle.on.rectangle"
        case .pause: return "pause.fill"
        }
    }

    private func beginEdit(_ entry: TimelineEntry) {
        guard entry.kind == .note else { return }
        editText = entry.detail
        editingID = entry.id
        DispatchQueue.main.async { editFocused = true }
    }

    private func commitEdit(_ entry: TimelineEntry) {
        guard editingID == entry.id else { return }
        editingID = nil
        let trimmed = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != entry.detail { onEditNote(entry, trimmed) }
    }

    private func delete(_ entry: TimelineEntry) {
        onDelete(entry)
        if entry.kind == .note { undo = .deleted(entry.id) }
    }

    private func remove(_ entry: TimelineEntry) {
        onRemoveFromVideo(entry)
        undo = .removed(entry)
    }

    private func row(_ entry: TimelineEntry, current: Bool) -> some View {
        let isNote = entry.kind == .note
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(SessionDetailRules.clock(entry.time))
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: clockWidth, alignment: .leading)
            Image(systemName: Self.glyph(entry.kind))
                .font(.system(size: 11))
                // Notes keep the teal of their mark on the scrubber.
                .foregroundStyle(entry.kind == .note ? Color(nsColor: .systemTeal) : Color.secondary)
                .frame(width: 16)
            if editingID == entry.id {
                TextField("Feedback", text: $editText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .lineLimit(1...4)
                    .focused($editFocused)
                    .onSubmit { commitEdit(entry) }
                    .onExitCommand { editingID = nil }
                    .onChange(of: editFocused) { _, now in if !now { commitEdit(entry) } }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    (Text(entry.title).font(.callout.weight(.semibold))
                        + Text(entry.detail.isEmpty ? "" : "  " + entry.detail).font(.callout).foregroundColor(.secondary))
                        .lineLimit(entry.kind == .chat || entry.kind == .question || isNote ? 3 : 1)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                    if !entry.context.isEmpty {
                        Text(entry.context).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            trailing(entry)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .opacity(entry.isRemoved ? 0.45 : 1)
        .background(RoundedRectangle(cornerRadius: 6).fill(current ? Brand.green.opacity(0.14) : Color.clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 ? entry.id : (hovering == entry.id ? nil : hovering) }
        .onTapGesture(count: 2) { beginEdit(entry) }
        .onTapGesture { onSeek(entry.time) }
        .help(helpText(entry))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(SessionDetailRules.clock(entry.time)), \(entry.title) \(entry.detail)\(entry.context.isEmpty ? "" : ", " + entry.context)\(entry.isRemoved ? ", removed from the video" : "")")
        .accessibilityAddTraits(current ? .isSelected : [])
        .contextMenu {
            if isNote {
                Button("Edit") { beginEdit(entry) }
                Button("Set to current time") { onRetimeNote(entry, Int(playhead * 1000)) }
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.detail, forType: .string)
                }
                Divider()
            }
            if entry.kind == .clip {
                Button("Play from the start of this clip") { onSeek(entry.time) }
                if exportedClipIDs.contains(entry.id) { Button("Show exported file in Finder") { onReveal(entry) } }
            }
            if entry.kind.canRemoveFromVideo, OverlayPlaybackRules.canRemove(burnedIn: overlaysBurnedIn) {
                if entry.isRemoved {
                    Button("Put back in the video") { onPutBack(entry) }
                } else {
                    Button("Remove from the video") { remove(entry) }
                }
            }
            if entry.kind == .clip || isNote {
                Button(isNote ? "Delete feedback" : "Remove clip", role: .destructive) { delete(entry) }
            }
        }
    }

    /// What sits at the row's trailing edge: the Removed mark with its way back, the clip's cut-to-file check,
    /// or (on hover) the remove button for a chat message or reaction.
    @ViewBuilder private func trailing(_ entry: TimelineEntry) -> some View {
        if entry.kind.canRemoveFromVideo, let note = OverlayPlaybackRules.rowNote(burnedIn: overlaysBurnedIn) {
            Text(note).font(.caption).foregroundStyle(.secondary)
        } else if entry.isRemoved {
            Text("Removed").font(.caption).foregroundStyle(.secondary)
            Button("Put back") { onPutBack(entry) }
                .buttonStyle(.link).font(.caption)
        } else if entry.kind == .clip, exportedClipIDs.contains(entry.id) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Brand.text)
                .help("Cut to a file next to the recording.")
        } else if entry.kind.canRemoveFromVideo, !overlaysBurnedIn, hovering == entry.id {
            Button { remove(entry) } label: { Image(systemName: "minus.circle").font(.system(size: 11)) }
                .buttonStyle(.borderless)
                .help("Remove from the video")
                .accessibilityLabel("Remove from the video")
        }
    }

    private func helpText(_ entry: TimelineEntry) -> String {
        switch entry.kind {
        case .clip: return "Play from the start of this clip"
        case .question: return "Go to when this question came on screen"
        case .note: return "Play from this feedback. Double-click to edit."
        default: return "Go to \(SessionDetailRules.clock(entry.time))"
        }
    }
}

/// Chips left to right, onto the next line when the width runs out.
private struct ChipWrap: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private func place(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = place(subviews, in: bounds.width)
        for (view, frame) in zip(subviews, laid.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }
}
