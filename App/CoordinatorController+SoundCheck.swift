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
        return SoundCheckRules.verdict(SoundInput(
            permission: Self.currentMicPermission(), micState: micState,
            secondsWithoutSamples: flow?.secondsWithoutSamples, secondsQuiet: flow?.secondsQuiet,
            noSamplesAfter: noSamplesAfter))
    }

    // MARK: The ticker

    /// Once, at init. A one-second timer that only reads and publishes on change.
    func startSoundCheck() {
        guard soundTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.soundTick() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        soundTimer = timer
    }

    private func soundTick() {
        let verdict = currentSoundVerdict()
        if verdict != soundVerdict {
            log(Self.soundLogLine(verdict))   // once per change
            soundVerdict = verdict
        }
        let band = recorder?.micFlow()?.levelDB.map { Self.levelBand($0) }
        if band != micLevelBand { micLevelBand = band }

        let now = Date()
        let live = isRecording || (phase.stageLive && !phase.isRecordMode)
        if live { if soundLiveSince == nil { soundLiveSince = now } } else { if soundLiveSince != nil { recordPromptShown = false }; soundLiveSince = nil }
        let pastGrace = isRecording || soundLiveSince.map { now.timeIntervalSince($0) >= SoundCheckRules.meetingGrace } == true
        let active = live && pastGrace && !recordPromptShown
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
    /// Part 3 (the permissions guide) redirects this one function.
    func fixMicrophone(for verdict: SoundVerdict? = nil) {
        let verdict = verdict ?? soundVerdict
        switch verdict {
        case .notAskedYet:
            // macOS answers once; after that the pane is the only place.
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .permissionOff:
            Self.openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .noDevice, .notSendingSound, .failed, .silent, .ready:
            // Which input Greenroom's microphone follows is set in Settings; macOS's own input list is where a dead one shows.
            Self.openSystemSettings("x-apple.systempreferences:com.apple.Sound-Settings.extension")
        }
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
        while !Task.isCancelled {
            if recorder?.micFlow()?.gotSamples == true { return .ok }
            let v = currentSoundVerdict(noSamplesAfter: SoundCheckRules.preCheckWait)
            // A problem is believed once the microphone has really been tried (the state moved off "off").
            if SoundCheckRules.isProblem(v), micState != .off { verdict = v; break }
            // The microphone never answered at all: treat it as sending nothing.
            if Date().timeIntervalSince(probeStart) > SoundCheckRules.preCheckWait + 2.5 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if Task.isCancelled { return .cancelled }
        log("Microphone check before recording: \(Self.soundLogLine(verdict))")
        let answer = await askAboutRecordSound(verdict)
        if answer == .recordAnyway { recordPromptShown = true }   // no second warning for this take
        return answer
    }

    private func askAboutRecordSound(_ verdict: SoundVerdict) async -> PreCheckAnswer {
        // The island's start status outranks a prompt, so it steps aside; the next step re-opens it.
        NotchStatusController.shared.clear()
        let prompt = IslandPrompt(title: SoundCheckRules.recordPromptTitle, detail: SoundCheckRules.recordPromptDetail,
                                  help: nil, uploadTitle: "Fix", timeout: 600, style: .warning, dismissTitle: "Record anyway")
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
                    onDismiss: { finish(.recordAnyway) })
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.soundPromptCancel?() }
        }
    }
}
