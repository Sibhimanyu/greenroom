// Ported from Recorditor (ZRecorditor @7210322, native/MacRecorder/Editor/EditorView.swift).
//
// Reworked: the editor is not a page of its own any more. It is the Edit mode
// of a session's page (SessionDetailContent.swift), so this file holds the
// editor's PARTS and the page lays them out around the picture and timeline
// that Watch mode shares:
//
//   EditStage          the picture: the editor's player, crop, blur, text and
//                      arrow overlays, the status toast and the saving card
//   EditorPage.swift   the page: viewer, transport, inspector, lanes (R31 to R33)
//   EditorInspector.swift  what is selected decides what the side panel shows (R34 to R38)
//   EditorSupport      what hangs off the whole page while editing: the Save
//                      sheet, the discard question, the saved card, the keys
import AppKit
import SwiftUI

/// State the edit parts share, kept out of the views so the page can build
/// them in different places.
@MainActor
final class EditorChrome: ObservableObject {
    @Published var showDiscardConfirm = false
    @Published var savedPlaybackURL: URL?
    let keyMonitor = EditorKeyMonitor()
}

/// Everything that belongs to the page while it is in Edit mode but is not a
/// region of it. Applied once, to the page, only while editing.
struct EditorSupport: ViewModifier {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var chrome: EditorChrome
    /// Where Back goes when no video is loaded (a loaded one closes itself,
    /// and the page follows).
    var onBack: () -> Void = {}

    func body(content: Content) -> some View {
        content
            .overlay {
                if let saved = vm.savedExportURL {
                    EditorSavedPopup(url: saved, chrome: chrome)
                }
            }
            .sheet(isPresented: $vm.showExportOptions) {
                ExportOptionsSheet()
                    .environmentObject(vm)
            }
            .sheet(isPresented: $vm.showVersionHistory) {
                VersionHistorySheet(onWatch: { id in
                    // Back asks first if the draft has changes, then Watch opens on this version.
                    vm.watchVersionRequest = id
                    vm.backRequests += 1
                })
                    .environmentObject(vm)
            }
            .sheet(isPresented: $vm.showShortcuts) {
                EditorShortcutSheet(done: { vm.showShortcuts = false })
            }
            .sheet(isPresented: Binding(get: { chrome.savedPlaybackURL != nil },
                                        set: { if !$0 { chrome.savedPlaybackURL = nil } })) {
                if let url = chrome.savedPlaybackURL {
                    EditorPlaybackSheet(url: url, title: url.lastPathComponent)
                }
            }
            .confirmationDialog("Leave with unsaved edits?", isPresented: $chrome.showDiscardConfirm) {
                Button("Keep Editing", role: .cancel) {}
                Button("Leave and Keep Edits") { vm.closeVideo() }
                Button("Discard Edits", role: .destructive) { vm.discardEditsAndClose() }
                Button("Save as a Version and Leave") { vm.saveVersion { vm.closeVideo() } }
            } message: {
                Text("Your edits stay with this take as a working draft and open again next time. Save keeps them as a new version; Discard removes the draft.")
            }
            // P6 (R78): another take picked in the switcher while there are edits.
            .confirmationDialog("Edit another take?",
                                isPresented: Binding(get: { vm.pendingTakeSwitch != nil },
                                                     set: { if !$0 { vm.pendingTakeSwitch = nil } })) {
                Button("Keep Editing", role: .cancel) { vm.pendingTakeSwitch = nil }
                Button("Keep Edits and Switch") {
                    if let url = vm.pendingTakeSwitch { vm.switchTake(to: url) }
                }
                Button("Discard Edits and Switch", role: .destructive) {
                    if let url = vm.pendingTakeSwitch { vm.discardEdits(thenSwitchTo: url) }
                }
                Button("Save as a Version and Switch") {
                    if let url = vm.pendingTakeSwitch { vm.saveVersion { vm.switchTake(to: url) } }
                }
            } message: {
                Text("Your edits stay with this take as a working draft and open again next time. Save keeps them as a new version; Discard removes the draft.")
            }
            .newerVersionAsk(vm, when: !vm.showVersionHistory)
            .overlay {
                if let blocked = vm.blocked {
                    BlockedTakeCard(blocked: blocked, problem: vm.errorMessage, locate: vm.locateMissingJoin, remove: vm.removeMissingJoin,
                                    close: {
                                        vm.blocked = nil
                                        if !vm.hasVideo { onBack() }
                                    })
                }
            }
            // Back to the app after a drive or a trash: write again, or let go of a take that is gone (R154, R159).
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                vm.closeIfTakeGone()
                vm.saveEditDocument()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sharedSessionsChanged)) { _ in vm.closeIfTakeGone() }
            // Back (the page's button, \u{2318}[, or the Watch switch)
            // arrives here as a request. Esc is not Back (R45).
            .onChange(of: vm.backRequests) { _, _ in handleBack() }
            .onAppear { chrome.keyMonitor.install(vm: vm) }
            .onDisappear { chrome.keyMonitor.remove() }
    }

    private func handleBack() {
        // A save never holds the owner in the editor: it runs on without the open video (editor-redesign R91).
        switch EditorSaveRules.back(hasVideo: vm.hasVideo, hasUnsavedEdits: vm.hasUnsavedEdits,
                                    savedCardUp: vm.savedExportURL != nil, savingThisTake: vm.isExportingHere) {
        case .ignore: break
        case .leavePage: onBack()
        case .askAboutEdits: chrome.showDiscardConfirm = true
        case .closeVideo: vm.closeVideo()
        }
    }
}

