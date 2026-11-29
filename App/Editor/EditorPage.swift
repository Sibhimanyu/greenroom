//
//  EditorPage.swift
//  Greenroom
//
//  The editor page (docs/specs/editor-redesign.md R31 to R33, R39, R40): a viewer at the top left with
//  the mark pill over it and a transport under it, the inspector on the right, and the lane timeline
//  across the whole width at the bottom. The sizes come from EditorPageRules (fluid: the viewer
//  column takes every point the inspector does not, the timeline spans the full width). Under 960
//  pt the session page keeps a stacked, scrolling layout built from the same parts
//  (`EditorNarrowPage`).
//
import AppKit
import SwiftUI

struct EditorPage<Transcript: View>: View {
    @EnvironmentObject private var vm: EditorViewModel
    /// The timeline's height as dragged by hand (0 = its natural height; R32).
    @AppStorage("editorBlockHeight") private var storedHeight: Double = 0
    @State private var natural: CGFloat?

    /// The area under the toolbar.
    let size: CGSize
    var inspectorShown = true
    @ViewBuilder let transcript: () -> Transcript

    private var aspect: CGFloat {
        vm.hasVideo ? EditorPageRules.safeAspect(vm.displayVideoSize) : 16.0 / 9
    }

    var body: some View {
        let l = EditorPageRules.layout(page: size, aspect: aspect, natural: natural,
                                       manual: SessionDetailRules.storedManual(storedHeight),
                                       inspectorShown: inspectorShown)
        ZStack(alignment: .topLeading) {
            EditorViewer(picture: l.picture.size, viewer: l.viewer.size)
                .frame(width: l.viewer.width, height: l.viewer.height)
                .offset(x: l.viewer.minX, y: l.viewer.minY)
            EditorTransport(columnWidth: l.column.width)
                .frame(width: l.transport.width, height: l.transport.height)
                .offset(x: l.transport.minX, y: l.transport.minY)
            if inspectorShown {
                EditorInspector(transcript: transcript)
                    .frame(width: l.inspector.width, height: l.inspector.height)
                    .background(RailCardStyle.shape.fill(l.inspectorFloats ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(RailCardStyle.fill)))
                    .clipShape(RailCardStyle.shape)
                    .shadow(color: .black.opacity(l.inspectorFloats ? 0.25 : 0), radius: 12, y: 4)
                    .offset(x: l.inspector.minX, y: l.inspector.minY)
            }
            EditBlockDivider(height: l.timeline.height, width: l.handle.width,
                             range: EditorPageRules.timelineMin...EditorPageRules.timelineCap(pageHeight: size.height),
                             onSet: { storedHeight = Double($0) },
                             onReset: { storedHeight = 0 })
                .frame(height: l.handle.height)
                .offset(x: l.handle.minX, y: l.handle.minY)
            EditorLanesPanel()
                .frame(width: l.timeline.width, height: l.timeline.height, alignment: .topLeading)
                .offset(x: l.timeline.minX, y: l.timeline.minY)
                .onPreferenceChange(EditBlockNaturalHeightKey.self) { height in
                    if height > 0 { natural = height }
                }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(.snappy(duration: 0.25), value: inspectorShown)
    }
}

/// The stacked layout for a page under 960 pt: the same parts, one under the other, scrolling.
struct EditorNarrowPage<Transcript: View>: View {
    @EnvironmentObject private var vm: EditorViewModel
    let width: CGFloat
    var inspectorShown = true
    @ViewBuilder let transcript: () -> Transcript

    var body: some View {
        let aspect = vm.hasVideo ? EditorPageRules.safeAspect(vm.displayVideoSize) : 16.0 / 9
        let inner = max(0, width - EditorPageRules.padding * 2)
        let pic = EditorPageRules.fit(aspect: aspect, in: CGSize(width: inner, height: 420))
        VStack(alignment: .leading, spacing: 12) {
            EditorViewer(picture: pic, viewer: CGSize(width: inner, height: pic.height))
                .frame(width: inner, height: pic.height)
            EditorTransport(columnWidth: inner)
                .frame(width: inner, height: EditorPageRules.transportHeight)
            EditorLanesPanel(scrolls: false)
                .frame(width: inner)
            if inspectorShown {
                EditorInspector(transcript: transcript)
                    .frame(width: inner, height: 520)
                    .background(RailCardStyle.shape.fill(RailCardStyle.fill))
                    .clipShape(RailCardStyle.shape)
            }
        }
        .padding(EditorPageRules.padding)
        .frame(width: width, alignment: .topLeading)
    }
}

// MARK: - The viewer

/// Off-screen renders only: AVPlayerLayer draws nothing into a bitmap, so a render hands in a still
/// (given the picture's size) to lay over the player. The app never sets it.
struct EditorPictureStandInKey: EnvironmentKey {
    static let defaultValue: ((CGSize) -> AnyView)? = nil
}

extension EnvironmentValues {
    var editorPictureStandIn: ((CGSize) -> AnyView)? {
        get { self[EditorPictureStandInKey.self] }
        set { self[EditorPictureStandInKey.self] = newValue }
    }
}

/// The black viewer panel, filling its column; the picture sits centred in it and the mark pill over it.
struct EditorViewer: View {
    let picture: CGSize
    let viewer: CGSize
    @Environment(\.editorPictureStandIn) private var standIn

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            ZStack {
                EditStage()
                if let standIn { standIn(picture) }
            }
            .frame(width: picture.width, height: picture.height)
            .frame(width: viewer.width, height: viewer.height)
            EditorMarkPill()
                .padding(10)
        }
        .frame(width: viewer.width, height: viewer.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording")
    }
}

