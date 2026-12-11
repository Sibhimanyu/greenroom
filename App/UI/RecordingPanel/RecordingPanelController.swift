//
//  RecordingPanelController.swift
//  Greenroom
//
//  The recording panel's window and its link to the coordinator (docs/specs/
//  studio-recording.md, R14). A floating, non-activating glass panel that can still
//  become key, so the number keys 1 to 6 pick shots while it is key (R14.3) and a
//  hotkey open never takes the keyboard from the app in front. Opened from the Bar,
//  the Meeting window toolbar and the shortcut; a second press closes it.
//
//  While it is open it tells the coordinator (`directorPanelOpen`, so the people feed
//  runs for its previews, R12.5) and takes a ~10 fps picture of the program.
//  It works with no take running (R14.5).
//
import AppKit
import Combine
import SwiftUI

final class RecordingPanel: NSPanel {
    var onShotKey: ((Int) -> Void)?
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        let chord = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if let key = RecordingPanelRules.shotKey(characters: event.charactersIgnoringModifiers, holdsChordModifier: chord) {
            onShotKey?(key)
        } else if event.keyCode == 53 {
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }
}

@MainActor
final class RecordingPanelController {
    static let shared = RecordingPanelController()

    private var panel: RecordingPanel?
    private let model = RecordingPanelModel()
    private let feed = RecordingPreviewFeed()
    private var sink: StagePreviewSink?
    private weak var sinkProgram: ProgramCompositor?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var coordinator: CoordinatorController? { CoordinatorController.shared }

    var isOpen: Bool { panel?.isVisible == true }

    /// The one toggle every opening point calls. `takeKey` is false for the hotkey, which must
    /// not take the keyboard from whatever is in front.
    func toggle(takeKey: Bool = true) {
        if isOpen { close() } else { show(takeKey: takeKey) }
    }

    func show(takeKey: Bool = true) {
        guard let coordinator else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        refresh()
        coordinator.directorPanelOpen = true
        if panel.frame.origin == .zero { place(panel) }
        if takeKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        attachPreview()
        let tick = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(); self?.attachPreview() }
        }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
        cancellables.removeAll()
        coordinator.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        // The meeting ending lets the panel go (the coordinator clears the flag).
        coordinator.$directorPanelOpen
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] open in if !open { self?.close() } }
            .store(in: &cancellables)
    }

    func close() {
        timer?.invalidate(); timer = nil
        cancellables.removeAll()
        detachPreview()
        panel?.orderOut(nil)
        if coordinator?.directorPanelOpen == true { coordinator?.directorPanelOpen = false }
    }

    // MARK: The window

    private func makePanel() -> RecordingPanel {
        model.actions = actions
        // Measure the tallest form (two pickers showing) so the window never has to resize.
        let measuring = RecordingPanelModel()
        measuring.state.shot = .sideBySide(1, 2)
        measuring.state.people = [PanelPerson(id: 1, name: "A"), PanelPerson(id: 2, name: "B")]
        let probe = NSHostingView(rootView: RecordingPanelView(model: measuring, feed: RecordingPreviewFeed()).tint(Brand.green))
        let size = NSSize(width: RecordingPanelView.width, height: ceil(probe.fittingSize.height))

        let panel = RecordingPanel(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.nonactivatingPanel, .borderless],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setFrameAutosaveName("RecordingPanel")
        let host = FirstMouseHost(rootView: RecordingPanelView(model: model, feed: feed).tint(Brand.green))
        panel.contentView = host
        panel.setContentSize(size)
        panel.onShotKey = { [weak self] key in self?.actions.pickShot(key) }
        panel.onEscape = { [weak self] in self?.close() }
        return panel
    }

    private final class FirstMouseHost<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// First time only (a saved frame wins afterwards): top right of the main screen.
    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - panel.frame.width - 24, y: area.maxY - 24))
    }

    // MARK: State in, choices out

    private func refresh() {
        guard let c = coordinator else { return }
        let roster = c.zoomChatClient.meetingRoster()
        let others = roster.filter { !$0.isMyself }.map { PanelPerson(id: $0.id, name: $0.name) }
        let owner = roster.first(where: \.isMyself)?.name ?? "You"
        var next = RecordingPanelState()
        next.shot = c.shot
        next.choices = RecordingPanelRules.choices(c.shotChoices, showing: c.shot)
        next.people = others
        next.speakerName = RecordingPanelRules.speakerCaption(speaker: c.program?.shownSpeaker, ownerName: owner, people: others)
        next.recording = c.isRecording
        next.paused = c.isRecordingPaused
        next.saving = c.isSavingRecording
        next.sendToMeeting = c.sendProgramToMeeting
        next.fades = c.directorFades
        next.hasProgram = c.program != nil
        if next != model.state { model.state = next }
    }

    private var actions: RecordingPanelActions {
        var a = RecordingPanelActions()
        a.pickShot = { [weak self] key in
            guard let self, let c = self.coordinator else { return }
            let people = self.model.state.people
            let base = RecordingPanelRules.choices(c.shotChoices, showing: c.shot)
            guard let picked = RecordingPanelRules.pick(key: key, choices: base, people: people) else { return }
            c.shotChoices = picked.choices
            c.setShot(picked.shot)
            self.refresh()
        }
        a.setPerson = { [weak self] id in self?.change { $0.person = id } }
        a.setSecond = { [weak self] id in self?.change { $0.second = id } }
        a.setCorner = { [weak self] corner in self?.change { $0.corner = corner } }
        a.setSend = { [weak self] on in self?.coordinator?.setSendProgramToMeeting(on); self?.refresh() }
        a.setFades = { [weak self] on in self?.coordinator?.setDirectorFades(on); self?.refresh() }
        a.close = { [weak self] in self?.close() }
        return a
    }

    /// A picker changed: keep it, and when its shot is live, change the live shot (R12.4).
    private func change(_ edit: (inout ShotChoices) -> Void) {
        guard let c = coordinator else { return }
        var choices = RecordingPanelRules.choices(c.shotChoices, showing: c.shot)
        edit(&choices)
        c.shotChoices = choices
        if let live = RecordingPanelRules.rebuilt(live: c.shot, choices: choices) { c.setShot(live) }
        refresh()
    }

    // MARK: The preview picture

    /// A ~10 fps look at the program, taken only while the panel is open. Follows the program
    /// when the stage is made again.
    private func attachPreview() {
        guard let program = coordinator?.program else { detachPreview(); return }
        guard sinkProgram !== program else { return }
        detachPreview()
        let made = StagePreviewSink(framesPerSecond: 10, width: 640)
        made.onPicture = { [weak self] picture, _ in self?.feed.picture = picture }
        program.addSink(made)
        sink = made
        sinkProgram = program
    }

    private func detachPreview() {
        if let sink, let sinkProgram { sinkProgram.removeSink(sink) }
        sink = nil
        sinkProgram = nil
        feed.picture = nil
    }
}
