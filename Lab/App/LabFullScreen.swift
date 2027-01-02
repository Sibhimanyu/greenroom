//
//  LabFullScreen.swift
//
//  Full screen over a tester (docs/specs/lab.md R48): a borderless window of its own on the observer's display, their screen
//  letterboxed at its own shape. It opens while viewing or in control and stays through a change between the two
//  (`LabFullScreenMode`). Viewing: the mouse drives only the Pointer and Draw, no key or click reaches the tester, and the
//  top bar offers Pointer, Draw, Take control, Talk, Listen and Exit; Space held talks and M listens. In control: every key and the mouse go to them, and the bar offers
//  Pointer (which pauses the mouse), Exit and End control; ending control, by any route, goes back to viewing. ⌃⌘F or
//  holding Esc (1.5 s) leaves, and in control so does ⌃⌥ (a shorter Esc goes to the tester). Draw works in control too
//  (the bar, or ⇧⌘D): the session stays, but nothing is sent while the pen is out, and the keys are this Mac's. Everything is drawn below the
//  notch. While the window is key the menu bar and Dock are hidden and it sits above the menu bar's level
//  (`LabPresentationState`); cursors are `LabCursorRules`.
//
import AppKit
import Combine
import SwiftUI

private final class LabFullScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// AppKit would otherwise push the window below the menu bar it is replacing.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Keys while only viewing are the room's, whoever has the keyboard focus. True: taken.
    var viewKeys: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp, viewKeys?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class LabFullScreenController {
    private var window: LabFullScreenWindow?
    private var bag = Set<AnyCancellable>()
    private var presentation = LabPresentationState()
    private var observers: [NSObjectProtocol] = []

    var isShowing: Bool { window != nil }

    private var tileID: String?

    func toggle(_ tile: LabTile, model: LabControlRoomModel, screen: NSScreen?) {
        if isShowing { close() } else { show(tile, model: model, on: screen) }
    }

    /// Full screen for this machine; already showing it, nothing changes.
    func open(_ tile: LabTile, model: LabControlRoomModel, screen: NSScreen?) {
        guard tileID != tile.id else { return }
        close()
        show(tile, model: model, on: screen)
    }

    /// Closes it only if it shows that machine.
    func close(tile id: String) { if tileID == id { close() } }

    private func show(_ tile: LabTile, model: LabControlRoomModel, on wanted: NSScreen?) {
        let why = LabFullScreenRules.openBlockReason(name: tile.label, connected: tile.isConnected, hasScreen: tile.hasScreen, inControl: tile.inControl)
        guard why == nil, let screen = wanted ?? NSApp.keyWindow?.screen ?? NSScreen.main else { return }
        tileID = tile.id
        let window = LabFullScreenWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let talkID = tile.id, talkIDs = model.offers(.talk, on: tile.id) ? [tile.id] : []
        LabTalkKey.shared.register(window) { talkIDs }
        LabMarkKeys.shared.register(window, fleet: model, captured: { [weak tile] in
            MainActor.assumeIsolated { tile?.captured == true }
        }) { .machine(talkID) }
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenAuxiliary]
        let content = LabFullScreenView(frame: CGRect(origin: .zero, size: screen.frame.size), safeTop: screen.safeAreaInsets.top,
                                        tile: tile, model: model, exit: { [weak self] in self?.close() })
        window.contentView = content
        window.setFrame(screen.frame, display: true)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        hideSystemBars()
        watchKey(window)
        window.viewKeys = { [weak content] event in MainActor.assumeIsolated { content?.viewKey(event) ?? false } }
        content.attach()
        LabLog.log("full screen: \(tile.label) [\(tile.id)] mode=\(tile.inControl ? "control" : "view")")
    }

    private func hideSystemBars() {
        guard let window else { return }
        NSApp.presentationOptions = presentation.hide(current: NSApp.presentationOptions)
        // Above the menu bar too: presentation options alone leave it drawn when the app's own windows reset them.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    }

    private func showSystemBars() {
        window?.level = .normal
        if let options = presentation.restore() { NSApp.presentationOptions = options }
    }

    /// Hidden only while this window has the keyboard, so another app or window is never covered.
    private func watchKey(_ window: NSWindow) {
        let centre = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any?, _ act: @escaping @MainActor (LabFullScreenController) -> Void) {
            observers.append(centre.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }
        on(NSWindow.didBecomeKeyNotification, window) { $0.hideSystemBars() }
        on(NSWindow.didResignKeyNotification, window) { $0.showSystemBars() }
        on(NSApplication.didBecomeActiveNotification, nil) { if $0.window?.isKeyWindow == true { $0.hideSystemBars() } }
    }

    func close() {
        guard let window else { return }
        self.window = nil
        tileID = nil
        (window.contentView as? LabFullScreenView)?.tearDown()
        bag.removeAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        showSystemBars()
        window.level = .normal
        window.orderOut(nil)
        window.contentView = nil
    }
}

