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
    private var mic: SetupMicProbe?
    private var camera: SetupCameraProbe?
    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var screenGrabbing = false

    init(defaults: UserDefaults = .standard, browserBundleID: @escaping () -> String?, log: @escaping (String) -> Void) {
        self.defaults = defaults
        self.browserBundleID = browserBundleID
        self.log = log
    }

    var browserInUse: Bool { browserBundleID() != nil }
    var steps: [SetupPermission] { SetupStepRules.steps(browserInUse: browserInUse) }

    // MARK: State

    func proof(_ step: SetupPermission) -> SetupProof {
        if proven.contains(step) { return .proven }
        if failed.contains(step) { return .failed }
        return .waiting(seconds: proofStart[step].map { now.timeIntervalSince($0) } ?? 0)
    }

    func state(_ step: SetupPermission) -> SetupStepState {
        SetupStepRules.state(flag: flags[step] ?? .notAsked, proof: proof(step))
    }

    // MARK: Entering and leaving

    func begin() {
        refresh()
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
        timer?.invalidate(); timer = nil
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = nil
        stopProbes()
    }

    func enter(_ step: SetupPermission) {
        stopProbes()
        current = step
        level = 0; deviceName = nil; thumbnail = nil; screenPicture = nil; problem = nil
        if step != .notifications { testSent = false }
        // A test notification already sent stays proven; the other proofs run again.
        if !(step == .notifications && testSent) { proven.remove(step) }
        failed.remove(step); proofStart[step] = nil
        refresh()
        startProofIfPossible()
    }

    /// Greenroom came back to the front: the person may have changed a switch.
    private func restartProof() {
        refresh()
        if state(current) != .allowed { proven.remove(current); failed.remove(current); proofStart[current] = nil; stopProbes(); startProofIfPossible() }
    }

    private func tick() {
        now = Date()
        let before = flags[current]
        refresh()
        if flags[current] != before { enter(current); return }
        startProofIfPossible()
        saveFailures()
    }

    // MARK: Flags

    func refresh() {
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
        if let bundle = browserBundleID() {
            let answer = SetupBrowserProbe.answer(bundleID: bundle, ask: false)
            switch answer {
            case .allowed: flags[.browser] = .allowed
            case .denied: flags[.browser] = .denied
            case .notAsked, .notRunning: flags[.browser] = .notAsked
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
        guard flags[current] == .allowed, proofStart[current] == nil else { return }
        if proofStart[current] == nil { proofStart[current] = Date() }
        switch current {
        case .microphone: startMic()
        case .camera: startCamera()
        case .screenRecording: startScreen()
        case .accessibility: break   // AXIsProcessTrusted is the proof; refresh() sets it
        case .notifications: break   // proven by the test notification
        case .browser: startBrowserCheck()
        }
    }

    private func startMic() {
        let probe = SetupMicProbe()
        mic = probe
        probe.onLevel = { [weak self] peak in
            Task { @MainActor in self?.heard(peak: peak) }
        }
        probe.start(uid: "") { [weak self] outcome in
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
            switch state(step) {
            case .allowedNotWorking: set.insert(step)
            case .allowed: set.remove(step)
            default: if step == current, flags[step] != .allowed { set.remove(step) }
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
            defaults.set(SetupPermission.screenRecording.rawValue, forKey: SetupStepRules.resumeKey)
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
                    if granted {
                        Notifier.postIfAlreadyAllowed(title: "Greenroom notifications work", body: "You\u{2019}ll hear about it here if a recording loses sound.")
                        self.testSent = true
                        self.proven.insert(.notifications)
                    }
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

    func openSettings(_ step: SetupPermission) {
        if step == .screenRecording { defaults.set(step.rawValue, forKey: SetupStepRules.resumeKey) }
        if let url = URL(string: SetupStepRules.settingsAddress(step)) { NSWorkspace.shared.open(url) }
    }

    func showThisCopy() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// macOS applies Screen Recording only to a new process: reopen this copy and come back to the step.
    func quitAndReopen() {
        defaults.set(SetupPermission.screenRecording.rawValue, forKey: SetupStepRules.resumeKey)
        defaults.set(true, forKey: "setupScreenReopened")
        let path = Bundle.main.bundleURL.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }

    /// Leaving the Screen Recording step by any road other than a relaunch forgets the resume.
    var screenReopened: Bool { defaults.bool(forKey: "setupScreenReopened") }

    func forgetResumeIfDone() {
        if state(.screenRecording) == .allowed { defaults.removeObject(forKey: SetupStepRules.resumeKey) }
    }
}
