//
//  LayoutSettingsTab.swift
//  Greenroom
//
//  Settings -> Workspaces: a workspace creator. Named templates built from placed
//  windows (Meeting, Chat, apps) on a picture of your display; one of them, or
//  Leave my windows alone, is what a meeting start uses. A workspace only tiles
//  windows (layouts-builder R50): no camera, no share, no "everyone sees".
//
//  `LayoutPageContent` takes plain bindings, not the coordinator, so the same
//  view can be rendered off screen with sample values to check it by eye
//  (.context/lr/go.sh). `LayoutSettingsTab` is the thin layer that feeds it
//  from the coordinator.
//
import SwiftUI

// MARK: - The tab

struct LayoutSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @State private var apps: [AppInfo] = []
    @State private var displays: [DisplayInfo] = DisplayResolver.connectedDisplays()
    @State private var hasAccessibilityPermission = AppWindowManager.hasAccessibilityPermission

    // AXIsProcessTrusted() has no change notification, so poll it while
    // the tab is visible - the warning disappears on its own once the user
    // flips the switch in System Settings.
    private let permissionTick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        LayoutPageContent(
            library: $coordinator.layoutLibrary,
            browserRestoresTabs: $coordinator.browserRestoresTabs,
            browserSearchSuggestions: $coordinator.browserSearchSuggestions,
            apps: apps,
            displays: displays,
            mainSize: DisplayResolver.mainDisplayScreen()?.visibleFrame.size ?? CGSize(width: 1440, height: 875),
            visibleSize: { DisplayResolver.screen(forUUID: $0)?.visibleFrame.size },
            // Browsers are driven through the Chromium AppleScript dictionary
            // (per-app Automation permission, prompted on first use) - only
            // non-browser apps need the system-wide Accessibility grant to be
            // moved.
            canMoveApps: hasAccessibilityPermission,
            openAccessibilitySettings: {
                AppWindowManager.promptForAccessibilityPermission()
                AppWindowManager.openAccessibilitySettings()
            },
            showOnScreen: { template, look in
                LayoutScreenPreview.show(LayoutScreenPreview.items(for: template, look: look))
            },
            liveLayoutID: coordinator.liveSessionLayoutID,
            applyNow: { coordinator.applyLayoutNow($0) },
            meetingLocked: coordinator.layoutChoiceLocked)
        .onAppear {
            AppPickerCatalog.shared.refreshIfStale()
            displays = DisplayResolver.connectedDisplays()
            hasAccessibilityPermission = AppWindowManager.hasAccessibilityPermission
            LayoutIcons.reset()
        }
        .onReceive(AppPickerCatalog.shared.$apps) { apps = $0 }
        .onReceive(permissionTick) { _ in
            hasAccessibilityPermission = AppWindowManager.hasAccessibilityPermission
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplayResolver.connectedDisplays()
        }
    }
}

// MARK: - Icons

/// App icons and "is it installed", looked up once per app: the page redraws
/// all the time while a piece is dragged and NSWorkspace is not free.
enum LayoutIcons {
    private static var icons: [String: NSImage] = [:]
    private static var installed: [String: Bool] = [:]

    static func reset() { icons = [:]; installed = [:] }

    static func isInstalled(_ bundleID: String) -> Bool {
        if AppCatalog.isBuiltInBrowser(bundleID) { return true }
        if let known = installed[bundleID] { return known }
        let found = AppCatalog.appURL(forBundleID: bundleID) != nil
        installed[bundleID] = found
        return found
    }

    static func icon(_ bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard isInstalled(bundleID), let icon = AppCatalog.icon(forBundleID: bundleID) else { return nil }
        icons[bundleID] = icon
        return icon
    }

