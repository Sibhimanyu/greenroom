//
//  PermissionSetupModel.swift
//  Greenroom
//
//  The live side of the setup guide's permission steps (decisions are SetupStepRules'). One step is
//  "entered" at a time: its proof runs (mic samples, a camera frame, a screen picture) and stops when the
//  person leaves it. The flag is re-read every second and whenever Greenroom becomes active again, so a
//  switch flipped in System Settings is noticed without a click.
//
//  This is the one place that asks for the four required permissions. The first-use requests elsewhere
//  stay as fallbacks. Nothing here starts, joins or touches a meeting, and while a session is up the
//  buttons that would raise a prompt are off.
//
import AppKit
import AVFoundation
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class PermissionSetupModel: ObservableObject {
    @Published private(set) var current: SetupPermission = .microphone
    @Published private(set) var flags: [SetupPermission: PermissionFlag] = [:]
    @Published private(set) var proven: Set<SetupPermission> = []
    @Published private(set) var failed: Set<SetupPermission> = []
    @Published private(set) var proofStart: [SetupPermission: Date] = [:]
    /// Steps left unchecked on purpose because a meeting holds the device (flag only, "Check after the meeting").
    @Published private(set) var deferred: Set<SetupPermission> = []
    /// Steps proven by the running meeting or take rather than by a probe of the guide's own.
    @Published private(set) var provenByRunning: Set<SetupPermission> = []
    @Published private(set) var now = Date()
    /// Mic level 0...1 for the bar, the device's name, a camera thumbnail, a screen picture.
    @Published private(set) var level: Double = 0
    @Published private(set) var deviceName: String?
    @Published private(set) var thumbnail: NSImage?
    @Published private(set) var screenPicture: NSImage?
    /// A specific reason that replaces the generic note ("No microphone found").
    @Published private(set) var problem: String?
    @Published private(set) var testSent = false

    private let defaults: UserDefaults
    private let browserBundleID: () -> String?
    private let log: (String) -> Void
    /// A meeting, a take or the clip buffer holds the devices: the guide opens no second capture then.
    private let busy: () -> Bool
    /// Whether the running session is delivering for a step (mic samples, a camera frame, a screen picture).
    private let runningProof: (SetupPermission) -> Bool
    /// The microphone the recorder uses ("" is the system's input).
    private let micUID: () -> String
    private var lastBrowserPoll: Date?
    /// The model on screen, so the window closing can stop its probes without waiting for the view.
    private(set) static weak var active: PermissionSetupModel?
    private var mic: SetupMicProbe?
    private var camera: SetupCameraProbe?
    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var screenGrabbing = false

    init(defaults: UserDefaults = .standard, browserBundleID: @escaping () -> String?, log: @escaping (String) -> Void,
         busy: @escaping () -> Bool = { false }, runningProof: @escaping (SetupPermission) -> Bool = { _ in false },
         micUID: @escaping () -> String = { "" }) {
        self.defaults = defaults
        self.browserBundleID = browserBundleID
        self.log = log
        self.busy = busy
        self.runningProof = runningProof
        self.micUID = micUID
    }

    deinit {
        // The view or the window may be gone without end() having run: never leave a capture or a timer behind.
        mic?.stop(); camera?.stop()
        if let timer { DispatchQueue.main.async { timer.invalidate() } }
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    var inMeeting: Bool { busy() }
    /// The current step was proven by the running session, not by a probe of the guide's own.
    var currentProvenByRunning: Bool { provenByRunning.contains(current) }

    var browserInUse: Bool { browserBundleID() != nil }
    var steps: [SetupPermission] { SetupStepRules.steps(browserInUse: browserInUse) }

    // MARK: State

    func proof(_ step: SetupPermission) -> SetupProof {
        if proven.contains(step) { return .proven }
        if failed.contains(step) { return .failed }
        if deferred.contains(step) { return .notChecked }
        return .waiting(seconds: proofStart[step].map { now.timeIntervalSince($0) } ?? 0)
    }

    func state(_ step: SetupPermission) -> SetupStepState {
        SetupStepRules.state(step, flag: flags[step] ?? .notAsked, proof: proof(step))
    }

    // MARK: Entering and leaving

    func begin() {
        Self.active = self
        refresh(force: true)
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartProof() }
        }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        enter(current)
    }

    func end() {
        if Self.active === self { Self.active = nil }
        timer?.invalidate(); timer = nil
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = nil
        stopProbes()
    }

    func enter(_ step: SetupPermission) {
        let left = current
        stopProbes()
        // The step being left: a check still pending is forgotten (its timeout must not run on in the
        // background and read as a failure); a proven or really failed step keeps its result.
        if left != step, SetupStepRules.afterLeaving(proven: proven.contains(left), failed: failed.contains(left)) == .resetToFlag {
            proofStart[left] = nil
            deferred.remove(left)
        }
        current = step
        level = 0; deviceName = nil; thumbnail = nil; screenPicture = nil; problem = nil
        if step != .notifications { testSent = false }
        // A test notification already sent stays proven; the other proofs run again.
        if !(step == .notifications && testSent) { proven.remove(step) }
        failed.remove(step); proofStart[step] = nil; deferred.remove(step); provenByRunning.remove(step)
        refresh(force: true)
        startProofIfPossible()
    }

    /// Greenroom came back to the front: the person may have changed a switch.
    private func restartProof() {
        refresh(force: true)
        if state(current) != .allowed {
            proven.remove(current); failed.remove(current); proofStart[current] = nil; deferred.remove(current)
            stopProbes(); startProofIfPossible()
        }
    }

    private func tick() {
        now = Date()
        let before = flags[current]
        refresh()
        if flags[current] != before { enter(current); return }
        if busy(), mic != nil || camera != nil {
            // A meeting started while a probe ran: let the device go at once.
            stopProbes(); proofStart[current] = nil
        }
        startProofIfPossible()
        saveFailures()
    }

    // MARK: Flags

    func refresh(force: Bool = false) {
        flags[.microphone] = Self.avFlag(AVCaptureDevice.authorizationStatus(for: .audio))
        flags[.camera] = Self.avFlag(AVCaptureDevice.authorizationStatus(for: .video))
        flags[.screenRecording] = CGPreflightScreenCaptureAccess() ? .allowed : (asked(.screenRecording) ? .denied : .notAsked)
        flags[.accessibility] = AXIsProcessTrusted() ? .allowed : (asked(.accessibility) ? .denied : .notAsked)
        if flags[.accessibility] == .allowed { proven.insert(.accessibility) } else { proven.remove(.accessibility) }
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            let flag: PermissionFlag
            switch settings.authorizationStatus {
            case .notDetermined: flag = .notAsked
            case .denied: flag = .denied
            default: flag = .allowed
            }
            Task { @MainActor in self?.flags[.notifications] = flag }
        }
        // The Automation answer is a slow call: only on the Browser step, off the main thread, every 2 s at most.
        if let bundle = browserBundleID(),
           SetupStepRules.browserPollDue(current: current, secondsSinceLast: force ? nil : lastBrowserPoll.map { Date().timeIntervalSince($0) }) {
            lastBrowserPoll = Date()
            Task.detached { [weak self] in
                let answer = SetupBrowserProbe.answer(bundleID: bundle, ask: false)
                await MainActor.run {
                    switch answer {
                    case .allowed: self?.flags[.browser] = .allowed
                    case .denied: self?.flags[.browser] = .denied
                    case .notAsked, .notRunning: self?.flags[.browser] = .notAsked
                    }
                }
            }
        }
    }

    private static func avFlag(_ status: AVAuthorizationStatus) -> PermissionFlag {
        switch status {
        case .notDetermined: return .notAsked
        case .denied, .restricted: return .denied
        default: return .allowed
        }
    }

    private func asked(_ step: SetupPermission) -> Bool { defaults.bool(forKey: "setupAsked.\(step.rawValue)") }
    private func markAsked(_ step: SetupPermission) { defaults.set(true, forKey: "setupAsked.\(step.rawValue)") }

    // MARK: Proofs

    private func startProofIfPossible() {
        guard flags[current] == .allowed else { return }
        switch SetupStepRules.proofPlan(current, busy: busy(), runningProof: runningProof(current)) {
        case .useRunningSession:
            proven.insert(current); provenByRunning.insert(current); deferred.remove(current); failed.remove(current)
            return
        case .checkAfterMeeting:
            if !proven.contains(current) { deferred.insert(current) }
            return
        case .runProbe:
            break
        }
        deferred.remove(current)
        if provenByRunning.remove(current) != nil { proven.remove(current) }   // the meeting ended: prove it again for real
        guard proofStart[current] == nil else { return }
        proofStart[current] = Date()
        switch current {
        case .microphone: startMic()
        case .camera: startCamera()
        case .screenRecording: startScreen()
        case .accessibility: break   // AXIsProcessTrusted is the proof; refresh() sets it
        case .notifications: break   // the allowed flag is the whole answer (SetupStepRules.state)
        case .browser: startBrowserCheck()
        }
    }

    private func startMic() {
        let probe = SetupMicProbe()
        mic = probe
        probe.onLevel = { [weak self] peak in
            Task { @MainActor in self?.heard(peak: peak) }
        }
        probe.start(uid: micUID()) { [weak self] outcome in
            Task { @MainActor in
                guard let self, self.mic === probe else { return }
                switch outcome {
                case .running(let name): self.deviceName = name
                case .noDevice: self.problem = "No microphone found. Plug one in, or pick another in System Settings \u{2192} Sound."; self.failed.insert(.microphone)
                case .failed(let why): self.problem = "The microphone would not start (\(why))."; self.failed.insert(.microphone)
                case .denied: break   // the flag will say so
                }
            }
        }
    }

    private func heard(peak: Float) {
        guard current == .microphone else { return }
        let dB = SoundCheckRules.decibels(peak: peak)
        let scaled = dB.isFinite ? max(0, min(1, (dB + 60) / 60)) : 0
        level = max(scaled, level * 0.85)
        proven.insert(.microphone)   // a real buffer arrived
        failed.remove(.microphone)
    }

    private func startCamera() {
        let probe = SetupCameraProbe()
        camera = probe
        probe.onFrame = { [weak self] image in
            Task { @MainActor in
                guard let self, self.camera === probe, self.current == .camera else { return }
                self.thumbnail = image
                self.proven.insert(.camera)
            }
        }
        if let name = probe.start() { deviceName = name } else {
            problem = "No camera found."
            failed.insert(.camera)
        }
    }

    private func startScreen() {
        screenGrabbing = true
        Task { [weak self] in
            let image = await SetupScreenProbe.grab()
            guard let self else { return }
            self.screenGrabbing = false
            guard self.current == .screenRecording else { return }
            if let image {
                self.screenPicture = image
                self.proven.insert(.screenRecording)
                self.failed.remove(.screenRecording)
                self.defaults.removeObject(forKey: SetupStepRules.resumeKey)
                self.defaults.removeObject(forKey: "setupScreenReopened")
                self.log("Setup: Screen Recording works (one real picture).")
            } else {
                self.failed.insert(.screenRecording)   // flag yes, no picture: needs a relaunch or a stale entry
                self.log("Setup: Screen Recording is allowed but no picture came.")
            }
        }
    }

    private func startBrowserCheck() {
        guard let bundle = browserBundleID() else { return }
        Task { [weak self] in
            let failure = await ChromeWindowManager.checkAutomation(bundleID: bundle)
            guard let self, self.current == .browser else { return }
            if failure == nil { self.proven.insert(.browser) } else { self.failed.insert(.browser) }
        }
    }

    private func stopProbes() {
        mic?.stop(); mic = nil
        camera?.stop(); camera = nil
    }

    private func saveFailures() {
        var set = Set((defaults.stringArray(forKey: SetupStepRules.failedProofKey) ?? []).compactMap(SetupStepRules.resume))
        for step in SetupPermission.allCases where SetupStepRules.isRequired(step) {
            switch SetupStepRules.failureChange(isCurrent: step == current, flag: flags[step] ?? .notAsked, state: state(step)) {
            case .record: set.insert(step)
            case .clear: set.remove(step)
            case .keep: break
            }
        }
        defaults.set(set.map(\.rawValue).sorted(), forKey: SetupStepRules.failedProofKey)
    }

    // MARK: Buttons

    func grant(_ step: SetupPermission) {
        switch step {
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in Task { @MainActor in self?.enter(.microphone) } }
        case .camera:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in Task { @MainActor in self?.enter(.camera) } }
        case .screenRecording:
            markAsked(.screenRecording)
            _ = CGRequestScreenCaptureAccess()
            refresh()
        case .accessibility:
            markAsked(.accessibility)
            ZoomWindowManager.promptForAccessibilityPermission()
        case .notifications:
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refresh()
                    if granted { self.sendTest() }
                }
            }
        case .browser:
            guard let bundle = browserBundleID() else { return }
            Task.detached {
                _ = SetupBrowserProbe.answer(bundleID: bundle, ask: true)
                await MainActor.run { [weak self] in self?.enter(.browser) }
            }
        }
    }

    private func sendTest() {
        guard !busy() else { return }
        Notifier.postIfAlreadyAllowed(title: "Greenroom notifications work", body: "You\u{2019}ll hear about it here if a recording loses sound.")
        testSent = true
    }

    func openSettings(_ step: SetupPermission) {
        if let url = URL(string: SetupStepRules.settingsAddress(step)) { NSWorkspace.shared.open(url) }
    }

    func showThisCopy() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// macOS applies Screen Recording only to a new process: reopen this copy and come back to the step.
    /// The reopen is a helper that waits for this process to be gone (AppDelegate starts it once the quit is
    /// really going ahead), so a cancelled quit reopens nothing and only one copy ever opens.
    func quitAndReopen() {
        defaults.set(SetupPermission.screenRecording.rawValue, forKey: SetupStepRules.resumeKey)
        defaults.set(true, forKey: "setupScreenReopened")
        defaults.synchronize()   // the quit may be an _exit
        AppReopen.requested = true
        // A quit that was cancelled leaves nothing behind.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [defaults] in
            guard AppReopen.requested else { return }
            AppReopen.requested = false
            defaults.removeObject(forKey: SetupStepRules.resumeKey)
            defaults.removeObject(forKey: "setupScreenReopened")
        }
        NSApp.terminate(nil)
    }

    /// Leaving the Screen Recording step by any road other than a relaunch forgets the resume.
    var screenReopened: Bool { defaults.bool(forKey: "setupScreenReopened") }

    func forgetResumeIfDone() {
        if state(.screenRecording) == .allowed { defaults.removeObject(forKey: SetupStepRules.resumeKey) }
    }
}

/// A reopen asked for by the guide, carried out when the quit is really happening.
enum AppReopen {
    static var requested = false

    /// From applicationWillTerminate, before the process exits: a helper shell waits for this pid to be gone,
    /// then opens this bundle once.
    static func launchIfRequested() {
        guard requested else { return }
        requested = false
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = SetupStepRules.reopenArguments(pid: ProcessInfo.processInfo.processIdentifier,
                                                           bundlePath: Bundle.main.bundleURL.path)
        try? process.run()
    }
}
