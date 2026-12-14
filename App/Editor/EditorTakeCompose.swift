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
    @Published private(set) var availability: TakeComposeAvailability = .notProgram
    /// Off every time a take opens, unless an arrangement exists (then the take shows it).
    @Published var isOn = false {
        didSet { if isOn != oldValue { onChange?() } }
    }
    /// What is saved. A drag in progress is `draft`, not yet here.
    @Published private(set) var arrangement = TakeArrangement()
    @Published private(set) var draft: (piece: ComposePiece, rect: LayerRect)?

    private(set) var source: TakeComposeSource?
    /// Where the take's first picture sits on the MP4's clock (the editor's clock runs from the file's start).
    private(set) var videoStart = 0.0
    private var take: URL?

    /// The switch changed: the preview item is built again.
    var onChange: (() -> Void)?
    /// The arrangement or a drag draft changed: the player's composition is made again.
    var onArrangementChange: (() -> Void)?

    /// A take recorded with a layout timeline: composed here instead of by the older layers path.
    var isProgramTake: Bool { availability != .notProgram }
    var plan: TakeComposePlan? { availability.plan }
    /// The layers the editor draws from, or nil (the recording's own picture).
    var activeSource: TakeComposeSource? { isOn ? source : nil }
    var unavailableLine: String? { availability.line }

    /// The arrangement the player shows: the saved one with the drag in progress laid over it.
    var shown: TakeArrangement {
        var a = arrangement
        if let draft { a.set(draft.rect, for: draft.piece) }
        return a
    }

    /// The camera boxes at a time on the take's own clock (arranged), as fractions of the picture.
    func arrangeItems(atRecording t: Double) -> [TakeComposeRules.ArrangeBox] {
        guard isOn, let source,
              let layout = TakeComposeRules.layout(at: t, timeline: source.timeline, arrangement: shown) else { return [] }
        return TakeComposeRules.arrangeItems(in: layout)
    }

    func open(take: URL) async {
        close()
        self.take = take
        let found = await Task.detached(priority: .userInitiated) { Self.inspect(take) }.value
        availability = found.availability
        source = found.source
        arrangement = found.arrangement
        if found.source != nil {
            videoStart = await Self.firstPictureTime(of: take)
            // A take that has an arrangement shows it; `load` builds the preview item right after.
            if !found.arrangement.isEmpty {
                let previous = onChange
                onChange = nil
                isOn = true
                onChange = previous
            }
        }
    }

    nonisolated static func inspect(_ take: URL) -> (availability: TakeComposeAvailability, source: TakeComposeSource?, arrangement: TakeArrangement) {
        let folder = LayerStore.folder(for: take)
        let document = LayerStore.readFinal(in: folder)
        let manifest = TakeLayerManifest(document: document,
                                         fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
        let timeline = ProgramLayoutStore.load(for: take)
        let availability = TakeComposeRules.decide(manifest: manifest, timeline: timeline)
        guard let plan = availability.plan, let timeline, let document else { return (availability, nil, TakeArrangement()) }
        let source = TakeComposeSource(take: take, plan: plan, timeline: timeline, document: document,
                                       removed: TimelineEditsStore.load(for: take))
        return (availability, source, TakeArrangementStore.load(for: take))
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

    /// Replaces the saved arrangement (the end of a drag, the look, an undo) and saves it beside the take.
    func setArrangement(_ new: TakeArrangement) {
        let changed = new != arrangement || draft != nil
        draft = nil
        guard changed else { return }
        arrangement = new
        if let take { TakeArrangementStore.save(new, for: take) }
        onArrangementChange?()
    }

    func close() {
        let previous = onChange
        onChange = nil
        isOn = false
        onChange = previous
        availability = .notProgram
        source = nil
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
            EmptyView()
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
                        Text("Drag a camera in the picture to move it. Drag its corners or edges to resize it.")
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
        let live = compose.isOn && vm.hasVideo && !vm.isCropping && vm.shownCrop == nil && vm.pendingAnnotationKind == nil && !space.isEmpty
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