    /// NSWorkspace icons come at 32pt+; menu rows want 16.
    static func menuIcon(_ bundleID: String) -> NSImage? {
        guard let icon = icon(bundleID), let copy = icon.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

// MARK: - The page

private enum LayoutFocus: Hashable {
    case name, website
}

struct LayoutPageContent: View {
    @Binding var library: LayoutLibrary
    @Binding var browserRestoresTabs: Bool
    @Binding var browserSearchSuggestions: Bool
    let apps: [AppInfo]
    let displays: [DisplayInfo]
    /// Usable area (NSScreen.visibleFrame) of the main display, in points.
    let mainSize: CGSize
    /// A connected display's usable area (NSScreen.visibleFrame) by its UUID; nil when it is not connected.
    let visibleSize: (String) -> CGSize?
    /// Greenroom's own meeting window rather than Zoom's.
    /// Accessibility is granted: non-browser apps can be moved.
    let canMoveApps: Bool
    let openAccessibilitySettings: () -> Void
    let showOnScreen: (LayoutTemplate, (LayoutPiece) -> LayoutPieceLook) -> Void
    /// The layout the class in progress is running; nil when there is no arranged
    /// class. An edit to that layout applies by itself; picking another card does
    /// not, so the editor offers "Apply now" for it.
    var liveLayoutID: UUID?
    var applyNow: (UUID) -> Void = { _ in }
    /// A meeting runs: it keeps the workspace it started with, so the switch is disabled (R26.4, R26.7).
    var meetingLocked = false
    /// Where the editor opens, for the off-screen render (.context/lr). Nil in the app.
    var opensOn: (selection: UUID?, slot: LayoutSlot)?
    /// Draws the Add panel in place under the row, for the off-screen render.
    var previewsAddPanel = false
    @State private var selection: UUID?
    /// The width the canvases may use (R29), read from the page.
    @State private var panelWidth: CGFloat = 0
    @State private var activeSlot: LayoutSlot = .main
    @State private var renamingID: UUID?
    @State private var renameDraft = ""
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var deleteCandidate: UUID?
    @State private var restoreCandidate: UUID?
    @State private var confirmReset = false
    /// "Remove display" on an extra display that has pieces asks first (R30.2, R51): its index.
    @State private var removeCandidate: Int?
    /// The canvas whose "Add a window" panel is open.
    @State private var addPanelSlot: LayoutSlot?
    // Dragging a piece between the two displays' canvases.
    @State private var canvasFrames: [LayoutSlot: CGRect] = [:]
    @State private var incoming: (slot: LayoutSlot, preview: LayoutCrossPreview)?
    @State private var refusal: (slot: LayoutSlot, text: String)?
    @State private var refusalTask: Task<Void, Never>?
    @State private var focusRequest: LayoutFocusRequest?
    @FocusState private var focus: LayoutFocus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The Settings window's undo stack: Cmd-Z, Shift-Cmd-Z and the Edit menu.
    @Environment(\.undoManager) private var undoManager
    @State private var recorder: LayoutEditRecorder?

    // MARK: Body

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    cardStrip
                    // With a layout open, its description is the inspector's empty
                    // state; the caption here is only for None.
                    if let note = WorkspaceSwitchRules.settingsSwitchNote(locked: meetingLocked) {
                        Text(note)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if LayoutEditorRules.captionUnderCards(hasActiveLayout: WorkspaceSwitchRules.isOn(library)) {
                        Text(caption)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                HStack {
                    Text("At start")
                    Spacer()
                    Button("Reset to defaults\u{2026}") { confirmReset = true }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("Removes your workspaces and brings back the built-in ones.")
                        .padding(.trailing, 8)
                    // R26.7: the same switch as Home's, at the right of the header.
                    Toggle(WorkspaceSwitchRules.switchTitle, isOn: arrangeBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.callout)
                        .disabled(!WorkspaceSwitchRules.switchEnabled(locked: meetingLocked))
                        .help(WorkspaceSwitchRules.settingsSwitchNote(locked: meetingLocked) ?? WorkspaceSwitchRules.switchHelp)
                }
            }

            // With None chosen the caption above already says it all: no second
            // set of starter buttons, no second Reset, no tall empty panel.
            // R26.5: with Arrange my windows off nothing is open; the caption under the cards says so.
            if let template = library.active, WorkspaceSwitchRules.showsEditor(on: WorkspaceSwitchRules.isOn(template)) {
                Section {
                    editor(template)
                        .padding(.vertical, 4)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        // Nothing focused when the tab opens: macOS Tab cycles text fields, and
        // a field that claims focus on open cannot be escaped.
        .defaultFocus($focus, nil)
        .onExitCommand { focus = nil }
        .onAppear {
            let binding = $library
            recorder = LayoutEditRecorder(library: library, read: { binding.wrappedValue },
                                          write: { binding.wrappedValue = $0 },
                                          nameOf: { look($0).name })
            recorder?.didRestore = { reconcileEditor() }
            focus = nil
            if let o = opensOn { selection = o.selection; activeSlot = o.slot }
        }
        .onChange(of: library.activeID) { _, _ in resetEditorState() }
        .onChange(of: library) { _, new in
            recorder?.undoManager = undoManager
            recorder?.observe(new)
        }
        .onDisappear { recorder?.forget() }
        .confirmationDialog("Delete \u{201C}\(deleteCandidateName)\u{201D}?",
                            isPresented: Binding(get: { deleteCandidate != nil },
                                                 set: { if !$0 { deleteCandidate = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let id = deleteCandidate { withAnimation(anim) { library.delete(id) } }
                deleteCandidate = nil
            }
        } message: {
            Text("This workspace is removed. The windows it describes are not touched.")
        }
        .confirmationDialog("Remove \(removeCandidateName)?",
                            isPresented: Binding(get: { removeCandidate != nil }, set: { if !$0 { removeCandidate = nil } }),
                            titleVisibility: .visible) {
            Button(LayoutEditorRules.removeDisplayTitle(.extra(removeCandidate ?? 0), displayCount: library.active?.displayCount ?? 2),
                   role: .destructive) {
                if let i = removeCandidate { removeDisplay(i) }
                removeCandidate = nil
            }
        } message: {
            Text("Its pieces are removed from this workspace. Undo brings them back.")
        }
        .confirmationDialog("Restore \u{201C}\(restoreCandidateName)\u{201D} to the original?",
                            isPresented: Binding(get: { restoreCandidate != nil },
                                                 set: { if !$0 { restoreCandidate = nil } }),
                            titleVisibility: .visible) {
            Button("Restore original", role: .destructive) {
                if let id = restoreCandidate {
                    withAnimation(anim) {
                        if library.restoreOriginal(id) { selection = nil; renamingID = nil }
                    }
                }
                restoreCandidate = nil
            }
        } message: {
            Text("Your changes to this workspace are undone. Your other workspaces are not touched.")
        }
        .alert("Reset workspaces to the defaults?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { withAnimation(anim) { library.resetToDefaults(); resetEditorState() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(resetMessage)
        }
    }

    /// R26.7: the header switch. On goes back to the remembered workspace (a new one when none is saved); off is
    /// Leave my windows alone. The editor folds away with it (the change of active resets it).
    private var arrangeBinding: Binding<Bool> {
        Binding(get: { WorkspaceSwitchRules.isOn(library) },
                set: { on in
                    withAnimation(anim) {
                        library = on ? WorkspaceSwitchRules.turnedOnOrNew(library) : WorkspaceSwitchRules.turnedOff(library)
                        resetEditorState()
                    }
                })
    }

    /// What a reset costs, in the person's terms.
    private var resetMessage: String {
        let n = library.userLayoutCount
        let lost = n == 0
            ? "Your edits to the built-in workspaces are undone."
            : "This removes your \(n == 1 ? "1 workspace" : "\(n) workspaces") and brings back the built-in ones."
        return lost + " The workspace used at Start goes back to Leave my windows alone."
    }

    private var anim: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    private var deleteCandidateName: String {
        deleteCandidate.flatMap { library.template(id: $0)?.name } ?? ""
    }

    private var restoreCandidateName: String {
        restoreCandidate.flatMap { LayoutLibrary.shipped(library.template(id: $0)?.starter)?.name } ?? ""
    }

    private func resetEditorState() {
        selection = nil
        activeSlot = .main
        renamingID = nil
    }

    // MARK: Card strip

    private var thumbHeight: CGFloat { layoutThumbHeight(for: mainSize) }

    /// R42: the strip scrolls; a soft fade at an edge says there is more that way, and the chosen card is
    /// kept in view (`CardStrip`, shared with Settings > Studio).
    private var cardStrip: some View {
        CardStrip(activeID: library.activeID) {
            ForEach(WorkspaceSwitchRules.pickable(library)) { template in
                LayoutCard(title: template.name, selected: library.activeID == template.id,
                           isRenaming: renamingID == template.id, draft: $renameDraft,
                           select: { choose(template.id) },
                           beginRename: { beginRename(template) },
                           commitRename: { commitRename() },
                           cancelRename: { renamingID = nil }) {
                    LayoutSetThumbnail(template: template, aspect: layoutCardWidth / thumbHeight, height: thumbHeight, look: look)
                }
                .contextMenu {
                    Button("Rename") { beginRename(template) }
                    Button("Duplicate") { duplicate(template.id) }
                    if library.canRestore(template.id) {
                        Button("Restore original\u{2026}") { restoreCandidate = template.id }
                    }
                    if library.canDelete(template.id) {
                        Divider()
                        Button("Delete\u{2026}", role: .destructive) { deleteCandidate = template.id }
                    }
                }
                .id(template.id)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            LayoutCard(title: "New workspace", selected: false, isRenaming: false, draft: .constant(""),
                       select: addLayout, beginRename: nil, commitRename: {}, cancelRename: {}) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.secondary)
                }
                .frame(height: thumbHeight)
            }
            .help("Start a new, empty workspace.")
            .contextMenu {
                Button("Reset to defaults\u{2026}") { confirmReset = true }
            }
        }
    }

    private func choose(_ id: UUID?) {
        guard id != library.activeID else { return }
        withAnimation(anim) {
            library.select(id)
            resetEditorState()
        }
    }

    private func beginRename(_ template: LayoutTemplate) {
        renameDraft = template.name
        renamingID = template.id
    }

    private func commitRename() {
        guard let id = renamingID else { return }
        renamingID = nil
        library.rename(id, to: renameDraft)
    }

    private func duplicate(_ id: UUID) {
        withAnimation(anim) {
            if let copy = library.duplicate(id) { library.select(copy) }
            resetEditorState()
        }
    }

    private func addLayout() {
        withAnimation(anim) {
            let id = library.addBlank()
            library.select(id)
            resetEditorState()
        }
    }

    // MARK: Caption

    /// What picking this card does, in a sentence.
    private var caption: String {
        guard let template = library.active, WorkspaceSwitchRules.isOn(template) else {
            return WorkspaceSwitchRules.offCaption
        }
        // A built-in as shipped says what it is in its own one line (R12.1).
        if template.isAsShipped, let line = LayoutLibrary.description(forStarter: template.starter ?? "") { return line }
        // One display uses the main arrangement alone, so the sentence is about that one (ADR 0002).
        let pieces = template.oneDisplay
        var opens: [String] = []
        for piece in template.oneDisplay {
            if let app = piece.kind.app, app.opensAtStart { opens.append(look(piece).name) }
        }
        let places = [
            pieces.contains { $0.kind.isMeeting } ? meetingWord : nil,
            pieces.contains { $0.kind.isChat } ? "chat" : nil,
        ].compactMap { $0 } + (MeetingViewPieces.enabled ? pieces.compactMap { $0.kind.view?.title.lowercased() } : [])
        var sentence: String
        switch (opens.isEmpty, places.isEmpty) {
        case (true, true):
            return "This workspace is empty, so nothing moves yet. Use Add a window."
        case (false, true):
            sentence = "Greenroom opens \(list(opens))."
        case (true, false):
            sentence = "Greenroom places the \(list(places))."
        case (false, false):
            sentence = "Greenroom opens \(list(opens)) and places the \(list(places))."
        }
        let beyond = template.usedDisplayCount - 1
        if beyond == 1 {
            sentence += " With a second display connected it also arranges that one."
        } else if beyond > 1 {
            sentence += " With more displays connected it also arranges those."
        }
        return sentence
    }


    private var meetingWord: String { "meeting window" }

    private func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    // MARK: Editor

    private func editor(_ template: LayoutTemplate) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            titleRow(template)
            canvases(template)
            noticeRow(template)
            inspector(template)
        }
    }

    /// Show on screen (no shortcut). A workspace is always your screen: there is no preview of what the meeting
    /// sees (layouts-builder R50).
    private func previewControls(_ template: LayoutTemplate) -> AnyView {
        AnyView(HStack(spacing: 6) {
            Button {
                showOnScreen(template, look)
                let missing = template.extraDisplays.count - assignment(template).screens.count
                if missing > 0 {
                    say(template.displayCount == 2
                        ? "No second display is connected, so this shows the main display only."
                        : "\(missing == 1 ? "A display" : "\(missing) displays") this workspace uses \(missing == 1 ? "isn\u{2019}t" : "aren\u{2019}t") connected, so this shows the connected ones only.")
                }
            } label: {
                Image(systemName: VisibilitySymbol.showOnScreen.name)
            }
            .controlSize(.small)
            .disabled(!LayoutEditorRules.canShowOnScreen(pieceCount: template.pieceCount))
            .help("Show on screen: outlines where each piece would go, on your real displays, for a moment.")
            .accessibilityLabel("Show on screen")
        })
    }

    private var activeIndex: Int? {
        library.activeID.flatMap { id in library.templates.firstIndex { $0.id == id } }
    }

    private func binding(for slot: LayoutSlot) -> Binding<[LayoutPiece]> {
        Binding(get: { library.active?.pieces(for: slot) ?? [] },
                set: { new in
                    if let i = activeIndex { library.templates[i].setPieces(new, for: slot) }
                })
    }

    private func titleRow(_ template: LayoutTemplate) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                // The hidden Text sizes the field to its name, so the pencil sits
                // right after the last letter instead of at the field's far end.
                Text(nameBinding.wrappedValue.isEmpty ? "Workspace name" : nameBinding.wrappedValue)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .padding(.trailing, 6)
                    .fixedSize()
                    .hidden()
                    .overlay {
                        TextField("Workspace name", text: nameBinding)
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .font(.title3.weight(.semibold))
                            .focused($focus, equals: .name)
                            .onSubmit { focus = nil }
                    }
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .help("Rename this workspace")
            .onChange(of: focus) { old, new in
                // A layout with no name cannot be found again.
                if old == .name, new != .name, let i = activeIndex,
                   library.templates[i].name.trimmingCharacters(in: .whitespaces).isEmpty {
                    library.templates[i].name = "Untitled workspace"
                }
            }
            layoutMenu(template)
            if LayoutEditorRules.offersApplyNow(liveLayoutID: liveLayoutID, templateID: template.id) {
                Button("Apply now") { applyNow(template.id) }
                    .controlSize(.small)
                    .help("A meeting is running another workspace. This moves it to this one now; otherwise this workspace starts with the next meeting.")
            }
            Spacer(minLength: 8)
            // Show on screen sits here so every canvas header stays one line.
            previewControls(template)
        }
    }

