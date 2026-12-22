//
//  EditorFollow.swift
//  Greenroom
//
//  Follow person in the editor (docs/specs/editor-layers.md R20 to R27): the switch in the inspector of a selected camera, the
//  people found in the viewer to click, the analysis with its progress and Cancel, and the edit that results (a
//  `LayerEdit` of kind `followPerson` holding the crops, saved with the other timed edits and drawn by `TakeComposer`).
//  The decisions are `FollowRules`; the Vision pass is `FollowAnalyzer`.
//
import SwiftUI

@MainActor
final class EditorFollow: ObservableObject {
    /// Looking for people at the playhead.
    @Published private(set) var finding = false
    /// More than one person found: the viewer shows their boxes to click.
    @Published private(set) var pending: Pending?
    /// The analysis of each follow edit, 0 to 1, while it runs.
    @Published private(set) var progress: [UUID: Double] = [:]
    /// The one line when it could not start or ended early.
    @Published private(set) var failure: String?

    struct Pending: Equatable {
        var piece: ComposePiece
        var seedT: Double
        var end: Double
        var people: [FollowDetection]
        var sourceW: Double
        var sourceH: Double
        var scene: Scene

        struct Scene: Equatable { var regions: [BrightRegion]; var screen: ScreenSample? }
    }

    private weak var vm: EditorViewModel?
    private var findTask: Task<Void, Never>?
    private var runs: [UUID: Task<Void, Never>] = [:]

    init(vm: EditorViewModel) { self.vm = vm }

    // MARK: What the panel says

    /// The follow edit of a camera in force at the playhead, or the one selected.
    func edit(for piece: ComposePiece) -> LayerEdit? {
        guard let vm else { return nil }
        if let selected = vm.selectedLayerEdit, selected.kind == .followPerson, selected.target == .piece(piece) { return selected }
        let t = vm.composeRecordingTime
        return vm.takeCompose.edits.active(at: t).last { $0.kind == .followPerson && $0.target == .piece(piece) }
    }

    func state(for piece: ComposePiece) -> FollowState {
        if finding { return .finding }
        if let pending, pending.piece == piece { return .choosing(count: pending.people.count) }
        if let edit = edit(for: piece) {
            if let p = progress[edit.id] { return .analysing(progress: p) }
            guard let track = edit.follow, track.done else { return .failed("Stopped before it finished. Turn it on again.") }
            return track.lost.isEmpty ? .on : .onWithGaps(lost: track.lost.count)
        }
        if let failure { return .failed(failure) }
        return .off
    }

    /// Why Follow cannot be switched on for this layer, or nil.
    func reason(for piece: ComposePiece) -> String? {
        guard let vm else { return nil }
        if !vm.layerAccess.isUsable { return vm.takeCompose.unavailableLine ?? LayerWords.noLayersLine }
        if piece != .camera1 { return "Follow works on Camera 1." }
        guard vm.takeCompose.source?.files.contains(where: { $0.key == TakeLayerKind.camera1.rawValue }) == true else {
            return TakeEditRules.noCameraReason
        }
        return nil
    }

    // MARK: Switch on, off

    func setOn(_ on: Bool, piece: ComposePiece) {
        if on { turnOn(piece) } else { turnOff(piece) }
    }