extension View {
    func editorSupport(chrome: EditorChrome, onBack: @escaping () -> Void) -> some View {
        modifier(EditorSupport(chrome: chrome, onBack: onBack))
    }
}

extension View {
    /// R155: asked before a save that would leave out someone else's newer version. `when` keeps the page and the history
    /// sheet from both putting it up.
    func newerVersionAsk(_ vm: EditorViewModel, when active: Bool) -> some View {
        confirmationDialog(VersionRules.newerAskTitle,
                           isPresented: Binding(get: { active && vm.newerAsk != nil },
                                                set: { if !$0, active { vm.newerAsk = nil } }),
                           presenting: vm.newerAsk) { ask in
            Button(VersionRules.saveAnyway) { vm.saveVersion(anyway: true, then: ask.then) }
            Button(VersionRules.keepEditing, role: .cancel) {}
        } message: { ask in Text(ask.message) }
    }
}

/// R152: a joined video is gone, so the edit is not applied until the person chooses.
struct BlockedTakeCard: View {
    let blocked: BlockedTake
    /// Why the last choice did not work (a file too short, a draft that could not be written).
    var problem: String?
    var locate: () -> Void = {}
    var remove: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
            VStack(alignment: .leading, spacing: 14) {
                Text(JoinRemoval.title).font(.title3.weight(.semibold))
                Text(JoinRemoval.message(name: blocked.name))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(EditorTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button("Remove It", role: .destructive, action: remove)
                    Spacer(minLength: 0)
                    Button("Close", action: close).keyboardShortcut(.cancelAction)
                    Button("Locate\u{2026}", action: locate)
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.green)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(maxWidth: 460)
            .greenroomGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }
}

/// Post-save card over the page: the edit is its own new recording in the
/// library, one click re-opens it for further edits.
struct EditorSavedPopup: View {
    @EnvironmentObject private var vm: EditorViewModel
    let url: URL
    @ObservedObject var chrome: EditorChrome

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .onTapGesture { vm.savedExportURL = nil }
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(Brand.green.opacity(0.15)).frame(width: 72, height: 72)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Brand.green)
                }
                Text("Saved \(url.lastPathComponent)")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("It's in your Recordings, ready to share.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button {
                        chrome.savedPlaybackURL = url
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    Button {
                        // Load first: clearing the popup with nothing loaded
                        // reads as "editor closed" and leaves the page.
                        Task {
                            await vm.load(url: url)
                            vm.savedExportURL = nil
                        }
                    } label: {
                        Label("Edit Exported Video", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        vm.savedExportURL = nil
                    } label: {
                        Label("Finder", systemImage: "folder")
                    }
                    Button {
                        vm.savedExportURL = nil
                    } label: {
                        Text("Done")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.green)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(30)
            .frame(maxWidth: 460)
            .greenroomGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .transition(.opacity)
    }
}

// MARK: - The picture