/// The picture, the pen canvas, the capture view over the whole window (it maps through the letterboxed rect), the pointer's
/// view and the top bar. Not private: `Lab/Tests/LabPointerViewTests.swift` drives it in a window that is never shown.
final class LabFullScreenView: NSView {
    let capture = LabControlCaptureView()
    /// Greenroom's pens over their picture, while viewing with Draw on.
    private let pen: LabCanvasHost
    private let drawBar: NSHostingView<LabFullScreenDrawBar>
    /// "Drawing · control paused", under the pens.
    private let paused = NSHostingView(rootView: LabDrawPausedChip())
    private(set) var mode = LabFullScreenMode.view
    private var watches = Set<AnyCancellable>()
    /// `model.notice` when control was asked for, so only a new one is repeated here.
    private var noticeBefore: String?
    /// Over the capture view while the bar's Pointer is on: the mouse points and nothing is clicked. Keys still go.
    private let pointer = LabPointerTrackingView()
    /// "Talking to …" while the bar is away, so a talk is never unseen.
    private let talking: NSHostingView<LabTalkPill>
    /// Space went down here and its talk is still on.
    private var spaceTalking = false
    private var resign: NSObjectProtocol?
    private weak var model: LabControlRoomModel?
    private let exit: () -> Void
    private let picture: NSHostingView<LabPictureView>
    private let bar: NSHostingView<LabFullScreenBar>
    private let notice = NSHostingView(rootView: LabFullScreenNotice(text: LabEscapeHold.hint))
    private let keysHint = LabPassThroughHost(rootView: AnyView(LabFullScreenNotice(text: LabEscapeHold.controlHint)))
    /// The height of the notch's strip on this screen, 0 without one.
    private let safeTop: CGFloat
    /// Newbie: the ring over their picture and the strip with Pause and Stop.
    private let aim = LabPassThroughHost(rootView: AnyView(EmptyView()))
    private let strip = NSHostingView(rootView: AnyView(EmptyView()))
    private var newbie = LabNewbieViewState()
    private var stripCorner = LabNewbieLayout.Corner.topRight
    private weak var tile: LabTile?
    private var aspectWatch: AnyCancellable?
    private let laptopState: LabFullScreenLaptopState
    /// "Not responding · 12 s" over the dimmed picture.
    private let silence = NSHostingView(rootView: LabFullScreenNotice(text: ""))
    /// "Marked: …" with Undo, under the bar.
    private let marked: NSHostingView<LabMarkPill>
    private var markWatch: AnyCancellable?
    private var silenceWatch: AnyCancellable?
    /// This laptop's sections control, under the picture while it is recorded (LW9).
    private let sections: NSHostingView<AnyView>
    /// Nil for a laptop this Mac records; else whether it records itself now.
    private var labRecording: Bool?
    /// The tester's camera, small on the picture (lab-same.md): the box itself, or the button that brings it back.
    private let camera = NSHostingView(rootView: AnyView(EmptyView()))
    /// "The booking of … ends in 10 minutes.", as on the website's full screen.
    private let ending = NSHostingView(rootView: AnyView(EmptyView()))
    private var endingClosed: Set<String> = []
    private var endingKey = ""
    private var endingTimer: Timer?
    /// The side panel's Laptop segment over the picture, opened from the bar (CR47).
    private let laptop = NSHostingView(rootView: AnyView(EmptyView()))

