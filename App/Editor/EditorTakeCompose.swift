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
    /// The pre-made layout last put on the take's layers (its card is marked, Reset puts it on again). Not saved.
    @Published var layoutCardID: String?

    private(set) var source: TakeComposeSource?
    /// Where the take's first picture sits on the MP4's clock (the editor's clock runs from the file's start).
    private(set) var videoStart = 0.0
    /// The scenes the recording went through (the faint ticks on the Camera lane), from `layers.json`.
    private(set) var sceneIndex: LayerSceneIndex?
    /// R148: who was in the meeting when, and their names told apart. Empty for any other take.
    private(set) var presence = MeetingPresence()
    private(set) var names: [UInt32: String] = [:]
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

    /// A take's layers as read from disk, before anything of the editor is changed.
    struct Loaded {
        var take: URL
        var capabilities: TakeCapabilities
        var source: TakeComposeSource?
        var arrangement: TakeArrangement
        var videoStart = 0.0
    }

    /// `edit` is the draft being opened. Its arrangement is kept whether or not the layers can be drawn (R153).
    static func read(take: URL, edit: TakeEditDocument) async -> Loaded {
        let contents = await Task.detached(priority: .userInitiated) { TakeFolder.read(take, edit: edit) }.value
        var loaded = Loaded(take: take, capabilities: contents.capabilities, source: contents.composeSource,
                            arrangement: edit.arrangement)
        if contents.composeSource != nil { loaded.videoStart = await firstPictureTime(of: take) }
        return loaded
    }

    func apply(_ loaded: Loaded) {
        close()
        take = loaded.take
        capabilities = loaded.capabilities
        source = loaded.source
        arrangement = loaded.arrangement
        if let source = loaded.source {
            sceneIndex = LayerSceneIndex(events: source.document.events)
            if source.plan.meeting {
                presence = MeetingPresence(events: source.document.events)
            }
            names = SceneBoxWords.names(people: source.plan.people, presence: presence, timeline: source.timeline)
            videoStart = loaded.videoStart
            // On whenever the take can be composed; `load` builds the preview item right after.
            let previous = onChange
            onChange = nil
            isOn = TakeEditRules.defaultsOn(loaded.capabilities)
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
    func drag(_ piece: SceneBox, to rect: NormRect, at time: Double, takeEnd: Double) {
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
        presence = MeetingPresence()
        names = [:]
        arrangement = TakeArrangement()
        draft = nil
        moveScope = .fromHere
        layoutCardID = nil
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
        takeCompose.drag(.piece(piece), to: NormRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h),
                         at: composeRecordingTime, takeEnd: takeEndRecording)
    }

    /// The drag ended: the camera is there from the playhead on (or for the whole take, by the picker), one undo step.
    func arrangeCommit(id: String, rect: UnitRect) {
        guard let piece = ComposePiece(rawValue: id) else { return }
        commitCameraMove(NormRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h), piece: .piece(piece), requireMovable: false)
    }

    /// The camera look ("Normal", "Blur", "Image"); nil goes back to the recorded one.
    func setComposeLook(_ look: String?) {
        var next = takeCompose.arrangement
        next.look = look
        next.lookImage = look == "Image" ? (next.lookImage ?? CameraBackgroundPreset.offered.first?.rawValue) : nil
        guard next != takeCompose.arrangement else { return }
        pushUndo()
        takeCompose.setArrangement(next)
    }

    /// Back to how the take was recorded.
    func resetArrangement() {
        guard !takeCompose.arrangement.isEmpty else { return }
        pushUndo()
        takeCompose.layoutCardID = nil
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
                    layerChips(plan)
                    // A selected box's own section has the picker; one on the page is enough.
                    if vm.selectedSceneBox == nil { SceneScopePicker(compose: compose) }
                    // The pre-made layouts place the screen and your cameras only; a meeting's scenes have other boxes.
                    if !plan.meeting { layoutCards(plan) }
                    if plan.hasCamera1, plan.canChangeAnyLook {
                        Picker("\(vm.boxTitle(.camera1)) background", selection: lookBinding) {
                            Text("As recorded").tag("")
                            Text("Normal").tag("Normal")
                            Text("Blur").tag("Blur")
                            Text("Picture").tag("Image")
                        }
                        .controlSize(.small)
                    }
                    if !compose.arrangement.isEmpty {
                        Button("Back to recorded") { vm.resetArrangement() }
                            .controlSize(.small)
                            .help("Put every layer, shape and look back the way it was recorded.")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One chip per box: a quick way to select it (the screen too, which a click on the picture may leave to the marks; a
    /// hidden box has nothing on the picture to click). A meeting's boxes are the ones of the scene at the playhead.
    private func layerChips(_ plan: TakeComposePlan) -> some View {
        let layers = plan.meeting ? vm.sceneBoxesAtPlayhead : plan.layerPieces.map(SceneBox.piece)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: plan.meeting ? 116 : 72), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(layers, id: \.self) { piece in
                let on = vm.selectedLayer == piece
                Button { vm.selectLayer(piece) } label: {
                    Text(vm.boxTitle(piece)).font(.system(size: 11, weight: on ? .semibold : .regular)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(on ? Brand.green.opacity(0.2) : Color.primary.opacity(0.06)))
                        .foregroundStyle(on ? Brand.green : Color.primary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Select \(vm.boxTitle(piece)) in the picture")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// The same pre-made layouts as the Stage console, for the sources this take recorded; a card puts every layer there.
    @ViewBuilder private func layoutCards(_ plan: TakeComposePlan) -> some View {
        let cards = LayerEditRules.cards(of: plan, chosen: nil)
        if cards.count > 1 || compose.layoutCardID != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(LayerEditRules.layoutsTitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let id = compose.layoutCardID {
                        Button(LayerEditRules.resetTitle) { vm.applyLayoutCard(id) }
                            .buttonStyle(.link).controlSize(.small)
                            .help(LayerEditRules.resetHelp)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(cards) { card in
                        let selected = card.id == compose.layoutCardID
                        Button { vm.applyLayoutCard(card.id) } label: {
                            VStack(spacing: 3) {
                                SceneSchematic(design: card.design)
                                    .environment(\.recordingCameraShape, .rounded)
                                Text(card.title)
                                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .padding(5)
                        }
                        .greenroomTile(role: .choice(selected: selected), radius: 8)
                        .help(card.title)
                        .accessibilityLabel(card.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var lookBinding: Binding<String> {
        Binding(get: { compose.arrangement.look ?? "" }, set: { vm.setComposeLook($0.isEmpty ? nil : $0) })
    }
}
