//
//  RecordingPanelController.swift
//  Greenroom
//
//  The recording panel's two hosts and their link to the coordinator (docs/specs/
//  studio-recording.md, R14, R14.6). One SwiftUI view, one model: on the Meeting window it
//  is a side panel inside the window (MeetingSidePanel.shots, hosted by MeetingRootView);
//  on the Bar it is a floating, non-activating glass panel that can still become key, so
//  the number keys 1 to 9 (and S, R20.8) cut while it is key (R20.3) and a hotkey open never takes
//  the keyboard from the app in front. The Meeting toolbar's Studio cell opens the side
//  panel, the Bar's Share menu the floating one, the shortcut whichever the live surface
//  uses; a surface change moves an open panel to the other host (state lives in the
//  coordinator, so the shot and choices carry over).
//
//  While either is open it tells the coordinator (`directorPanelOpen`, so the people feed
//  runs for its previews, R12.5), takes a ~10 fps picture of the program, and runs a
//  `ShotPreviewRenderer` for the tiles in the scroll range (R20.5).
//  It works with no take running (R14.5).
//
import AppKit
import Combine
import SwiftUI

final class RecordingPanel: NSPanel {
    /// R34.2: the same keys as the side panel; the controller decides whether one does anything.
    var onKey: ((RecordingPanelRules.PanelKey) -> Bool)?
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        // A text field in the panel keeps its keys (the field editor is an NSText).
        if firstResponder is NSText { super.keyDown(with: event); return }
        let chord = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if let key = RecordingPanelRules.panelKey(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode,
                                                 holdsChordModifier: chord, shift: event.modifierFlags.contains(.shift)),
           onKey?(key) == true {
            return
        }
        if event.keyCode == 53 {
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
    /// The panel's full height with everything showing; the window is capped to the screen (R30.17).
    private var fullHeight: CGFloat = 0
    /// R30.3: shot keys in the Meeting window's side panel.
    private var sideKeyMonitor: Any?
    let model = RecordingPanelModel()
    let feed = RecordingPreviewFeed()
    let previews = ShotPreviewStore()
    private var renderer: ShotPreviewRenderer?
    private var visibleTiles: Set<String> = []
    /// The side panel is showing in the Meeting window (MeetingControlsModel.sidePanel == .shots).
    private(set) var sideOpen = false
    /// The Studio is popped out into a window of its own (side-panels R4); it takes the side panel's keys.
    private(set) var poppedOpen = false
    private var feeding = false
    private var sink: StagePreviewSink?
    private weak var sinkProgram: ProgramCompositor?
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var coordinator: CoordinatorController? { CoordinatorController.shared }

    /// The floating panel is up.
    var isOpen: Bool { panel?.isVisible == true }

    /// The live surface is the Meeting window (the Bar otherwise). With no live meeting
    /// state yet, what the window itself reports.
    private var surfaceIsWindow: Bool {
        if MeetingSurfaceOwner.isLive { return MeetingSurfaceOwner.model.surface == .window }
        return ParticipantGridWindowController.meetingWindowIsShowing
    }

    private var meetingControls: MeetingControlsModel? { coordinator?.meetingControls }

    /// The shortcut: the host the live surface uses (R14.6). `takeKey` is false for the
    /// hotkey, which must not take the keyboard from whatever is in front.
    func toggle(takeKey: Bool = true) {
        // Popped out: its window comes forward, never a second copy (side-panels R5).
        if poppedOpen { PoppedPanels.shared.bringForward(.shots); return }
        apply(RecordingPanelRules.toggle(surfaceIsWindow: surfaceIsWindow, sideOpen: sideOpen, floatingOpen: isOpen),
              takeKey: takeKey)
    }

    /// The Bar's Share menu item: always the floating panel (the Bar is the surface), and a
    /// second choice closes it.
    func toggleFloating(takeKey: Bool = true) {
        if poppedOpen { PoppedPanels.shared.bringForward(.shots); return }
        if isOpen { close() } else { show(takeKey: takeKey) }
    }

    /// The Meeting toolbar's Studio cell.
    func toggleSide() {
        guard let controls = meetingControls else { return }
        if controls.bringPoppedForward(.shots) { return }
        controls.sidePanel = controls.sidePanel == .shots ? nil : .shots
        controls.refresh()
    }

    /// The live surface changed: an open panel follows it to the other host.
    func surfaceChanged() {
        if poppedOpen { return } // its own window follows no surface
        guard let surface = MeetingSurfaceOwner.model.surface else { return }
        apply(RecordingPanelRules.surfaceChanged(surfaceIsWindow: surface == .window, sideOpen: sideOpen, floatingOpen: isOpen),
              takeKey: false)
    }

    /// `MeetingControlsModel.sidePanel` or the popped-out windows changed: the panel is hosted in the side
    /// column, in its own window, or neither. Either keeps the preview feed and the shot keys running.
    func hostsChanged() {
        let side = meetingControls?.sidePanel == .shots
        let popped = PoppedPanels.shared.isOpen(.shots)
        guard side != sideOpen || popped != poppedOpen else { return }
        let wasInWindow = sideOpen || poppedOpen
        sideOpen = side
        poppedOpen = popped
        let inWindow = side || popped
        if inWindow == wasInWindow { return }
        if inWindow { startFeeding(); installSideKeys() } else { removeSideKeys(); if !isOpen { stopFeeding() } }
    }

    /// R30.3: the side panel shows the same key badges as the floating one (1 to 9, S, Return, Delete), so it takes
    /// the same keys, while it is open, the Meeting window is key and no text field has focus.
    private func installSideKeys() {
        guard sideKeyMonitor == nil else { return }
        sideKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handleSideKey(event) else { return event }
            return nil
        }
    }

