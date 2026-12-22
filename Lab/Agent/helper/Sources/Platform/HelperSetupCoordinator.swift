//
//  HelperSetupCoordinator.swift
//
//  The one window the helper ever opens: "Allow Greenroom Lab on this Mac", then pairing, then "ready". It is the
//  exception to "nothing on the tester's screen": it opens only while something is still to do, and never during a
//  session (a session closes it). macOS does not let an app grant itself anything, so each row asks in the one way macOS
//  offers: a prompt (camera, microphone) or a prompt plus the right System Settings pane (the other three), then watches.
//
//  Screen Recording and Input Monitoring are only picked up by a new process. A short-lived child of the helper
//  (`--permission-probe`, same app, so same privacy identity) reads the current answer; when it says yes and this
//  process still says no, the helper restarts itself (its LaunchAgent, or a plain relaunch).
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
    private lazy var asker = PermissionAsker(system: self)
    private static let cardShownKey = "permission.cardShownAt", promptedKey = "permission.prompted."

    override init() {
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

    private func systemPrompt(_ permission: SetupPermission) {
        if permission.needsSwitch { UserDefaults.standard.set(true, forKey: Self.promptedKey + permission.rawValue) }
        switch permission {
        case .camera, .microphone:
            AVCaptureDevice.requestAccess(for: permission == .camera ? .video : .audio) { _ in DispatchQueue.main.async { self.tick() } }
        case .screen:
            CGRequestScreenCaptureAccess()
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)     // kAXTrustedCheckOptionPrompt
        case .inputMonitoring:
            CGRequestListenEventAccess()
        }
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

    private func refreshCard(restarting: Bool = false) {
        if !restarting { cardQueue.removeAll { $0.allowed(snapshot.permissions) } }
        guard let permission = cardQueue.first else { closeCard(); return }
        let view = PermissionCardView(permission: permission, restarting: restarting,
                                      open: { [weak self] in self?.openSettings(permission) },
                                      restart: { [weak self] in self?.restart() },
                                      later: { [weak self] in self?.cardQueue.removeFirst(); self?.refreshCard() })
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
        guard let panel = card else { return }
        card = nil
        panel.delegate = nil
        panel.orderOut(nil)
        schedule()
    }

    func setSessionActive(_ active: Bool) {
        main {
            self.sessionActive = active
            if active { self.close(remember: false) }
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
        DistributedNotificationCenter.default().addObserver(forName: Self.showNotification, object: nil, queue: .main) { [weak self] _ in self?.request() }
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
        if sender === card { closeCard(); return false }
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
            systemPrompt(permission)
            openSettings(permission)
        }
    }

    private func openSettings(_ permission: SetupPermission) {
        guard let url = URL(string: permission.settingsURL) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSWorkspace.shared.open(url) }
    }

    // MARK: Watching

    /// Every second while the window is open, every ten while it is closed.
    private func schedule() {
        let every: TimeInterval = window == nil && card == nil ? 10 : 1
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
        // A grant this process cannot see yet: ask a fresh one (every other second while something is on screen).
        let missing = SetupPermission.allCases.filter { !$0.allowed(now) && ($0.needsSwitch || awaiting.contains($0)) }
        guard !probing, !missing.isEmpty, !sessionActive || !awaiting.isEmpty, (window == nil && card == nil) || ticks % 2 == 0 else { return }
        probing = true
        DispatchQueue.global(qos: .utility).async {
            let fresh = HelperProbe.fresh()
            DispatchQueue.main.async {
                self.probing = false
                guard let fresh else { return }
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
        if card != nil, let first = cardQueue.first, first.allowed(now) { refreshCard() }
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
