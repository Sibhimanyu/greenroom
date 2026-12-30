//
//  HelperSetupCoordinator.swift
//
//  The one window the helper ever opens: "Allow Greenroom Lab on this Mac", then pairing, then "ready". It is the
//  exception to "nothing on the tester's screen": it opens only while something is still to do, and never during a
//  session (a session closes it). macOS does not let an app grant itself anything, so each row asks in the one way macOS
//  offers: a prompt (camera, microphone) or a prompt plus the right System Settings pane (the other three), then watches.
//  Before a prompt for one of those three, a leftover entry from an earlier build is cleared (`PermissionResetRules`),
//  and a small tile beside System Settings offers the app to drag into the list (`DragTileView`).
//
//  Screen Recording and Input Monitoring are only picked up by a new process. A short-lived child of the helper
//  (`--permission-probe`, same app, so same privacy identity) reads the current answer; when it says yes and this
//  process still says no, the helper restarts itself (its LaunchAgent, or a plain relaunch; the helper bundled in
//  Greenroom Lab asks LaunchServices for a new instance, so macOS counts the permissions as its own, not Lab's).
//
//  The other thing it can show is the card: one permission, when a test needs it and it is missing
//  (`PermissionAsker`, PROTOCOL.md 6.19). That one may come up during a session, in a panel that never takes focus.
//
//  All state lives on the main thread; `permissions` is also readable from the controller's queue. Untested on a real
//  Mac: the prompts, the deep links, the restart.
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
    /// Reopen the window (and carry on "Allow all") after a restart, if it was this recent.
    private static let resumeKey = "setup.resume", resumeWalkKey = "setup.resumeWalk", lastRestartKey = "setup.lastRestart"

    private let lock = NSLock()
    private var reported = HelperPermissions()
    private var changeHandler: ((HelperPermissions) -> Void)?
    private var renameHandler: ((String) -> Void)?
    private var placeHandler: (() -> Void)?
    private var resetHandler: ((SetupPermission) -> Void)?
    private var showingCode = false

    // Main thread.
    private var snapshot = SetupSnapshot()
    private var window: NSWindow?
    private var hosting: NSHostingView<HelperSetupView>?
    private var sessionActive = false
    private var asked: Set<SetupPermission> = []
    /// The camera or microphone whose prompt is up (a refusal there moves "Allow all" on).
    private var prompted: SetupPermission?
    private var timer: Timer?
    private var closeWork: DispatchWorkItem?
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
    private static let cardShownKey = "permission.cardShownAt", promptedKey = "permission.prompted."

    /// The bundled this-Mac helper's arguments, to start itself again with; nil for every other helper.
    private let thisMacArguments: [String]?

    init(thisMacArguments: [String]? = nil) {
        self.thisMacArguments = thisMacArguments
        super.init()
        reported = HelperProbe.current()
        snapshot.permissions = reported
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

    func show() { main { self.request() } }

    @discardableResult
    func ask(_ permissions: [SetupPermission], explicit: Bool) -> [SetupPermission: PermissionAskOutcome] {
        asker.ask(permissions, explicit: explicit)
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

    var cardShownAt: [String: Date] {
        get { UserDefaults.standard.dictionary(forKey: Self.cardShownKey) as? [String: Date] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.cardShownKey) }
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
        if !restarting, !done { cardQueue.removeAll { $0.allowed(snapshot.permissions) } }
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

    func setSessionActive(_ active: Bool) {
        main {
            self.sessionActive = active
            if active { self.closeTile(); self.close(remember: false) }
        }
    }

    func setDevice(name: String, paired: Bool) {
        main {
            self.snapshot.deviceName = name
            self.snapshot.paired = paired
            self.decideStart()
            self.refresh()
        }
    }

    func presentPairing(_ card: PairingCard?) -> Bool {
        lock.lock(); let here = showingCode; lock.unlock()
        main {
            let was = self.snapshot.pairing
            self.snapshot.pairing = card
            self.refresh()
            // A new code: bring the window up where it can be read.
            if card != nil, was?.code != card?.code { self.window?.orderFrontRegardless() }
        }
        return here
    }

    // MARK: Start (main thread)

    /// Called once from main. The window opens when the agent says whether this Mac is paired, or after a few seconds.
    func start() {
        // `grlab setup` speaks to an installed helper only.
        if thisMacArguments == nil {
            DistributedNotificationCenter.default().addObserver(forName: Self.showNotification, object: nil, queue: .main) { [weak self] _ in self?.request() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.decideStart() }
        schedule()
    }

    /// Opens at start when something is left to do (or it just restarted itself). Until the agent has said whether
    /// this Mac is paired, the answer stays open.
    private func decideStart() {
        guard !startDecided, !sessionActive else { return }
        let defaults = UserDefaults.standard
        let resume = (defaults.object(forKey: Self.resumeKey) as? Date).map { Date().timeIntervalSince($0) < 600 } ?? false
        let opens = resume || SetupRules.opensAtStart(snapshot.permissions, paired: snapshot.paired)
        startDecided = opens || snapshot.paired != nil
        guard opens else { return }
        let walk = resume && defaults.bool(forKey: Self.resumeWalkKey)
        defaults.removeObject(forKey: Self.resumeKey)
        open()
        if walk { allowAll() }
    }

    private func request() {
        guard !sessionActive else { return }
        update(with: HelperProbe.current())
        guard SetupRules.opensOnRequest(snapshot.permissions, paired: snapshot.paired) else { return }
        startDecided = true
        open()
    }

    // MARK: Window

    private func open() {
        guard !sessionActive else { return }
        if window == nil {
            snapshot.skippedOptional = false
            asked = []
            let host = NSHostingView(rootView: view())
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = SetupRules.windowTitle
            w.contentView = host
            HelperLook.dress(w)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
            hosting = host
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
        refresh()
        schedule()
        onPairingPlaceChange?()
    }

    private func close(remember: Bool) {
        closeWork?.cancel(); closeWork = nil
        if !remember { UserDefaults.standard.removeObject(forKey: Self.resumeKey) }
        guard let w = window else { return }
        window = nil; hosting = nil
        snapshot.walking = false; snapshot.waiting = nil; snapshot.restarting = false
        w.delegate = nil
        w.orderOut(nil)
        setShowingCode(false)
        schedule()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === tile {
            if let tilePermission { tileDismissed.insert(tilePermission) }          // the tester closed it: stays closed
            closeTile()
            return false
        }
        if sender === card { closeTile(); closeCard(); return false }
        close(remember: false)
        return false
    }

    private func view() -> HelperSetupView {
        HelperSetupView(snapshot: snapshot, actions: SetupActions(
            allow: { [weak self] in self?.askFromRow($0) },
            allowAll: { [weak self] in self?.allowAll() },
            skip: { [weak self] in self?.skip() },
            restart: { [weak self] in self?.restart() },
            rename: { [weak self] name in self?.onRename?(name) }))
    }

    private func setShowingCode(_ here: Bool) {
        lock.lock(); let changed = showingCode != here; showingCode = here; lock.unlock()
        if changed { onPairingPlaceChange?() }
    }

    private func refresh() {
        guard let w = window, let host = hosting else { setShowingCode(false); return }
        host.rootView = view()
        let size = host.fittingSize
        if w.contentLayoutRect.size != size {
            var frame = w.frameRect(forContentRect: CGRect(origin: .zero, size: size))
            frame.origin = CGPoint(x: w.frame.minX, y: w.frame.maxY - frame.height)     // the top edge stays put
            w.setFrame(frame, display: true)
        }
        setShowingCode(snapshot.step == .pair)
        if snapshot.step == .ready {
            if closeWork == nil {
                let work = DispatchWorkItem { [weak self] in self?.close(remember: false) }
                closeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + SetupRules.readySeconds, execute: work)
            }
        } else {
            closeWork?.cancel(); closeWork = nil
        }
    }

    // MARK: Asking

    private func skip() {
        snapshot.skippedOptional = true
        snapshot.walking = false
        snapshot.waiting = nil
        refresh()
    }

    private func askFromRow(_ permission: SetupPermission) {
        snapshot.walking = false
        ask(permission)
    }

    private func allowAll() {
        asked = []
        snapshot.walking = true
        advance()
    }

    private func advance() {
        guard snapshot.walking else { return }
        if let current = snapshot.waiting, !SetupRules.walkMovesOn(from: current, snapshot.permissions, refused: refused(current)) { return }
        guard let next = SetupRules.next(snapshot.permissions, asked: asked) else {
            snapshot.walking = false
            snapshot.waiting = nil
            refresh()
            return
        }
        ask(next)
    }

    private func refused(_ permission: SetupPermission) -> Bool {
        let media: AVMediaType
        switch permission {
        case .camera: media = .video
        case .microphone: media = .audio
        default: return false
        }
        guard prompted == permission else { return false }
        let status = AVCaptureDevice.authorizationStatus(for: media)
        return status == .denied || status == .restricted
    }

    private func ask(_ permission: SetupPermission) {
        asked.insert(permission)
        prompted = nil
        snapshot.waiting = permission
        // macOS may offer "Quit & Reopen" once a switch is on: come back to where we were.
        if permission.needsSwitch { remember() }
        refresh()
        switch permission {
        case .camera, .microphone:
            let media: AVMediaType = permission == .camera ? .video : .audio
            if AVCaptureDevice.authorizationStatus(for: media) == .notDetermined {
                prompted = permission
                NSApp.activate(ignoringOtherApps: true)
                AVCaptureDevice.requestAccess(for: media) { _ in DispatchQueue.main.async { self.tick() } }
            } else {
                remember()
                openSettings(permission)          // refused before: macOS will not ask again
            }
        case .screen, .accessibility, .inputMonitoring:
            systemPrompt(permission) { [weak self] in self?.openSettings(permission) }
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
        guard tile == nil, let wanted = cardQueue.first ?? snapshot.waiting ?? asked, !tileDismissed.contains(wanted),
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
        if snapshot.permissions != now, !snapshot.restarting {
            snapshot.permissions = now
            if let waiting = snapshot.waiting, waiting.allowed(now) { snapshot.waiting = nil; if window != nil { NSApp.activate(ignoringOtherApps: true) } }
            refresh()
        }
        if let shown = tilePermission, shown.allowed(now) { closeTile() }
        if card != nil, !cardDone, let first = cardQueue.first, first.allowed(now) {
            refreshCard(done: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { if self.cardDone { self.refreshCard() } }
        }
        awaiting = awaiting.filter { !$0.allowed(now) }
        advance()
    }

    private func remember() {
        let defaults = UserDefaults.standard
        defaults.set(Date(), forKey: Self.resumeKey)
        defaults.set(snapshot.walking, forKey: Self.resumeWalkKey)
    }

    /// The automatic restart, at most once in two minutes so a disagreement between the two processes cannot loop.
    private func restartOnce(showing fresh: HelperPermissions) {
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: Self.lastRestartKey) as? Date, Date().timeIntervalSince(last) < 120 { return }
        defaults.set(Date(), forKey: Self.lastRestartKey)
        if window != nil || card != nil {
            if window != nil {
                snapshot.permissions = fresh
                snapshot.restarting = true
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
        if window != nil { remember() }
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
