//
//  HelperPrepareRules.swift
//
//  "Prepare for test" and "After test" (PROTOCOL.md 6.16) as plain sequencing over `PrepareActions`, so the order,
//  the skipping and the never-force-quit rule are tested with fakes. `MachineControls` is the real set of actions.
//
import Foundation

/// Why something could not be done: `code` for the host, `reason` for the person.
struct ControlFailure: Error, Equatable {
    var code: String
    var reason: String
    init(_ code: String, _ reason: String) { self.code = code; self.reason = reason }
}

protocol PrepareActions: AnyObject {
    /// Ordinary apps with their unsaved state, without this helper and the Finder.
    func runningApps() -> [RunningApp]
    /// A polite quit (never a forced one). False: the request could not be sent.
    func terminate(pid: Int32) -> Bool
    func forceTerminate(pid: Int32) -> Bool
    func isRunning(pid: Int32) -> Bool
    func pause(_ seconds: Double)
    func emptyDownloads() -> Result<Int, ControlFailure>
    func clearClipboard() -> ControlFailure?
    func applyVolume(_ level: Double) -> ControlFailure?
    func applyBrightness(_ level: Double) -> ControlFailure?
    func applyBluetooth(_ on: Bool) -> ControlFailure?
    func setDoNotDisturb(_ on: Bool) -> ControlFailure?
    func setDesktopIcons(shown: Bool) -> ControlFailure?
    func openApp(bundleID: String) -> ControlFailure?
    func openURL(_ url: String) -> ControlFailure?
    func setKeepAwake(_ on: Bool) -> ControlFailure?
}

enum QuitRules {
    enum Outcome: Equatable { case quit, skippedUnsaved, stillRunning }

    /// Asks the app to quit and waits up to `ControlRules.quitTimeout`. Never forces.
    static func quitPolitely(_ app: RunningApp, skipUnsaved: Bool, actions: PrepareActions, cancelled: () -> Bool = { false }) -> Outcome {
        if skipUnsaved && app.unsaved == true { return .skippedUnsaved }
        _ = actions.terminate(pid: app.pid)
        return waitForExit(app.pid, actions: actions, cancelled: cancelled) ? .quit : .stillRunning
    }

    static func waitForExit(_ pid: Int32, actions: PrepareActions, cancelled: () -> Bool = { false }) -> Bool {
        var left = Int((ControlRules.quitTimeout / ControlRules.quitPoll).rounded())
        while actions.isRunning(pid: pid) {
            if left == 0 || cancelled() { return false }
            left -= 1
            actions.pause(ControlRules.quitPoll)
        }
        return true
    }

    static func reason(_ outcome: Outcome, _ name: String) -> String? {
        switch outcome {
        case .quit: nil
        case .skippedUnsaved: "Skipped \(name): unsaved changes"
        case .stillRunning: "Skipped \(name): it did not quit (it may be asking about unsaved changes)"
        }
    }
}

final class PrepareRunner {
    struct Summary: Equatable { var ok = 0, skipped = 0, failed = 0 }

    private let actions: PrepareActions
    private let requestID: String
    private let phase: String
    private let report: (StepProgress) -> Void
    private let cancelled: () -> Bool
    private var summary = Summary()
    private var index = 0
    private var total = 0

    init(actions: PrepareActions, requestID: String, phase: String, cancelled: @escaping () -> Bool = { false }, report: @escaping (StepProgress) -> Void) {
        self.actions = actions; self.requestID = requestID; self.phase = phase; self.cancelled = cancelled; self.report = report
    }

