//
//  EditorTakeCompose.swift
//  Greenroom
//
//  The editor's side of "one drawer" (docs/specs/studio-recording.md R64.3): whether the open take can be composed from its layers
//  with the program's own drawing, the "Edit from layers" switch for such a take (off every time a take opens, unless it already has
//  an arrangement), and the take's arrangement: Camera 1 and Camera 2 moved or resized by dragging in the player, the camera look.
//  The rules are `TakeComposeRules`; the drawing is `TakeComposer`. The arrangement is saved beside the take at once
//  (inside `<take>.edit.json`, the take's one edit document); the recording and its layers are never touched.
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
    /// A drag in progress: the arrangement with the move the drag would make, not saved.
    @Published private(set) var draft: TakeArrangement?
    /// What the next camera move covers. A stretch from the playhead on is the default; "For the whole take" is a choice.
    @Published var moveScope: CameraMoveScope = .fromHere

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
    var shown: TakeArrangement { draft ?? arrangement }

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

    /// A drag in progress: shown by the player at once, not saved. It is the move the release would make, at `time` (recording
    /// clock), with the current scope.
    func drag(_ piece: ComposePiece, to rect: NormRect, at time: Double, takeEnd: Double) {
        var next = arrangement
        next.edits = CameraChanges.moving(piece, to: TakeComposeRules.clampedNorm(rect), at: time, scope: moveScope,
                                          from: rect, in: arrangement.edits, takeEnd: takeEnd).set
        draft = next
        onArrangementChange?()
    }

    /// Replaces the arrangement (the end of a drag, the look, an edit, an undo). It is part of the take's edit document, which
    /// the editor saves (`EditorViewModel.saveEditDocument`); nothing is written from here.
    func setArrangement(_ new: TakeArrangement) {
        let changed = new != arrangement || draft != nil
        draft = nil
        guard changed else { return }
        arrangement = new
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
        moveScope = .fromHere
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
        takeCompose.drag(piece, to: NormRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h),
                         at: composeRecordingTime, takeEnd: takeEndRecording)
    }

    /// The drag ended: the camera is there from the playhead on (or for the whole take, by the picker), one undo step.
    func arrangeCommit(id: String, rect: UnitRect) {
        guard let piece = ComposePiece(rawValue: id) else { return }
        commitCameraMove(NormRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h), piece: piece, requireMovable: false)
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
                        Picker("Move the camera", selection: $compose.moveScope) {
                            Text("From here on").tag(CameraMoveScope.fromHere)
                            Text("For the whole take").tag(CameraMoveScope.wholeTake)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .help("From here on: the camera changes where it is at the playhead and stays there until the next move. For the whole take: it sits where you put it all through.")
                        Text(compose.moveScope == .fromHere
                             ? "Drag a camera in the picture to move it from the playhead on, until its next move. A diamond on the Camera lane marks the change. Drag its corners or edges to resize it."
                             : "Drag a camera in the picture to put it there for the whole take. Drag its corners or edges to resize it.")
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
