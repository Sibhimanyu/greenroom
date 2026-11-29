//
//  SessionDetailContent.swift
//  Greenroom
//
//  A session's page as a drawing: the watch page. A title and one meta line at
//  the top left, the picture as large as the column allows under them, one
//  timeline right under the picture, and one side panel on the right (Notes,
//  Transcript, Links) that ⌥⌘I hides. Analyse and Share are toolbar buttons.
//  Under about 960pt the panel drops under the picture and the page scrolls.
//
//  Like SessionsContent.swift this takes plain values and closures, and knows
//  nothing about the coordinator, the disk or AVKit: RecordingsView hands it
//  the picture, the timeline and the Notes content as views. DESIGN.md,
//  "A session's page".
//
import SwiftUI

// MARK: - Toolbar

/// The Watch / Edit switch in the middle; on the right, Undo, Redo and Save
/// while editing, or Get feedback (its own capsule), then Share and More while watching; last, the side
/// panel's toggle. The take switch is in the header.
struct SessionDetailToolbar: ToolbarContent {
    let model: SessionInspectorModel
    let actions: SessionInspectorActions
    var isEditing = false
    var onMode: (Bool) -> Void = { _ in }
    var canUndo = false
    var canRedo = false
    var canSave = false
    var onUndo: () -> Void = {}
    var onRedo: () -> Void = {}
    var onSave: () -> Void = {}
    var onShare: () -> Void = {}
    @Binding var panelHidden: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            GreenroomSegmented("Mode",
                               selection: Binding(get: { isEditing ? "Edit" : "Watch" },
                                                  set: { onMode($0 == "Edit") }),
                               options: ["Watch", "Edit"],
                               toolbar: true) { Text($0) }
                .help(model.canEdit
                      ? "Watch plays the recording. Edit adds the tools. Saving makes a new recording and leaves this one untouched."
                      : "No recording to edit.")
        }
        // Get feedback is its own glass capsule, a standard gap before the
        // Share / More / side panel capsule (owner, 2026-11-20).
        if !isEditing {
            ToolbarItem(placement: .primaryAction) {
                SessionAnalyseButton(model: model, actions: actions)
            }
            if #available(macOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if isEditing {
                Button(action: onUndo) { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!canUndo)
                    .help("Undo the last edit (\u{2318}Z)")
                Button(action: onRedo) { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!canRedo)
                    .help("Redo (\u{21E7}\u{2318}Z)")
                // Quiet until there is something to save.
                if canSave {
                    Button(action: onSave) { Text("Save") }
                        .buttonStyle(.borderedProminent)
                        .help("Save the edits as a new recording")
                } else {
                    Button(action: onSave) { Text("Save") }
                        .disabled(true)
                        .help("Nothing to save yet")
                }
            } else {
                Button(action: onShare) {
                    Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                }
                .labelStyle(.titleAndIcon)
                .help("Share this meeting: YouTube, or post the link to the meeting")
                moreMenu
            }
            Button {
                withAnimation(.snappy(duration: 0.25)) { panelHidden.toggle() }
            } label: {
                Label(panelHidden ? "Show Side Panel" : "Hide Side Panel", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(panelHidden ? "Show the side panel (\u{2325}\u{2318}I)" : "Hide the side panel for a bigger picture (\u{2325}\u{2318}I)")
        }
    }

    private var isAnalysed: Bool {
        if case .analysed = model.analyse { return true }
        return false
    }

    private var moreMenu: some View {
        Menu {
            Button("Rename\u{2026}", action: actions.rename)
                .disabled(!model.canRename)
            Button("Show in Finder", action: actions.showInFinder)
            if isAnalysed {
                Button("Get feedback again", action: actions.analyse)
            }
            Button("Feedback settings\u{2026}", action: actions.openAnalysisSetup)
            Divider()
            Button("Move to Trash\u{2026}", role: .destructive, action: actions.trash)
                .disabled(!model.canTrash)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .foregroundStyle(Color.primary)
        }
        .menuIndicator(.hidden)
        .help("Rename, show in Finder, feedback settings, or move to the Trash")
    }
}

