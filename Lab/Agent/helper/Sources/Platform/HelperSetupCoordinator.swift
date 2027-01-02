//
//  HelperSetupCoordinator.swift
//
//  The one window the helper ever opens, and the one-permission card. The window's pages and what leads where are
//  `SetupFlow` (pure); this carries out its effects: macOS's prompts and System Settings panes, the lab requests to
//  the service, the administrator authorisation, the restart. It opens by itself only while something is left to do
//  (and once set up, only when something a test needs is off), and never during a session (a session closes it).
//  Opening Greenroom Lab on the Mac shows it again.
//
//  macOS does not let an app grant itself anything, so each permission is asked in the one way macOS offers: a prompt
//  (camera, microphone) or a prompt plus the right System Settings pane (the other three), then watched. Before a
//  prompt for one of those three, a leftover entry from an earlier build is cleared (`PermissionResetRules`), and a
//  small tile beside System Settings offers the app to drag into the list (`DragTileView`).
//
//  Screen Recording and Input Monitoring are only picked up by a new process. A short-lived child of the helper
//  (`--permission-probe`, same app, so same privacy identity) reads the current answer; when it says yes and this
//  process still says no, the helper restarts itself (its LaunchAgent, or a plain relaunch; the helper bundled in
//  Greenroom Lab asks LaunchServices for a new instance, so macOS counts the permissions as its own, not Lab's).
//
//  The card: one permission, when a test needs it and it is missing (`PermissionAsker`, PROTOCOL.md 6.19). That one
//  may come up during a session, in a panel that never takes focus.
//
//  All state lives on the main thread; `permissions` is also readable from the controller's queue. Untested on a real
//  Mac: the prompts, the deep links, the restart, the password box.
//
import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import SwiftUI

enum HelperProbe {
    /// What this process is allowed to do right now. None of these calls shows a prompt.
    static func current() -> HelperPermissions {
        HelperPermissions(screen: CGPreflightScreenCaptureAccess(),
                          camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                          mic: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                          accessibility: AXIsProcessTrusted(),
                          input: CGPreflightListenEventAccess())
    }

    /// Asks a fresh process of this app; nil when it could not run. Blocking.
    static func fresh() -> HelperPermissions? {
        guard let exe = Bundle.main.executableURL else { return nil }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--permission-probe"]
        let out = Pipe()
        p.standardOutput = out
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try? JSONDecoder().decode(HelperPermissions.self, from: data)
    }
}

/// The LaunchAgent the installer writes (src/config.rs HELPER_LABEL).
enum HelperLaunchJob {
    static let label = "com.sibhimanyu.greenroom.lab.helper"
    static var target: String { "gui/\(getuid())/\(label)" }
    /// launchd sets this to the job's label for the process it started.
    static var startedByLaunchd: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    @discardableResult
    static func launchctl(_ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    static var isLoaded: Bool { launchctl(["print", target]) }
}

final class HelperSetupCoordinator: NSObject, PermissionSetup, PermissionSystem, NSWindowDelegate, @unchecked Sendable {
    static let showNotification = Notification.Name("com.sibhimanyu.greenroom.lab.setup.show")
    /// Reopen the window where it was after a restart, if it was this recent.
    private static let resumeKey = "setup.resume", resumeAfterKey = "setup.resumeAfter", lastRestartKey = "setup.lastRestart"
    private static let doneKey = "setup.done", laterKey = "setup.later", namedKey = "setup.named", askedKey = "setup.asked"

    private let lock = NSLock()
    private var reported = HelperPermissions()
    private var changeHandler: ((HelperPermissions) -> Void)?
    private var renameHandler: ((String) -> Void)?
    private var placeHandler: (() -> Void)?
    private var resetHandler: ((SetupPermission) -> Void)?
    private var labHandler: ((HelperLabRequest) -> Void)?