    private func removeSideKeys() {
        if let monitor = sideKeyMonitor { NSEvent.removeMonitor(monitor) }
        sideKeyMonitor = nil
    }

    private func handleSideKey(_ event: NSEvent) -> Bool {
        let window = ParticipantGridWindowController.meetingWindow
        let poppedWindow = PoppedPanels.shared.window(for: .shots)
        let editing = event.window?.firstResponder is NSText   // a field's editor (Chat, a filter word) is an NSText
        // The Meeting window with the Studio in its column, or the Studio's own window: the same keys (side-panels R4).
        let keyHere = (sideOpen && window != nil && event.window === window) || (poppedWindow != nil && event.window === poppedWindow)
        guard RecordingPanelRules.sidePanelTakesKeys(sideOpen: sideOpen || poppedOpen, meetingWindowIsKey: keyHere,
                                                    textFieldFocused: editing) else { return false }
        let chord = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        // Esc closes the key map first.
        if event.keyCode == 53, model.keyMapOpen { model.keyMapOpen = false; return true }
        guard let key = RecordingPanelRules.panelKey(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode,
                                                     holdsChordModifier: chord, shift: event.modifierFlags.contains(.shift)) else { return false }
        return perform(key)
    }

    /// One key, from either host. Returns whether it did something: a key that would do nothing is not taken, so it
    /// keeps its meaning in the Meeting window (R30.3). While the key map shows, any panel key just closes it.
    @discardableResult
    private func perform(_ key: RecordingPanelRules.PanelKey) -> Bool {
        if model.keyMapOpen { model.keyMapOpen = false; return true }
        switch key {
        case .queue(let n):
            guard let tile = ShotTileRules.tile(forKey: n, in: model.state.tiles) else { return false }
            lineUp(tile)
        case .hotCut(let n):
            guard let tile = ShotTileRules.tile(forKey: n, in: model.state.tiles) else { return false }
            hotCut(tile)
        case .cut:
            guard queuedTile != nil else { return false }
            take(.cut)
        case .fade:
            guard queuedTile != nil else { return false }
            take(.fade)
        case .back:
            guard model.state.canGoBack else { return false }
            goBack()
        case .toggleAuto: toggleAuto()
        case .queueSharer:
            guard model.state.sharerShot != nil else { return false }
            sharerKey()
        case .keyMap: model.keyMapOpen = true
        }
        return true
    }

    // MARK: The switcher (R34.2)

    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var queuedTile: ShotTile? { model.state.tiles.first(where: \.isQueued) }

