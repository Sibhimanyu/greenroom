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
final class NotchStatusModel: ObservableObject {
    @Published var content: IslandContent = .none
    /// Open (a pill) or folded into the notch (nothing to see).
    @Published var shown = false
    /// Bumped to rebuild the pill in its finished state, dropping any morph a
    /// stalled main thread or a system dialog froze part way.
    @Published var settle = 0
    /// A failure opened to read its whole message; folds again on a click.
    @Published var failureOpen = false
    var notch: CGRect?
    var reduceMotion = false
    var onAction: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onCancelCountdown: (() -> Void)?
    /// Cancel on a meeting start in flight (the island is its only surface).
    var onCancelStart: (() -> Void)?
    var onUpload: ((UUID) -> Void)?
    var onNotNow: ((UUID) -> Void)?
    var onPromptCancel: ((UUID) -> Void)?
    var onPromptAlso: ((UUID) -> Void)?
    var onToastTap: ((UUID) -> Void)?
}

@MainActor
final class NotchStatusController {
    static let shared = NotchStatusController()

    private final class StatusPanel: NSPanel {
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

    private let model = NotchStatusModel()
    private var panel: StatusPanel?
    private var screen: NSScreen?
    private var queue = IslandQueue()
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
    private func refresh() {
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
        let opening = panel == nil
        // Nothing to draw (rooms say it themselves): no empty panel over the menu bar.
        if opening && RoomsSurface.isOn && RoomsIslandWords.from(content) == nil { return }
        if opening {
            let target = Self.workingScreen()
            screen = target
            // Rooms: a card below the menu bar, never the notch's island.
            model.notch = RoomsSurface.isOn ? nil : Self.notchRect(of: target)
            model.shown = false
            model.content = content
            panel = makePanel()
        }
        panel?.ignoresMouseEvents = !content.isInteractive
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
                self.panel?.ignoresMouseEvents = !self.queue.content.isInteractive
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
            self.panel?.orderOut(nil)
            self.panel?.close()
            self.panel = nil
            self.model.content = .none
        }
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
        // The rooms card is taller than the pill; the top edge stays where it was.
        if RoomsSurface.isOn { frame = CGRect(x: frame.minX, y: frame.maxY - 240, width: frame.width, height: 240) }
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

    // MARK: Reads

    static func notchRect(of screen: NSScreen?) -> CGRect? {
        guard let screen else { return nil }
        return NotchGeometry.notchRect(screenFrame: screen.frame,
                                       safeAreaTop: screen.safeAreaInsets.top,
                                       leftArea: screen.auxiliaryTopLeftArea,
                                       rightArea: screen.auxiliaryTopRightArea)
    }

