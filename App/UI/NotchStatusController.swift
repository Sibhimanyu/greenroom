//
//  NotchStatusController.swift
//
//  The island: one black pill that grows out of the MacBook notch, in the
//  manner of Dynamic Island, and carries every message Greenroom has. On a
//  display with a notch it is pure black, flush with the top of the screen and
//  centred on the notch, over the menu bar, so it reads as the notch itself
//  stretching. Without a notch (or on an external display) the same pill drops
//  from the top centre, just below the menu bar, as a dark glass capsule.
//  DESIGN.md, "Status pill" and "Messages".
//
//  It shows one thing at a time (rules in IslandQueue, NotchStatusRules.swift):
//  a failure, then the recording countdown, then the start's status, then the
//  FIFO of upload prompts and toasts. Between two queued messages it retracts.
//
//  Presentation only: readiness, its steps and its fix actions are unchanged.
//
import SwiftUI
import AppKit

@MainActor
final class NotchStatusController {
    static let shared = NotchStatusController()

    final class StatusPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        // The panel sits over the menu bar on purpose: keep our frame.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private struct PromptHandlers {
        var onUpload: () -> Void
        var onDismiss: () -> Void
        var onCancel: (() -> Void)?
        var onAlso: (() -> Void)?
        /// What an unattended end (timeout, removal unanswered) does: Cancel when there is one.
        var unattended: () -> Void { onCancel ?? onDismiss }
    }

    let model = NotchStatusModel()
    var panel: StatusPanel?
    var screen: NSScreen?
    var queue = IslandQueue()
    /// Rooms: which screen it goes on (`NotchStatusController+Rooms`).
    var roomsScreen: (() -> NSScreen?)?
    var pointerTask: Task<Void, Never>?
    var phase: NotchPhase { queue.status }
    /// How long "Live" holds. The debug tour lengthens it to take a picture.
    var liveHold: TimeInterval = NotchStatusRules.liveHold
    private var holdTask: Task<Void, Never>?
    /// What the start really says; the island shows `pacer.shown` instead.
    private var realPhase: NotchPhase = .hidden
    private var pacer = StepPacer()
    private var paceTask: Task<Void, Never>?
    private var teardownTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var timerFor: UUID?
    private var goTask: Task<Void, Never>?
    private var retractTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var retracting = false
    private var prompts: [UUID: PromptHandlers] = [:]
    private var toastActions: [UUID: () -> Void] = [:]
    private var escMonitors: [Any] = []
    /// A prompt with a Cancel button that Esc answers while it shows.
    private var escPromptID: UUID?

    init() {
        model.onCancelCountdown = { [weak self] in self?.cancelCountdown() }
        model.onUpload = { [weak self] id in self?.answerPrompt(id, upload: true) }
        model.onNotNow = { [weak self] id in self?.answerPrompt(id, upload: false) }
        model.onPromptCancel = { [weak self] id in self?.answerPrompt(id, cancel: true) }
        model.onPromptAlso = { [weak self] id in self?.answerPrompt(id, also: true) }
        model.onToastTap = { [weak self] id in self?.tapToast(id) }
        // A permission dialog takes the app out of front mid-morph, and the
        // spring can freeze half drawn. Land it again once focus moves.
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSettle() }
            }
        }
    }

    // MARK: Readiness in

    /// Feed the readiness reading. `onAction` is the fix button (Try again),
    /// `onDismiss` the cross.
    func update(_ input: NotchInput, onAction: @escaping () -> Void, onDismiss: @escaping () -> Void,
                onCancel: (() -> Void)? = nil) {
        // Rooms say for themselves how a start is going; the island's panel stays out of it.
        guard !RoomsSurface.isOn else { return }
        model.onAction = onAction
        model.onDismiss = onDismiss
        model.onCancelStart = onCancel
        let next = NotchStatusRules.next(from: realPhase, input: input)
        guard next != realPhase else { return }
        realPhase = next
        show(pacer.feed(next, at: ProcessInfo.processInfo.systemUptime))
    }

    /// Put the paced phase on the island and arm the timer for its next step.
    private func show(_ displayed: NotchPhase) {
        paceTask?.cancel()
        paceTask = nil
        if displayed != queue.status {
            queue.setStatus(displayed)
            holdTask?.cancel()
            holdTask = nil
            if case .live = displayed {
                holdTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    try? await Task.sleep(nanoseconds: UInt64(self.liveHold * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    self.realPhase = .hidden
                    self.pacer.reset()
                    self.queue.setStatus(.hidden)
                    self.refresh()
                }
            }
            refresh()
        }
        if let deadline = pacer.nextDeadline {
            let wait = max(0, deadline - ProcessInfo.processInfo.systemUptime)
            paceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.paceTask = nil
                self.show(self.pacer.tick(at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }

    /// Fold the start's status away now, whatever it was showing.
    func clear() {
        holdTask?.cancel()
        holdTask = nil
        paceTask?.cancel()
        paceTask = nil
        realPhase = .hidden
        pacer.reset()
        guard !queue.status.isHidden else { return }
        queue.setStatus(.hidden)
        refresh()
    }

    // MARK: Countdown in

    /// The recording countdown reads `value`; nil means it ended. A countdown
    /// that reached go keeps its "Recording" beat; one that did not just goes.
    func setCountdown(_ value: Int?, onCancel: (() -> Void)? = nil) {
        if let value {
            goTask?.cancel()
            goTask = nil
            pendingCancel = onCancel ?? pendingCancel
            queue.setCountdown(.tick(value))
            installMonitors()
        } else {
            removeMonitors()
            guard queue.countdown != .go else { return }
            pendingCancel = nil
            queue.setCountdown(nil)
        }
        refresh()
    }

    private var pendingCancel: (() -> Void)?

    /// The countdown reached zero: "Recording" for a second, then the island retracts.
    func countdownGo() {
        removeMonitors()
        pendingCancel = nil
        queue.setCountdown(.go)
        goTask?.cancel()
        goTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(IslandRules.goHold * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.queue.setCountdown(nil)
            self.refresh()
        }
        refresh()
    }

    private func cancelCountdown() {
        if let id = escPromptID { answerPrompt(id, cancel: true); return }
        pendingCancel?()
    }

    /// Esc cancels. A local monitor hears it while Greenroom is in front; a
    /// global one while another app is (it needs Accessibility, like the
    /// events tracker; without it the Cancel button and the start shortcut
    /// still work).
    private func installMonitors() {
        guard escMonitors.isEmpty else { return }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelCountdown()
            return nil
        }) { escMonitors.append(local) }
        if AXIsProcessTrusted(),
           let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
               guard event.keyCode == 53 else { return }
               MainActor.assumeIsolated { self?.cancelCountdown() }
           }) { escMonitors.append(global) }
    }

    private func removeMonitors() {
        guard escPromptID == nil else { return }   // a prompt that Esc answers keeps listening
        for monitor in escMonitors { NSEvent.removeMonitor(monitor) }
        escMonitors = []
    }

    // MARK: Messages in

    func showToast(_ toast: IslandToast, action: (() -> Void)? = nil) {
        if let action { toastActions[toast.id] = action }
        enqueue(.toast(toast))
    }

    /// Takes every toast, showing or waiting, off the island.
    func hideToasts() {
        let gone = queue.remove { if case .toast = $0 { return true } else { return false } }
        for m in gone { toastActions[m.id] = nil }
        afterRemoval(gone)
    }

    /// Takes one toast away without running its action.
    func removeToast(_ id: UUID) {
        let gone = queue.remove { $0.id == id }
        toastActions[id] = nil
        afterRemoval(gone)
    }

    func showPrompt(_ prompt: IslandPrompt, onUpload: @escaping () -> Void, onDismiss: @escaping () -> Void,
                    onCancel: (() -> Void)? = nil) {
        prompts[prompt.id] = PromptHandlers(onUpload: onUpload, onDismiss: onDismiss, onCancel: onCancel)
        if onCancel != nil { escPromptID = prompt.id; installMonitors() }
        enqueue(.prompt(prompt))
    }

    /// Swaps one prompt for another in one step, so the island never closes between
    /// them (the record request's "and 2 more" changes while it shows). The old
    /// prompt's handlers are dropped without running; the new one takes its place
    /// at the front when the old one had the floor.
    func replacePrompt(_ oldID: UUID?, with prompt: IslandPrompt,
                       onUpload: @escaping () -> Void, onDismiss: @escaping () -> Void,
                       onAlso: (() -> Void)? = nil) {
        var hadFloor = false
        if let oldID {
            hadFloor = queue.current?.id == oldID
            queue.remove { $0.id == oldID }
            prompts[oldID] = nil
        }
        prompts[prompt.id] = PromptHandlers(onUpload: onUpload, onDismiss: onDismiss, onAlso: onAlso)
        if hadFloor { queue.enqueueFirst(.prompt(prompt)) } else { queue.enqueue(.prompt(prompt)) }
        if !retracting { queue.promote() }
        refresh()
    }

    /// Takes one prompt away without answering it (its handlers do not run).
    func removePrompt(_ id: UUID) {
        let gone = queue.remove { $0.id == id }
        prompts[id] = nil
        releaseEsc(for: [id])
        afterRemoval(gone)
    }

    /// Takes every upload prompt away. `answered` false runs their dismiss handlers.
    func hidePrompts(answered: Bool) {
        let gone = queue.remove { if case .prompt = $0 { return true } else { return false } }
        let handlers = gone.compactMap { prompts.removeValue(forKey: $0.id) }
        releaseEsc(for: gone.map(\.id))
        afterRemoval(gone)
        if !answered { for h in handlers { h.unattended() } }
    }

    /// Everything but the start's status, for the debug tour's restore.
    func clearAll() {
        hideToasts()
        hidePrompts(answered: true)
        goTask?.cancel()
        goTask = nil
        removeMonitors()
        pendingCancel = nil
        escPromptID = nil
        removeMonitors()
        queue.setCountdown(nil)
        clear()
        refresh()
    }

    private func answerPrompt(_ id: UUID, upload: Bool = false, cancel: Bool = false, also: Bool = false) {
        guard queue.finish(id) else { return }
        let handlers = prompts.removeValue(forKey: id)
        releaseEsc(for: [id])
        afterFinish()
        if cancel { (handlers?.onCancel ?? handlers?.onDismiss)?() }
        else if also { handlers?.onAlso?() }
        else if upload { handlers?.onUpload() } else { handlers?.onDismiss() }
    }

    private func releaseEsc(for ids: [UUID]) {
        guard let id = escPromptID, ids.contains(id) else { return }
        escPromptID = nil
        if pendingCancel == nil { removeMonitors() }
    }

    private func tapToast(_ id: UUID) {
        guard queue.finish(id) else { return }
        let action = toastActions.removeValue(forKey: id)
        afterFinish()
        action?()
    }

    private func finishByTimer(_ id: UUID) {
        guard queue.finish(id) else { return }
        toastActions[id] = nil
        let handlers = prompts.removeValue(forKey: id)
        releaseEsc(for: [id])
        afterFinish()
        handlers?.unattended()
    }

    private func enqueue(_ message: IslandMessage) {
        queue.enqueue(message)
        if !retracting { queue.promote() }
        refresh()
    }

    private func afterRemoval(_ gone: [IslandMessage]) {
        guard !gone.isEmpty else { return }
        queue.promote()
        refresh()
    }

    /// A message left: the island retracts a beat before the next one opens.
    private func afterFinish() {
        retracting = true
        retractTask?.cancel()
        retractTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(IslandRules.retractGap * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.retracting = false
            self.queue.promote()
            self.refresh()
        }
        refresh()
    }

    // MARK: Presenting

    private var animation: Animation {
        model.reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.8)
    }

    /// Bring the island in line with the queue: its timer, its size, its shape.
    func refresh() {
        let content = queue.content
        if content.messageID != timerFor {
            messageTask?.cancel()
            messageTask = nil
            timerFor = content.messageID
            if let id = timerFor {
                var seconds: TimeInterval?
                switch content {
                case .toast(let t): seconds = t.duration
                case .prompt(let p): seconds = p.timeout
                default: break
                }
                if let seconds {
                    messageTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        self?.finishByTimer(id)
                    }
                }
            }
        }
        if content.isNone {
            if panel != nil { collapse() }
        } else {
            present(content)
        }
    }

    private func present(_ content: IslandContent) {
        teardownTask?.cancel()
        teardownTask = nil
        model.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if RoomsSurface.isOn { followRoomsScreen() }
        let opening = panel == nil
        // Nothing to draw (rooms say it themselves): no empty panel over the menu bar.
        if opening && RoomsSurface.isOn && RoomsIslandWords.from(content) == nil { return }
        if opening {
            let target = RoomsSurface.isOn ? roomsTarget() : Self.workingScreen()
            screen = target
            model.notch = Self.notchRect(of: target)
            model.shown = false
            model.content = content
            panel = makePanel()
        }
        setClicks(content)
        panel?.orderFrontRegardless()
        if !content.isFailure { model.failureOpen = false }
        if opening || !model.shown {
            // One turn of the run loop in the folded state, so the morph has a start.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.queue.content.isNone else { return }
                withAnimation(self.animation) {
                    self.model.content = self.queue.content
                    self.model.shown = true
                }
                self.setClicks(self.queue.content)
                self.scheduleSettle()
            }
        } else {
            withAnimation(animation) { model.content = content }
        }
    }

    /// Once the morph should be over, redraw the island in its end state
    /// without animation, so it never stays stuck half open.
    private func scheduleSettle() {
        guard panel != nil else { return }
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self, self.panel != nil, self.model.shown else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { self.model.settle &+= 1 }
            self.panel?.contentView?.needsDisplay = true
        }
    }

    private func collapse() {
        settleTask?.cancel()
        withAnimation(animation) { model.shown = false }
        teardownTask?.cancel()
        teardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, let self, self.queue.content.isNone else { return }
            self.closePanel()
        }
    }

    func closePanel() {
        pointerTask?.cancel()
        pointerTask = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        model.content = .none
    }

    /// Everyday: the whole panel takes clicks while there is something to press. Rooms: only its black shape does,
    /// while the pointer is on it (`followPointer`).
    private func setClicks(_ content: IslandContent) {
        if RoomsSurface.isOn { followPointer() } else { panel?.ignoresMouseEvents = !content.isInteractive }
    }

    /// The screen the person is working on: the one under the pointer.
    static func workingScreen() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func makePanel() -> StatusPanel {
        var frame = NotchGeometry.panelFrame(screenFrame: screen?.frame ?? .zero,
                                             visibleFrame: screen?.visibleFrame ?? .zero,
                                             notch: model.notch)
        if RoomsSurface.isOn { frame = roomsFrame() }
        let created = StatusPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        created.title = "Status"
        created.isReleasedWhenClosed = false
        RoomsWindows.add(created, .island)
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.hidesOnDeactivate = false
        // Above the menu bar, so the pill can cover the notch's strip of it.
        created.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        created.ignoresMouseEvents = true
        let host = NSHostingView(rootView: RoomsSurface.isOn
            ? AnyView(RoomsIslandView(model: model)) : AnyView(NotchPillView(model: model)))
        host.sizingOptions = []
        created.contentView = host
        created.setFrame(frame, display: false)
        return created
    }
}