    func turnOn(_ piece: ComposePiece) {
        guard let vm, reason(for: piece) == nil, !finding, let source = vm.takeCompose.source,
              let camera = source.files.first(where: { $0.key == TakeLayerKind.camera1.rawValue }) else { return }
        failure = nil
        pending = nil
        // The picked stretch, or from the playhead to the end of the take.
        let stretch = vm.layerStretch()
        let seedT = stretch?.start ?? vm.composeRecordingTime
        let end = stretch?.end ?? vm.takeEndRecording
        guard end - seedT >= LayerEditTimes.minLength else { failure = "Move the playhead earlier to follow someone."; return }
        let screen = source.files.first { $0.key == TakeLayerKind.screen.rawValue }.map { FollowAnalyzer.Layer(url: $0.url, offset: $0.offset) }
        let layer = FollowAnalyzer.Layer(url: camera.url, offset: camera.offset)
        finding = true
        let take = vm.gate.openSerial
        findTask = Task { [weak self] in
            do {
                let scene = try await FollowAnalyzer.findPeople(camera: layer, screen: screen, at: seedT)
                // Dropped if another take was opened while looking (R152).
                guard self?.vm?.gate.isSameTake(take) == true else { return }
                self?.found(scene, piece: piece, seedT: seedT, end: end)
            } catch is CancellationError {
                self?.finding = false
            } catch {
                self?.finding = false
                self?.failure = "Could not read the camera's picture."
            }
        }
    }

    private func found(_ scene: FollowAnalyzer.Scene, piece: ComposePiece, seedT: Double, end: Double) {
        finding = false
        switch scene.people.count {
        case 0:
            failure = FollowWords.nobody
        case 1:
            start(scene.people[0], piece: piece, seedT: seedT, end: end, sourceW: scene.sourceWidth, sourceH: scene.sourceHeight)
        default:
            pending = Pending(piece: piece, seedT: seedT, end: end, people: scene.people, sourceW: scene.sourceWidth,
                              sourceH: scene.sourceHeight, scene: .init(regions: scene.regions, screen: scene.screen))
        }
    }

    /// A person was clicked in the viewer.
    func choose(_ person: FollowDetection) {
        guard let pending else { return }
        self.pending = nil
        start(person, piece: pending.piece, seedT: pending.seedT, end: pending.end, sourceW: pending.sourceW, sourceH: pending.sourceH)
    }

    func cancelChoosing() { pending = nil; failure = nil }

    private func start(_ person: FollowDetection, piece: ComposePiece, seedT: Double, end: Double, sourceW: Double, sourceH: Double) {
        guard let vm, let source = vm.takeCompose.source,
              let camera = source.files.first(where: { $0.key == TakeLayerKind.camera1.rawValue }),
              let state = vm.layerStates(atRecording: seedT).first(where: { $0.piece == .piece(piece) }) else { return }
        let canvas = TakeComposeRules.programSize
        let width = state.rect.width * Double(canvas.width), height = state.rect.height * Double(canvas.height)
        guard width > 1, height > 1 else { return }
        let isCircle = state.shape == .circle
        let aspect = isCircle ? 1 : width / height
        let outputWidth = isCircle ? min(width, height) : width
        // The edit exists at once (switch on, a block on the Camera lane), with no crops until the pass has run.
        let track = FollowTrack(seedT: seedT, seed: person.box, sourceW: sourceW, sourceH: sourceH, aspect: aspect, outputWidth: outputWidth)
        let edit = LayerEdit.followPerson(track, start: seedT, end: end, piece: piece)
        vm.addLayerEdit(edit)
        let id = edit.id
        progress[id] = 0
        let layer = FollowAnalyzer.Layer(url: camera.url, offset: camera.offset)
        let screen = source.files.first { $0.key == TakeLayerKind.screen.rawValue }.map { FollowAnalyzer.Layer(url: $0.url, offset: $0.offset) }
        runs[id] = Task { [weak self] in
            do {
                let result = try await FollowAnalyzer.follow(
                    seed: person, seedT: seedT, end: end, camera: layer, screen: screen, source: (sourceW, sourceH),
                    aspect: aspect, outputWidth: outputWidth) { value in
                    Task { @MainActor [weak self] in if self?.progress[id] != nil { self?.progress[id] = value } }
                }
                self?.finished(id, result)
            } catch is CancellationError {
                self?.progress[id] = nil
            } catch {
                self?.progress[id] = nil
                self?.failure = "Could not follow them through the camera's picture."
                self?.dropEdit(id)
            }
            self?.runs[id] = nil
        }
    }