// MARK: - Page

/// One page, two modes. The header, the picture and the timeline sit in the
/// same place in both. Watch puts the rail's cards on the right; Edit adds the
/// tools between picture and timeline, and "Your edits" in place of the rail.
struct SessionDetailPage<Stage: View, Timeline: View, Work: View, Transcript: View>: View {
    @EnvironmentObject private var editor: EditorViewModel
    @StateObject private var chrome = EditorChrome()
    @State private var showShare = false
    /// The side panel is folded away, so the picture takes the page's width.
    @AppStorage("sessionPanelHidden") private var panelHidden = false
    /// The block under the picture in Edit mode, as dragged by hand (0 = natural height; R4).
    @AppStorage("editorBlockHeight") private var storedBlockHeight: Double = 0
    /// What the block's content wants, measured (R3).
    @State private var naturalBlockHeight: CGFloat?

    let model: SessionInspectorModel
    var actions = SessionInspectorActions()
    /// False while the report is up over this page: its toolbar and the space
    /// bar then step aside.
    var isActive = true
    var isEditing = false
    /// Watch (false) or Edit (true) was picked in the toolbar.
    var onMode: (Bool) -> Void = { _ in }
    /// Where Back goes when the editor has no video to close.
    var onLeaveEdit: () -> Void = {}
    /// The movie's width over its height; 16:9 until the player knows.
    var aspect: CGFloat = 16.0 / 9.0
    var hasVideo = true
    var onTogglePlay: () -> Void = {}
    /// Skip, mute and full-screen keys, Watch mode only (Edit keeps the
    /// editor's own transport and key monitor).
    var onPlayerKey: (PlayerKeyAction) -> Void = { _ in }
    let tabs: [String]
    @Binding var tab: String
    @ViewBuilder let stage: () -> Stage
    @ViewBuilder let timeline: () -> Timeline
    @ViewBuilder let work: () -> Work
    /// The transcript for Edit mode: click a sentence to cut it.
    @ViewBuilder let editTranscript: () -> Transcript