/// The editor's picture. It fills whatever frame the page gives it; the page
/// owns the size, the clip and the background.
struct EditStage: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if vm.hasVideo {
                    PlayerContainerView(player: vm.player)
                    if vm.isCropping {
                        CropOverlayView(containerSize: geo.size)
                    }
                    AnnotationPreviewOverlay(containerSize: geo.size)
                    // Every layer (the screen, each camera) and a selected blur box, dragged on the picture.
                    ViewerDirectLayer(containerSize: geo.size)
                    if abs(vm.activePreviewRate - 1) > 0.01 {
                        VStack {
                            HStack {
                                Spacer()
                                Label(String(format: "%g\u{00D7}", vm.activePreviewRate),
                                      systemImage: vm.activePreviewRate < 1 ? "tortoise.fill" : "hare.fill")
                                    .font(.callout.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                                    .padding(10)
                            }
                            Spacer()
                        }
                        .allowsHitTesting(false)
                    }
                    if vm.pendingAnnotationKind != nil {
                        AnnotationPlacementOverlay(containerSize: geo.size)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // Status toast floats over the picture: messages at the bottom of
            // a scrolling panel went unseen.
            .overlay(alignment: .top) { messageToast }
            .overlay(alignment: .bottomLeading) {
                if vm.hasVideo, let line = vm.unshownLine {
                    Label(line, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .greenroomGlass(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(10)
                }
            }
            // Exporting takes a while (two encode passes with effects): make the
            // progress impossible to miss.
            .overlay {
                if vm.isExportingHere {
                    ZStack {
                        Color.black.opacity(0.55)
                        VStack(spacing: 14) {
                            ProgressView(value: vm.exportProgress)
                                .progressViewStyle(.circular)
                                .controlSize(.large)
                            Text("Exporting\u{2026} \(EditorSaveRules.percent(vm.exportProgress))%")
                                .font(.title3.weight(.semibold))
                            Text("The video file is being made. You can leave; it keeps going.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Cancel") { vm.cancelExport() }
                        }
                        .padding(28)
                        .greenroomGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private var messageToast: some View {
        if let message = vm.draftFailure ?? vm.errorMessage ?? vm.exportMessage {
            let lasting = vm.draftFailure != nil
            let isError = lasting || vm.errorMessage != nil
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isError ? EditorTheme.danger : Brand.green)
                Text(message)
                    .font(.callout)
                    .lineLimit(3)
                // A failed save of the edit stays until a write works.
                if !lasting {
                    Button {
                        vm.errorMessage = nil
                        vm.exportMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .greenroomGlass(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke((isError ? EditorTheme.danger : Brand.green).opacity(0.5), lineWidth: 1))
            .padding(.top, 10)
            .frame(maxWidth: 560)
            .transition(.move(edge: .top).combined(with: .opacity))
            // Successes fade on their own; errors stay until dismissed.
            .task(id: message) {
                guard !isError else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if vm.exportMessage == message { vm.exportMessage = nil }
            }
        }
    }
}

// MARK: - Measuring the lanes

/// How tall the lane timeline wants to be, reported up to the page (R32).
struct EditBlockNaturalHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Zoom for the lane timeline: out, a log slider, in, and Fit (R22).
struct TimelineZoomControls: View {
    @Binding var zoom: Double

    var body: some View {
        HStack(spacing: 6) {
            Button { zoom = TimelineZoom.stepOut(zoom) } label: {
                Image(systemName: "minus.magnifyingglass").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom out (\u{2318}-)")
            .accessibilityLabel("Zoom out")
            Slider(value: Binding(get: { TimelineZoom.slider(forZoom: zoom) },
                                  set: { zoom = TimelineZoom.zoom(forSlider: $0) }), in: 0...1)
                .controlSize(.small)
                .frame(width: 90)
                .accessibilityLabel("Timeline zoom")
                .accessibilityValue(TimelineZoom.label(zoom))
            Button { zoom = TimelineZoom.stepIn(zoom) } label: {
                Image(systemName: "plus.magnifyingglass").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom in (\u{2318}=)")
            .accessibilityLabel("Zoom in")
            Button("Fit") { zoom = TimelineZoom.fit }
                .controlSize(.small)
                .disabled(TimelineZoom.isFit(zoom))
                .help("Show the whole video")
                .accessibilityLabel("Fit the whole timeline")
        }
        .fixedSize()
    }
}

/// Keys for the editor, caught at the window so they never fire while a text
/// field is being typed in. Installed while the editor page is showing.
final class EditorKeyMonitor {
    private var monitor: Any?

    func install(vm: EditorViewModel) {
        remove()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { Self.handle(event, vm: vm) }
            return handled ? nil : event
        }
    }

    func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit { remove() }

    @MainActor
    private static func handle(_ event: NSEvent, vm: EditorViewModel) -> Bool {
        guard vm.hasVideo, vm.savedExportURL == nil, !vm.isExportingHere,
              let window = event.window,
              window.styleMask.contains(.titled), window.attachedSheet == nil,
              window.title == "Greenroom" else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let press = EditorKeyPress(keyCode: Int(event.keyCode), key: event.charactersIgnoringModifiers ?? "",
                             command: flags.contains(.command), shift: flags.contains(.shift),
                             option: flags.contains(.option), control: flags.contains(.control))
        // R47: not while a text field has the keys or a sheet is up.
        let context = EditorKeyContext(textFocused: window.firstResponder is NSText, sheetUp: window.attachedSheet != nil,
                                 editing: true, somethingToDismiss: vm.hasSomethingToDismiss,
                                 nudging: vm.isNudging)
        guard let action = EditorKeys.action(for: press, context: context) else {
            // R45: Esc with nothing to let go of does nothing (no beep, and it never leaves the page).
            return press.keyCode == 53 && !context.textFocused
        }

        switch action {
        case .undo: vm.undo()
        case .redo: vm.redo()
        case .zoomIn: vm.timelineZoom = TimelineZoom.stepIn(vm.timelineZoom)
        case .zoomOut: vm.timelineZoom = TimelineZoom.stepOut(vm.timelineZoom)
        case .fit: vm.timelineZoom = TimelineZoom.fit
        case .save:
            // The same as the toolbar's Save: quiet until there is something to save.
            if vm.hasUnsavedEdits { vm.saveVersion() }
        case .shortcuts: vm.showShortcuts = true
        case .playPause: vm.togglePlay()
        case .step(let seconds): vm.step(by: seconds)
        case .shuttle(let key): vm.shuttle(key)
        case .previousEdit: vm.jumpToEdit(forward: false)
        case .nextEdit: vm.jumpToEdit(forward: true)
        case .remove:
            if vm.selection != nil {
                vm.removeSelection()
            } else if vm.selectedCutID != nil {
                vm.deleteSelectedCut()
            } else if let id = vm.selectedAnnotationID {
                vm.removeAnnotation(id: id)
            } else if let id = vm.selectedSpeedID {
                vm.removeSpeedSegment(id: id)
            } else if let id = vm.selectedLayerEditID {
                if vm.selectedCameraChange != nil { vm.removeCameraChange(id: id) } else { vm.removeLayerEdit(id: id) }
            } else if let index = vm.mergeClips.firstIndex(where: { $0.id == vm.selectedMergeID }) {
                // P6 (R82): Delete on a selected joined take takes it out of the edit; the file stays.
                vm.takeOutJoin(index: index)
            } else {
                return false
            }
        case .dismiss: vm.dismissSelections()
        case .trimStart: vm.setTrimStartToPlayhead()
        case .trimEnd: vm.setTrimEndToPlayhead()
        case .pickStart: vm.setSelectionStart(to: vm.playhead)
        case .pickEnd: vm.setSelectionEnd(to: vm.playhead)
        case .split: vm.splitAtPlayhead()
        case .pickPiece: vm.pickPieceAtPlayhead()
        case .blur:
            // R58: the screen's blur when the layers can be edited, else part of the finished picture.
            if LayerPickRules.blurTarget(access: vm.layerAccess) == .screen { vm.beginScreenBlur() }
            else { vm.beginAnnotationPlacement(.blur) }
        case .hideCamera: vm.hideCameraForPick()
        case .nudge(let dx, let dy, let big): vm.nudgeSelectedBox(dx: dx, dy: dy, big: big)
        }
        return true
    }
}

/// The Export sheet (docs/specs/editor-redesign.md R51 to R54, R145): the length, the file name, what it is for, and the
/// format and size for anyone who wants to choose them by hand. Return saves, Esc cancels.
struct ExportOptionsSheet: View {
    @EnvironmentObject private var vm: EditorViewModel
    @State private var byHand = false

    var body: some View {
        ExportOptionsContent(
            length: SessionDetailRules.clock(vm.editedDuration), name: $vm.exportName,
            choice: Binding(get: { vm.saveFor }, set: { vm.saveFor = $0 }),
            format: $vm.exportFormat, size: $vm.exportQuality,
            estimate: vm.estimatedSizeWord, byHand: $byHand,
            sendOffer: vm.renderOfferTitle, sendToSession: $vm.sendRenderToSession,
            cancel: { vm.showExportOptions = false },
            save: {
                vm.showExportOptions = false
                vm.exportDraftChoosingFile()
            })
    }
}

/// The Save sheet from plain values (the off-screen render draws this).
struct ExportOptionsContent: View {
    let length: String
    @Binding var name: String
    @Binding var choice: SaveFor?
    @Binding var format: ExportFormat
    @Binding var size: ExportQuality
    let estimate: String?
    @Binding var byHand: Bool
    /// The session's name when "Send the render to the session" may be offered (owner, or an editor whose access is active); nil hides it.
    var sendOffer: String? = nil
    var sendToSession: Binding<Bool> = .constant(false)
    var cancel: () -> Void = {}
    var save: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Export the video")
                .font(.title3.weight(.bold))

            HStack {
                Text("Length").foregroundStyle(.secondary)
                Spacer()
                Text(length)
                    .font(.system(.body, design: .monospaced).weight(.medium))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("File name").font(.callout).foregroundStyle(.secondary)
                TextField("File name", text: $name)
                    .textFieldStyle(.greenroom)
                Text("A video file to share. You choose where it goes next. Your recording and its versions stay as they are.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("For").font(.callout).foregroundStyle(.secondary)
                GreenroomSegmented("For", selection: $choice, options: SaveFor.allCases.map { Optional($0) }) { option in
                    Text(option?.title ?? "")
                }
                Text(choice?.line(estimate: estimate)
                     ?? "Format and size are set by hand." + (estimate.map { " About \($0)." } ?? ""))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let offer = sendOffer {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(DirectEditRules.sendSwitchTitle, isOn: sendToSession)
                        .toggleStyle(.switch)
                        .tint(Brand.green)
                    Text(DirectEditRules.sendSwitchLine(sessionTitle: offer))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            DisclosureGroup("Format and size", isExpanded: $byHand) {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    GreenroomSegmented("Size", selection: $size, options: Array(ExportQuality.allCases)) { Text($0.rawValue) }
                }
                .padding(.top, 8)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel)
                    .buttonStyle(EditorButtonStyle(kind: .secondary, height: 34))
                    .keyboardShortcut(.cancelAction)
                Button("Export\u{2026}", action: save)
                    .buttonStyle(EditorButtonStyle(kind: .primary, height: 34))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 430)
    }
}


/// Drag-anywhere speed picker (0.25×–8× in quarter steps) — plain SwiftUI
/// shapes, immune to the popover first-render glitches of native Slider.
struct SpeedDial: View {
    @Binding var value: Double

    private let low = 0.25
    private let high = 8.0

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knob: CGFloat = 16
            let fraction = CGFloat((value - low) / (high - low))
            let knobCenter = fraction * (width - knob) + knob / 2
            ZStack(alignment: .topLeading) {
                // The exact value rides right above the knob.
                Text(String(format: "%g×", value))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .position(x: min(max(knobCenter, 20), width - 20), y: 10)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.16))
                        .frame(height: 5)
                    Capsule()
                        .fill(EditorTheme.accent)
                        .frame(width: max(3, knobCenter), height: 5)
                    Circle()
                        .fill(.white)
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: fraction * (width - knob))
                }
                .frame(height: 24)
                .offset(y: 22)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let usable = max(1, width - knob)
                        let raw = min(max(0, (gesture.location.x - knob / 2) / usable), 1)
                        let mapped = low + Double(raw) * (high - low)
                        value = (mapped * 4).rounded() / 4
                    }
            )
        }
        .frame(height: 48)
    }
}