    private func finished(_ id: UUID, _ track: FollowTrack) {
        progress[id] = nil
        guard let vm, var edit = vm.takeCompose.edits.edit(id: id) else { return }
        edit.follow = track
        var set = vm.takeCompose.edits
        set.update(edit)
        // Not an undo step of its own: it is the end of the step the switch made.
        vm.takeCompose.setEdits(set)
    }

    private func dropEdit(_ id: UUID) {
        guard let vm else { return }
        var set = vm.takeCompose.edits
        set.remove(id: id)
        vm.takeCompose.setEdits(set)
        if vm.selectedLayerEditID == id { vm.selectedLayerEditID = nil }
    }

    /// Switch off: stops a running pass and removes the edit (one undo step).
    func turnOff(_ piece: ComposePiece) {
        cancelFinding()
        pending = nil
        failure = nil
        guard let edit = edit(for: piece) else { return }
        runs[edit.id]?.cancel()
        runs[edit.id] = nil
        progress[edit.id] = nil
        vm?.removeLayerEdit(id: edit.id)
    }

    /// Cancel while finding or analysing. A pass that was running leaves no edit behind.
    func cancel(_ piece: ComposePiece) {
        if finding { cancelFinding(); return }
        guard let edit = edit(for: piece), progress[edit.id] != nil else { return }
        runs[edit.id]?.cancel()
        runs[edit.id] = nil
        progress[edit.id] = nil
        dropEdit(edit.id)
    }

    private func cancelFinding() { findTask?.cancel(); findTask = nil; finding = false }

    /// A take closed: everything stops.
    func reset() {
        cancelFinding()
        for task in runs.values { task.cancel() }
        runs = [:]; progress = [:]; pending = nil; failure = nil
    }
}

/// The inspector's Follow section for a camera.
struct FollowSection: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var follow: EditorFollow
    var piece: ComposePiece = .camera1

    var body: some View {
        FollowPanel(state: follow.state(for: piece), reason: follow.reason(for: piece),
                    onToggle: { follow.setOn($0, piece: piece) }, onCancel: { follow.cancel(piece) })
    }
}

// MARK: - People to click in the viewer

/// The boxes of the people found, laid over the picture of the camera, with the one line that asks for a click.
struct ViewerFollowPick: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var follow: EditorFollow
    let space: ViewerSpace

    var body: some View {
        if let pending = follow.pending,
           let state = vm.layerStatesAtPlayhead.first(where: { $0.piece == .piece(pending.piece) }),
           abs(vm.composeRecordingTime - pending.seedT) < 0.75 {
            let layer = FollowBox(x: state.rect.x, y: state.rect.y, w: state.rect.width, h: state.rect.height)
            let canvas = TakeComposeRules.programSize
            let aspect = state.shape == .circle ? 1 : (state.rect.width * Double(canvas.width)) / max(state.rect.height * Double(canvas.height), 1)
            ZStack(alignment: .topLeading) {
                ForEach(Array(pending.people.enumerated()), id: \.offset) { index, person in
                    let placed = FollowRules.placed(person.box, in: layer, layerAspect: aspect, source: (pending.sourceW, pending.sourceH))
                    let rect = space.viewerRect(NormRect(x: placed.x, y: placed.y, width: placed.w, height: placed.h))
                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .overlay(Rectangle().stroke(Brand.green, lineWidth: 2))
                        .frame(width: rect.width, height: rect.height)
                        .contentShape(Rectangle())
                        .onTapGesture { follow.choose(person) }
                        .onHover { inside in (inside ? NSCursor.pointingHand : NSCursor.arrow).set() }
                        .offset(x: rect.minX, y: rect.minY)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Person \(index + 1)")
                        .accessibilityHint(FollowWords.choose)
                        .accessibilityAddTraits(.isButton)
                }
                Text(FollowWords.choose)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .fixedSize()
                    .position(x: space.picture.midX, y: space.picture.minY + 22)
                    .allowsHitTesting(false)
            }
        }
    }
}