    private let gutter: CGFloat = 24
    private let headerHeight: CGFloat = 52
    private let gap: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            if SessionDetailRules.isNarrow(width: geo.size.width) {
                narrow(geo.size)
            } else {
                wide(geo.size)
            }
        }
        .toolbar {
            if isActive {
                SessionDetailToolbar(
                    model: model, actions: actions,
                    isEditing: isEditing, onMode: onMode,
                    canUndo: editor.canUndo, canRedo: editor.canRedo,
                    canSave: !editor.isExporting && editor.hasVideo && editor.hasUnsavedEdits,
                    onUndo: { editor.undo() }, onRedo: { editor.redo() },
                    onSave: { editor.showExportOptions = true },
                    onShare: { showShare.toggle() },
                    panelHidden: $panelHidden)
            }
        }
        // Space belongs to the editor's own key monitor while editing.
        .background(SpaceBarPlayback(active: isActive && hasVideo && !isEditing, onAction: onPlayerKey))
        .popover(isPresented: $showShare, arrowEdge: .top) {
            SessionShareCard(model: model, actions: actions)
                .padding(16)
                .frame(width: 300)
        }
        .modifier(EditingSupport(isEditing: isEditing, chrome: chrome, onBack: onLeaveEdit))
        .onDeleteCommand { if !isEditing { actions.trash() } }
    }

    // MARK: Layouts

    private func wide(_ size: CGSize) -> some View {
        let column = panelHidden
            ? size.width - gutter * 2
            : size.width - SessionDetailRules.railWidth - gutter * 3
        let height = size.height - 20 - gutter
        return HStack(alignment: .top, spacing: gutter) {
            mainColumn(available: CGSize(width: column, height: height))
                .frame(width: max(0, column), height: max(0, height), alignment: .topLeading)
            if !panelHidden {
                sidePanel(fillsHeight: true, columnWidth: column)
                    .frame(width: SessionDetailRules.railWidth, height: max(0, height))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, gutter)
        .padding(.top, 20)
        .padding(.bottom, gutter)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func narrow(_ size: CGSize) -> some View {
        let width = size.width - gutter * 2
        let room = max(isEditing ? 520 : 220, size.height * (isEditing ? 0.9 : 0.55))
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mainColumn(available: CGSize(width: width, height: room + headerHeight + gap * 2))
                if !panelHidden {
                    sidePanel(fillsHeight: false, columnWidth: width)
                }
            }
            .padding(.horizontal, gutter)
            .padding(.top, 20)
            .padding(.bottom, gutter)
            .frame(width: size.width, alignment: .topLeading)
        }
        .pageScrollEdge()
    }

    private var editAspect: CGFloat {
        editor.hasVideo ? SessionDetailRules.aspect(of: editor.displayVideoSize) : 16.0 / 9.0
    }

    /// What the column holds besides the picture and the block: the header, the
    /// gaps, and in Edit mode the divider's handle.
    private var columnFixed: CGFloat { headerHeight + gap * 2 + (isEditing ? SessionDetailRules.editHandleHeight : 0) }

    /// The block under the picture. Edit takes its natural height (150 to 40%
    /// of the column, or what the divider was dragged to); Watch only needs
    /// its play row and the moments lane. Switching modes resizes the
    /// picture, animated.
    private func barBlockHeight(columnHeight: CGFloat) -> CGFloat {
        guard isEditing else { return 60 }
        return SessionDetailRules.editBlockHeight(
            natural: naturalBlockHeight, manual: SessionDetailRules.storedManual(storedBlockHeight),
            columnHeight: columnHeight, fixed: columnFixed)
    }

    /// Header, picture, then the play row and the timeline right under it.
    private func mainColumn(available: CGSize) -> some View {
        let block = barBlockHeight(columnHeight: available.height)
        let room = CGSize(width: available.width,
                          height: max(SessionDetailRules.pictureMin,
                                      available.height - headerHeight - gap * 2 - block - (isEditing ? SessionDetailRules.editHandleHeight : 0)))
        // The shape comes from the recording itself in both modes (the editor
        // and the watch player read the same file), so the picture is the same.
        let shape = hasVideo ? aspect : (editor.hasVideo ? editAspect : 16.0 / 9.0)
        let fitted = SessionDetailRules.fit(aspect: shape, in: room)
        return VStack(alignment: .leading, spacing: gap) {
            header
                .frame(height: headerHeight, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 0) {
                picture(fitted)
                if isEditing {
                    EditBlockDivider(height: block, width: fitted.width,
                                     range: SessionDetailRules.editBlockMin...SessionDetailRules.editBlockCap(
                                        columnHeight: available.height, fixed: columnFixed),
                                     onSet: { storedBlockHeight = Double($0) },
                                     onReset: { storedBlockHeight = 0 })
                        .frame(height: SessionDetailRules.editHandleHeight)
                }
            }
            Group {
                if isEditing {
                    EditTimelineBlock()
                } else {
                    timeline()
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(width: fitted.width, height: block, alignment: .topLeading)
            .onPreferenceChange(EditBlockNaturalHeightKey.self) { height in
                if isEditing, height > 0 { naturalBlockHeight = height }
            }
        }
        .animation(.snappy(duration: 0.3), value: isEditing)
    }

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        Group {
            if isEditing { EditStage() } else { stage() }
        }
        .frame(width: size.width, height: size.height)
        .background(hasVideo || isEditing ? Color.black : Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if hasVideo, !isEditing {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTogglePlay)
                    // A double click is full screen (the first click has already
                    // toggled play; the second puts it back).
                    .simultaneousGesture(TapGesture(count: 2).onEnded { onPlayerKey(.toggleFullScreen) })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording")
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.title)
                .font(.system(size: 22, weight: .heavy))
                .tracking(-0.44)
                .lineLimit(1)
                .truncationMode(.tail)
            HStack(spacing: 12) {
                Text(model.headerMeta)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Right side

    @ViewBuilder private func sidePanel(fillsHeight: Bool, columnWidth: CGFloat) -> some View {
        if isEditing {
            EditSidePanel(transcriptHere: true, transcript: editTranscript)
                .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
                .frame(height: fillsHeight ? nil : 520)
                .background(RailCardStyle.shape.fill(RailCardStyle.fill))
                .clipShape(RailCardStyle.shape)
        } else {
            rail(fillsHeight: fillsHeight)
        }
    }

    private func rail(fillsHeight: Bool) -> some View {
        momentsCard
            .frame(maxHeight: fillsHeight ? .infinity : nil)
            .frame(height: fillsHeight ? nil : 380)
    }

    private var momentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tabs.count > 1 {
                GreenroomUnderlineTabs("Work", selection: $tab, options: tabs) { Text($0) }
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity)
            }
            if tab == tabs.first, let summary = model.summary {
                SessionSummaryNote(summary: summary, caveat: model.summaryCaveat,
                                   onOpen: actions.openReport)
            }
            work()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RailCardStyle.shape.fill(RailCardStyle.fill))
    }
}

