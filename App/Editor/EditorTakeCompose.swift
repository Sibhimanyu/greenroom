//
//  EditorTakeCompose.swift
//  Greenroom
//
//  The editor's side of "one drawer" (docs/specs/studio-recording.md R64.3): whether the open take can be composed from its layers
//  with the program's own drawing, the "Edit from layers" switch for such a take (off every time a take opens, unless it already has
//  an arrangement), and the take's arrangement: Camera 1 and Camera 2 moved or resized by dragging in the player, the camera look.
//  The rules are `TakeComposeRules`; the drawing is `TakeComposer`. The arrangement is saved beside the take at once
//  (`<take>.arrange.json`); the recording and its layers are never touched.
//
import AVFoundation
import SwiftUI

@MainActor
final class EditorTakeCompose: ObservableObject {
    /// What the take can do, from `TakeFolder.read`: the one truth every control and every message reads.
    @Published private(set) var capabilities: TakeCapabilities?
    /// "Edit from layers". On whenever the take can be composed, every time it opens; the switch only turns it off to look at
    /// the recording's own picture.
    @Published var isOn = false {
        didSet { if isOn != oldValue { onChange?() } }
    }
    /// What is saved: the whole-take boxes and look, with the timed edits. A drag in progress is `draft`, not yet here.
    @Published private(set) var arrangement = TakeArrangement()
    @Published private(set) var draft: (piece: ComposePiece, rect: LayerRect)?

    private(set) var source: TakeComposeSource?
    /// Where the take's first picture sits on the MP4's clock (the editor's clock runs from the file's start).
    private(set) var videoStart = 0.0
    /// The scenes the recording went through (the faint ticks on the Camera lane), from `layers.json`.
    private(set) var sceneIndex: LayerSceneIndex?
    private var take: URL?

    /// The switch changed: the preview item is built again.
    var onChange: (() -> Void)?
    /// The arrangement or a drag draft changed: the player's composition is made again.
    var onArrangementChange: (() -> Void)?

    var availability: TakeComposeAvailability { capabilities?.availability ?? .notProgram }
    var plan: TakeComposePlan? { availability.plan }
    /// The layers the editor draws from, or nil (the recording's own picture).
    var activeSource: TakeComposeSource? { isOn ? source : nil }
    /// What the editor's controls see: one line why not, or usable with the switch on or off.
    var access: LayerAccess {
        capabilities.map { LayerAccess($0, on: isOn) } ?? .unavailable(TakeEditRules.noLayersLine)
    }
    /// The screen and camera actions of a picked stretch show when the take can be edited, or has layers it cannot use (they
    /// are off, with the one reason). A take with no layers at all shows none: the line under the timeline says so.
    var showsLayerControls: Bool { access.isUsable || (capabilities.map { $0.layers != .none } ?? false) }
    /// The one line for a take that cannot be edited from its layers.
    var unavailableLine: String? { capabilities.flatMap(TakeEditRules.unavailableLine) }

    /// The timed edits (recording time), saved inside the arrangement.
    var edits: LayerEditSet { arrangement.edits }

    /// Replaces the timed edits (an edit, an undo or redo passes the older value) and saves them beside the take.
    func setEdits(_ new: LayerEditSet) {
        guard new != arrangement.edits else { return }
        var next = arrangement
        next.edits = new
        setArrangement(next)
    }

    /// The arrangement the player shows: the saved one with the drag in progress laid over it.
    var shown: TakeArrangement {
        var a = arrangement
        if let draft { a.set(draft.rect, for: draft.piece) }
        return a
    }

    /// The camera boxes at a time on the take's own clock (arranged, with the timed edits), as fractions of the picture.
    func arrangeItems(atRecording t: Double) -> [TakeComposeRules.ArrangeBox] {
        guard isOn, let source,
              let frame = TakeEditRules.frame(at: t, timeline: source.timeline, arrangement: shown) else { return [] }
        return TakeComposeRules.arrangeItems(in: frame.layout)
    }

    func open(take: URL) async {
        close()
        self.take = take
        let found = await Task.detached(priority: .userInitiated) { Self.inspect(take) }.value
        capabilities = found.capabilities
        source = found.source
        arrangement = found.arrangement
        if let source = found.source {
            sceneIndex = LayerSceneIndex(events: source.document.events)
            videoStart = await Self.firstPictureTime(of: take)
            // On whenever the take can be composed; `load` builds the preview item right after.
            let previous = onChange
            onChange = nil
            isOn = TakeEditRules.defaultsOn(found.capabilities)
            onChange = previous
        }
    }

    nonisolated static func inspect(_ take: URL) -> (capabilities: TakeCapabilities, source: TakeComposeSource?, arrangement: TakeArrangement) {
        let contents = TakeFolder.read(take)
        return (contents.capabilities, contents.composeSource, contents.arrangement)
    }

    private static func firstPictureTime(of take: URL) async -> Double {
        guard let track = try? await AVURLAsset(url: take).loadTracks(withMediaType: .video).first else { return 0 }
        return await EditComposition.firstVideoTime(of: track)
    }

    // MARK: Changing the arrangement

    /// A drag in progress: shown by the player at once, not saved.
    func drag(_ piece: ComposePiece, to rect: LayerRect) {
        draft = (piece, TakeComposeRules.clamped(rect))
        onArrangementChange?()
    }

    /// Replaces the saved arrangement (the end of a drag, the look, an edit, an undo) and saves it beside the take.
    func setArrangement(_ new: TakeArrangement) {
        let changed = new != arrangement || draft != nil
        draft = nil
        guard changed else { return }
        arrangement = new
        if let take { TakeFolder.saveArrangement(new, for: take) }
        onArrangementChange?()
    }