    /// Puts a result on the coordinator: the new switcher state, and the cut when there is one.
    private func put(_ result: (state: SwitcherState, cut: SwitcherCut?)) {
        guard let c = coordinator else { return }
        c.switcher = result.state
        if let cut = result.cut { c.setShot(cut.shot, transition: cut.transition) }
        refresh()
    }

    /// A click or a number key: the tile goes to Next, or comes out of it.
    private func lineUp(_ tile: ShotTile) {
        guard let c = coordinator else { return }
        let people = model.state.people
        var names: [UInt32: String] = [:]
        for id in tile.shot.people { names[id] = people.first { $0.id == id }?.name ?? model.state.ownerName }
        let cameras = Set(people.filter(\.cameraOn).map(\.id))
        // The twin that stands for a hidden shot is clicked as the shot itself.
        let shot = tile.isQueued ? (c.switcher.next ?? tile.shot) : tile.shot
        c.switcher = SwitcherRules.lineUp(shot, in: c.switcher, live: c.shot, names: names, camerasOn: cameras)
        refresh()
    }

    private func hotCut(_ tile: ShotTile) {
        guard let c = coordinator else { return }
        put(SwitcherRules.hotCut(to: tile.shot, in: c.switcher, live: c.shot, now: uptime))
    }

    private func take(_ transition: SwitcherTransition) {
        guard let c = coordinator else { return }
        put(SwitcherRules.take(transition, queued: queuedTile?.shot, in: c.switcher, live: c.shot, now: uptime))
    }

    private func goBack() {
        guard let c = coordinator else { return }
        let tiles = model.state.tiles
        put(SwitcherRules.goBack(in: c.switcher, live: c.shot,
                                 available: { shot in tiles.first { ShotTileRules.sameShot($0.shot, shot) }?.shot }, now: uptime))
    }

    private func toggleAuto() {
        guard let c = coordinator else { return }
        put(SwitcherRules.toggleAuto(in: c.switcher, live: c.shot, now: uptime))
    }

    private func resumeAuto() {
        guard let c = coordinator else { return }
        put(SwitcherRules.resume(in: c.switcher, live: c.shot, now: uptime))
    }

    private func sharerKey() {
        guard let c = coordinator else { return }
        let who = model.state.sharerID.flatMap { id in model.state.people.first { $0.id == id } }
        put(SwitcherRules.sharerKey(sharerShot: model.state.sharerShot, in: c.switcher, live: c.shot, now: uptime,
                                    names: who.map { [$0.id: $0.name] } ?? [:]))
    }

    private func apply(_ opening: RecordingPanelRules.Opening, takeKey: Bool) {
        if opening.closeFloating { close() }
        if opening.closeSide, let controls = meetingControls, controls.sidePanel == .shots {
            controls.sidePanel = nil
            controls.refresh()
        }
        if opening.openSide, let controls = meetingControls {
            controls.sidePanel = .shots
            controls.refresh()
        }
        if opening.openFloating { show(takeKey: takeKey) }
    }

    func show(takeKey: Bool = true) {
        guard coordinator != nil else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        refresh()
        if panel.frame.origin == .zero { place(panel) }
        applyHeightCap()
        if takeKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        startFeeding()
    }

    func close() {
        panel?.orderOut(nil)
        if !sideOpen && !poppedOpen { stopFeeding() }
    }

    // MARK: Feeding (either host)

    private func startFeeding() {
        guard let coordinator, !feeding else { refresh(); return }
        feeding = true
        ensureActions()
        refresh()
        coordinator.directorPanelOpen = true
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
            .sink { [weak self] open in
                guard !open, let self else { return }
                self.panel?.orderOut(nil)
                if self.sideOpen, let controls = self.meetingControls, controls.sidePanel == .shots { controls.sidePanel = nil }
                self.stopFeeding()
            }
            .store(in: &cancellables)
    }

    private func stopFeeding() {
        guard feeding else { return }
        feeding = false
        timer?.invalidate(); timer = nil
        cancellables.removeAll()
        detachPreview()
        if coordinator?.directorPanelOpen == true { coordinator?.directorPanelOpen = false }
    }

