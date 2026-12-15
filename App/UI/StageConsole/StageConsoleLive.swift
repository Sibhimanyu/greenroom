//
//  StageConsoleLive.swift
//  Greenroom
//
//  The Stage console's live side (docs/specs/stage-mode.md S10): reads the coordinator, the presentation and the
//  questions session into one `StageConsoleModel`, and turns each press into the coordinator's existing action. It adds no
//  decision of its own (those are in `StageConsoleRules` and the panels' rules); it only polls what has no publisher: the
//  meters (ten times a second) and the picture on the presenter's screen (once a second).
//
import AppKit
import AVFoundation
import CoreImage
import SwiftUI

struct StageConsoleLive: View {
    @ObservedObject var coordinator: CoordinatorController
    @ObservedObject private var presentation = PresentationFeed.shared
    @ObservedObject private var questions = QuestionsService.shared
    @ObservedObject private var presenterLink = PresenterRTC.shared
    @ObservedObject private var notes = SessionNotes.shared
    @ObservedObject private var shortcuts = ShortcutStore.shared

    @State private var cameras: [LocalDeviceResolver.Camera] = []
    @State private var microphones: [LocalDeviceResolver.Microphone] = []
    @State private var levels: [String: Double] = [:]
    @State private var screenPicture: NSImage?
    @State private var pictureSeq: UInt64 = .max
    @State private var capNote: String?
    @State private var ticks = 0

    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    private static let ciContext = CIContext()

    var body: some View {
        StageConsoleView(model: model, program: coordinator.consolePreview.feed)
            .onAppear { refreshDevices() }
            .onReceive(tick) { _ in poll() }
    }

    // MARK: The model

    private var phase: PresentationRules.Phase {
        switch presentation.status {
        case .waiting: return .waiting
        case .slides(let current, let count): return .slides(current: current, count: count)
        case .streaming: return .streaming
        case .stopped: return .stopped
        case .disconnected: return .disconnected
        }
    }

    private var model: StageConsoleModel {
        var m = StageConsoleModel()
        let bindings = shortcuts.shownBindings   // R116: only keys that work
        let coordinator = self.coordinator
        m.recording = coordinator.isRecording
        m.countingDown = coordinator.recordingCountdown != nil
        m.saving = coordinator.isSavingRecording
        m.sessionStarted = questions.sessionStarted
        m.paused = coordinator.isRecordingPaused
        m.elapsed = { coordinator.recordingElapsed(at: $0) }
        m.takeBusy = coordinator.takeBusy
        if coordinator.exitAsk == .stopTake || coordinator.exitAsk == .stopStageTake {
            m.endAsk = .init(kind: coordinator.exitAsk == .stopStageTake ? .stopRecording : .endSession, title: coordinator.exitAskTitle, keep: coordinator.exitAskKeep, confirm: coordinator.exitAskConfirm,
                             detail: coordinator.exitAskDetail, startedAt: coordinator.exitAskStartedAt,
                             timeout: coordinator.exitAskTimeout)
        }
        m.notesOn = notes.effectiveEnabled
        m.pauseHelp = MeetingBarModel.help(m.paused ? "Resume Recording" : "Pause Recording", .togglePause, bindings)
        m.notesHelp = MeetingBarModel.help(m.notesOn ? "Close the notes bar" : "Open the notes bar", .toggleNotes, bindings)
        m.endHelp = MeetingBarModel.help("End the session", .endSession, bindings)
        m.recordHelp = MeetingBarModel.help(StageSessionRules.recordTitle, .toggleRecording, bindings)
        m.phase = phase
        m.code = questions.code
        m.knock = presenterLink.knocks.first

        m.layoutCards = RecordLayoutRules.cards(coordinator.recordArrangement, coordinator.recordCombo)
        m.cameraShape = coordinator.recordingCameraShape

        m.screenPicture = screenPicture
        m.showJoinCard = questions.showJoinCard
        m.shownQuestion = questions.shown

        m.questions = questions.questions
        m.questionsProblem = questions.problem
        m.hasQuestionsLink = questions.joinLink != nil

        let share = coordinator.shareTarget
        let presentationIsSource = share.kind == .presentation
        m.presentation = StageConsoleRules.presentationTile(phase, isSource: presentationIsSource)
        let sources = coordinator.recordCameraSources(from: cameras)
        m.cameras = StageConsoleRules.cameraTiles(
            sources: sources.map { ($0.id, $0.name, $0.kind.symbol) },
            selected: RecordCameraRules.selected(coordinator.cameraModeState, off: coordinator.cameraIsOff))
        m.cameraNote = capNote

        m.sounds = StageConsoleRules.soundRows(recordsMacSound: coordinator.recordsMacSound)
        m.levels = levels
        m.microphones = microphones.map { ($0.id, $0.name) }
        m.micSelection = coordinator.micDeviceUID
        m.micName = LookSummary.microphoneText(uid: coordinator.micDeviceUID, microphones: microphones,
                                               system: AVCaptureDevice.default(for: .audio)?.localizedName)
        m.actions = actions
        return m
    }

