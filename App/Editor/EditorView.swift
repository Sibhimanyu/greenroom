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
            .sheet(isPresented: Binding(get: { chrome.savedPlaybackURL != nil },
                                        set: { if !$0 { chrome.savedPlaybackURL = nil } })) {
                if let url = chrome.savedPlaybackURL {
                    EditorPlaybackSheet(url: url, title: url.lastPathComponent)
                }
            }
            .confirmationDialog("Discard your edits?", isPresented: $chrome.showDiscardConfirm) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard", role: .destructive) { vm.closeVideo() }
                Button("Save\u{2026}") { vm.showExportOptions = true }
            } message: {
                Text("Your trims, removed stretches, effects and extra clips will be lost unless you save them first.")
            }
            // Back (the page's button, \u{2318}[, Esc, or the Watch switch)
            // arrives here as a request.
            .onChange(of: vm.backRequests) { _, _ in handleBack() }
            .onAppear { chrome.keyMonitor.install(vm: vm) }
            .onDisappear { chrome.keyMonitor.remove() }
    }

    private func handleBack() {
        guard !vm.isExporting, vm.savedExportURL == nil else { return }
        if !vm.hasVideo {
            onBack()
        } else if vm.hasUnsavedEdits {
            chrome.showDiscardConfirm = true
        } else {
            vm.closeVideo()
        }
    }
}

extension View {
    func editorSupport(chrome: EditorChrome, onBack: @escaping () -> Void) -> some View {
        modifier(EditorSupport(chrome: chrome, onBack: onBack))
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
            // Saving takes a while (two encode passes with effects): make the
            // progress impossible to miss.
            .overlay {
                if vm.isExporting {
                    ZStack {
                        Color.black.opacity(0.55)
                        VStack(spacing: 14) {
                            ProgressView(value: vm.exportProgress)
                                .progressViewStyle(.circular)
                                .controlSize(.large)
                            Text("Saving\u{2026} \(Int(vm.exportProgress * 100))%")
                                .font(.title3.weight(.semibold))
                            Text("Your edits are being put into the video.")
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
        if let message = vm.errorMessage ?? vm.exportMessage {
            let isError = vm.errorMessage != nil
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isError ? EditorTheme.danger : Brand.green)
                Text(message)
                    .font(.callout)
                    .lineLimit(3)
                Button {
                    vm.errorMessage = nil
                    vm.exportMessage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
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
        guard vm.hasVideo, vm.savedExportURL == nil, !vm.isExporting,
              let window = event.window,
              window.styleMask.contains(.titled), window.attachedSheet == nil,
              window.title == "Greenroom",
              !(window.firstResponder is NSText) else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""
        let command = flags.contains(.command)

        // R1: Command-Z and Shift-Command-Z, the same as the toolbar's Undo and Redo.
        if let action = EditUndo.keyAction(
            key: key, command: command, shift: flags.contains(.shift),
            option: flags.contains(.option), control: flags.contains(.control),
            textFocused: window.firstResponder is NSText, sheetUp: window.attachedSheet != nil, editing: true) {
            switch action {
            case .undo: vm.undo()
            case .redo: vm.redo()
            }
            return true
        }

        if command {
            // Zoom the timeline.
            guard !flags.contains(.option), !flags.contains(.control) else { return false }
            if key == "=" || key == "+" {
                vm.timelineZoom = TimelineZoom.stepIn(vm.timelineZoom)
                return true
            }
            if key == "-" {
                vm.timelineZoom = TimelineZoom.stepOut(vm.timelineZoom)
                return true
            }
            return false
        }
        guard !flags.contains(.control), !flags.contains(.option) else { return false }
        let shift = flags.contains(.shift)

        switch event.keyCode {
        case 49:   // space
            vm.togglePlay()
            return true
        case 123:  // left
            vm.step(by: shift ? -1 : -5)
            return true
        case 124:  // right
            vm.step(by: shift ? 1 : 5)
            return true
        case 51, 117:  // delete, forward delete
            if vm.selection != nil {
                vm.removeSelection()
            } else if vm.selectedCutID != nil {
                vm.deleteSelectedCut()
            } else if let id = vm.selectedAnnotationID {
                vm.removeAnnotation(id: id)
            } else if let id = vm.selectedSpeedID {
                vm.removeSpeedSegment(id: id)
            } else {
                return false
            }
            return true
        case 53:   // escape
            if vm.hasSomethingToDismiss {
                vm.dismissSelections()
            } else {
                vm.backRequests += 1
            }
            return true
        default:
            break
        }

        guard !shift else { return false }
        switch key {
        case "[":
            vm.setTrimStartToPlayhead()
        case "]":
            vm.setTrimEndToPlayhead()
        case "i":
            vm.setSelectionStart(to: vm.playhead)
        case "o":
            vm.setSelectionEnd(to: vm.playhead)
        case "b":
            vm.beginAnnotationPlacement(.blur)
        default:
            return false
        }
        return true
    }
}

/// Format + quality picker with a live output-size estimate.
struct ExportOptionsSheet: View {
    @EnvironmentObject private var vm: EditorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Save Video", systemImage: "square.and.arrow.down")
                .font(.title3.bold())

            HStack {
                Text("Edited length")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(TimeFormatting.clock(vm.editedDuration))
                    .font(.system(.callout, design: .monospaced))
            }
            .font(.callout)

            VStack(alignment: .leading, spacing: 6) {
                Text("SAVE AS")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                TextField("File name", text: $vm.exportName)
                    .textFieldStyle(.greenroom)
                Text("Saved as its own recording in Greenroom, in a new \u{201C}\u{2013} Edited\u{201D} folder next to the original.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("FORMAT")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                Picker("", selection: $vm.exportFormat) {
                    ForEach(ExportFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("QUALITY")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                GreenroomSegmented("Quality", selection: $vm.exportQuality, options: Array(ExportQuality.allCases)) { quality in
                    Text(quality.rawValue)
                }
            }

            HStack {
                Label("Estimated file size", systemImage: "internaldrive")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(vm.estimatedSizeText)
                    .font(.system(.callout, design: .monospaced).weight(.bold))
                    .foregroundStyle(EditorTheme.accent)
            }
            .font(.callout)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))

            Text("The estimate comes from the encoder; the actual size varies slightly with content complexity.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") {
                    vm.showExportOptions = false
                }
                .keyboardShortcut(.escape, modifiers: [])
                Button("Save") {
                    vm.showExportOptions = false
                    vm.exportPanelAndRun()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(20)
        .frame(width: 430)
        .onAppear { vm.updateExportEstimate() }
        .onChange(of: vm.exportFormat) { _, _ in vm.updateExportEstimate() }
        .onChange(of: vm.exportQuality) { _, _ in vm.updateExportEstimate() }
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