/// Dialogs, sheets and the editor's keys, mounted only while editing.
private struct EditingSupport: ViewModifier {
    let isEditing: Bool
    @ObservedObject var chrome: EditorChrome
    var onBack: () -> Void

    func body(content: Content) -> some View {
        if isEditing {
            content.editorSupport(chrome: chrome, onBack: onBack)
        } else {
            content
        }
    }
}

// MARK: - Cards

/// One of the rail's cards: radius 14, a subtle raised fill, 16 of padding and
/// a small uppercase caption.
enum RailCardStyle {
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }
    static var fill: Color { Color.primary.opacity(0.05) }
}

/// Share with the class: the one thing that leaves this Mac, said as such.
struct SessionShareCard: View {
    let model: SessionInspectorModel
    let actions: SessionInspectorActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.youtube {
            case .noVideo:
                secondary("Nothing to share: this session has no recording.")
            case .notConnected:
                if let problem = model.youtubeProblem { problemBlock(problem) }
                Button(action: actions.upload) {
                    Text("Upload to YouTube\u{2026}").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.net)
                .controlSize(.large)
                secondary("Sign in with Google in the sheet, or use Upload in YouTube Studio: no sign-in needed.")
            case .ready:
                if let problem = model.youtubeProblem { problemBlock(problem) }
                Button(action: actions.upload) {
                    Text("Upload to YouTube\u{2026}").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.net)
                .controlSize(.large)
                Text("Leaves this Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.netText)
            case .uploading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Uploading\u{2026}").font(.callout)
                }
                Text("Leaves this Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.netText)
            case .uploaded(let privacy, _):
                uploaded(privacy: privacy)
            }
            // POST-TO-CLASS: another chat is adding a third button here, "Post to Thriveni"
            // (posts the link to the class). Put it after the upload states above, inside
            // this VStack, so the card keeps one primary action and one caption.
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The last upload's problem: plain words, then its buttons.
    @ViewBuilder private func problemBlock(_ problem: YouTubeProblem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(problem.title, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(Brand.netText)
                .fixedSize(horizontal: false, vertical: true)
            secondary("\(problem.detail) \(YouTubeErrorRules.savedNote)")
            HStack(spacing: 8) {
                ForEach(problem.actions, id: \.self) { action in
                    Button(action.title) { actions.youtubeAction(action) }
                }
            }
            .controlSize(.small)
        }
        .padding(.bottom, 4)
    }

    private func secondary(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func uploaded(privacy: String) -> some View {
        Text("On YouTube \u{00B7} \(privacy.capitalized)")
            .font(.callout.weight(.medium))
            .foregroundStyle(Brand.netText)
        if let upload = model.upload {
            Text(upload.url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("\u{201C}\(upload.title)\u{201D}, uploaded \(upload.uploadedAt.formatted(date: .abbreviated, time: .shortened))")
        }
        HStack(spacing: 8) {
            Button("Copy", action: actions.copyLink)
            Button("Open", action: actions.openOnYouTube)
            #if DEBUG
            if let upload = model.upload { PostToThriveniButton(link: upload.url) }
            #endif
            Spacer(minLength: 0)
            Menu {
                Button("Rename on YouTube\u{2026}", action: actions.renameOnYouTube)
                Button("Delete from YouTube\u{2026}", role: .destructive, action: actions.deleteFromYouTube)
                    .disabled(!model.youtubeConnected)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Rename or delete the video on YouTube")
        }
        .controlSize(.small)
    }
}

// MARK: - Keys

/// Space, the arrows, M and F drive the player, but only when nothing is being typed.
///
/// Space plays and pauses the picture, but only when nothing is being typed.
/// A local key monitor, not a keyboard shortcut on a button: a shortcut would
/// take the space out of the note box and every other text field. It checks
/// the window's first responder every press (SessionDetailRules decides).
private struct SpaceBarPlayback: NSViewRepresentable {
    let active: Bool
    let onAction: (PlayerKeyAction) -> Void

    final class Coordinator {
        var active = false
        var onAction: (PlayerKeyAction) -> Void = { _ in }
        weak var window: NSWindow?
        var monitor: Any?

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let held = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                guard let action = PlayerControlRules.action(keyCode: event.keyCode, hasModifiers: held,
                                                             fullScreen: false) else { return event }
                let responder = window.firstResponder
                let allow = SessionDetailRules.spaceTogglesPlayback(
                    textInputFocused: responder is NSText || responder is NSTextView,
                    controlFocused: responder is NSControl,
                    hasModifiers: !event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                    sheetUp: window.attachedSheet != nil,
                    pageActive: self.active && window.isKeyWindow)
                guard allow else { return event }
                self.onAction(action)
                return nil
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit { remove() }
    }

    final class Anchor: NSView {
        var onWindow: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow(window)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        let coordinator = context.coordinator
        anchor.onWindow = { window in
            coordinator.window = window
            if window == nil { coordinator.remove() } else { coordinator.install() }
        }
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        context.coordinator.active = active
        context.coordinator.onAction = onAction
    }

    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) {
        coordinator.remove()
    }
}

// MARK: - Empty states

/// A tab with nothing in it: glyph, one line, and the action that fills it.
struct SessionTabEmpty<Actions: View>: View {
    let title: String
    let symbol: String
    let message: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        // Compact, in the upper third: a quiet note, not the page.
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .frame(maxWidth: 260)
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// How it went, as a toolbar button that follows the analysis: Get feedback
/// before it is asked for (the glyph amber when the work leaves this Mac),
/// a spinner with the step while it runs, then Report. Clicking Get feedback
/// (or Run again, or Transcribe) opens ONE popover anchored here: Ready with
/// a Start button, which crossfades to the progress view once started.
struct SessionAnalyseButton: View {
    let model: SessionInspectorModel
    let actions: SessionInspectorActions
    @ObservedObject private var review = ScreenroomReviewController.shared

    var body: some View {
        Group {
            switch model.analyse {
            case .ready(let engine, let leavesMac):
                Button(action: actions.analyse) {
                    Label {
                        Text("Get feedback")
                    } icon: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(leavesMac ? AnyShapeStyle(Brand.net) : AnyShapeStyle(.primary))
                    }
                }
                .labelStyle(.titleAndIcon)
                .help("Get feedback on how this meeting went. \(engine).")
            case .running(let step, _, _):
                Button {
                    review.toggleProgressFromToolbar()
                } label: {
                    HStack(spacing: 6) {
                        AnalysisRing(progress: review.runProgress)
                        Text(ScreenroomRunRules.runTitle(transcribeOnly: review.isTranscribeOnly, stopping: review.isStopping))
                    }
                }
                .help("\(step). Click for the steps and Stop.")
            case .busy:
                Label("Get feedback", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.tertiary)
                    .help("Feedback is being written for another session.")
            case .unavailable(let why):
                Label("Get feedback", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.tertiary)
                    .help(why)
            case .analysed:
                Button(action: actions.openReport) {
                    Label("Report", systemImage: "doc.text.magnifyingglass")
                }
                .labelStyle(.titleAndIcon)
                .help("Open the report on how this meeting went")
            }
        }
        // The toolbar's glass capsule hugs a label tightly; give the glyph and
        // the words room from its ends (owner, 2026-11-24).
        .padding(.horizontal, 6)
        // One anchor that outlives the button's state changes (Report ->
        // progress), so Start never dismisses the popover it was pressed in.
        // A background adds nothing to the toolbar item's width.
        .background {
            Color.clear.greenroomPopover(isPresented: review.popoverBinding(for: .toolbar)) {
                AnalysisRunPopover(review: review, onStart: actions.start) {
                    review.runPopoverOpen = false
                    actions.stopAnalysis()
                }
            }
        }
    }
}

/// The Transcript tab's Transcribe button, and the anchor of the popover it
/// opens. The host stays put while the button turns into the running state
/// ("Transcribing" with its ring), so Start never dismisses the popover it
/// was pressed in. The toolbar capsule shows the same run and reopens
/// progress from the toolbar.
struct TranscribeSlot: View {
    let state: SessionInspectorModel.Analyse
    let actions: SessionInspectorActions
    @ObservedObject private var review = ScreenroomReviewController.shared

    var body: some View {
        Group {
            switch state {
            case .ready, .analysed:
                Button("Transcribe", action: actions.transcribe)
                    .buttonStyle(.borderedProminent)
            case .running where review.isTranscribeOnly:
                Button {
                    review.openRunPopover(anchor: .transcribeButton)
                } label: {
                    HStack(spacing: 6) {
                        AnalysisRing(progress: review.runProgress)
                        Text(ScreenroomRunRules.runTitle(transcribeOnly: true, stopping: review.isStopping))
                    }
                }
                .buttonStyle(.bordered)
            default:
                EmptyView()
            }
        }
        .background {
            Color.clear.greenroomPopover(isPresented: review.popoverBinding(for: .transcribeButton)) {
                AnalysisRunPopover(review: review, onStart: actions.start) {
                    review.runPopoverOpen = false
                    actions.stopAnalysis()
                }
            }
        }
    }
}

/// The analysis in a sentence, at the top of Notes: a note about the
/// class, a click away from the report.
struct SessionSummaryNote: View {
    let summary: String
    var caveat: String?
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\u{201C}\(summary)\u{201D}")
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let caveat {
                    Text(caveat).font(.caption).foregroundStyle(.secondary)
                }
                Text("Open report \u{2192}")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Brand.text)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.green.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open the report")
    }
}

// MARK: - The divider between the picture and the block

/// A drag handle: up makes the block taller, down shorter, within `range`.
/// Double-click goes back to the natural height; arrow keys work while it has
/// focus (docs/specs/editor-redesign.md R4).
struct EditBlockDivider: View {
    let height: CGFloat
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    var onSet: (CGFloat) -> Void
    var onReset: () -> Void
    @State private var dragStart: CGFloat?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Capsule()
                .fill(Color.primary.opacity(focused ? 0.5 : 0.2))
                .frame(width: 36, height: 3)
        }
        .frame(width: width, height: 10)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = dragStart ?? height
                dragStart = start
                onSet(min(range.upperBound, max(range.lowerBound, start - value.translation.height)))
            }
            .onEnded { _ in dragStart = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded { onReset() })
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { onSet(min(range.upperBound, height + 20)); return .handled }
        .onKeyPress(.downArrow) { onSet(max(range.lowerBound, height - 20)); return .handled }
        .help("Drag to make the timeline taller or shorter. Double-click for its natural height.")
        .accessibilityElement()
        .accessibilityLabel("Timeline height")
        .accessibilityValue("\(Int(height)) points")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSet(min(range.upperBound, height + 20))
            case .decrement: onSet(max(range.lowerBound, height - 20))
            @unknown default: break
            }
        }
    }
}
