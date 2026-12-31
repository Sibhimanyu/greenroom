//
//  HelperController+Commands.swift
//
//  `command` from the host (PROTOCOL.md 6.14 to 6.17): checked here, carried out by `platform.machine` on a
//  background queue (so a slow one never holds up capture or marks), answered with `command.result`. "Prepare for
//  test" runs on a queue of its own and reports each step. `device.info` is sent on connect and when it changes.
//
import Foundation

/// The prepare runner's actions: the machine, with volume, brightness and Bluetooth going through the platform's own controls.
private final class PlatformPrepareActions: PrepareActions {
    let platform: HelperPlatform
    let onLevels: () -> Void
    init(platform: HelperPlatform, onLevels: @escaping () -> Void) { self.platform = platform; self.onLevels = onLevels }
    private var machine: MachineControls { platform.machine }

    func runningApps() -> [RunningApp] { machine.runningApps() }
    func terminate(pid: Int32) -> Bool { machine.terminate(pid: pid) }
    func forceTerminate(pid: Int32) -> Bool { machine.forceTerminate(pid: pid) }
    func isRunning(pid: Int32) -> Bool { machine.isRunning(pid: pid) }
    func pause(_ seconds: Double) { machine.pause(seconds) }
    func emptyDownloads() -> Result<Int, ControlFailure> { machine.emptyDownloads() }
    func clearClipboard() -> ControlFailure? { machine.writeClipboard("") }
    func applyVolume(_ level: Double) -> ControlFailure? {
        guard platform.readLevels().volume != nil else { return ControlFailure("unsupported", "This output has no volume control.") }
        platform.setVolume(level, muted: false); onLevels(); return nil
    }
    func applyBrightness(_ level: Double) -> ControlFailure? {
        guard platform.readLevels().brightness != nil else { return ControlFailure("unsupported", "This display's brightness cannot be set.") }
        platform.setBrightness(level); onLevels(); return nil
    }
    func applyBluetooth(_ on: Bool) -> ControlFailure? {
        guard platform.readLevels().bluetooth != nil else { return ControlFailure("unsupported", "Bluetooth cannot be set on this Mac.") }
        platform.setBluetooth(on); onLevels(); return nil
    }
    func setDoNotDisturb(_ on: Bool) -> ControlFailure? { machine.setDoNotDisturb(on) }
    func setDesktopIcons(shown: Bool) -> ControlFailure? { machine.setDesktopIcons(shown: shown) }
    func openApp(bundleID: String) -> ControlFailure? { machine.openApp(bundleID: bundleID) }
    func openURL(_ url: String) -> ControlFailure? { machine.openURL(url) }
    func setKeepAwake(_ on: Bool) -> ControlFailure? { machine.setKeepAwake(on) }
}

extension HelperController {
    // MARK: What this Mac is and can do (controller queue)