/// Select, Blur, Text, Arrow, then Crop: glass, always dark over the picture (R39).
struct EditorMarkPill: View {
    @EnvironmentObject private var vm: EditorViewModel

    private var pending: InspectorSubject.Mark? {
        switch vm.pendingAnnotationKind {
        case .blur: .blur
        case .text: .text
        case .arrow: .arrow
        case nil: nil
        }
    }

    var body: some View {
        let active = InspectorRules.activeTool(pending: pending, cropping: vm.isCropping)
        HStack(spacing: 2) {
            tool(.select, "cursorarrow", "Pick and click things", active)
            tool(.blur, VisibilitySymbol.blur.name, "Blur part of the picture (\u{21E7}B): choose it, then drag a box", active)
            tool(.text, "textformat", "Add text: choose it, then drag a box", active)
            tool(.arrow, "arrow.up.right", "Add an arrow: choose it, then drag from tail to tip", active)
            Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 16).padding(.horizontal, 4)
            tool(.crop, "crop", "Drag a rectangle over the picture to crop it", active)
        }
        .padding(4)
        .environment(\.colorScheme, .dark)
        // R76: glass has nothing to darken on a light picture (a white slide), and the labels are white. A dark tint
        // under the glass keeps them legible over any picture, and is the whole backdrop where glass is not drawn.
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .greenroomGlass(in: Capsule(), interactive: true)
        .opacity(vm.hasVideo ? 1 : 0.4)
        .disabled(!vm.hasVideo)
    }

    private func tool(_ tool: InspectorRules.MarkTool, _ icon: String, _ help: String,
                      _ active: InspectorRules.MarkTool) -> some View {
        let on = tool == active
        return Button {
            switch tool {
            case .select: vm.pendingAnnotationKind = nil; vm.pendingLayerBlur = false; vm.isCropping = false
            case .blur:
                if LayerPickRules.blurTarget(access: vm.layerAccess) == .screen { vm.beginScreenBlur() }
                else { vm.beginAnnotationPlacement(.blur) }
            case .text: vm.beginAnnotationPlacement(.text)
            case .arrow: vm.beginAnnotationPlacement(.arrow)
            case .crop: vm.pendingAnnotationKind = nil; vm.pendingLayerBlur = false; vm.isCropping.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(InspectorRules.name(tool)).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(on ? Brand.buttonFill : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(InspectorRules.name(tool))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The transport

/// Play, the time, what Save will make, then the verbs that act on a picked stretch or add to the video,
/// and the zoom (R40). Under 960 pt of column the words drop to icons with their keys.
struct EditorTransport: View {
    @EnvironmentObject private var vm: EditorViewModel
    @StateObject private var library = EditorRecordingLibrary()
    @State private var showJoin = false
    let columnWidth: CGFloat

    private var labels: Bool { EditorPageRules.transportShowsLabels(columnWidth: columnWidth) }
    private var putBack: Bool { vm.selectedCutID != nil && vm.selection == nil }

    var body: some View {
        HStack(spacing: 8) {
            playControls
            if vm.isExporting {
                ProgressView(value: vm.exportProgress).frame(width: 120)
                Text("\(Int(vm.exportProgress * 100))%").font(.caption.monospaced())
                Button("Cancel") { vm.cancelExport() }
                    .controlSize(.small)
                    .help("Stop saving. No file is made.")
            } else {
                verbs
            }
            Spacer(minLength: 0)
            iconButton("keyboard", "Keyboard shortcuts (?)", "Keyboard shortcuts") { vm.showShortcuts = true }
            TimelineZoomControls(zoom: $vm.timelineZoom)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: play and time

    private var playControls: some View {
        HStack(spacing: 8) {
            iconButton("backward.fill", "Back 5 seconds (\u{2190})", "Back 5 seconds") { vm.step(by: -5) }
            Button { vm.togglePlay() } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(vm.isPlaying ? "Pause (Space)" : "Play (Space)")
            .accessibilityLabel(vm.isPlaying ? "Pause" : "Play")
            iconButton("forward.fill", "Forward 5 seconds (\u{2192})", "Forward 5 seconds") { vm.step(by: 5) }
            Text(SessionDetailRules.clock(vm.playhead))
                .font(.system(size: 14, weight: .semibold, design: .monospaced)).monospacedDigit().fixedSize()
            Text("/ \(SessionDetailRules.clock(vm.timelineDuration))")
                .font(.system(size: 14, design: .monospaced)).monospacedDigit()
                .foregroundStyle(.secondary).fixedSize()
            if abs(vm.editedDuration - vm.duration) >= 0.5 || !vm.mergeClips.isEmpty {
                Text("Saves as \(SessionDetailRules.clock(vm.editedDuration))")
                    .font(.system(size: 11, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .fixedSize()
                    .help("The length of the video Save will make")
            }
            if let index = vm.playingMergeIndex {
                Text("Joined video \(index + 1)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.text)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Brand.green.opacity(0.15)))
                    .fixedSize()
            }
        }
    }

    private func iconButton(_ icon: String, _ help: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
    }

    // MARK: verbs

    private var verbs: some View {
        HStack(spacing: 8) {
            Divider().frame(height: 20)
            verb("Split", "scissors", key: "B", enabled: vm.hasVideo,
                 help: "Split the video at the playhead (B). Pick the piece under the playhead with X.") {
                vm.splitAtPlayhead()
            }
            verb(putBack ? "Put back" : "Remove", putBack ? "arrow.uturn.backward.square" : "minus.square", key: "\u{232B}",
                 enabled: putBack || vm.selection != nil,
                 help: putBack ? "Put the picked removed stretch back in the video (\u{232B})"
                     : vm.selection == nil ? "Drag across the timeline to pick a stretch, then remove it"
                     : "Take the picked stretch out of the video (\u{232B})") {
                if putBack { vm.deleteSelectedCut() } else { vm.removeSelection() }
            }
            verb("Speed", "speedometer", enabled: vm.hasVideo,
                 help: "Play the picked stretch faster or slower. With nothing picked, it starts at the playhead.") {
                if vm.selection == nil {
                    let span = vm.toolSpan(defaultLength: 10)
                    if span.1 - span.0 > 0.3 { vm.selection = span.0...span.1; vm.clearObjectSelections() }
                }
                vm.speedPanelOpen = true
            }
            if vm.overlayAudioURL == nil {
                verb("Add music\u{2026}", "music.note", enabled: vm.hasVideo,
                     help: "Play music or a voiceover under the video") { vm.addAudioPanel() }
            } else {
                verb("Music", "music.note", enabled: true, help: "The music's settings") { vm.selectMusic() }
            }
            verb("Add a take\u{2026}", "plus.rectangle.on.rectangle", enabled: vm.hasVideo,
                 help: "Add videos after this one: browse files, or pick from your recordings") { showJoin.toggle() }
                .popover(isPresented: $showJoin, arrowEdge: .bottom) { joinPopover }
        }
    }

    private func verb(_ title: String, _ icon: String, key: String = "", enabled: Bool, help: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                if labels { Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1) }
                if !key.isEmpty {
                    Text(key)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
            }
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quinary))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .fixedSize()
        .help(help)
        .accessibilityLabel(title)
    }

    // MARK: join

    private var joinPopover: some View {
        VStack(spacing: 0) {
            Button {
                showJoin = false
                vm.addMergeClipPanel()
            } label: {
                Label("Browse Files\u{2026}", systemImage: "folder.fill")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !library.items.isEmpty {
                Divider()
                Text("Your Recordings")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(library.items) { item in
                            Button {
                                showJoin = false
                                vm.addMergeClips(urls: [item.url])
                            } label: {
                                HStack(spacing: 8) {
                                    EditorRecordingThumb(url: item.url)
                                        .frame(width: 56, height: 32)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                    Text(item.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 6)
                                    EditorRecordingDuration(url: item.url)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 6)
                }
                .frame(height: 320)
            }
        }
        .frame(width: 400)
        .padding(.vertical, 6)
        // The library is only refreshed by the editor's empty state; coming straight from a recording it
        // would still be empty here.
        .task { library.refresh() }
    }
}

// MARK: - The lanes

/// The lane timeline across the full width. Past its height the lanes scroll vertically (the ruler
/// and headers are inside, so on a very short page they scroll with them); its natural height goes up
/// to the page, which sizes it (R32).
struct EditorLanesPanel: View {
    @EnvironmentObject private var vm: EditorViewModel
    var scrolls = true

    var body: some View {
        Group {
            if scrolls {
                ScrollView(.vertical, showsIndicators: true) { lanes }
            } else {
                lanes
            }
        }
    }

    private var lanes: some View {
        VStack(alignment: .leading, spacing: 0) {
            EditorTimelineView(voices: vm.voices, layers: vm.layers)
            laneNote
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in
            Color.clear.preference(key: EditBlockNaturalHeightKey.self, value: geo.size.height)
        })
    }

    /// Quiet lines under the lanes: why there are no Screen and Camera lanes (R64), and when voices cannot be used.
    /// The switches are in the inspector.
    @ViewBuilder private var laneNote: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let line = LayerWords.timelineLine(vm.layerAccess) {
                Label(line, systemImage: vm.layerAccess == .usable(on: false) ? "square.stack.3d.up" : "square.stack.3d.up.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .fallback(let line) = vm.voices.availability {
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }
}