    // Main thread.
    private var flow = SetupFlow()
    /// Kept while the service asks for the password on it.
    private var authorization: HelperAuthorization?
    private var window: NSWindow?
    private var hosting: NSHostingView<HelperSetupView>?
    private var sessionActive = false
    private var timer: Timer?
    private var probing = false
    private var ticks = 0
    private var startDecided = false
    private var card: NSPanel?
    private var cardQueue: [SetupPermission] = []
    /// Asked for and still missing: what a grant is worth a restart for, even during a session.
    private var awaiting: Set<SetupPermission> = []
    /// Until then the helper looks often even with nothing on screen, so a switch turned on is reported at once.
    private var watchUntil = Date.distantPast
    private var cardDone = false
    /// The old entry: what waits for the prompt, what waits for the service, and when it was last cleared.
    private var resetting: [SetupPermission: [() -> Void]] = [:]
    private var awaitingService: Set<SetupPermission> = []
    private var lastReset: [SetupPermission: Date] = [:]
    private var tile: NSPanel?
    private var tilePermission: SetupPermission?
    private var tileDismissed: Set<SetupPermission> = []
    private lazy var asker = PermissionAsker(system: self)
    private let questions = HelperQuestions()
    private static let promptedKey = "permission.prompted."

    /// The bundled this-Mac helper's arguments, to start itself again with; nil for every other helper.
    private let thisMacArguments: [String]?

    init(thisMacArguments: [String]? = nil) {
        self.thisMacArguments = thisMacArguments
        super.init()
        reported = HelperProbe.current()
        flow.thisMac = thisMacArguments != nil
        flow.facts.permissions = reported
        flow.facts.denied = Self.denied()
        flow.memory = Self.storedMemory()
    }

    private static func storedMemory() -> SetupMemory {
        let d = UserDefaults.standard
        return SetupMemory(done: d.bool(forKey: doneKey), later: d.bool(forKey: laterKey), named: d.bool(forKey: namedKey), asked: d.bool(forKey: askedKey))
    }

    /// The camera and microphone macOS will not ask about again.
    private static func denied() -> Set<SetupPermission> {
        var out: Set<SetupPermission> = []
        for (permission, media) in [(SetupPermission.camera, AVMediaType.video), (.microphone, .audio)] {
            let status = AVCaptureDevice.authorizationStatus(for: media)
            if status == .denied || status == .restricted { out.insert(permission) }
        }
        return out
    }

    // MARK: PermissionSetup (any thread)

    var permissions: HelperPermissions { lock.lock(); defer { lock.unlock() }; return reported }