    /// Rename, Duplicate, Restore original (built-in layouts, when it can be done) and Delete.
    private func layoutMenu(_ template: LayoutTemplate) -> some View {
        Menu {
            ForEach(LayoutEditorRules.layoutMenu(isBuiltIn: template.starter != nil, canRestore: library.canRestore(template.id),
                                                 canDelete: library.canDelete(template.id)), id: \.self) { action in
                switch action {
                case .rename:
                    Button("Rename") { focus = .name }
                case .duplicate:
                    Button("Duplicate") { duplicate(template.id) }
                case .restoreOriginal:
                    Button("Restore original\u{2026}") { restoreCandidate = template.id }
                case .delete:
                    Divider()
                    Button("Delete\u{2026}", role: .destructive) { deleteCandidate = template.id }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Rename, duplicate (\u{2318}D) or delete this workspace")
        .accessibilityLabel("Workspace actions")
        // A shortcut inside a Menu only fires while the menu is open; this one lives as long as
        // the Layouts tab is on screen.
        .background(Button("Duplicate workspace") { duplicate(template.id) }
            .keyboardShortcut("d", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true))
    }

    private var nameBinding: Binding<String> {
        Binding(get: { library.active?.name ?? "" },
                set: { if let i = activeIndex { library.templates[i].name = $0 } })
    }

    // MARK: Canvases

    private var mainSpace: LayoutDisplaySpace {
        LayoutDisplaySpace(name: "Main display", size: mainSize)
    }

    /// The connected displays as the resolver sees them, so the editor assigns exactly as Start will.
    private var screens: [LayoutScreen] {
        displays.map { d in
            let size = d.isMain ? mainSize : (visibleSize(d.id) ?? CGSize(width: 1440, height: 810))
            return LayoutScreen(id: d.id, name: d.name,
                                visibleFrame: CGRect(x: d.left, y: d.top - size.height, width: size.width, height: size.height),
                                isMain: d.isMain)
        }
    }

    private func assignment(_ template: LayoutTemplate) -> DisplayAssignment.Result {
        DisplayAssignment.assign(choices: template.extraDisplays.map(\.displayUUID), screens: screens)
    }

    /// An extra canvas has the shape of the display it would go on right now; with none, a 16:9 stand-in
    /// that says "not connected".
    private func space(for slot: LayoutSlot, _ template: LayoutTemplate) -> LayoutDisplaySpace {
        guard case .extra(let i) = slot else { return mainSpace }
        let name = LayoutEditorRules.canvasTitle(slot, displayCount: template.displayCount)
        if let screen = assignment(template).screens[i] {
            return LayoutDisplaySpace(name: name, size: screen.visibleFrame.size)
        }
        return LayoutDisplaySpace(name: name, size: CGSize(width: 1440, height: 810), connected: false)
    }

    /// The gap between the canvases of a layout with extra displays.
    private static let canvasGap: CGFloat = 12

    /// R29, R51: the canvases side by side, main first, sharing the panel's width at one height so none is
    /// cut off, with the "Add a display" strip after the last one. With so many displays that a canvas
    /// would be too small to use, the row scrolls sideways instead.
    @ViewBuilder
    private func canvases(_ template: LayoutTemplate) -> some View {
        let slots = template.slots
        let reserve = LayoutEditorRules.stripReserve(arrangements: template.displayCount, movesWindows: template.movesWindows,
                                                     stripWidth: stripWidth(template))
        let row = LayoutEditorRules.canvasRow(
            panelWidth: panelWidth > 0 ? panelWidth : 640, gap: Self.canvasGap,
            aspects: slots.map { space(for: $0, template).aspect }, inset: LayoutCanvas.bezelInset, reserve: reserve)
        let content = HStack(alignment: .top, spacing: Self.canvasGap) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                canvas(slot, space: space(for: slot, template), template: template, isLast: index == slots.count - 1)
                    .frame(width: row.widths[index])
            }
        }
        .coordinateSpace(name: LayoutCrossing.space)
        .onPreferenceChange(LayoutCanvasFrames.self) { canvasFrames = $0 }
        Group {
            if row.scrolls {
                ScrollView(.horizontal, showsIndicators: true) { content }
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { geo in
            Color.clear.preference(key: LayoutPanelWidth.self, value: geo.size.width)
        })
        .onPreferenceChange(LayoutPanelWidth.self) { panelWidth = $0 }
    }

    /// R29.3, R51: the dashed strip after the last canvas that adds one more display.
    private func stripWidth(_ template: LayoutTemplate) -> CGFloat {
        LayoutEditorRules.stripWidth(panelWidth: panelWidth > 0 ? panelWidth : 640, canvases: template.displayCount)
    }

    private func addDisplayStrip(_ template: LayoutTemplate) -> AnyView {
        let can = LayoutEditorRules.canAddDisplay(arrangements: template.displayCount, connected: displays.count)
        return AnyView(AddSecondStrip(
            enabled: can || !template.movesWindows,
            help: LayoutEditorRules.addDisplayTooltip(canAdd: can, connected: displays.count),
            width: stripWidth(template)) {
            withAnimation(anim) {
                // Leave my windows alone cannot take pieces: like Add a window, the strip makes "My workspace" and adds there.
                let forked = !template.movesWindows
                if library.addDisplayToActive() != nil {
                    if forked { resetEditorState(); say("Made a new workspace") }
                    activeSlot = .main
                    selection = nil
                }
            }
        })
    }

    private var removeCandidateName: String {
        guard let i = removeCandidate, let t = library.active else { return "this display" }
        return LayoutEditorRules.canvasTitle(.extra(i), displayCount: t.displayCount).lowercased()
    }

    /// The extra display's header menu: its display picker (Automatic, each connected non-main display, the
    /// saved one if it is away) and Remove.
    private func displayMenu(_ index: Int, template: LayoutTemplate) -> AnyView {
        let slot = LayoutSlot.extra(index)
        let extra = template.extraDisplays[index]
        let others = displays.filter { !$0.isMain }
        let items = LayoutEditorRules.secondMenu(connectedNonMainIDs: others.map(\.id), savedUUID: extra.displayUUID)
        let title = LayoutEditorRules.slotName(slot, displayCount: template.displayCount).uppercased()
        return AnyView(Menu {
            Picker("Display", selection: Binding(
                get: { extra.displayUUID },
                set: { v in
                    if let i = activeIndex, library.templates[i].extraDisplays.indices.contains(index) {
                        library.templates[i].extraDisplays[index].displayUUID = v
                    }
                })) {
                ForEach(items, id: \.self) { item in
                    switch item {
                    case .automatic: Text("Automatic").tag("")
                    case let .display(id): Text(others.first { $0.id == id }?.name ?? id).tag(id)
                    case let .savedNotConnected(id): Text("Saved display (not connected)").tag(id)
                    }
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(LayoutEditorRules.removeDisplayTitle(slot, displayCount: template.displayCount), role: .destructive) {
                if LayoutEditorRules.removeDisplayNeedsConfirmation(pieceCount: extra.pieces.count) {
                    removeCandidate = index
                } else {
                    removeDisplay(index)
                }
            }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(Brand.link)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Which display this is (Automatic is the next connected display that is not your main one and not used by another canvas), or remove it."))
    }

    /// "Add a window", under one canvas: a labelled button, so nobody has to guess what a bare "+" adds. It acts on
    /// that canvas's display and opens the Add panel (R50.7).
    private func addWindowButton(slot: LayoutSlot, template: LayoutTemplate) -> AnyView {
        let target = slot   // each canvas's button adds to its own display
        return AnyView(HStack {
            Button {
                // Q22: Leave my windows alone stays clean. Add a window copies it into "My workspace" and adds there.
                if !template.movesWindows {
                    withAnimation(anim) {
                        if library.forkLeaveAlone() != nil {
                            resetEditorState()
                            say("Made a new workspace")
                            addPanelSlot = .main
                        }
                    }
                    return
                }
                addPanelSlot = addPanelSlot == target ? nil : target
            } label: {
                Label(LayoutEditorRules.addWindowTitle, systemImage: "plus")
                    .foregroundStyle(Brand.link)
            }
            .controlSize(.regular)
            .buttonStyle(.bordered)
            .help(LayoutEditorRules.addWindowHelp)
            .accessibilityLabel(LayoutEditorRules.addWindowSpoken(slot: slot, displayCount: template.displayCount))
            .unavailable(because: addWindowUnavailable(slot: slot, template: template))
            .greenroomPopover(isPresented: Binding(get: { addPanelSlot == target },
                                                   set: { if !$0 && addPanelSlot == target { addPanelSlot = nil } })) {
                addPanel(slot: target, template: template)
            }
            Spacer(minLength: 0)
        })
    }

    /// "This display is full" (ButtonReasons.addWindow). Leave my windows alone is never full: pressing the button makes a
    /// workspace of its own to add to.
    private func addWindowUnavailable(slot: LayoutSlot, template: LayoutTemplate) -> String? {
        guard template.movesWindows else { return nil }
        return ButtonReasons.addWindow(others: template.pieces(for: slot).map(\.rect),
                                       display: space(for: slot, template).size,
                                       kinds: LayoutGeometry.addableKinds(viewsEnabled: MeetingViewPieces.enabled))
    }

    private func canvas(_ slot: LayoutSlot, space: LayoutDisplaySpace, template: LayoutTemplate? = nil,
                        isLast: Bool = false) -> some View {
        let hasExtras = !(template?.extraDisplays.isEmpty ?? true)
        return LayoutCanvas(pieces: binding(for: slot), selection: $selection, display: space,
                     look: look,
                     accepts: { kind in
                        if case .view = kind, !MeetingViewPieces.enabled { return false }
                        return library.active?.canAdd(kind, to: slot) ?? false
                     },
                     onActivate: { activeSlot = slot; addPanelSlot = nil },
                     onNotice: { say($0) },
                     slot: slot,
                     titleMenu: slot.extraIndex.flatMap { i in
                        template.flatMap { $0.extraDisplays.indices.contains(i) ? displayMenu(i, template: $0) : nil }
                     },
                     addWindow: template.map { addWindowButton(slot: slot, template: $0) },
                     trailingStrip: isLast ? template.flatMap { t in LayoutEditorRules.showsAddDisplay(arrangements: t.displayCount, movesWindows: t.movesWindows) ? addDisplayStrip(t) : nil } : nil,
                     trailingStripWidth: template.map { stripWidth($0) } ?? 140,
                     crossing: hasExtras ? crossing(from: slot) : nil,
                     incoming: incoming?.slot == slot ? incoming?.preview : nil,
                     refusal: refusal?.slot == slot ? refusal?.text : nil,
                     focusRequest: focusRequest,
                     emptyText: template?.movesWindows == false ? LayoutEditorRules.leaveAloneCanvasText : LayoutEditorRules.emptyCanvasText)
    }

    // MARK: Between the displays

    /// R30, R51: drops one extra display's arrangement; one undo step ("Remove Second Display") puts it back.
    private func removeDisplay(_ index: Int) {
        withAnimation(anim) {
            if let i = activeIndex { library.templates[i].removeDisplay(at: index) }
            activeSlot = .main
            selection = nil
        }
    }

    /// The canvas under `point` (pair space) other than `slot`, if any.
    private func canvasUnder(_ point: CGPoint, except slot: LayoutSlot) -> LayoutSlot? {
        canvasFrames.first { $0.key != slot && $0.value.contains(point) }?.key
    }

    private func crossing(from slot: LayoutSlot) -> LayoutCrossing {
        let slots = library.active?.slots ?? [.main]
        return LayoutCrossing(
            ownFrame: canvasFrames[slot],
            hover: { id, point in
                guard let other = canvasUnder(point, except: slot) else {
                    if incoming != nil { incoming = nil }
                    return false
                }
                incoming = (other, preview(id, from: slot, to: other, pair: point))
                return true
            },
            drop: { id, point in
                incoming = nil
                guard let other = canvasUnder(point, except: slot) else { return false }
                return moveAcross(id, from: slot, to: other, pointer: unitPointer(point, in: other))
            },
            send: { id, target in
                guard let piece = library.active?.pieces(for: slot).first(where: { $0.id == id }) else { return }
                let other: LayoutSlot?
                switch target {
                case let .slot(s): other = s
                case let .step(n): other = LayoutEditorRules.neighbour(of: slot, step: n, in: slots)
                case .nextOrPrevious:
                    other = LayoutEditorRules.neighbour(of: slot, step: 1, in: slots)
                        ?? LayoutEditorRules.neighbour(of: slot, step: -1, in: slots)
                }
                guard let other else { return }
                moveAcross(id, from: slot, to: other, pointer: CGPoint(x: piece.rect.midX, y: piece.rect.midY))
            },
            otherSlots: slots.filter { $0 != slot },
            displayCount: slots.count)
    }

    private func unitPointer(_ point: CGPoint, in slot: LayoutSlot) -> CGPoint {
        guard let f = canvasFrames[slot], f.width > 0, f.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: (point.x - f.minX) / f.width, y: (point.y - f.minY) / f.height)
    }

    private func preview(_ id: UUID, from: LayoutSlot, to: LayoutSlot, pair point: CGPoint) -> LayoutCrossPreview {
        guard let t = library.active else { return LayoutCrossPreview() }
        switch t.placementForMove(id, from: from, to: to, at: unitPointer(point, in: to),
                                  fromDisplay: space(for: from, t).size, toDisplay: space(for: to, t).size) {
        case let .success(rect): return LayoutCrossPreview(rect: rect)
        case let .failure(why): return LayoutCrossPreview(reason: why.message)
        }
    }

    /// Moves the piece to another display, or says why not on that display's canvas.
    @discardableResult
    private func moveAcross(_ id: UUID, from: LayoutSlot, to: LayoutSlot, pointer: CGPoint) -> Bool {
        guard let i = activeIndex else { return false }
        let t = library.templates[i]
        switch t.movingPiece(id, from: from, to: to, at: pointer,
                             fromDisplay: space(for: from, t).size, toDisplay: space(for: to, t).size) {
        case let .success(moved):
            withAnimation(anim) {
                library.templates[i] = moved
                selection = id
                activeSlot = to
            }
            focusRequest = LayoutFocusRequest(slot: to, tick: (focusRequest?.tick ?? 0) + 1)
            return true
        case let .failure(why):
            refusalTask?.cancel()
            withAnimation(anim) { refusal = (to, why.message) }
            refusalTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if Task.isCancelled { return }
                withAnimation(anim) { refusal = nil }
            }
            return false
        }
    }

    // MARK: Palette

    /// Notices from the canvases, and (off-screen render only) the Add panel drawn in place.
    @ViewBuilder
    private func noticeRow(_ template: LayoutTemplate) -> some View {
        let slot = activeSlot
        if previewsAddPanel {
            // The off-screen render cannot show a popover window, so it draws
            // the same panel in place.
            HStack {
                addPanel(slot: slot, template: template, note: "meeting")
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.3)))
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                Spacer()
            }
            .padding(.bottom, 6)
        }
        if let notice {
            StatusBadge(text: notice, tone: .waiting)
                .transition(.opacity)
        }
    }

    private func addPanel(slot: LayoutSlot, template: LayoutTemplate, note: String? = nil) -> LayoutAddPanel {
        let version = template.allPieces
        return LayoutAddPanel(
            apps: apps,
            reason: { blockReason($0, template: template, slot: slot) },
            isPlaced: { kind in version.contains { sameKind($0.kind, kind) } },
            add: { kind in
                addPanelSlot = nil
                add(kind, slot: slot, template: template)
            },
            close: { addPanelSlot = nil },
            initialNote: note)
    }

    /// Why a piece cannot be added right now, or nil when it can. Spoken in the
    /// Add panel's tooltips and caption, and the notice a click would give.
    private func blockReason(_ kind: LayoutPiece.Kind, template: LayoutTemplate, slot: LayoutSlot) -> String? {
        let version = template.allPieces
        if case .view = kind, !MeetingViewPieces.enabled { return "Views are turned off on this Mac" }
        if template.canAdd(kind, to: slot) { return nil }
        let views = Set(version.compactMap { $0.kind.view })
        switch kind {
        case .meeting:
            if version.contains(where: { $0.kind.isMeeting }) { return "Already in this workspace" }
            if !MeetingViewPieces.enabled { return "This workspace already shows the meeting another way. Remove that first." }
            return "The Meeting window already has a gallery and a speaker with strip. Remove the \(views.contains(.gallery) ? "Gallery" : "Speaker + strip") view first."
        case let .view(view, _):
            if views.contains(view) { return "Already in this workspace" }
            let hasMeeting = version.contains { $0.kind.isMeeting }
            if hasMeeting, view == .gallery || view == .speakerStrip { return "The Meeting window already has a \(view == .gallery ? "gallery" : "speaker with strip"). Remove it first." }
            if view == .speakerStrip { return "Speaker + strip already shows the active speaker. Remove the Active speaker view first." }
            return "Speaker + strip already shows the active speaker. Remove it first."
        case .chat, .recordingPanel: return "Already in this workspace"
        case .roomScreen:
            return RoomScreenRules.blockReason(slot: slot, existing: version.map(\.kind), hasSecondDisplay: !template.extraDisplays.isEmpty)
        case let .app(app):
            if version.contains(where: { $0.kind.app?.bundleID == app.bundleID }) { return "Already in this workspace" }
            return "A workspace holds at most \(LayoutTemplate.maxApps) apps."
        }
    }

    /// Click-to-add: into the largest free rectangle. A piece already in the
    /// layout is selected instead of added twice.
    private func add(_ kind: LayoutPiece.Kind, slot: LayoutSlot, template: LayoutTemplate) {
        guard template.canAdd(kind, to: slot), blockReason(kind, template: template, slot: slot) == nil else {
            if let existing = template.allPieces.first(where: { sameKind($0.kind, kind) }) {
                withAnimation(anim) { selection = existing.id }
            } else {
                say(blockReason(kind, template: template, slot: slot) ?? "That cannot be added here.")
            }
            return
        }
        let target = slot
        let others = template.pieces(for: target).map(\.rect)
        guard let rect = LayoutGeometry.placeNew(kind, avoiding: others, display: space(for: target, template).size) else {
            say("There is no room for that. Make some space first.")
            return
        }
        let piece = LayoutPiece(kind: kind, rect: rect)
        withAnimation(anim) {
            if let i = activeIndex { library.templates[i].setPieces(template.pieces(for: target) + [piece], for: target) }
            selection = piece.id
        }
    }

    private func sameKind(_ a: LayoutPiece.Kind, _ b: LayoutPiece.Kind) -> Bool {
        switch (a, b) {
        case (.meeting, .meeting), (.chat, .chat), (.roomScreen, .roomScreen), (.recordingPanel, .recordingPanel): return true
        case let (.app(x), .app(y)): return x.bundleID == y.bundleID
        case let (.view(x, _), .view(y, _)): return x == y
        default: return false
        }
    }

    private func say(_ message: String) {
        noticeTask?.cancel()
        withAnimation(anim) { notice = message }
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            withAnimation(anim) { notice = nil }
        }
    }