    /// The wanted steps in their fixed order: quit apps, clipboard, Downloads, volume, brightness, Bluetooth, Do Not Disturb, desktop icons,
    /// open the app, open the address, keep awake.
    func prepare(_ p: PreparePreset) -> Summary {
        var steps: [(String, () -> Void)] = []
        if p.quitApps {
            steps.append(("quit_apps", { [unowned self] in
                let keep = Set(p.keep ?? []).union(p.openApp.map { [$0] } ?? [])
                quit(actions.runningApps().filter { !keep.contains($0.bundleID ?? "") }, skipUnsaved: p.skipUnsaved)
            }))
        }
        if p.clearClipboard { steps.append(("clear_clipboard", { [unowned self] in simple("clear_clipboard", actions.clearClipboard()) })) }
        if p.emptyDownloads {
            steps.append(("empty_downloads", { [unowned self] in
                switch actions.emptyDownloads() {
                case .success(let n): line("empty_downloads", .ok, n == 0 ? "Nothing to move" : "Moved \(n) item\(n == 1 ? "" : "s") into a dated folder")
                case .failure(let f): line("empty_downloads", .failed, f.reason)
                }
            }))
        }
        if let v = p.volume { steps.append(("volume", { [unowned self] in simple("volume", actions.applyVolume(v)) })) }
        if let v = p.brightness { steps.append(("brightness", { [unowned self] in simple("brightness", actions.applyBrightness(v)) })) }
        if let on = p.bluetooth { steps.append(("bluetooth", { [unowned self] in simple("bluetooth", actions.applyBluetooth(on)) })) }
        if p.dnd { steps.append(("dnd", { [unowned self] in simple("dnd", actions.setDoNotDisturb(true)) })) }
        if p.hideDesktopIcons { steps.append(("hide_desktop_icons", { [unowned self] in simple("hide_desktop_icons", actions.setDesktopIcons(shown: false)) })) }
        if let app = p.openApp { steps.append(("open_app", { [unowned self] in simple("open_app", actions.openApp(bundleID: app)) })) }
        if let url = p.openURL { steps.append(("open_url", { [unowned self] in simple("open_url", actions.openURL(url)) })) }
        if p.keepAwake { steps.append(("keep_awake", { [unowned self] in simple("keep_awake", actions.setKeepAwake(true)) })) }
        return run(steps)
    }

    /// Quit the listed apps (politely, unsaved ones skipped), Do Not Disturb off, desktop icons back, let it sleep again.
    func finish(_ a: AfterTest) -> Summary {
        var steps: [(String, () -> Void)] = []
        if let list = a.quitApps, !list.isEmpty {
            steps.append(("quit_apps", { [unowned self] in
                quit(actions.runningApps().filter { list.contains($0.bundleID ?? "") }, skipUnsaved: true)
            }))
        }
        if a.dndOff { steps.append(("dnd", { [unowned self] in simple("dnd", actions.setDoNotDisturb(false)) })) }
        if a.showDesktopIcons { steps.append(("show_desktop_icons", { [unowned self] in simple("show_desktop_icons", actions.setDesktopIcons(shown: true)) })) }
        if a.releaseKeepAwake { steps.append(("keep_awake", { [unowned self] in simple("keep_awake", actions.setKeepAwake(false)) })) }
        return run(steps)
    }

    private func run(_ steps: [(String, () -> Void)]) -> Summary {
        total = steps.count
        for (i, step) in steps.enumerated() {
            if cancelled() { break }
            index = i + 1
            step.1()
        }
        return summary
    }

    private func quit(_ apps: [RunningApp], skipUnsaved: Bool) {
        if apps.isEmpty { line("quit_apps", .ok, "No apps to quit"); return }
        for app in apps {
            if cancelled() { return }
            let outcome = QuitRules.quitPolitely(app, skipUnsaved: skipUnsaved, actions: actions, cancelled: cancelled)
            line("quit_apps", outcome == .quit ? .ok : .skipped, QuitRules.reason(outcome, app.name), app: app.name)
        }
    }

    private func simple(_ step: String, _ failure: ControlFailure?) {
        line(step, failure == nil ? .ok : failure?.code == "unsupported" ? .skipped : .failed, failure?.reason)
    }

    private func line(_ step: String, _ status: StepStatus, _ reason: String?, app: String? = nil) {
        switch status {
        case .ok: summary.ok += 1
        case .skipped: summary.skipped += 1
        case .failed: summary.failed += 1
        }
        report(StepProgress(requestID: requestID, phase: phase, step: step, status: status, index: index, total: total, reason: reason, app: app))
    }
}