    func close() {
        let previous = onChange
        onChange = nil
        isOn = false
        onChange = previous
        capabilities = nil
        source = nil
        sceneIndex = nil
        arrangement = TakeArrangement()
        draft = nil
        videoStart = 0
        take = nil
    }
}

// MARK: The editor model's side

extension EditorViewModel {
    /// The take's time at the playhead (the layout timeline's clock).
    var composeRecordingTime: Double { LayerEditTimes.recording(playhead, videoStart: takeCompose.videoStart) }

    /// R64.3: the camera boxes at the playhead, for the arranger.
    var arrangeBoxes: [ArrangeItem] {
        takeCompose.arrangeItems(atRecording: composeRecordingTime).map {
            ArrangeItem(id: $0.piece.rawValue, title: $0.piece.title, rect: UnitRect(x: $0.x, y: $0.y, w: $0.w, h: $0.h), isOnTop: true)
        }
    }

    /// The arranger moved a box (live): the player shows it, nothing is saved.
    func arrangeDrag(id: String, rect: UnitRect) {
        guard let piece = ComposePiece(rawValue: id) else { return }
        takeCompose.drag(piece, to: TakeComposeRules.programRect(x: rect.x, y: rect.y, w: rect.w, h: rect.h))
    }

    /// The drag ended: one undo step, saved beside the take.
    func arrangeCommit(id: String, rect: UnitRect) {
        guard let piece = ComposePiece(rawValue: id) else { return }
        var next = takeCompose.arrangement
        next.set(TakeComposeRules.clamped(TakeComposeRules.programRect(x: rect.x, y: rect.y, w: rect.w, h: rect.h)), for: piece)
        pushUndo()
        takeCompose.setArrangement(next)
    }

    /// The camera look ("Normal", "Blur", "Image"); nil goes back to the recorded one.
    func setComposeLook(_ look: String?) {
        var next = takeCompose.arrangement
        next.look = look
        next.lookImage = look == "Image" ? (next.lookImage ?? CameraBackgroundPreset.allCases.first?.rawValue) : nil
        guard next != takeCompose.arrangement else { return }
        pushUndo()
        takeCompose.setArrangement(next)
    }

    /// Back to how the take was recorded.
    func resetArrangement() {
        guard !takeCompose.arrangement.isEmpty else { return }
        pushUndo()
        takeCompose.setArrangement(TakeArrangement())
    }
}

// MARK: Views

/// The "Edit from layers" row of a take composed with the program's drawing: the switch, what to do, the look, and one calm line
/// whenever something cannot be edited.
struct EditorTakeComposeSection: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var compose: EditorTakeCompose

    var body: some View {
        switch compose.availability {
        case .notProgram:
            // No layers at all: the line under the timeline says so. A layer that could not be saved is said here too.
            if let line = compose.capabilities?.cannotEditLine {
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .flatOnly(let line):
            Label(line, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .composable(let plan):
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Edit from layers", isOn: $compose.isOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("On: the picture is drawn again from the screen and camera files saved with this take, by the same drawing the recording used. Off: the recording's own picture.")
                if compose.isOn {
                    if plan.movable.isEmpty {
                        Text("This take has no camera to arrange.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        if plan.hasCamera1 && TakeEditRules.canHideCamera(plan) {
                            Picker("Move the camera", selection: moveScopeBinding) {
                                Text("For the whole take").tag(false)
                                Text("From here on").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .help("Whole take: the camera sits where you put it all through. From here on: it changes where it is at the playhead.")
                        }
                        Text(vm.cameraBoxSelected
                             ? "Drag the camera in the picture. It moves from the playhead on. A diamond on the Camera lane marks the change."
                             : "Drag a camera in the picture to move it. Drag its corners or edges to resize it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if plan.hasCamera1 {
                        if plan.canChangeAnyLook {
                            Picker("Camera 1 background", selection: lookBinding) {
                                Text("As recorded").tag("")
                                Text("Normal").tag("Normal")
                                Text("Blur").tag("Blur")
                                Text("Picture").tag("Image")
                            }
                            .controlSize(.small)
                        } else {
                            Label(TakeComposeRules.noMaskLine, systemImage: "info.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !compose.arrangement.isEmpty {
                        Button("Back to how it was recorded") { vm.resetArrangement() }
                            .controlSize(.small)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var moveScopeBinding: Binding<Bool> {
        Binding(get: { vm.cameraBoxSelected }, set: { on in
            if on { vm.selectCameraBox() } else { vm.cameraBoxSelected = false }
        })
    }

    private var lookBinding: Binding<String> {
        Binding(get: { compose.arrangement.look ?? "" }, set: { vm.setComposeLook($0.isEmpty ? nil : $0) })
    }
}

/// The camera boxes over the player: the existing arranger of the live preview (R61.5), laid over the picture's own rectangle.
struct TakeArrangeLayer: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var compose: EditorTakeCompose
    let containerSize: CGSize

    var body: some View {
        let space = vm.viewerSpace(container: containerSize)
        let live = compose.isOn && vm.hasVideo && !vm.cameraBoxSelected && !vm.isCropping && vm.shownCrop == nil && vm.pendingAnnotationKind == nil && !space.isEmpty
        let items = live ? vm.arrangeBoxes : []
        ZStack(alignment: .topLeading) {
            if !items.isEmpty {
                PreviewArranger(items: items,
                                onChange: { vm.arrangeDrag(id: $0, rect: $1) },
                                onCommit: { vm.arrangeCommit(id: $0, rect: $1) })
                    .frame(width: space.picture.width, height: space.picture.height)
                    .offset(x: space.picture.minX, y: space.picture.minY)
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
    }
}