    /// For the debug tour.
    var debugPanel: NSPanel? { panel }
    var debugNotch: CGRect? { model.notch }
    var debugContent: IslandContent { queue.content }
    var debugFailureOpen: Bool { model.failureOpen }
    func debugSetFailureOpen(_ open: Bool) { model.failureOpen = open }
}

// MARK: - The island's shape

/// The island's silhouette: the top edge runs flareRadius past each side and
/// curves concavely down into the body (like the notch's own inverse corners),
/// then straight down and round the bottom corners. The rect is body + flare
/// each side; flare 0 gives a plain bottom-rounded body.
private struct IslandShape: Shape {
    var flareRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { flareRadius }
        set { flareRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let f = max(0, min(flareRadius, rect.width / 4))
        let left = rect.minX + f, right = rect.maxX - f
        let r = max(0, min(bottomRadius, (right - left) / 2, rect.height - f))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // Right ear: concave quarter circle, centre outside the body.
        p.addQuadCurve(to: CGPoint(x: right, y: rect.minY + f),
                       control: CGPoint(x: right, y: rect.minY))
        p.addLine(to: CGPoint(x: right, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: right - r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: left + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: left + r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: left, y: rect.minY + f))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY),
                       control: CGPoint(x: left, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - The pill

private struct NotchPillView: View {
    @ObservedObject var model: NotchStatusModel

    private var notchHeight: CGFloat { model.notch?.height ?? 0 }
    private var hasNotch: Bool { model.notch != nil }
    private var failed: Bool { if case .status(let p) = model.content { return p.isFailure } else { return false } }

    private var openSize: CGSize {
        let body = NotchGeometry.bodySize(for: model.content, open: model.failureOpen)
        return CGSize(width: body.width, height: notchHeight + body.height)
    }

    /// Folded: exactly the notch, or (no notch, or Reduce Motion) the open size
    /// with the fade doing the work.
    private var size: CGSize {
        if model.shown || model.reduceMotion { return openSize }
        if let notch = model.notch { return CGSize(width: notch.width, height: notch.height) }
        return openSize
    }

    private static let flareRadius: CGFloat = 11

    /// A pill (no notch) centres its row between equal top and bottom room;
    /// the notched island and an opened failure card keep it at the top.
    private var centresRow: Bool {
        let r = NotchGeometry.rowInsets(hasNotch: hasNotch, failureOpen: model.failureOpen && failed,
                                        bodyHeight: 2, rowHeight: 1)
        return r.top == r.bottom
    }

    private var shapeOpacity: Double {
        if model.shown { return 1 }
        return hasNotch && !model.reduceMotion ? 1 : 0
    }

    var body: some View {
        pill
            .id(model.settle)
            .frame(width: NotchGeometry.panelWidth + (hasNotch ? 2 * NotchGeometry.shadowInset : 0),
                   height: notchHeight + NotchGeometry.panelBodyHeight + (hasNotch ? NotchGeometry.shadowInset : 0),
                   alignment: .top)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var pill: some View {
        let dropped = !model.shown && !hasNotch && !model.reduceMotion
        let content = VStack(spacing: 0) {
            if hasNotch { Color.clear.frame(height: notchHeight) }
            row
                .id(rowKind)
                .transition(.opacity)
                .frame(height: NotchGeometry.bodySize(for: model.content, open: model.failureOpen).height,
                       alignment: centresRow ? .center : .top)
        }
        .padding(.horizontal, NotchGeometry.rowInset)
        .frame(width: size.width, height: size.height, alignment: .top)
        .opacity(model.shown ? 1 : 0)
        .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                   : .easeOut(duration: 0.18).delay(model.shown ? 0.16 : 0), value: model.shown)

        if hasNotch {
            // Flared ears only while open: folded, the island is exactly the
            // notch. The model's withAnimation drives this in step with the size.
            let flare: CGFloat = model.shown ? Self.flareRadius : 0
            let shape = IslandShape(flareRadius: flare, bottomRadius: 22)
            content
                // The words stay inside the black while it grows (owner,
                // 2026-11-16: "the text shows up before the black box
                // finishes"). Clipped here, on the content only, so the
                // island's shadow below is not clipped with it.
                .mask { shape.padding(.horizontal, -flare) }
                .background {
                    // Always one black island, like Dynamic Island: a failure
                    // speaks through its amber icon, text and button, not a
                    // second-coloured band (owner, 2026-11-14). The shape's
                    // rect is the body plus the flare each side.
                    shape.fill(Color.black)
                        .padding(.horizontal, -flare)
                        .shadow(color: .black.opacity(model.shown ? 0.4 : 0), radius: 16, y: 5)
                }
                .opacity(shapeOpacity)
        } else {
            // A pill, or a rounded card once a failure is opened to read.
            // (A rounded rectangle with half the height as radius is the capsule.)
            let shape = RoundedRectangle(cornerRadius: model.failureOpen && failed ? 22 : size.height / 2)
            content
                .background {
                    ZStack {
                        shape.fill(Color.black.opacity(0.55))
                        if failed { shape.fill(Brand.net.opacity(0.2)) }
                    }
                }
                .greenroomGlass(in: shape)
                .overlay { if failed { shape.stroke(Brand.net.opacity(0.7), lineWidth: 1) } }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .opacity(shapeOpacity)
                .offset(y: dropped ? -14 : 0)
        }
    }

    // MARK: Body row

    /// Changes when the row is another kind of thing, so the swap cross-fades.
    private var rowKind: String {
        switch model.content {
        case .none: return "none"
        case .status(let p):
            switch p {
            case .hidden: return "hidden"
            case .working: return "working"
            case .live: return "live"
            case .failed: return "failed"
            }
        case .countdown(let c): return c == .go ? "go" : "countdown"
        case .toast(let t): return "toast"  + t.id.uuidString
        case .prompt(let p): return "prompt" + p.id.uuidString
        }
    }

    // MARK: Body row

    @ViewBuilder
    private var row: some View {
        switch model.content {
        case .none, .status(.hidden):
            Color.clear
        case .countdown(let phase):
            countdownRow(phase)
        case .toast(let toast):
            toastRow(toast)
        case .prompt(let prompt):
            promptRow(prompt)
        case .status(let phase):
            statusRow(phase)
        }
    }

    @ViewBuilder
    private func statusRow(_ phase: NotchPhase) -> some View {
        switch phase {
        case .hidden:
            Color.clear
        case .working(let progress):
            HStack(spacing: 10) {
                mark
                // Swapped outright, never cross-faded: the start work keeps the
                // main thread busy, a cross-fade froze halfway, and the old and
                // new words sat on top of each other (owner, 2026-11-16).
                Text(progress.text)
                    .transaction { $0.animation = nil }
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                NotchRing(progress: progress, reduceMotion: model.reduceMotion,
                          diameter: NotchGeometry.ringDiameter(hasNotch: hasNotch))
                if progress.cancellable {
                    Button { model.onCancelStart?() } label: {
                        Text("Cancel")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Stop starting the meeting")
                    .accessibilityLabel("Cancel starting the meeting")
                }
            }
            .help(progress.detail ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Getting ready. \(progress.text) \(progress.counter)")
        case .live(let recording):
            HStack(spacing: 10) {
                mark
                HStack(spacing: 6) {
                    Circle().fill(recording ? Color.red : Brand.green).frame(width: 8, height: 8)
                    Text(NotchStatusRules.liveText(recording: recording))
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NotchStatusRules.liveText(recording: recording))
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 0) {
                failureLine(failure)
                    .frame(height: NotchGeometry.bodyHeight)
                if model.failureOpen && failure.hasMore {
                    // The whole message, Zoom's own words included. Scrolls
                    // if a long one runs past the island.
                    ScrollView {
                        Text(failure.openedText)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.automatic)
                    .padding(.leading, 23)
                    .padding(.bottom, 12)
                    .transition(.opacity)
                }
            }
            .help(model.failureOpen ? "" : failure.fullText)
        }
    }

    /// Icon, headline, Try again and the cross. The headline and its chevron
    /// open the island to the whole message, and fold it again.
    private func failureLine(_ failure: NotchFailure) -> some View {
        HStack(spacing: 10) {
                Button {
                    guard failure.hasMore else { return }
                    withAnimation(model.reduceMotion ? .easeInOut(duration: 0.2)
                                  : .spring(response: 0.35, dampingFraction: 0.85)) {
                        model.failureOpen.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Brand.net)
                        Text(failure.headline)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Brand.netText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if failure.hasMore {
                            Image(systemName: model.failureOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(failure.headline)
                .accessibilityHint(failure.hasMore ? (model.failureOpen ? "Folds the message" : "Shows the whole message") : "")
                Button { model.onAction?() } label: {
                    Text(failure.actionTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Brand.net, in: Capsule())
                }
                .buttonStyle(.plain)
                Button { model.onDismiss?() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
        }
    }

    // MARK: Countdown, toast, upload prompt

    @ViewBuilder
    private func countdownRow(_ phase: CountdownPhase) -> some View {
        switch phase {
        case .tick(let n):
            HStack(spacing: 12) {
                ZStack {
                    Text("\(n)")
                        .id(n)
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .transition(model.reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                }
                .frame(width: 44, height: 44)
                .animation(model.reduceMotion ? .easeInOut(duration: 0.2)
                           : .spring(response: 0.35, dampingFraction: 0.6), value: n)
                Text("Recording starts")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.onCancelCountdown?() } label: {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop the countdown. Nothing is recorded. (Esc)")
                .accessibilityLabel("Cancel recording")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Recording starts in \(n)")
        case .go:
            HStack(spacing: 8) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Text("Recording")
                    .font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recording")
        }
    }

    private func toastRow(_ toast: IslandToast) -> some View {
        let tint: Color = {
            switch toast.kind {
            case .working, .info: return Color.white.opacity(0.7)
            case .success: return Brand.green
            case .failure: return Brand.net
            }
        }()
        return HStack(spacing: 10) {
            Image(systemName: toast.kind.symbol)
                .font(.system(size: 14))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(toast.kind == .failure ? Brand.netText : Color.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if toast.hasDetail, let detail = toast.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { if toast.hasAction { model.onToastTap?(toast.id) } }
        .help([toast.title, toast.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }

    private func promptRow(_ prompt: IslandPrompt) -> some View {
        // A confirm
        // ends something for other people: red, like Zoom's End.
        let confirm = prompt.style == .confirm
        let request = prompt.style == .request
        let warning = prompt.style == .warning
        let waiting = prompt.style == .waiting
        let hand = prompt.style == .hand
        let tint: Color = confirm ? Color(nsColor: .systemRed) : (hand ? MeetingTheme.hand : (waiting ? Brand.fill : (warning || request ? Brand.net : Brand.green)))
        return HStack(spacing: 12) {
            Image(systemName: confirm ? "phone.down.fill" : (request ? "record.circle" : (warning ? "mic.slash.fill" : (hand ? "hand.raised.fill" : waiting ? "person.crop.circle.badge.clock" : "play.rectangle.fill"))))
                .font(.system(size: confirm ? 22 : 26))
                .foregroundStyle(tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(prompt.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(request ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: request)
                Text(prompt.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(confirm ? 2 : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: confirm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let cancelTitle = prompt.cancelTitle {
                Button { model.onPromptCancel?(prompt.id) } label: {
                    Text(cancelTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
            Button { model.onNotNow?(prompt.id) } label: {
                Text(prompt.dismissTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            if let alsoTitle = prompt.alsoTitle {
                Button { model.onPromptAlso?(prompt.id) } label: {
                    Text(alsoTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button { model.onUpload?(prompt.id) } label: {
                Text(prompt.uploadTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(confirm ? Color.white : Color.black)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(tint, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .help(prompt.help ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(prompt.title) \(prompt.detail)")
    }

    private var mark: some View {
        Image("MenuBarMark")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: 16)
            .foregroundStyle(Color.white)
    }
}

/// The progress ring: the share of steps settled, "3/5" inside, and a quick
/// check-tick whenever a step finishes.
private struct NotchRing: View {
    let progress: NotchProgress
    let reduceMotion: Bool
    var diameter: CGFloat = NotchGeometry.ringDiameter
    @State private var ticking = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 2.5)
            Circle().trim(from: 0, to: progress.fraction)
                .stroke(Brand.fill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            // The tick and the count take turns with no cross-fade, for the
            // same reason as the words: a fade frozen by a busy main thread
            // left "1/3" and the tick drawn over each other.
            Group {
                if ticking {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Brand.fill)
                } else {
                    Text(progress.counter)
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.85))
                        .minimumScaleFactor(0.7)
                }
            }
            .transaction { $0.animation = nil }
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeOut(duration: 0.25), value: progress.fraction)
        .onChange(of: progress.settled) { old, new in
            guard new > old else { return }
            ticking = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                ticking = false
            }
        }
    }
}