    var onPermissionsChange: ((HelperPermissions) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return changeHandler }
        set { lock.lock(); changeHandler = newValue; lock.unlock() }
    }
    var onRename: ((String) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return renameHandler }
        set { lock.lock(); renameHandler = newValue; lock.unlock() }
    }
    var onPairingPlaceChange: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return placeHandler }
        set { lock.lock(); placeHandler = newValue; lock.unlock() }
    }

    var onLabRequest: ((HelperLabRequest) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return labHandler }
        set { lock.lock(); labHandler = newValue; lock.unlock() }
    }
    var watchesLab: Bool { thisMacArguments == nil }

    func labNews(_ news: HelperLabNews) {
        main {
            if ["joined", "left", "failed", "declined", "expired"].contains(news.event) { self.authorization = nil }
            self.run(self.flow.news(news))
            self.decideStart()
        }
    }

    var onPermissionReset: ((SetupPermission) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return resetHandler }
        set { lock.lock(); resetHandler = newValue; lock.unlock() }
    }
    func permissionResetDone(_ permission: SetupPermission, ok: Bool) {
        main {
            guard self.awaitingService.remove(permission) != nil else { return }
            if ok { self.promptNow(permission) } else { self.resetHere(permission) }
        }
    }

    /// The control room or `grlab setup` asked.
    func show() { main { self.request(.agent) } }
    /// A person opened Greenroom Lab on this Mac.
    func openedByPerson() { main { self.request(.person) } }

    @discardableResult
    func ask(_ permissions: [SetupPermission]) -> [SetupPermission: PermissionAskOutcome] {
        asker.ask(permissions)
    }

    // MARK: PermissionSystem (any thread)

    func state(of permission: SetupPermission) -> PermissionState {
        switch permission {
        case .camera, .microphone:
            switch AVCaptureDevice.authorizationStatus(for: permission == .camera ? .video : .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .screen, .accessibility, .inputMonitoring:
            if permission.allowed(HelperProbe.current()) { return .granted }
            // macOS does not say "never asked" for these: remember that this helper has.
            return UserDefaults.standard.bool(forKey: Self.promptedKey + permission.rawValue) ? .denied : .notDetermined
        }
    }

    func prompt(_ permission: SetupPermission) {
        main {
            self.awaiting.insert(permission)
            self.systemPrompt(permission)
        }
    }

    /// macOS's own prompt, then `done`. For a switch permission that is still missing, the old entry goes first: macOS
    /// prompts once per entry, and one made for an earlier build can look switched on without counting.
    private func systemPrompt(_ permission: SetupPermission, then done: @escaping () -> Void = {}) {
        watchUntil = Date().addingTimeInterval(600)
        tileDismissed.remove(permission)
        guard permission.needsSwitch else {
            AVCaptureDevice.requestAccess(for: permission == .camera ? .video : .audio) { _ in DispatchQueue.main.async { self.tick() } }
            done()
            return
        }
        UserDefaults.standard.set(true, forKey: Self.promptedKey + permission.rawValue)
        if resetting[permission] != nil { resetting[permission]?.append(done); return }
        resetting[permission] = [done]
        schedule()
        DispatchQueue.global(qos: .userInitiated).async {
            let fresh = HelperProbe.fresh()
            DispatchQueue.main.async {
                let now = Date()
                guard PermissionResetRules.shouldReset(permission, here: HelperProbe.current(), fresh: fresh,
                                                       lastReset: self.lastReset[permission], now: now) else {
                    self.promptNow(permission)
                    return
                }
                self.lastReset[permission] = now
                self.awaitingService.insert(permission)
                self.onPermissionReset?(permission)          // the service runs tccutil as root
                DispatchQueue.main.asyncAfter(deadline: .now() + PermissionResetRules.serviceWait) {
                    if self.awaitingService.remove(permission) != nil { self.resetHere(permission) }
                }
            }
        }
    }

    /// The service did not: the same `tccutil` as the logged-in user.
    private func resetHere(_ permission: SetupPermission) {
        guard let id = Bundle.main.bundleIdentifier, let arguments = PermissionResetRules.arguments(permission, bundleID: id) else {
            promptNow(permission)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil { p.waitUntilExit() }
            DispatchQueue.main.async { self.promptNow(permission) }
        }
    }

    private func promptNow(_ permission: SetupPermission) {
        switch permission {
        case .camera, .microphone:
            break
        case .screen:
            CGRequestScreenCaptureAccess()
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)     // kAXTrustedCheckOptionPrompt
        case .inputMonitoring:
            CGRequestListenEventAccess()
        }
        resetting.removeValue(forKey: permission)?.forEach { $0() }
    }

    // MARK: The card (main thread)

    func showCard(_ permissions: [SetupPermission]) {
        main {
            self.update(with: HelperProbe.current())          // the card is drawn from what is true now
            self.awaiting.formUnion(permissions)
            self.cardQueue = permissions + self.cardQueue.filter { !permissions.contains($0) }
            self.refreshCard()
            self.card?.orderFrontRegardless()
            self.schedule()
        }
    }

    private func refreshCard(restarting: Bool = false, done: Bool = false) {
        cardDone = done
        if !restarting, !done { cardQueue.removeAll { $0.allowed(permissions) } }
        guard let permission = cardQueue.first else { closeCard(); return }
        let view = PermissionCardView(permission: permission, restarting: restarting, done: done,
                                      open: { [weak self] in self?.openSettings(permission) },
                                      restart: { [weak self] in self?.restart() },
                                      later: { [weak self] in self?.closeTile(); self?.cardQueue.removeFirst(); self?.refreshCard() })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        if let panel = card {
            var frame = panel.frameRect(forContentRect: CGRect(origin: .zero, size: size))
            frame.origin = CGPoint(x: panel.frame.minX, y: panel.frame.maxY - frame.height)
            panel.contentView = host
            panel.setFrame(frame, display: true)
        } else {
            // Non-activating: whatever the tester is typing into keeps the keyboard.
            let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = SetupRules.windowTitle
            panel.contentView = host
            HelperLook.dress(panel)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.delegate = self
            panel.center()
            card = panel
            panel.orderFrontRegardless()
        }
    }

    private func closeCard() {
        cardQueue = []
        cardDone = false
        guard let panel = card else { return }
        card = nil
        panel.delegate = nil
        panel.orderOut(nil)
        schedule()
    }

    /// Closed and kept closed while a test runs; afterwards it opens if the laptop still misses something.
    func setSessionActive(_ active: Bool) {
        main {
            let ended = self.sessionActive && !active
            self.sessionActive = active
            self.flow.inSession = active
            if active { self.closeTile(); self.run(self.flow.close()) }
            guard ended else { return }
            // A moment later: a `capture.start` that replaces a session stops the old one first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                guard !self.sessionActive else { return }
                self.startDecided = true
                self.update(with: HelperProbe.current())
                self.run(self.flow.open(.sessionOver))
            }
        }
    }

    func setDevice(name: String, paired: Bool) {
        main {
            var facts = self.flow.facts
            facts.deviceName = name
            facts.paired = paired
            self.run(self.flow.update(facts))
            self.decideStart()
        }
    }

    /// A pairing code has its own card on the screen: the window has no step for it.
    func presentPairing(_ card: PairingCard?) -> Bool { false }

    // MARK: Start (main thread)

    /// Called once from main. The window opens when enough is known (the service says the lab and the pairing), or
    /// after a few seconds with what there is.
    func start() {
        // `grlab setup` and the Greenroom Lab opener speak to an installed helper only.
        if thisMacArguments == nil {
            DistributedNotificationCenter.default().addObserver(forName: Self.showNotification, object: nil, queue: .main) { [weak self] _ in self?.request(.person) }
        }
        DispatchQueue.main.async { self.resume() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.decideStart(force: true) }
        schedule()
    }

    /// Straight back to where it was, when the helper restarted itself.
    private func resume() {
        let defaults = UserDefaults.standard
        let recent = (defaults.object(forKey: Self.resumeKey) as? Date).map { Date().timeIntervalSince($0) < 600 } ?? false
        let after = defaults.string(forKey: Self.resumeAfterKey).flatMap(SetupPermission.init(rawValue:))
        defaults.removeObject(forKey: Self.resumeKey)
        guard recent, !startDecided, !sessionActive else { return }
        startDecided = true
        run(flow.open(.resumed(after)))
    }

    private func decideStart(force: Bool = false) {
        guard !startDecided, !sessionActive, force || flow.canDecide else { return }
        startDecided = true
        run(flow.open(.start))
    }

    private func request(_ why: SetupOpening) {
        guard !sessionActive else { return }
        update(with: HelperProbe.current())
        startDecided = true
        run(flow.open(why))
        if window != nil, why == .person {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: Window

    private func run(_ effects: [SetupEffect]) {
        for effect in effects {
            switch effect {
            case .prompt(let permission): promptMedia(permission)
            case .askQuestions: questions.ask { [weak self] in self.map { $0.run($0.flow.questionsAnswered()) } }
            case .openSettings(let permission): askFor(permission)
            case .restart: restart()
            case .rename(let name): onRename?(name)
            case .askCode: onLabRequest?(.join)
            case .checkCode: onLabRequest?(.check)
            case .cancelJoin: onLabRequest?(.cancel)
            case .decline: onLabRequest?(.confirm(yes: false, auth: nil))
            case .confirmJoin: authorise { .confirm(yes: true, auth: $0) }
            case .confirmLeave: authorise { .leave(auth: $0) }
            case .close: closeWindow()
            }
        }
        refresh()
    }

    /// A new authorisation for the service to ask the password on. The helper must be in front, so the box is.
    private func authorise(_ request: (String) -> HelperLabRequest) {
        authorization = HelperAuthorization()
        guard let form = authorization?.externalForm else { return }
        NSApp.activate(ignoringOtherApps: true)
        onLabRequest?(request(form))
    }

    private func closeWindow() {
        UserDefaults.standard.removeObject(forKey: Self.resumeKey)
        closeTile()
        guard let w = window else { return }
        window = nil; hosting = nil
        w.delegate = nil
        w.orderOut(nil)
        schedule()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === tile {
            if let tilePermission { tileDismissed.insert(tilePermission) }          // the tester closed it: stays closed
            closeTile()
            return false
        }
        if sender === card { closeTile(); closeCard(); return false }
        run(flow.close())
        return false
    }

    private func view() -> HelperSetupView {
        HelperSetupView(flow: flow, press: { [weak self] press in
            guard let self else { return }
            self.run(self.flow.press(press))
        })
    }

    /// The window follows the flow: opened when there is a page, closed when there is none.
    private func refresh() {
        keep()
        guard flow.page != nil, !sessionActive else { return }
        if let host = hosting {
            host.rootView = view()
            return
        }
        let host = NSHostingView(rootView: view())
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: HelperSetupView.width, height: HelperSetupView.height),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = SetupRules.windowTitle
        w.contentView = host
        HelperLook.dress(w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
        hosting = host
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        schedule()
    }

    private func keep() {
        let defaults = UserDefaults.standard
        defaults.set(flow.memory.done, forKey: Self.doneKey)
        defaults.set(flow.memory.later, forKey: Self.laterKey)
        defaults.set(flow.memory.named, forKey: Self.namedKey)
        defaults.set(flow.memory.asked, forKey: Self.askedKey)
        // macOS may offer "Quit & Reopen" once a switch is on: come back to where we were.
        switch flow.page {
        case .permission(let p) where p.needsSwitch: remember(p)
        case .lost(let p) where p.needsSwitch: remember(p)
        default: break
        }
    }

    // MARK: Asking

    private func promptMedia(_ permission: SetupPermission) {
        let media: AVMediaType = permission == .camera ? .video : .audio
        guard AVCaptureDevice.authorizationStatus(for: media) == .notDetermined else {
            DispatchQueue.main.async { self.tick() }          // refused before: the flow hears it and says so
            return
        }
        watchUntil = Date().addingTimeInterval(600)
        NSApp.activate(ignoringOtherApps: true)
        AVCaptureDevice.requestAccess(for: media) { _ in DispatchQueue.main.async { self.tick() } }
    }

    /// "Open Settings": macOS's own prompt where there is one, then the pane.
    private func askFor(_ permission: SetupPermission) {
        if permission.needsSwitch {
            remember(permission)
            systemPrompt(permission) { [weak self] in self?.openSettings(permission) }
        } else if state(of: permission) == .notDetermined {
            promptMedia(permission)          // Settings does not list the helper before macOS has asked
        } else {
            openSettings(permission)
        }
    }

    private func openSettings(_ permission: SetupPermission) {
        guard let url = URL(string: permission.settingsURL) else { return }
        watchUntil = Date().addingTimeInterval(600)
        tileDismissed.remove(permission)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NSWorkspace.shared.open(url)
            self.showTile(permission)
        }
    }

    // MARK: The drag tile (main thread)

    private static let settingsBundleID = "com.apple.systempreferences"

    /// Beside System Settings while one of its app lists is what the tester has to change. Never takes focus.
    private func showTile(_ permission: SetupPermission) {
        guard DragTileRules.offered(for: permission), !permission.allowed(HelperProbe.current()) else { return }
        if tile == nil {
            let host = NSHostingView(rootView: DragTileView(app: Bundle.main.bundleURL))
            let panel = NSPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled, .closable, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = SetupRules.windowTitle
            panel.contentView = host
            HelperLook.dress(panel)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.delegate = self
            tile = panel
        }
        tilePermission = permission
        placeTile()
        tile?.orderFrontRegardless()
        // The card sits in the middle of the screen, over the list: move it to the top right corner.
        if let card, let screen = NSScreen.main?.visibleFrame {
            card.setFrameOrigin(CGPoint(x: screen.maxX - card.frame.width - DragTileRules.gap, y: screen.maxY - card.frame.height - DragTileRules.gap))
        }
        schedule()
        // Settings takes a moment to put its window up.
        for delay in [1.0, 2.5] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.placeTile() } }
    }

    private func placeTile() {
        guard let tile, let main = NSScreen.screens.first else { return }
        let settings = Self.settingsWindow().map { DragTileRules.appKitRect(fromWindowList: $0, mainScreenHeight: main.frame.height) }
        let screen = NSScreen.screens.first { settings.map($0.frame.intersects) ?? false } ?? NSScreen.main ?? main
        tile.setFrameOrigin(DragTileRules.origin(size: tile.frame.size, settings: settings, screen: screen.visibleFrame))
    }

    /// The System Settings window's frame, as the window list counts it. Owner and bounds need no permission.
    private static func settingsWindow() -> CGRect? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID).map(\.processIdentifier))
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid), info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 300 else { continue }
            return rect
        }
        return nil
    }

    private func closeTile() {
        guard let panel = tile else { return }
        tile = nil
        tilePermission = nil
        panel.delegate = nil
        panel.orderOut(nil)
        schedule()
    }

    /// The tester got to System Settings another way (macOS's own prompt has a button too): offer the tile there.
    private func offerTile() {
        let asked = Date() < watchUntil ? SetupPermission.allCases.first { awaiting.contains($0) && DragTileRules.offered(for: $0) } : nil
        let onPage: SetupPermission? = switch flow.page {
        case .permission(let p), .lost(let p): p
        default: nil
        }
        guard tile == nil, let wanted = cardQueue.first ?? onPage ?? asked, !tileDismissed.contains(wanted),
              resetting[wanted] == nil, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsBundleID else { return }
        showTile(wanted)
    }

    // MARK: Watching

    private var onScreen: Bool { window != nil || card != nil || tile != nil }

    /// Every second while something is on screen, every two for a while after asking, else every ten.
    private func schedule() {
        let every: TimeInterval = onScreen ? 1 : (!awaiting.isEmpty && Date() < watchUntil ? 2 : 10)
        if timer?.timeInterval == every { return }
        timer?.invalidate()
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        ticks += 1
        let now = HelperProbe.current()
        update(with: now)
        if window != nil { run(flow.tick()) }
        offerTile()
        schedule()
        // A grant this process cannot see yet: ask a fresh one (every other second while something is on screen).
        let missing = SetupPermission.allCases.filter { !$0.allowed(now) && ($0.needsSwitch || awaiting.contains($0)) }
        let every = onScreen ? 2 : (timer?.timeInterval == 2 ? 5 : 1)          // a probe is a new process: about every 10 s unseen
        guard !probing, !missing.isEmpty, !sessionActive || !awaiting.isEmpty, ticks % every == 0 else { return }
        probing = true
        DispatchQueue.global(qos: .utility).async {
            let fresh = HelperProbe.fresh()
            DispatchQueue.main.async {
                self.probing = false
                guard let fresh else { return }
                if let shown = self.tilePermission, shown.allowed(fresh) { self.closeTile() }
                let here = HelperProbe.current()
                let gained = SetupPermission.allCases.filter { $0.allowed(fresh) && !$0.allowed(here) }
                if !PermissionAskRules.restartsFor(gained, inSession: self.sessionActive, awaiting: self.awaiting).isEmpty { self.restartOnce(showing: fresh) }
            }
        }
    }

    private func update(with now: HelperPermissions) {
        lock.lock()
        let changed = reported != now
        reported = now
        let handler = changeHandler
        lock.unlock()
        if changed { handler?(now) }
        var facts = flow.facts
        facts.permissions = now
        facts.denied = Self.denied()
        if facts != flow.facts, !flow.restarting, !sessionActive {
            let had = window != nil
            run(flow.update(facts))
            if had, window != nil { NSApp.activate(ignoringOtherApps: true) }
        }
        if let shown = tilePermission, shown.allowed(now) { closeTile() }
        if card != nil, !cardDone, let first = cardQueue.first, first.allowed(now) {
            refreshCard(done: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if self.cardDone { self.refreshCard() } }
        }
        awaiting = awaiting.filter { !$0.allowed(now) }
    }

    private func remember(_ permission: SetupPermission?) {
        let defaults = UserDefaults.standard
        defaults.set(Date(), forKey: Self.resumeKey)
        if let permission { defaults.set(permission.rawValue, forKey: Self.resumeAfterKey) }
    }

    /// The automatic restart, at most once in two minutes so a disagreement between the two processes cannot loop.
    private func restartOnce(showing fresh: HelperPermissions) {
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: Self.lastRestartKey) as? Date, Date().timeIntervalSince(last) < 120 { return }
        defaults.set(Date(), forKey: Self.lastRestartKey)
        if window != nil || card != nil {
            if window != nil {
                flow.restarting = true
                refresh()
            }
            if card != nil { refreshCard(restarting: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.restart() }
        } else {
            restart()
        }
    }

    private func restart() {
        // During a session only for something this Mac was just asked for; the service sends `capture.start` again.
        guard !sessionActive || !awaiting.isEmpty else { return }
        if window != nil { remember(nil) }
        UserDefaults.standard.synchronize()
        if let thisMacArguments {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.arguments = thisMacArguments
            // Stay up if it could not be started: a helper that cannot see a new grant is better than none.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
                if error == nil { exit(0) }
            }
            return
        }
        if HelperLaunchJob.startedByLaunchd, HelperLaunchJob.launchctl(["kickstart", "-k", HelperLaunchJob.target]) { return }
        if let exe = Bundle.main.executableURL, !HelperLaunchJob.startedByLaunchd {
            let p = Process()
            p.executableURL = exe
            p.arguments = Array(CommandLine.arguments.dropFirst())
            try? p.run()
        }
        exit(0)          // the LaunchAgent's KeepAlive starts it again
    }

    private func main(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