    func startControls() {
        let platform = platform, machine = platform.machine
        let web = platform.web
        commandQueue.async { [weak self] in
            var supported = machine.supportedCommands()
            if web.isAvailable { supported.append("web") }
            // Offered only when the controller's power can really be read here.
            if platform.readLevels().bluetooth != nil { supported.append("bluetooth") }
            self?.q.async { self?.sendText(.controls(supported + ["preview", "system_audio", "permissions.ask", "pointer", "capture.autoresume", "activity"])) }
        }
        lastInfo = nil
        sendInfo()
        infoTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + ControlRules.infoPollSeconds, repeating: ControlRules.infoPollSeconds)
        t.setEventHandler { [weak self] in self?.sendInfo() }
        t.resume()
        infoTimer = t
    }

    func stopControls() {
        infoTimer?.cancel(); infoTimer = nil
        cancelPrepare.set(true)
        releaseKeepAwake()
    }

    func releaseKeepAwake() {
        if platform.machine.keepingAwake { _ = platform.machine.setKeepAwake(false); sendInfo() }
    }

    func sendInfo() {
        var info = platform.machine.details()
        info.capturedDisplay = platform.capturedDisplayID
        guard InfoRules.changed(from: lastInfo, to: info) else { return }
        lastInfo = info
        sendText(.relay(.deviceInfo(info)))
    }

    // MARK: Commands

    private func answer(_ r: CommandRequest, _ failure: ControlFailure? = nil, apps: [RunningApp]? = nil, outputs: [AudioOutput]? = nil, text: String? = nil) {
        sendText(.relay(.commandResult(CommandOutcome(requestID: r.requestID, name: r.name, ok: failure == nil, code: failure?.code, reason: failure?.reason,
                                                      apps: apps, outputs: outputs, text: text))))
    }

    /// Runs `work` off the controller queue, then answers and sends what changed.
    private func perform(_ r: CommandRequest, _ work: @escaping (MachineControls) -> ControlFailure?) {
        let machine = platform.machine
        commandQueue.async { [weak self] in
            let failure = work(machine)
            self?.q.async {
                self?.answer(r, failure)
                self?.sendInfo()
                self?.publishLevels()
            }
        }
    }

    func handleCommand(_ r: CommandRequest) {
        let invalid = ControlFailure("invalid", "That request is missing something or has something odd in it.")
        let machine = platform.machine
        switch r.name {
        case "permissions.ask":
            guard let permission = r.permission.flatMap(SetupPermission.init(wireName:)) else { return answer(r, invalid) }
            let outcome = platform.setup.ask([permission], explicit: true)[permission]
            answer(r, text: outcome?.rawValue)
        case "power.lock": perform(r) { $0.lockScreen() }
        case "power.display_sleep": perform(r) { $0.sleepDisplay() }
        case "power.log_out":
            guard r.confirm?.isEmpty == false else { return answer(r, ControlFailure("confirm_required", "Logging out needs a confirmation.")) }
            perform(r) { $0.logOut() }
        case "power.keep_awake":
            guard let on = r.on else { return answer(r, invalid) }
            perform(r) { $0.setKeepAwake(on) }
        case "apps.list":
            commandQueue.async { [weak self] in
                let apps = machine.runningApps()
                self?.q.async { self?.answer(r, apps: apps) }
            }
        case "apps.open":
            guard let id = r.bundleID, ControlRules.isBundleID(id) else { return answer(r, invalid) }
            perform(r) { $0.openApp(bundleID: id) }
        case "apps.open_url":
            guard let url = r.url, ControlRules.isWebURL(url) else { return answer(r, invalid) }
            perform(r) { $0.openURL(url) }
        case "apps.quit", "apps.force_quit":
            guard let id = r.bundleID, ControlRules.isBundleID(id) else { return answer(r, invalid) }
            let force = r.name == "apps.force_quit"
            let actions = PlatformPrepareActions(platform: platform, onLevels: {})
            perform(r) { machine in
                for app in machine.runningApps() where app.bundleID == id {
                    if force {
                        _ = machine.forceTerminate(pid: app.pid)
                        if !QuitRules.waitForExit(app.pid, actions: actions) { return ControlFailure("still_running", "\(app.name) did not quit.") }
                    } else if QuitRules.quitPolitely(app, skipUnsaved: false, actions: actions) != .quit {
                        return ControlFailure("still_running", "\(app.name) is still running. It may be asking about unsaved changes.")
                    }
                }
                return nil
            }
        case "apps.hide_others":
            if let id = r.bundleID, !ControlRules.isBundleID(id) { return answer(r, invalid) }
            perform(r) { $0.hideOthers(keeping: r.bundleID) }
        case "display.night_shift":
            guard let on = r.on else { return answer(r, invalid) }
            perform(r) { $0.setNightShift(on) }
        case "display.appearance":
            guard let mode = r.mode, mode == "dark" || mode == "light" else { return answer(r, invalid) }
            perform(r) { $0.setAppearance(dark: mode == "dark") }
        case "display.select":
            guard let id = r.displayID else { return answer(r, invalid) }
            guard platform.machine.details().displays?.contains(where: { $0.id == id }) == true else { return answer(r, ControlFailure("not_found", "That display is not connected.")) }
            selectDisplay(id)
            answer(r)
            sendInfo()
        case "audio.list_outputs":
            commandQueue.async { [weak self] in
                let outputs = machine.audioOutputs()
                self?.q.async { self?.answer(r, outputs: outputs) }
            }
        case "audio.set_output":
            guard let id = r.device else { return answer(r, invalid) }
            perform(r) { $0.setAudioOutput(id) }
        case "audio.set_input_volume":
            guard let level = r.level.flatMap(LevelRules.clamp) else { return answer(r, invalid) }
            perform(r) { $0.setInputVolume(level) }
        case "focus.dnd":
            guard let on = r.on else { return answer(r, invalid) }
            perform(r) { $0.setDoNotDisturb(on) }
        case "input.type_text": typeText(r)
        case "clipboard.set", "clipboard.get":
            guard hasSession else { return answer(r, ControlFailure("no_session", "Start a session first.")) }
            if r.name == "clipboard.set" {
                guard let text = r.text, text.utf8.count <= ControlRules.maxClipboardBytes else { return answer(r, invalid) }
                perform(r) { $0.writeClipboard(text) }
            } else {
                commandQueue.async { [weak self] in
                    let result = machine.readClipboard()
                    self?.q.async {
                        switch result {
                        case .success(let text): self?.answer(r, text: text)
                        case .failure(let f): self?.answer(r, f)
                        }
                    }
                }
            }
        case "test.prepare":
            guard let preset = r.preset else { return answer(r, invalid) }
            if let why = ControlRules.presetProblem(preset) { return answer(r, ControlFailure("invalid", why)) }
            runSteps(r, phase: "prepare") { $0.prepare(preset) }
        case "test.finish":
            guard let after = r.after else { return answer(r, invalid) }
            runSteps(r, phase: "finish") { $0.finish(after) }
        default:
            answer(r, ControlFailure("unsupported", "This device does not know that command."))
        }
    }

    private func runSteps(_ r: CommandRequest, phase: String, _ work: @escaping (PrepareRunner) -> PrepareRunner.Summary) {
        guard !preparing else { return answer(r, ControlFailure("busy", "This device is already getting ready.")) }
        preparing = true
        cancelPrepare.set(false)
        let cancel = cancelPrepare
        let actions = PlatformPrepareActions(platform: platform, onLevels: { [weak self] in self?.q.async { self?.publishLevels() } })
        let runner = PrepareRunner(actions: actions, requestID: r.requestID, phase: phase, cancelled: { cancel.get() }) { [weak self] progress in
            self?.q.async { self?.sendText(.relay(.testProgress(progress))) }
        }
        prepareQueue.async { [weak self] in
            let summary = work(runner)
            self?.q.async {
                guard let self else { return }
                self.preparing = false
                self.answer(r, summary.failed == 0 ? nil : ControlFailure("failed", "\(summary.failed) step\(summary.failed == 1 ? "" : "s") failed."))
                self.sendInfo()
            }
        }
    }

    /// Characters as characters, so the tester's keyboard layout does not matter. Only while the host has control.
    private func typeText(_ r: CommandRequest) {
        guard let text = r.text, !text.isEmpty, text.count <= ControlRules.maxTypeCharacters else {
            return answer(r, ControlFailure("invalid", "Type between 1 and 4000 characters."))
        }
        guard let injector = activeInjector else { return answer(r, ControlFailure("no_control", "Take control first.")) }
        guard platform.machine.details().secureInput != true else {
            return answer(r, ControlFailure("secure_input", "macOS is blocking typed input here (a password field is focused)."))
        }
        let machine = platform.machine
        commandQueue.async { [weak self] in
            for segment in TypingRules.segments(text) {
                switch segment {
                case .text(let run): injector.post([.unicode(run)])
                case .returnKey: injector.post([.key(code: 36, down: true, flags: []), .key(code: 36, down: false, flags: [])])
                case .tab: injector.post([.key(code: 48, down: true, flags: []), .key(code: 48, down: false, flags: [])])
                }
                machine.pause(0.008)     // apps drop characters that arrive all at once
            }
            self?.q.async { self?.answer(r) }
        }
    }
}

/// A flag two queues share.
final class SharedFlag {
    private let lock = NSLock()
    private var value = false
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}
