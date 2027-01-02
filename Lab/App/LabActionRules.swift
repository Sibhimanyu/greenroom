//
//  LabActionRules.swift
//
//  The decisions behind the card menus and the action bar: what the result toast says and how a Prepare for test run
//  reads (what must be confirmed first is `LabConfirmRules`). Pure: Foundation only; tested in Lab/Tests/LabActionRulesTests.swift.
//
import Foundation

// MARK: The result toast

enum LabToastRules {
    struct Outcome: Equatable {
        var name: String
        var ok: Bool
        var reason: String?
    }

    static let listed = 3

    /// "Locked 3 machines", "Lab-04 could not: <reason>". `done` is what happened to the ones that worked.
    static func summary(done: String, _ outcomes: [Outcome]) -> LabToast {
        let good = outcomes.filter(\.ok), bad = outcomes.filter { !$0.ok }
        var parts: [String] = []
        if !good.isEmpty { parts.append(good.count == 1 ? "\(done) \(good[0].name)" : "\(done) \(good.count) machines") }
        parts += bad.prefix(listed).map { "\($0.name) could not: \(trimmed($0.reason ?? "no reason given"))" }
        if bad.count > listed { parts.append("\(bad.count - listed) more could not") }
        return LabToast(text: parts.joined(separator: ". "), failed: !bad.isEmpty)
    }

    private static func trimmed(_ reason: String) -> String { reason.hasSuffix(".") ? String(reason.dropLast()) : reason }

    static func wake(name: String, sent: Bool) -> LabToast {
        sent ? LabToast(text: "Sent wake to \(name) \u{2014} may not work on this network")
             : LabToast(text: "Could not send wake to \(name)", failed: true)
    }

    /// What happened, for a command that worked ("Locked" 3 machines).
    static func done(_ command: LabCommand, app: String? = nil) -> String {
        let app = app ?? "the app"
        switch command {
        case .lock: return "Locked"
        case .displaySleep: return "Put the display to sleep on"
        case .sleep: return "Sent sleep to"
        case .powerMode: return "Changed the power mode on"
        case .displayWake: return "Woke the screen of"
        case .restart: return "Restarting"
        case .shutDown: return "Shutting down"
        case .logOut: return "Logging out"
        case .keepAwake(let on): return on ? "Keeping awake" : "No longer keeping awake"
        case .openApp(let bundleID): return "Opened \(LabKnownApps.name(bundleID)) on"
        case .openURL: return "Opened the address on"
        case .quitApp: return "Quit \(app) on"
        case .forceQuitApp: return "Force quit \(app) on"
        case .hideOtherApps: return "Hid other apps on"
        case .nightShift(let on): return on ? "Night Shift on for" : "Night Shift off for"
        case .appearance: return "Changed the appearance on"
        case .setAudioOutput: return "Changed the output on"
        case .setInputVolume: return "Set the input volume on"
        case .doNotDisturb(let on): return on ? "Do Not Disturb on for" : "Do Not Disturb off for"
        case .typeText: return "Typed on"
        case .setClipboard: return "Sent the clipboard to"
        case .getClipboard: return "Copied to this Mac from"
        case .finish: return "Turned back after the test on"
        case .prepare: return "Prepared"
        case .askPermission(let p): return "Asked for the \(p.name) permission on"
        case .listApps, .listAudioOutputs, .selectDisplay: return "Done on"
        }
    }

    /// Why Do Not Disturb is off on a machine that is linked but does not offer it.
    static func focusHelp(name: String) -> String {
        "Needs two shortcuts on \(name): \u{201C}Greenroom Lab Focus On\u{201D} and \u{201C}Greenroom Lab Focus Off\u{201D}"
    }
}

// MARK: A Prepare for test run

/// One machine's run, built from `test.progress` and the result.
struct LabPrepareRun: Equatable {
    var total = 0
    var index = 0
    var current = ""
    /// Skipped and failed steps, as sentences.
    var warnings: [String] = []
    var done = false
    var ok = false

    var fraction: Double {
        if done { return 1 }
        return total > 0 ? min(1, Double(index) / Double(total)) : 0
    }

    static func stepTitle(_ step: String) -> String {
        switch step {
        case "quit_apps": return "Quit apps"
        case "empty_downloads": return "Move Downloads"
        case "volume": return "Set volume"
        case "brightness": return "Set brightness"
        case "dnd": return "Do Not Disturb"
        case "hide_desktop_icons": return "Hide desktop icons"
        case "show_desktop_icons": return "Show desktop icons"
        case "open_app": return "Open app"
        case "open_url": return "Open address"
        case "keep_awake": return "Keep awake"
        default: return step.replacingOccurrences(of: "_", with: " ")
        }
    }

    mutating func add(step: String, ok stepOK: Bool, skipped: Bool, index: Int, total: Int, reason: String?, app: String?) {
        self.total = total
        // Agents count from 1; a quit_apps line per app shares one index.
        self.index = max(self.index, min(index, total))
        let title = Self.stepTitle(step)
        current = app.map { "\(title): \($0)" } ?? title
        guard !stepOK else { return }
        if skipped, let reason, reason.hasPrefix("Skipped") { warnings.append(reason); return }
        warnings.append("\(skipped ? "Skipped" : "Failed"): \(current)" + (reason.map { ": \($0)" } ?? ""))
    }

    mutating func finish(ok: Bool, reason: String?) {
        done = true
        self.ok = ok
        if !ok, warnings.isEmpty { warnings.append(reason ?? "It did not finish.") }
    }

    var line: String {
        if done { return ok ? (warnings.isEmpty ? "All steps done" : "Done, with steps skipped") : "Finished with problems" }
        return current.isEmpty ? "Starting\u{2026}" : "\(current) (\(index) of \(total))"
    }
}
