//
//  CoordinatorController+SoundCheck.swift
//  Greenroom
//
//  The honest microphone status and the warnings that come from it. The rules are
//  SoundCheckRules.swift's (pure, tested); the recorder measures sample arrival and level
//  (SessionRecorder.micFlow); this file reads both once a second.
//
//  It never touches how a meeting starts: nothing here blocks or delays joining or starting.
//  It only reads, shows a warning on the island, and (when Greenroom is behind other apps and
//  notifications were already allowed) posts one notification.
//
//  Where it shows:
//   - Home's and the menu bar's Mic pill (`soundVerdict`, `SoundCheckRules.pillProblem`).
//   - The island, while a take runs or a meeting is live (a toast you can click to fix).
//   - Record mode: a real pre-check. The microphone opens when the countdown begins; if no sound has
//     arrived when it ends (or within `preCheckWait` of opening), the island holds the take and
//     asks "Fix" (cancels the start) or "Record anyway". The island's start status steps aside for it.
//
import AppKit
import AVFoundation
import Foundation

extension CoordinatorController {

    // MARK: Reading

    static func currentMicPermission() -> MicPermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        default: return .authorized
        }
    }

    /// The verdict for right now. `noSamplesAfter` is shorter for the Record-mode check.
    func currentSoundVerdict(noSamplesAfter: TimeInterval = SoundCheckRules.midTakeNoSamples) -> SoundVerdict {
        let flow = recorder?.micFlow()
        // While the mic reopens there is no reading and no verdict: the last one holds.
        return SoundCheckRules.heldVerdict(previous: soundVerdict, input: SoundInput(
            permission: Self.currentMicPermission(), micState: micState,
            secondsWithoutSamples: flow?.secondsWithoutSamples, secondsQuiet: flow?.secondsQuiet,
            noSamplesAfter: noSamplesAfter))
    }

    // MARK: The ticker

    /// Once, at init. A one-second timer that only reads and publishes on change.
    func startSoundCheck() {
        guard soundTimer == nil else { return }
        pruneSetupFailures(atLaunch: true)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.soundTick() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        soundTimer = timer
    }

    private func soundTick() {
        stateWatchTick()   // R30: shares ending under a recording (CoordinatorController+StateAudit.swift)
        pruneSetupFailures()
        pictureTick()
        let verdict = currentSoundVerdict()
        if verdict != soundVerdict {
            log(Self.soundLogLine(verdict))   // once per change
            soundVerdict = verdict
        }
        releaseLevelProbeIfUnread()
        let band = recorder?.micFlow()?.levelDB.map { Self.levelBand($0) }
        if band != micLevelBand { micLevelBand = band }

        let now = Date()
        let live = isRecording || (phase.stageLive && sessionMode == .meeting)
        if live { if soundLiveSince == nil { soundLiveSince = now } } else { if soundLiveSince != nil { recordPrompt.liveEnded() }; soundLiveSince = nil }
        let active = SoundCheckRules.warningActive(
            takeRunning: isRecording, meetingLive: live,
            secondsLive: soundLiveSince.map { now.timeIntervalSince($0) } ?? 0,
            recorderNeedsMic: recorder?.needsMic ?? false, promptShown: recordPrompt.silencing)
        applyWarning(soundGate.feed(verdict, now: ProcessInfo.processInfo.systemUptime, active: active), verdict: verdict)
    }

    static func levelBand(_ dB: Double) -> Int {
        guard dB.isFinite else { return 7 }
        return min(7, max(0, Int((-dB / 10).rounded(.down))))
    }

    static func soundLogLine(_ verdict: SoundVerdict) -> String {
        switch verdict {
        case .ready: return "Microphone check: ready."
        case .notAskedYet: return "Microphone check: Greenroom has not asked for the microphone yet."
        case .permissionOff: return "Microphone check: microphone permission is off for Greenroom."
        case .noDevice: return "Microphone check: no microphone found."
        case .notSendingSound: return "Microphone check: the microphone is open but sends no sound."
        case .silent: return "Microphone check: sound arrives but has been silent for a long while."
        case .failed(let why): return "Microphone check: the microphone would not start (\(why))."
        }
    }

    // MARK: Warnings

    private func applyWarning(_ action: SoundWarningGate.Action, verdict: SoundVerdict) {
        switch action {
        case .none:
            break
        case .clear:
            removeSoundToast()
        case .show(let shown):
            removeSoundToast()
            guard let words = SoundCheckRules.warningWords(shown) else { return }
            let toast = IslandToast(title: words.title, detail: words.detail, kind: .failure, duration: nil, hasAction: true)
            soundToastID = toast.id
            NotchStatusController.shared.showToast(toast) { [weak self] in
                self?.soundToastID = nil
                self?.fixMicrophone(for: shown)
            }
            log("Warning: \(words.title). \(words.detail).")
            if !NSApp.isActive, let note = SoundCheckRules.notificationWords(shown) {
                // Never asks for notification permission: a prompt mid-meeting is the worst moment.
                Notifier.postIfAlreadyAllowed(title: note.title, body: note.body)
            }
        case .showSoft:
            guard let words = SoundCheckRules.warningWords(.silent) else { return }
            ToastController.show(words.title, detail: words.detail, kind: .info, dismissAfter: 10)
            log("Warning: \(words.title). \(words.detail).")
        }
    }

    private func removeSoundToast() {
        guard let id = soundToastID else { return }
        soundToastID = nil
        NotchStatusController.shared.removeToast(id)
    }

    // MARK: Setting the microphone up

    /// The one place "Set up" / "Fix" for the microphone goes (Home's pill, the menu bar, the island).
    /// What the setup guide can fix (never asked, turned off, no sound from an allowed mic) opens the guide on
    /// its Microphone step; a missing or broken device is macOS's Sound pane.
    func fixMicrophone(for verdict: SoundVerdict? = nil) {
        let verdict = verdict ?? soundVerdict
        switch verdict {
        case .notAskedYet, .permissionOff, .notSendingSound:
            // Rooms never bring up the setup guide: macOS's own page for what is wrong.
            if RoomsSurface.isOn {
                Self.openSystemSettings(verdict == .notSendingSound
                    ? "x-apple.systempreferences:com.apple.Sound-Settings.extension"
                    : "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            } else {
                openSetup(at: .microphone)
            }
        case .noDevice, .failed, .silent, .ready:
            // Which input Greenroom's microphone follows is set in Settings; macOS's own input list is where a dead one shows.
            Self.openSystemSettings("x-apple.systempreferences:com.apple.Sound-Settings.extension")
        }
    }

    /// Opens the setup guide on a permission step (camera, screen and accessibility fixes go here too).
    func openSetup(at step: SetupPermission?) {
        setupGuideSpot = step
        presentOnboarding()
    }

    /// The browser Greenroom's active layout arranges, when there is one (the guide's Browser step exists
    /// only then). The built-in browser needs no permission.
    var browserBundleInUse: String? {
        guard let id = workspaceInUse?.firstAppBundleID,
              AppCatalog.isBrowser(id), !AppCatalog.isBuiltInBrowser(id) else { return nil }
        return id
    }

    /// What macOS says for the four required permissions (never prompts).
    private func setupFlags() -> [SetupPermission: PermissionFlag] {
        func av(_ type: AVMediaType) -> PermissionFlag {
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .notDetermined: return .notAsked
            case .denied, .restricted: return .denied
            default: return .allowed
            }
        }
        let asked = { (step: SetupPermission) in self.defaults.bool(forKey: "setupAsked.\(step.rawValue)") }
        return [
            .microphone: av(.audio), .camera: av(.video),
            .screenRecording: CGPreflightScreenCaptureAccess() ? .allowed : (asked(.screenRecording) ? .denied : .notAsked),
            .accessibility: AXIsProcessTrusted() ? .allowed : (asked(.accessibility) ? .denied : .notAsked),
        ]
    }

    /// A meeting, a Record session, a take or the clip buffer holds the devices: the setup guide opens no
    /// second capture of them.
    var setupBusy: Bool { phase.isSessionUp || isRecording || (recorder?.needsMic ?? false) }

    /// Whether the running session is delivering for a permission right now (mic samples reaching the
    /// recorder, a fresh Stage camera frame, a screen picture from the capture).
    func setupRunningProof(_ step: SetupPermission) -> Bool {
        switch step {
        case .microphone: return recorder?.micFlow()?.gotSamples == true
        case .camera: return (stage?.cameraFreshness.freshestAge).map { $0 < 3 } ?? false
        case .screenRecording: return stage?.status.screenLive == true
        case .accessibility, .notifications, .browser: return false
        }
    }

    private var setupWorking: Set<SetupPermission> {
        Set(SetupPermission.allCases.filter(setupRunningProof))
    }

    private var savedSetupFailures: Set<SetupPermission> {
        Set((defaults.stringArray(forKey: SetupStepRules.failedProofKey) ?? []).compactMap(SetupStepRules.resume))
    }

    /// The used, required permission steps that are not Allowed and working, in the guide's order. The flags
    /// are macOS's; a failure is only what the guide last proved (or the recorder's mic, which is no sound),
    /// and never one the real thing has since disproved.
    var setupGaps: [SetupPermission] {
        let flags = setupFlags()
        var failed = SetupStepRules.standingFailures(savedSetupFailures, flags: flags, working: setupWorking)
        if soundVerdict == .notSendingSound { failed.insert(.microphone) }
        let used = SetupStepRules.usedSteps(cameraOff: cameraIsOff, capturesScreen: shareTarget.kind.capturesScreen,
                                            layoutMovesWindows: workspaceInUse?.movesWindows ?? false)
        return SetupStepRules.homeGaps(flags: flags, failedProof: failed, used: used)
    }

    /// Writes the saved failures back without the ones that no longer stand (the real thing works, or the flag
    /// changed). Once a second from the sound ticker; cheap when nothing changed.
    private func pruneSetupFailures(atLaunch: Bool = false) {
        let saved = savedSetupFailures
        guard !saved.isEmpty else { return }
        let flags = setupFlags()
        let kept = atLaunch ? SetupStepRules.failuresAtLaunch(saved, flags: flags)
                            : SetupStepRules.standingFailures(saved, flags: flags, working: setupWorking)
        if kept != saved { defaults.set(kept.map(\.rawValue).sorted(), forKey: SetupStepRules.failedProofKey) }
    }

    private static func openSystemSettings(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    /// The "Recording saved" notification's body, with the take's sound note (no audio track, mic never sent
    /// sound, dropouts) added when there is one.
    func savedBody(_ base: String) -> String {
        guard let note = recorder?.lastTakeSoundNote else { return base }
        return base + " " + note
    }

    // MARK: Record mode

    /// Record mode is the one place the recorder flow asks for the microphone: a take with no permission
    /// has no audio track at all. Waits for the person's answer; any answer carries on.
    func askForMicrophoneIfNeeded() async {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
        log("Asking for the microphone before recording.")
        _ = await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Opens the microphone for the pre-check (no take, no clip buffer). Returns when it opened, or nil
    /// when there is no recorder or the microphone is turned off in Settings (nothing to check).
    func startSoundProbe() -> Date? {
        guard let recorder, micDeviceUID != nil else { return nil }
        // A room with the microphone refused says so on a line and records without it: there is nothing to check.
        if roomIsOpen, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return nil }
        recorder.microphoneUID = micDeviceUID
        recorder.setMicProbe(true)
        return Date()
    }

    enum PreCheckAnswer: Equatable { case ok, recordAnyway, fix(SoundVerdict), cancelled }

    /// Record mode's pre-check, between the countdown and the take. Samples seen during the countdown pass
    /// at once; a short or missing countdown gets up to `preCheckWait` from when the mic opened. No sound:
    /// the island holds the take and asks, "Fix" (cancels the start) or "Record anyway".
    func preCheckRecordSound(since probeStart: Date) async -> PreCheckAnswer {
        var verdict = SoundVerdict.notSendingSound
        loop: while !Task.isCancelled {
            let step = SoundCheckRules.preCheckStep(
                gotSamples: recorder?.micFlow()?.gotSamples == true,
                verdict: currentSoundVerdict(noSamplesAfter: SoundCheckRules.preCheckWait),
                micState: micState, sinceProbe: Date().timeIntervalSince(probeStart))
            switch step {
            case .pass: return .ok
            case .problem(let v): verdict = v; break loop
            case .timedOut: break loop
            case .waiting: try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        if Task.isCancelled { return .cancelled }
        log("Microphone check before recording: \(Self.soundLogLine(verdict))")
        let answer = await askAboutRecordSound(verdict)
        if answer == .recordAnyway { recordPrompt.recordAnywayChosen() }   // no second warning for this take
        return answer
    }

    private func askAboutRecordSound(_ verdict: SoundVerdict) async -> PreCheckAnswer {
        // The island's start status outranks a prompt, so it steps aside; the next step re-opens it.
        NotchStatusController.shared.clear()
        let prompt = IslandPrompt(title: SoundCheckRules.recordPromptTitle, detail: SoundCheckRules.recordPromptDetail,
                                  help: nil, uploadTitle: "Fix", timeout: SoundCheckRules.promptTimeout, style: .warning,
                                  dismissTitle: "Record anyway", cancelTitle: "Cancel")
        final class Once { var done = false }
        let once = Once()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<PreCheckAnswer, Never>) in
                let finish: (PreCheckAnswer) -> Void = { [weak self] answer in
                    guard !once.done else { return }
                    once.done = true
                    self?.soundPromptCancel = nil
                    cont.resume(returning: answer)
                }
                soundPromptCancel = {
                    NotchStatusController.shared.removePrompt(prompt.id)
                    finish(.cancelled)
                }
                NotchStatusController.shared.showPrompt(prompt,
                    onUpload: { finish(.fix(verdict)) },
                    onDismiss: { finish(.recordAnyway) },
                    onCancel: { finish(.cancelled) })   // Cancel, Esc and a timeout: nothing starts unattended
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.soundPromptCancel?() }
        }
    }
}