    init(frame: CGRect, safeTop: CGFloat, tile: LabTile, model: LabControlRoomModel, exit: @escaping () -> Void) {
        self.safeTop = safeTop
        self.tile = tile
        self.model = model
        picture = NSHostingView(rootView: LabPictureView(port: tile.screenPort))
        pen = LabCanvasHost(model: tile.annotation)
        drawBar = NSHostingView(rootView: LabFullScreenDrawBar(model: tile.annotation, done: { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.closeDrawing(on: tile) } }
        }))
        self.exit = exit
        let shown = LabFullScreenLaptopState()
        laptopState = shown
        bar = NSHostingView(rootView: LabFullScreenBar(model: model, tile: tile, laptop: shown, exit: exit))
        marked = NSHostingView(rootView: LabMarkPill(fleet: model))
        let lab = model.labSections(tile)
        sections = NSHostingView(rootView: lab?.view ?? AnyView(LabSectionsBar(fleet: model, tile: tile, floating: true).labBase()))
        labRecording = lab == nil ? nil : false
        talking = NSHostingView(rootView: LabTalkPill(fleet: model))
        super.init(frame: frame)
        laptop.rootView = model.laptopCard(tile, shown)
        laptop.safeAreaRegions = []
        laptop.isHidden = true
        shown.$open.removeDuplicates().sink { [weak self] open in
            MainActor.assumeIsolated { self?.laptop.isHidden = !open; self?.needsLayout = true }
        }.store(in: &watches)
        // Placed below the notch by `layout`, so SwiftUI must not inset them a second time.
        picture.safeAreaRegions = []
        bar.safeAreaRegions = []
        notice.safeAreaRegions = []
        silence.safeAreaRegions = []
        marked.safeAreaRegions = []
        drawBar.safeAreaRegions = []
        paused.safeAreaRegions = []
        paused.isHidden = true
        talking.safeAreaRegions = []
        addSubview(picture)
        addSubview(capture)
        addSubview(pen)          // over the capture view, so a stroke is the pen's; hidden unless drawing
        addSubview(pointer)
        sections.safeAreaRegions = []
        sections.isHidden = true
        addSubview(sections)     // over the capture view, so its buttons are pressed and nothing is sent
        addSubview(drawBar)
        addSubview(paused)
        keysHint.safeAreaRegions = []
        keysHint.isHidden = true
        addSubview(keysHint)
        camera.safeAreaRegions = []
        ending.safeAreaRegions = []
        ending.isHidden = true
        addSubview(camera)
        addSubview(ending)
        addSubview(bar)
        addSubview(laptop)
        addSubview(aim)
        addSubview(strip)
        addSubview(talking)
        aim.safeAreaRegions = []
        strip.safeAreaRegions = []
        lab?.recording.sink { [weak self] on in
            MainActor.assumeIsolated { self?.labRecording = on; self?.needsLayout = true }
        }.store(in: &watches)
        tile.$hasCamera.combineLatest(tile.$cameraHidden, tile.$cameraCorner).sink { [weak self] has, hidden, _ in
            MainActor.assumeIsolated { self?.showCamera(has: has, hidden: hidden) }
        }.store(in: &watches)
        showEnding()
        endingTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.showEnding() }
        }
        let id = tile.id
        // After the value is set, but at once for what is already running.
        LabNewbie.shared.$states.map { $0[id] ?? LabNewbieViewState() }.removeDuplicates()
            .sink { [weak self] state in MainActor.assumeIsolated { self?.show(state, on: id) } }.store(in: &watches)
        // The bar and the pill change width with what is on; measured after the value is set.
        let remeasure: () -> Void = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.needsLayout = true } } }
        tile.$cameraAspect.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        model.$talkIDs.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        tile.$muted.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        // The sections control comes with the recording, the picture makes room for it, and its width follows its words.
        model.take.$sectionRuns.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        model.take.$clockMs.map { $0 / 1000 }.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        tile.$captured.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        model.take.$state.map(\.isRunning).removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        tile.$recorded.removeDuplicates().sink { _ in remeasure() }.store(in: &watches)
        pen.isHidden = true
        drawBar.isHidden = true
        pen.canvas.onDone = { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile { model.closeDrawing(on: tile) } }
        }
        pointer.isHidden = true
        pointer.pictureRect = { [weak self] in self?.pictureRect() ?? .zero }
        pointer.connect(tile: tile, model: model)
        tile.$pointing.sink { [weak self] on in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pointer.isHidden = !on
                self.capture.mouseIsPointer = on || !self.pen.isHidden
                self.needsLayout = true
            }
        }.store(in: &watches)
        tile.$drawing.removeDuplicates().sink { [weak self] on in MainActor.assumeIsolated { self?.drawingChanged(on) } }.store(in: &watches)
        tile.annotation.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.pen.canvas.needsDisplay = true }
        }.store(in: &watches)
        addSubview(notice)
        addSubview(silence)
        addSubview(marked)
        marked.isHidden = true
        markWatch = model.take.$lastMark.map(\.?.id).removeDuplicates().sink { [weak self] id in
            // After the value is set, so the pill measures what it now says.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.marked.isHidden = id == nil; self?.needsLayout = true } }
        }
        silence.isHidden = true
        silenceWatch = tile.$silentSeconds.removeDuplicates().sink { [weak self, weak tile] seconds in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.picture.alphaValue = seconds == nil ? 1 : 0.35
                self.silence.isHidden = seconds == nil
                if let seconds {
                    // The model has `lostAt` before it publishes the seconds.
                    let lost = tile.flatMap { tile in self.model?.lostWords(tile).map { "\($0). \(LabLivenessRules.lostCheck)" } }
                    self.silence.rootView = LabFullScreenNotice(text: lost ?? LabLivenessRules.label(seconds: seconds, linked: tile?.isConnected ?? false))
                }
                self.needsLayout = true
            }
        }
        bar.isHidden = true
        notice.isHidden = true
        // As on the website: a held Esc, or Control and Option, ends control, which leaves full screen.
        let letGo: () -> Void = { [weak self, weak model, weak tile] in
            MainActor.assumeIsolated {
                if self?.mode == .control, let model, let tile { model.setControl(false, on: tile) }
                exit()
            }
        }
        capture.onEscapeExit = letGo
        capture.onKeysChord = { [weak self] in if self?.mode == .control { letGo() } }
        capture.onEscapeTap = { [weak model, weak tile] in
            MainActor.assumeIsolated { if let model, let tile, tile.drawing { model.closeDrawing(on: tile) } }
        }
        capture.onEscapeHint = { [weak self] shown in
            guard let self else { return }
            MainActor.assumeIsolated { self.say(shown ? (self.mode == .control ? LabEscapeHold.endingHint : LabEscapeHold.hint) : nil) }
        }
        capture.pictureRect = { [weak self] in self?.pictureRect() ?? .zero }
        capture.onInput = { [weak model, weak tile] input in
            MainActor.assumeIsolated { if let model, let tile { model.controlInput(input, on: tile) } }
        }
        capture.onFullScreen = exit
        capture.connectDrawing(tile: tile, model: model)
        capture.paused = tile.drawing
        // Losing the keyboard any other way (another app) leaves full screen with control still on, in the window.
        // Only in control: control ending releases the keyboard too, and that stays in full screen.
        capture.onCaptureChange = { [weak self, weak tile] captured in
            MainActor.assumeIsolated {
                tile?.captured = captured
                // Draw takes the keyboard back too, and full screen stays.
                if !captured, self?.mode == .control, self?.capture.paused == false {
                    // A card (a section's name, its menu) takes the keyboard for a moment and gives it back.
                    DispatchQueue.main.async { MainActor.assumeIsolated { if !LabMenus.shared.isOpen(in: self?.window) { exit() } } }
                }
            }
        }
        capture.viewOnly = true
        capture.onPointer = { [weak self] fromTop in
            guard let self else { return }
            // An open card keeps the bar as it is.
            guard !LabMenus.shared.isOpen(in: self.window) else { return }
            self.bar.isHidden = !LabFullScreenRules.showsBar(pointerFromTop: fromTop, barShown: !self.bar.isHidden, safeTop: self.safeTop)
            self.talking.isHidden = !self.bar.isHidden
        }
        aspectWatch = tile.$screenAspect.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.needsLayout = true }
    }

    required init?(coder: NSCoder) { nil }

    @MainActor private func showCamera(has: Bool, hidden: Bool) {
        guard let tile, let model else { return }
        camera.isHidden = !has
        camera.rootView = !has ? AnyView(EmptyView()) : hidden
            ? AnyView(Button("Camera") { [weak model, weak tile] in if let model, let tile { model.toggleCameraHidden(on: tile) } }
                .buttonStyle(.labPill(.white, .small)).accessibilityLabel("Show the tester\u{2019}s camera").labBase())
            : AnyView(LabFullScreenCamera(label: tile.label, port: tile.cameraPort,
                                          drag: { [weak self] in self?.dropCamera($0) },
                                          hide: { [weak model, weak tile] in if let model, let tile { model.toggleCameraHidden(on: tile) } }))
        DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
    }

    @MainActor private func dropCamera(_ by: CGSize) {
        guard let tile else { return }
        let end = CGPoint(x: camera.frame.midX + by.width, y: camera.frame.midY + by.height)
        tile.cameraCorner = LabCameraInsetRules.nearestCorner(to: end, in: pictureRect())
    }

    @MainActor private func showEnding() {
        guard let tile, let ends = model?.bookingEnds?(tile.id),
              let minutes = LabLaptopsRules.endingSoon(ends: ends, now: Date().timeIntervalSince1970 * 1000),
              !endingClosed.contains("\(minutes):\(ends)") else { ending.isHidden = true; endingKey = ""; return }
        let key = "\(minutes):\(ends)"
        ending.isHidden = false
        guard key != endingKey else { return }
        endingKey = key
        ending.rootView = AnyView(LabEndingNotice(laptop: tile.label, minutes: minutes, bookMore: nil, close: { [weak self] in
            self?.endingClosed.insert(key)
            self?.showEnding()
        }).labBase())
        needsLayout = true
    }

    private func layoutCamera() {
        guard !camera.isHidden, let tile else { return }
        let picture = pictureRect()
        let box = MainActor.assumeIsolated { LabCameraInsetRules.rect(in: picture, cameraAspect: tile.cameraAspect, corner: tile.cameraCorner) }
        let hidden = MainActor.assumeIsolated { tile.cameraHidden }
        if hidden {
            let size = camera.fittingSize
            let corner = MainActor.assumeIsolated { tile.cameraCorner }
            camera.frame = CGRect(x: corner.isRight ? picture.maxX - size.width - 12 : picture.minX + 12,
                                  y: corner.isBottom ? picture.maxY - size.height - 12 : picture.minY + 12, width: size.width, height: size.height)
        } else {
            camera.frame = box
        }
    }

    private func show(_ state: LabNewbieViewState, on id: String) {
        newbie = state
        strip.isHidden = !state.isShown
        strip.rootView = state.isShown
            ? AnyView(LabNewbieStrip(state: state, actions: LabNewbie.shared.actions(on: id)).padding(18).labBase())
            : AnyView(EmptyView())
        needsLayout = true
    }

    /// The ring goes in the letterboxed picture, the strip in a corner clear of it and under the top bar.
    private func layoutNewbie() {
        let picture = pictureRect()
        aim.frame = picture
        aim.isHidden = newbie.mark == nil
        aim.rootView = newbie.mark.map { AnyView(LabNewbieAimLayer(aim: $0, size: picture.size)) } ?? AnyView(EmptyView())
        guard !strip.isHidden else { return }
        let size = strip.fittingSize
        let top = safeTop + LabFullScreenRules.barHeight
        let point = newbie.mark.map { CGPoint(x: picture.minX + $0.point.x * picture.width, y: picture.minY + $0.point.y * picture.height) }
        stripCorner = LabNewbieLayout.stripCorner(previous: stripCorner, point: point, strip: size, in: bounds.size, top: top)
        strip.frame = LabNewbieLayout.stripRect(stripCorner, strip: size, in: bounds.size, top: top)
    }

    /// In the window now: takes the keyboard and follows the machine between viewing and control.
    func attach() {
        window?.makeFirstResponder(capture)
        // Space's release goes elsewhere once the window loses the keyboard.
        resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseSpaceTalk() }
        }
        guard let tile else { return }
        apply(LabFullScreenRules.mode(inControl: tile.inControl, pending: tile.controlPending))
        // After the change is made (`@Published` speaks before it).
        tile.$inControl.combineLatest(tile.$controlPending).dropFirst().receive(on: DispatchQueue.main).sink { [weak self, weak tile] _ in
            MainActor.assumeIsolated {
                if let self, let tile { self.apply(LabFullScreenRules.mode(inControl: tile.inControl, pending: tile.controlPending)) }
            }
        }.store(in: &watches)
        if tile.drawing { window?.makeFirstResponder(pen.canvas) }
        if mode != .control { sayBriefly(LabEscapeHold.viewHint) }
    }

    private func apply(_ next: LabFullScreenMode) {
        let old = mode
        guard old != next || capture.viewOnly != (next != .control) else { return }
        mode = next   // first: releasing the keyboard below must not count as leaving
        // CR45: control ending, or refused, goes back to View and leaves full screen (the window says why).
        if LabFullScreenRules.closes(from: old, to: next), !newbie.isShown {
            DispatchQueue.main.async { [exit] in exit() }
        }
        if next == .control { releaseSpaceTalk() }   // Space is theirs now; its release would not be heard
        capture.viewOnly = next != .control
        switch LabFullScreenRules.captureChange(from: old, to: next) {
        case true?:
            say(nil)
            capture.startCapture()
            var words = [tile?.controlHint].compactMap { $0 }
            if capture.paused { words = [] }
            if !words.isEmpty { sayBriefly(words.joined(separator: ". ")) }
        case false?:
            capture.releaseCapture()
            window?.makeFirstResponder(tile?.drawing == true ? pen.canvas : capture)
        case nil:
            break
        }
        showPaused()
        if next == .asking { noticeBefore = model?.notice }
        // Refused: their reason, which the machine window would show.
        if old == .asking, next == .view, let model, let tile {
            if let notice = model.notice, notice != noticeBefore { sayBriefly(notice) }
            else if let denied = tile.deniedPermission { sayBriefly(LabPlatformCopy.refused(denied, model.family(of: tile), machine: tile.label)) }
        }
        needsLayout = true
        // The bar's buttons differ by mode, and so does its width.
        DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
    }

    private func sayBriefly(_ text: String) {
        say(text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.notice.rootView.text == text { self?.say(nil) }
        }
    }

    private func drawingChanged(_ on: Bool) {
        pen.isHidden = !on
        drawBar.isHidden = !on
        capture.mouseIsPointer = on || tile?.pointing == true
        // Before the pen takes the keys: the capture view losing them must read as a pause, not as leaving.
        capture.paused = on
        if on { window?.makeFirstResponder(pen.canvas) }
        else {
            releaseSpaceTalk()
            pen.closeChrome()
            if window?.firstResponder === pen.canvas { window?.makeFirstResponder(capture) }
        }
        showPaused()
        needsLayout = true
    }

    private func showPaused() {
        paused.isHidden = !(mode == .control && !pen.isHidden)
        keysHint.isHidden = !(mode == .control && pen.isHidden)
        needsLayout = true
    }

    /// The keys while only viewing (`LabFullScreenRules.viewKey`). False: not taken.
    func viewKey(_ event: NSEvent) -> Bool {
        // Whatever changed while it was held, Space coming up ends its talk.
        if event.type == .keyUp, spaceTalking, event.charactersIgnoringModifiers == " " { releaseSpaceTalk(); return true }
        // A section name being typed, or a card that is open, has the keys.
        if LabMenus.shared.isOpen(in: window) || window?.firstResponder is NSText { return false }
        guard let model, let tile, !LabDrawControlRules.forwardsInput(inControl: mode == .control, drawing: tile.drawing) else { return false }
        let down = event.type == .keyDown
        let mods = LabControlInputRules.modifiers(rawFlags: event.modifierFlags.rawValue)
        let key = LabFullScreenRules.viewKey(escape: event.keyCode == LabControlInputRules.escapeKeyCode,
                                             fullScreenChord: LabControlInputRules.isFullScreenChord(keyCode: event.keyCode, modifiers: mods),
                                             commandOrControl: mods.contains("command") || mods.contains("control"),
                                             letter: event.charactersIgnoringModifiers ?? "", drawing: tile.drawing)
        switch key {
        case .escape: capture.viewEscape(event, down: down)
        case .exit: if down, !event.isARepeat { capture.onFullScreen?() }
        case .pointer: if down, !event.isARepeat, tile.pointing || model.canPoint(tile) { model.setPointing(!tile.pointing, on: tile) }
        case .draw: if down, !event.isARepeat { model.setDrawing(true, on: tile) }
        case .talk:
            if down, !event.isARepeat, tile.isConnected, model.offers(.talk, on: tile.id) {
                spaceTalking = true
                model.talkDown([tile.id], source: .key)
                if !model.isTalking(toAnyOf: [tile.id]) { spaceTalking = false; if let why = model.notice { sayBriefly(why) } }
            }
        case .listen: if down, !event.isARepeat, tile.isConnected { model.setMuted(!tile.muted, on: tile) }
        case .drop: break
        case .pass: return false
        }
        return true
    }

    private func releaseSpaceTalk() {
        guard spaceTalking else { return }
        spaceTalking = false
        model?.talkUp(.key)
    }

    /// The pointer stays on for the machine window, except in control, where the window cannot point.
    func tearDown() {
        endingTimer?.invalidate(); endingTimer = nil
        releaseSpaceTalk()
        if let resign { NotificationCenter.default.removeObserver(resign) }
        resign = nil
        watches.removeAll()
        mode = .view
        capture.tearDown()
        pen.closeChrome()
        if let model, let tile {
            if tile.inControl { model.setPointing(false, on: tile) }
            tile.canvas?.needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    private func pictureRect() -> CGRect {
        MainActor.assumeIsolated {
            LabFullScreenRules.pictureRect(aspect: tile?.screenAspect ?? 16.0 / 9, in: bounds.size, safeTop: safeTop,
                                           safeBottom: showsSections ? LabFullScreenRules.sectionsRoom : 0)
        }
    }

    @MainActor private var showsSections: Bool {
        guard let model, let tile else { return false }
        return labRecording ?? model.showsSections(for: tile)
    }

    private func say(_ text: String?) {
        if let text { notice.rootView = LabFullScreenNotice(text: text) }
        notice.isHidden = text == nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        layoutNewbie()
        sections.isHidden = !MainActor.assumeIsolated { showsSections }
        sections.frame = LabFullScreenRules.sectionsFrame(size: CGSize(width: sections.fittingSize.width, height: LabSectionsBar.floatingHeight), in: bounds.size)
        picture.frame = pictureRect()
        layoutCamera()
        let keys = keysHint.fittingSize
        let keysTop = bounds.height - keys.height - 12 - (sections.isHidden ? 0 : LabSectionsBar.floatingHeight + 6)
        keysHint.frame = CGRect(x: (bounds.width - keys.width) / 2, y: keysTop, width: keys.width, height: keys.height)
        let soon = ending.fittingSize
        ending.frame = CGRect(x: (bounds.width - soon.width) / 2,
                              y: min(bounds.height - soon.height - 60, keysHint.isHidden ? bounds.height : keysTop - soon.height - 8),
                              width: soon.width, height: soon.height)
        pen.reference = LabMarkRules.referenceSize(aspect: tile?.screenAspect ?? 16.0 / 9)
        pen.frame = pictureRect()
        capture.frame = bounds
        pointer.frame = bounds
        let pens = drawBar.fittingSize
        drawBar.frame = CGRect(x: (bounds.width - pens.width) / 2, y: safeTop + LabFullScreenRules.barHeight + 6, width: pens.width, height: pens.height)
        bar.frame = LabFullScreenRules.barFrame(width: bar.fittingSize.width, in: bounds.size, safeTop: safeTop)
        let panelTop = safeTop + LabFullScreenRules.barHeight + 6
        laptop.frame = CGRect(x: bounds.width - 340 - 12, y: panelTop, width: 340, height: max(0, bounds.height - panelTop - 12))
        let heard = talking.fittingSize
        talking.frame = CGRect(x: (bounds.width - heard.width) / 2, y: safeTop + 6, width: heard.width, height: heard.height)
        let words = silence.fittingSize
        silence.frame = CGRect(x: (bounds.width - words.width) / 2, y: (bounds.height - words.height) / 2, width: words.width, height: words.height)
        let chip = paused.fittingSize
        let underPens = safeTop + LabFullScreenRules.barHeight + 6 + (drawBar.isHidden ? 0 : pens.height + 6)
        paused.frame = CGRect(x: (bounds.width - chip.width) / 2, y: underPens, width: chip.width, height: chip.height)
        // Words go under the bar (and the pens), never over their Dock.
        let below = underPens + (paused.isHidden ? 0 : chip.height + 6)
        let size = notice.fittingSize
        notice.frame = CGRect(x: (bounds.width - size.width) / 2, y: below, width: size.width, height: size.height)
        let pill = marked.fittingSize
        marked.frame = CGRect(x: (bounds.width - pill.width) / 2, y: below + (notice.isHidden ? 0 : size.height + 6), width: pill.width, height: pill.height)
    }
}

/// The camera's box over the full-screen picture: dragged to another corner, closed with its button.
struct LabFullScreenCamera: View {
    let label: String
    let port: LabPicturePort
    let drag: (CGSize) -> Void
    let hide: () -> Void

    var body: some View {
        LabPictureView(port: port, gravity: .resizeAspectFill)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(LabColor.onAct.opacity(0.75), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                Button(action: hide) { Image(systemName: "xmark").labIcon(10, .semibold) }
                    .buttonStyle(.labPill(.white, .mini, round: true)).padding(4)
                    .accessibilityLabel("Hide the tester\u{2019}s camera")
            }
            .contentShape(Rectangle())
            .gesture(DragGesture().onEnded { drag($0.translation) })
            .help("Drag to a corner.")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(label)\u{2019}s camera")
    }
}

/// Drawn over the picture without ever taking the mouse.
private final class LabPassThroughHost: NSHostingView<AnyView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct LabFullScreenNotice: View {
    let text: String

    var body: some View {
        Text(text).labPill().fixedSize().labBase()
    }
}

private struct LabFullScreenDrawBar: View {
    @ObservedObject var model: ScreenAnnotationModel
    let done: () -> Void

    var body: some View { LabDrawBar(model: model, onDone: done) }
}

/// Whether the Laptop panel lies over the picture.
@MainActor
final class LabFullScreenLaptopState: ObservableObject {
    @Published var open = false
}

/// Which machine and what you are doing, the two tools, control, and the way out. Not private: the off-screen renders draw it.
struct LabFullScreenBar: View {
    @ObservedObject var model: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var laptop: LabFullScreenLaptopState
    let exit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Group {
                    if tile.inControl { Circle().fill(LabColor.live) }
                    else { Circle().strokeBorder(LabColor.muted, lineWidth: 1.5) }
                }
                .frame(width: 8, height: 8).accessibilityHidden(true)
                Text(tile.label).font(.lab(.small, .semibold))
                Text(tile.inControl ? "In control" : tile.controlPending ? "Asking for control\u{2026}" : "Viewing")
                    .font(.lab(.small)).foregroundStyle(tile.inControl ? LabColor.liveText : LabColor.muted)
            }
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
            LabBarDivider()
            if model.offers(.talk, on: tile.id) { talk }
            if model.offers(.listen, on: tile.id) { listen }
            if model.offers(.draw, on: tile.id) {
                let drawKeys = (tile.inControl ? LabShortcuts.drawInControl : LabShortcuts.fullScreenDraw).keys
                Button { model.setDrawing(!tile.drawing, on: tile) } label: { LabBarLabel("Draw", symbol: "pencil.tip", keys: drawKeys, on: tile.drawing) }
                    .help(tile.drawing ? "Stop drawing and clear the marks (\(drawKeys))"
                          : tile.inControl ? "Draw on its screen. Control pauses while you draw. (\(drawKeys))" : "Draw on its screen (\(drawKeys))")
                    .accessibilityAddTraits(tile.drawing ? .isSelected : [])
            }
            if model.canPoint(tile) {
                Button { model.setPointing(!tile.pointing, on: tile) } label: {
                    LabBarLabel("Point", symbol: "cursorarrow.rays", keys: tile.inControl ? nil : "L", on: tile.pointing)
                }
                .help(tile.inControl ? (tile.pointing ? "Use its mouse again" : "Point without clicking. Your keys still go to it.")
                                     : "Point at its screen; a click says look here. Nothing is clicked there. (L)")
                .accessibilityAddTraits(tile.pointing ? .isSelected : [])
            }
            if tile.id != LabThisMac.id {
                Button { laptop.open.toggle() } label: { LabBarLabel("Laptop", symbol: "laptopcomputer", on: laptop.open) }
                    .help("Its sound, screen, connections and power")
                    .accessibilityAddTraits(laptop.open ? .isSelected : [])
            }
            LabBarDivider()
            Button(action: exit) { LabBarLabel("Exit full screen", symbol: "arrow.down.right.and.arrow.up.left", keys: "\u{2303}\u{2318}F") }
                .help(tile.inControl ? "Leave full screen (\u{2303}\u{2318}F). Control stays on." : "Leave full screen (\u{2303}\u{2318}F, or hold Esc)")
            if !model.offers(.control, on: tile.id) {
                EmptyView()
            } else if tile.inControl {
                Button { model.setControl(false, on: tile) } label: { LabBarLabel("End control", symbol: "xmark.circle", main: true) }
                    .help("Give up its keyboard and mouse, and leave full screen.")
            } else if tile.controlPending {
                Button { model.setControl(false, on: tile) } label: { LabBarLabel("Cancel request", symbol: "xmark.circle") }
            } else {
                let why = model.controlBlockReason(for: tile)
                Button { model.setControl(true, on: tile) } label: { LabBarLabel("Take control", symbol: "keyboard") }
                    .unavailable(because: why).help(why ?? "Use its keyboard and mouse")
            }
        }
        .buttonStyle(.plain)
        // With the space above it, the height `LabFullScreenRules.barHeight` allows.
        .padding(3).frame(height: 40).labFloating()
        .labArrowCursor()
        .padding(.top, 4)
        .fixedSize()
        .labBase()
    }

    /// In control the keyboard is the tester's: the buttons are the only way, and their words say so.
    private var away: String? { tile.isConnected ? nil : "\(tile.label) is not connected." }

    private var talk: some View {
        LabTalkButton(fleet: model, ids: [tile.id], reason: away,
                      help: tile.inControl ? "Hold to talk, or click to keep it on. Space and right \u{2325} go to \(tile.label), so use this button."
                                           : "Hold to talk, or click to keep it on. You can also hold Space.",
                      fills: false) { talking in
            LabBarLabel(talking ? "Talking" : "Talk", symbol: talking ? "mic.fill" : "mic",
                        keys: tile.inControl || talking ? nil : "Space", on: talking, level: model.talkLevel)
        }
    }

    private var listen: some View {
        Button { model.setMuted(!tile.muted, on: tile) } label: {
            LabBarLabel(tile.muted ? "Listen" : "Listening", symbol: "headphones", keys: tile.inControl || !tile.muted ? nil : "M",
                        on: !tile.muted, speaking: tile.speaking)
        }
        .unavailable(because: away)
        .help(away ?? (tile.inControl
                       ? (tile.muted ? "Listen to \(tile.label). M goes to it, so use this button." : "Stop listening. It is still recorded.")
                       : (tile.muted ? "Listen to \(tile.label) (M)" : "Stop listening. It is still recorded. (M)")))
        .accessibilityAddTraits(tile.muted ? [] : .isSelected)
    }
}