    private func ensureActions() { model.actions = actions }

    // MARK: The window

    private func makePanel() -> RecordingPanel {
        ensureActions()
        // Measure with the permission line showing (two lines), so the window never has to resize.
        let measuring = RecordingPanelModel()
        measuring.state.permissionSentence = "The host has not allowed recording yet. Greenroom asked, and will use the other people when they say yes."
        measuring.state.banner = ShotTileRules.Banner(text: "Someone is sharing \u{00B7} Cut to it", shot: .myStage)
        let probe = NSHostingView(rootView: RecordingPanelView(model: measuring, feed: RecordingPreviewFeed(), previews: ShotPreviewStore()).tint(Brand.green))
        fullHeight = ceil(probe.fittingSize.height)
        let size = NSSize(width: RecordingPanelView.width, height: cappedHeight())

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
        let host = FirstMouseHost(rootView: RecordingPanelView(model: model, feed: feed, previews: previews, scrolls: true).tint(Brand.green))
        panel.contentView = host
        panel.setContentSize(size)
        panel.onKey = { [weak self] key in self?.perform(key) ?? false }
        panel.onEscape = { [weak self] in
            guard let self else { return }
            if self.model.keyMapOpen { self.model.keyMapOpen = false } else { self.close() }
        }
        return panel
    }

    /// R30.17: never taller than the screen's visible height (less a margin each side); taller content scrolls.
    private func cappedHeight() -> CGFloat {
        let visible = (panel?.screen ?? NSScreen.main)?.visibleFrame.height ?? 10_000
        return RecordingPanelRules.floatingHeight(needed: fullHeight, visibleHeight: visible)
    }

    /// The same, when the panel opens (a saved frame may be on a smaller screen than the last time).
    private func applyHeightCap() {
        guard let panel else { return }
        let height = cappedHeight()
        guard abs(panel.frame.height - height) > 0.5 else { return }
        let top = panel.frame.maxY
        panel.setContentSize(NSSize(width: RecordingPanelView.width, height: height))
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        keepOnScreen(panel)
    }