    // MARK: Looks

    /// Greenroom Browser, Safari and so on as the canvas should draw them.
    func look(_ piece: LayoutPiece) -> LayoutPieceLook {
        Self.look(piece, canMoveApps: canMoveApps)
    }

    /// "Show on screen": outlines where each piece of `template` would go, on the
    /// real displays, for a moment. The one action behind the Layout page's
    /// button and Home's Layout tile.
    @MainActor
    static func showOnScreen(_ template: LayoutTemplate, canMoveApps: Bool) {
        LayoutScreenPreview.show(LayoutScreenPreview.items(for: template) {
            look($0, canMoveApps: canMoveApps)
        })
    }

    static func look(_ piece: LayoutPiece, canMoveApps: Bool) -> LayoutPieceLook {
        switch piece.kind {
        case .meeting:
            return LayoutPieceLook(name: "Meeting window", icon: nil, symbol: "person.2.fill")
        case let .view(view, _):
            return LayoutPieceLook(name: view.title, icon: nil, symbol: view.symbol,
                                   meetingView: view,
                                   comingLater: !MeetingViewPieces.enabled)
        case .chat:
            return LayoutPieceLook(name: "Chat", icon: nil, symbol: "bubble.left.and.bubble.right.fill")
        case .recordingPanel:
            return LayoutPieceLook(name: WindowListRules.recordingPanelTitle, icon: nil, symbol: WindowListRules.recordingPanelSymbol)
        case .roomScreen:
            return LayoutPieceLook(name: RoomScreenRules.title, icon: nil, symbol: RoomScreenRules.symbol)
        case let .app(app) where AppCatalog.isBuiltInBrowser(app.bundleID):
            return LayoutPieceLook(name: AppCatalog.builtInBrowser.name, icon: nil, symbol: WindowListRules.browserSymbol)
        case let .app(app):
            let installed = LayoutIcons.isInstalled(app.bundleID)
            let name = AppCatalog.displayName(forBundleID: app.bundleID)
                ?? app.bundleID.split(separator: ".").last.map(String.init) ?? "App"
            var warning: String?
            if installed, !AppCatalog.isBrowser(app.bundleID), !canMoveApps {
                warning = "Can\u{2019}t move \(name) yet. Allow Greenroom under System Settings \u{2192} Privacy & Security \u{2192} Accessibility."
            }
            return LayoutPieceLook(name: name, icon: LayoutIcons.icon(app.bundleID), symbol: "questionmark.app.dashed",
                                   missing: !installed, warning: warning)
        }
    }