    private var actions: StageConsoleActions {
        let coordinator = self.coordinator
        var a = StageConsoleActions()
        a.togglePause = { coordinator.togglePauseRecording() }
        a.toggleNotes = { SessionNotes.shared.toggle() }
        a.end = { coordinator.confirmStopTake() }
        a.record = { coordinator.startStageTake() }
        a.stopRecording = { coordinator.confirmStopStageRecording() }
        a.keepRecording = { coordinator.disarmExit() }
        a.pickLayout = { coordinator.chooseRecordLayout($0) }
        a.toggleCamera = { uid in
            capNote = nil
            if case .full(let note) = coordinator.tapRecordCamera(uid) { withAnimation { capNote = note } }
        }
        a.usePresentation = { pickSource(.presentation) }
        a.goToSlide = { slide in DispatchQueue.global(qos: .userInitiated).async { PresentationFeed.shared.goTo(slide: slide) } }
        a.setJoinCard = { QuestionsService.shared.showJoinCard = $0 }
        a.clearQuestion = { QuestionsService.shared.clear() }
        a.perform = { QuestionsService.shared.perform($0, on: $1) }
        a.startFresh = { QuestionsService.shared.startFresh() }
        a.allowKnock = { PresenterRTC.shared.allow($0) }
        a.declineKnock = { PresenterRTC.shared.decline($0) }
        a.copyQuestionsLink = {
            guard let link = QuestionsService.shared.joinLink else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        }
        a.pickMic = { uid in
            coordinator.micDeviceUID = uid
            coordinator.previewCamerasChanged()
        }
        return a
    }

    /// The Screen pop-out's tile press: the one decision (`SharePopoutRules.applying`).
    private func pickSource(_ tile: ScreenPanelRules.Tile) {
        guard let next = SharePopoutRules.applying(tile, to: coordinator.shareTarget),
              next.kind != coordinator.shareTarget.kind else { return }
        coordinator.shareTarget = next
    }

    // MARK: Polling

    private func refreshDevices() {
        cameras = LocalDeviceResolver.availableCamerasWithPaired()
        microphones = LocalDeviceResolver.availableMicrophones()
        samplePicture(force: true)
    }

    private func poll() {
        ticks += 1
        var next: [String: Double] = [:]
        for row in StageConsoleRules.soundRows(recordsMacSound: coordinator.recordsMacSound) {
            let db: Double?
            switch row.kind {
            case .microphone: db = coordinator.recorder?.micFlow()?.levelDB
            case .macSound: db = coordinator.recorder?.macSoundLevelDB()
            }
            // A paused take records no sound: its meters rest.
            let target = (db != nil && !coordinator.isRecordingPaused) ? MicBarRules.fraction(db: db ?? -.infinity) : 0
            next[row.id] = StageConsoleRules.smoothed(previous: levels[row.id] ?? 0, target: target)
        }
        if next != levels { levels = next }
        if ticks % 10 == 0 { samplePicture(force: false) }
    }

    /// What the presenter's screen shows now, as a small picture; only redrawn when the picture changed.
    private func samplePicture(force: Bool) {
        let latest = PresentationFeed.shared.latestPicture()
        guard force || latest.seq != pictureSeq else { return }
        pictureSeq = latest.seq
        guard let image = latest.image else { screenPicture = nil; return }
        let scale = min(1, 480 / max(image.extent.width, 1))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = Self.ciContext.createCGImage(small, from: small.extent) else { return }
        screenPicture = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