    /// A frame saved on a bigger screen can hang off a smaller one: pull it back inside the visible area.
    private func keepOnScreen(_ panel: NSPanel) {
        guard let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = panel.frame
        frame.origin.y = min(max(frame.origin.y, area.minY), max(area.minY, area.maxY - frame.height))
        frame.origin.x = min(max(frame.origin.x, area.minX), max(area.minX, area.maxX - frame.width))
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    /// The Chat strip (R22.2) is there only while the chat overlay is on, so the floating panel is taller
    /// then: the top edge stays and the bottom moves. The side panel fills its column and needs nothing.
    private func fitPanelToStrip() {
        guard let panel else { return }
        let stripOn = model.state.overlays.chatStyle != .off
        var measuring = RecordingPanelState()
        measuring.permissionSentence = "The host has not allowed recording yet. Greenroom asked, and will use the other people when they say yes."
        measuring.banner = ShotTileRules.Banner(text: "Someone is sharing \u{00B7} Cut to it", shot: .myStage)
        measuring.overlays.chatStyle = stripOn ? .window : .off
        let probeModel = RecordingPanelModel()
        probeModel.state = measuring
        let probe = NSHostingView(rootView: RecordingPanelView(model: probeModel, feed: RecordingPreviewFeed(), previews: ShotPreviewStore()).tint(Brand.green))
        fullHeight = ceil(probe.fittingSize.height)
        let top = panel.frame.maxY
        panel.setContentSize(NSSize(width: RecordingPanelView.width, height: cappedHeight()))
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        keepOnScreen(panel)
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
        let others = roster.filter { !$0.isMyself }.map { PanelPerson(id: $0.id, name: $0.name, cameraOn: $0.videoOn) }
        let owner = roster.first(where: \.isMyself)?.name ?? "You"
        let now = uptime
        var next = RecordingPanelState()
        next.shot = c.shot
        next.choices = RecordingPanelRules.choices(c.shotChoices, showing: c.shot)
        next.people = others
        next.ownerName = owner
        next.speakerName = RecordingPanelRules.speakerCaption(speaker: c.program?.shownSpeaker, ownerName: owner, people: others)
        // R20.2: the tiles, with the lined-up shot marked (R34.2).
        let share = currentShare(c)
        func tiles(queued: Shot?) -> [ShotTile] {
            ShotTileRules.tiles(others: others, owner: PanelPerson(id: SpeakerDwell.owner, name: owner, cameraOn: !c.cameraIsOff),
                                share: share, recentSpeakers: c.program?.recentSpeakerIDs ?? [],
                                live: c.shot, queued: queued, corner: next.choices.corner, widthFraction: next.choices.widthFraction,
                                library: c.shotLibrary, chatOn: c.overlaySettings.chatStyle != .off,
                                reactionsOn: c.overlaySettings.reactionsOn)
        }
        var switcher = c.switcher
        var list = tiles(queued: switcher.next)
        // R34.6: someone else's share is lined up when it starts (never cut).
        let sharer = share?.sharerID.flatMap { $0 == SpeakerDwell.owner ? nil : $0 }
        let sharerTile = sharer.flatMap { id in list.first { $0.id == "share-\(id)" } }
        let sharerName = sharer.flatMap { id in others.first { $0.id == id }?.name }
        switcher = SwitcherRules.observeShare(sharer: sharer, name: sharerName, shot: sharerTile?.shot, in: switcher,
                                              live: c.shot, now: now)
        // R34.9: the lined-up shot against the grid as it is now.
        if switcher.next != nil {
            list = tiles(queued: switcher.next)
            let queued = list.first(where: \.isQueued)
            switcher = SwitcherRules.reconcile(switcher, queuedIsOffered: queued != nil, queuedIsLive: queued?.isLive == true,
                                               others: others, shareExists: share != nil, now: now)
            if switcher.next == nil { list = tiles(queued: nil) }
        } else {
            list = tiles(queued: nil)
        }
        switcher = SwitcherRules.expire(switcher, now: now)
        if switcher != c.switcher { c.switcher = switcher }
        next.tiles = list
        next.auto = switcher.auto
        next.notice = switcher.notice
        next.canGoBack = switcher.back.contains { shot in list.contains { ShotTileRules.sameShot($0.shot, shot) } && !ShotTileRules.sameShot(shot, c.shot) }
        next.sharerID = sharer
        next.sharerShot = sharerTile?.shot
        next.banner = nil
        next.recording = c.isRecording
        next.paused = c.isRecordingPaused
        next.saving = c.isSavingRecording
        next.elapsed = c.recordingElapsed()
        next.shareRefusal = c.channelPlan.refusalSentence
        next.fades = c.directorFades
        next.overlays = c.overlaySettings
        next.chat = c.chatStrip()
        next.hasProgram = c.program != nil
        next.permissionSentence = c.recordPermission.sentence
        next.offersAskAgain = c.recordPermission.offersAskAgain
        next.canAskAgain = c.recordPermission.canAskAgain(now: Date())
        if next != model.state {
            let idsChanged = next.tiles.map(\.id) != model.state.tiles.map(\.id)
            let stripChanged = (next.overlays.chatStyle == .off) != (model.state.overlays.chatStyle == .off)
            model.state = next
            if stripChanged { fitPanelToStrip() }
            if idsChanged { previews.prune(keeping: Set(next.tiles.map(\.id))) }
            pushRequests()
        }
    }

    /// Someone else's share (Zoom's), or the owner's own screen share while the meeting runs.
    private func currentShare(_ c: CoordinatorController) -> ShotTileRules.Share? {
        if let theirs = c.zoomChatClient.shareViewer.current { return .init(sharerID: theirs.userID) }
        if !c.shareTarget.sharesNothing && c.program != nil && c.zoomChatClient.shareViewer.selfSharing {
            return .init(sharerID: SpeakerDwell.owner)
        }
        return nil
    }

    /// R20.5: the renderer draws only the tiles the grid says are in its scroll range.
    private func pushRequests() {
        renderer?.setRequests(model.state.tiles.filter { visibleTiles.contains($0.id) || $0.isQueued }
            .map { ShotPreviewRenderer.Request(id: $0.id, shot: $0.shot) })
    }

    private var actions: RecordingPanelActions {
        var a = RecordingPanelActions()
        a.pickTile = { [weak self] id in
            guard let self, let tile = self.model.state.tiles.first(where: { $0.id == id }) else { return }
            self.lineUp(tile)
        }
        a.hotCutTile = { [weak self] id in
            guard let self, let tile = self.model.state.tiles.first(where: { $0.id == id }) else { return }
            self.hotCut(tile)
        }
        a.cut = { [weak self] in self?.take(.cut) }
        a.fade = { [weak self] in self?.take(.fade) }
        a.back = { [weak self] in self?.goBack() }
        a.toggleAuto = { [weak self] in self?.toggleAuto() }
        a.resumeAuto = { [weak self] in self?.resumeAuto() }
        a.cutToShare = { [weak self] in self?.sharerKey() }
        a.toggleKeyMap = { [weak self] in self?.model.keyMapOpen.toggle() }
        a.editShot = { [weak self] id in
            guard let self, let c = self.coordinator, let tile = self.model.state.tiles.first(where: { $0.id == id }) else { return }
            c.shotEditorRequest = ShotLibrary.editorSelection(for: tile.shot)
            c.openSettings(tab: "studio")
        }
        a.setCorner = { [weak self] corner in
            guard let self, let c = self.coordinator else { return }
            var choices = RecordingPanelRules.choices(c.shotChoices, showing: c.shot)
            choices.corner = corner
            c.shotChoices = choices
            if let live = RecordingPanelRules.cornered(live: c.shot, corner: corner) { c.setShot(live) }
            self.refresh()
        }
        a.setVisible = { [weak self] ids in
            guard let self, ids != self.visibleTiles else { return }
            self.visibleTiles = ids
            self.pushRequests()
        }
        a.askAgain = { [weak self] in self?.coordinator?.askRecordPermissionAgain(); self?.refresh() }
        a.setChatStyle = { [weak self] style in self?.coordinator?.overlaySettings.chatStyle = style; self?.refresh() }
        a.setChatCorner = { [weak self] corner in self?.coordinator?.overlaySettings.chatCorner = corner; self?.refresh() }
        a.setReactions = { [weak self] on in self?.coordinator?.overlaySettings.reactionsChosen = on; self?.refresh() }
        a.chatShow = { [weak self] id in self?.coordinator?.chatShow(id); self?.refresh() }
        a.chatSkip = { [weak self] id in self?.coordinator?.chatSkip(id); self?.refresh() }
        a.chatShowAll = { [weak self] in self?.coordinator?.chatShowAll(); self?.refresh() }
        a.chatHide = { [weak self] id in self?.coordinator?.chatHide(id); self?.refresh() }
        a.chatShowAnyway = { [weak self] id in self?.coordinator?.chatShowAnyway(id); self?.refresh() }
        a.setApprove = { [weak self] on in self?.coordinator?.overlaySettings.approveFirst = on; self?.refresh() }
        a.setFilter = { [weak self] on in self?.coordinator?.overlaySettings.filterOn = on; self?.refresh() }
        a.setFilterWords = { [weak self] words in
            self?.coordinator?.overlaySettings.ownerWords = ChatModerationRules.tidy(words); self?.refresh()
        }
        a.setFades = { [weak self] on in self?.coordinator?.setDirectorFades(on); self?.refresh() }
        a.close = { [weak self] in self?.close() }
        a.editShots = { [weak self] in
            guard let c = self?.coordinator else { return }
            c.shotEditorRequest = ShotLibrary.editorSelection(for: c.shot)
            c.openSettings(tab: "studio")
        }
        return a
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
        let previewer = ShotPreviewRenderer(program: program)
        previewer.onPictures = { [weak self] pictures in self?.previews.publish(pictures) }
        renderer = previewer
        pushRequests()
        previewer.start()
    }

    private func detachPreview() {
        renderer?.stop()
        renderer = nil
        previews.clear()
        if let sink, let sinkProgram { sinkProgram.removeSink(sink) }
        sink = nil
        sinkProgram = nil
        feed.picture = nil
    }
}