    // MARK: Inspector

    private func selected(in template: LayoutTemplate) -> (slot: LayoutSlot, piece: LayoutPiece)? {
        guard let id = selection else { return nil }
        return template.placedPieces.first { $0.piece.id == id }
    }

    private func update(_ id: UUID, _ change: (inout LayoutPiece) -> Void) {
        guard let i = activeIndex else { return }
        for slot in library.templates[i].slots {
            var pieces = library.templates[i].pieces(for: slot)
            if let j = pieces.firstIndex(where: { $0.id == id }) {
                change(&pieces[j])
                library.templates[i].setPieces(pieces, for: slot)
                return
            }
        }
    }

    private func remove(_ id: UUID) {
        guard let i = activeIndex else { return }
        withAnimation(anim) {
            for slot in library.templates[i].slots {
                var pieces = library.templates[i].pieces(for: slot)
                if pieces.contains(where: { $0.id == id }) {
                    pieces.removeAll { $0.id == id }
                    library.templates[i].setPieces(pieces, for: slot)
                }
            }
            selection = nil
        }
    }

    private func inspector(_ template: LayoutTemplate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let (slot, piece) = selected(in: template) {
                pieceHeader(piece, slot: slot, template: template)
                switch piece.kind {
                case let .app(app): appControls(piece, app: app, slot: slot, template: template)
                case let .meeting(fills, hidden): meetingControls(piece, fills: fills, hidden: hidden, slot: slot, template: template)
                case let .view(_, hidden): viewControls(piece, view: piece.kind.view ?? .gallery, hidden: hidden)
                case .roomScreen:
                    EmptyView()
                case .chat, .recordingPanel:
                    // Nothing at rest (R35.2): the header, and the tooltip says what it is.
                    EmptyView()
                }
            } else {
                // Nothing selected: what this layout does, in a sentence. The key
                // hints are the canvas's tooltip.
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(LayoutEditorRules.keyboardHelp(twoDisplays: !template.extraDisplays.isEmpty))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.2)))
    }

    /// An undo or redo wrote the library: the editor's own state follows it.
    private func reconcileEditor() {
        let next = LayoutEditorRules.reconciled(
            .init(activeSlot: activeSlot, selection: selection),
            in: library.active)
        activeSlot = next.activeSlot
        selection = next.selection
    }

    /// R35: the same header for every kind: icon, name, one quiet readout, and a menu for what is secondary.
    private func pieceHeader(_ piece: LayoutPiece, slot: LayoutSlot, template: LayoutTemplate) -> some View {
        let l = look(piece)
        let size = space(for: slot, template).size
        let span = LayoutGeometry.cellSpan(of: piece.rect)
        let points = LayoutGeometry.pointSize(of: piece.rect, display: size)
        let tip = PieceInspectorRules.tooltip(for: piece.kind)
        return PieceInspectorHeader(
            name: l.name, readout: PieceInspectorRules.readout(points: points),
            readoutHelp: PieceInspectorRules.readoutHelp(columns: span.cols, rows: span.rows, points: points),
            tooltip: tip,
            opening: ShareOpening.offersControl(piece.kind)
                ? PieceOpening(opensHidden: ShareOpening.opensHidden(piece),
                               set: { v in update(piece.id) { $0 = ShareOpening.setting($0, opensHidden: v) } })
                : nil,
            leading: {
                Group {
                    if let icon = l.icon, !l.missing {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: l.symbol).resizable().scaledToFit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 20, height: 20)
            },
            menu: { pieceMenu(piece) })
    }

    /// R35.6: these two belong to the Greenroom Browser everywhere, not to this layout, so they are not part of
    /// the layout's undo; flipping the switch back is the undo.
    private static let browserSettingHelp = "Applies to the Greenroom Browser in every workspace. Not part of Undo."

    /// The \u{22EF} menu: what is secondary (R35.3). Remove is last.
    @ViewBuilder
    private func pieceMenu(_ piece: LayoutPiece) -> some View {
        let items = PieceInspectorRules.menu(for: piece.kind)
        ForEach(items, id: \.self) { item in
            switch item {
            case .closesOnStop:
                Toggle(AppCatalog.isBrowser(piece.kind.app?.bundleID ?? "")
                       ? "Close the window Start opened" : "Close when the meeting ends",
                       isOn: appFlag(piece, \.closesOnStop))
            case .opensMinimised:
                Toggle("Opens minimised", isOn: appFlag(piece, \.opensMinimised))
            case .reopenLastTabs:
                Toggle("Reopen last tabs", isOn: $browserRestoresTabs)
                    .help(Self.browserSettingHelp)
            case .searchSuggestions:
                Toggle("Search suggestions", isOn: $browserSearchSuggestions)
                    .help(Self.browserSettingHelp)
            case .remove:
                if items.count > 1 { Divider() }
                Button(role: .destructive) { remove(piece.id) } label: { Label("Remove", systemImage: "trash") }
            }
        }
    }

    private func appFlag(_ piece: LayoutPiece, _ key: WritableKeyPath<AppPiece, Bool>) -> Binding<Bool> {
        Binding(get: { piece.kind.app?[keyPath: key] ?? false },
                set: { v in update(piece.id) { p in if var a = p.kind.app { a[keyPath: key] = v; p.kind = .app(a) } } })
    }

    @ViewBuilder
    private func appControls(_ piece: LayoutPiece, app: AppPiece, slot: LayoutSlot, template: LayoutTemplate) -> some View {
        let isBrowser = AppCatalog.isBrowser(app.bundleID)
        let installed = LayoutIcons.isInstalled(app.bundleID)
        let name = look(piece).name
        let taken = Set(template.allPieces.compactMap { $0.kind.app?.bundleID }).subtracting([app.bundleID])
        // Row 1: which app, and for a browser its website.
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            AppPickerButton(
                selectedID: app.bundleID,
                fallbackName: "\(name) (not on this Mac)",
                excluded: taken,
                choose: { new in
                    update(piece.id) { $0.kind = .app(AppPiece(bundleID: new, url: app.url,
                                                               opensAtStart: app.opensAtStart,
                                                               closesOnStop: app.closesOnStop)) }
                })
            .frame(maxWidth: 280)
            .help(PieceInspectorRules.tooltip(for: piece.kind))
            if isBrowser {
                // .roundedBorder: the borderless field read as an apparently
                // dead empty row, with nothing saying "type a URL here".
                TextField("Website", text: Binding(
                    get: { app.url },
                    set: { new in update(piece.id) { p in
                        if var a = p.kind.app { a.url = AppCatalog.sanitizedURLText(new); p.kind = .app(a) }
                    } }), prompt: Text("e.g. docs.google.com"))
                    .textFieldStyle(.greenroom)
                    .focused($focus, equals: .website)
                    .help("Opens at Start")
            }
            Spacer(minLength: 0)
        }
        // Row 2: the one switch that matters. The rest is in the menu.
        HStack {
            Toggle("Open at Start", isOn: appFlag(piece, \.opensAtStart))
            Spacer()
        }
        // A notice, only while it is true: not at rest.
        if !installed {
            StatusBadge(text: "Not on this Mac", tone: .problem)
                .help("It is skipped at Start. Pick another app or remove it.")
        } else if !isBrowser, !canMoveApps {
            // Without this, an ungranted app opens at Start and then silently
            // stays wherever it is - say so up front, with a way to fix it.
            HStack {
                StatusBadge(text: "Can\u{2019}t move \(name) yet", tone: .problem)
                Spacer()
                Button("Open Settings\u{2026}", action: openAccessibilitySettings)
            }
            .help("Apps other than browsers are placed with the Accessibility API. Allow Greenroom under System Settings \u{2192} Privacy & Security \u{2192} Accessibility. Until then \(name) opens but stays wherever it is.")
        }
    }

    @ViewBuilder
    private func viewControls(_ piece: LayoutPiece, view: MeetingView, hidden: Bool) -> some View {
        HStack {
            Toggle(view == .selfView ? "Start with my Self view hidden" : "Starts hidden on my screen", isOn: Binding(
                get: { hidden },
                set: { v in update(piece.id) { $0.kind = .view(view, startsHidden: v) } }))
                .help(view == .selfView
                      ? "Your own picture stays out of the way at Start."
                      : "This view starts out of the way. \(ShortcutStore.phrase(.toggleMeeting)) shows it.")
            Spacer()
        }
        if !MeetingViewPieces.enabled {
            HStack {
                StatusBadge(text: "Turned off", tone: .problem)
                Text("It is skipped at Start. Views are switched off by the meetingViews.enabled default.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func meetingControls(_ piece: LayoutPiece, fills: Bool, hidden: Bool, slot: LayoutSlot,
                                 template: LayoutTemplate) -> some View {
        let others = template.pieces(for: slot).filter { $0.id != piece.id }
        ForEach(PieceInspectorRules.rows(for: piece.kind, slot: slot), id: \.self) { row in
            HStack {
                switch row {
                case .fillDisplay:
                    Toggle("Fill this display", isOn: Binding(
                        get: { fills },
                        set: { v in withAnimation(anim) {
                            update(piece.id) { p in p = LayoutEditorRules.settingFill(p, on: v) }
                        } }))
                        .disabled(!others.isEmpty && !fills)
                        .help(LayoutEditorRules.fillHint(othersOnDisplay: !others.isEmpty))
                default:
                    Toggle("Starts hidden on my screen", isOn: Binding(
                        get: { hidden },
                        set: { v in update(piece.id) { $0.kind = .meeting(fillsDisplay: fills, startsHidden: v) } }))
                        .help("The meeting starts out of the way. \(ShortcutStore.phrase(.toggleMeeting)) shows it.")
                }
                Spacer()
            }
        }
    }
}

/// How a window opens for everyone, and how to change it (the "Shown to everyone" switch row).
struct PieceOpening {
    var opensHidden: Bool
    var set: (Bool) -> Void
}

/// The header every piece inspector shares (R35.1): icon, name, one quiet readout, a menu.
struct PieceInspectorHeader<Leading: View, MenuContent: View>: View {
    let name: String
    let readout: String
    var readoutHelp: String?
    var tooltip: String?
    /// The "Shown to everyone" switch row, for Greenroom's own windows (ShareOpening).
    var opening: PieceOpening?
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                leading()
                Text(name)
                    .font(.callout.weight(.semibold))
                Text(readout)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .help(readoutHelp ?? "")
                Spacer(minLength: 8)
                Menu(content: menu) {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More. \u{232B} removes it.")
                .accessibilityLabel("More for \(name)")
            }
            .help(tooltip ?? "")
            if let opening {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ShareOpening.rowTitle).font(.callout)
                        Text(ShareOpening.rowCaption)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle(ShareOpening.rowTitle, isOn: Binding(
                        get: { !opening.opensHidden }, set: { opening.set(!$0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel(ShareOpening.rowTitle)
                }
                .help(ShareOpening.tooltip)
            }
        }
    }
}
