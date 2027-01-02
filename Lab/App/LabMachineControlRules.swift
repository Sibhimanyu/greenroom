//
//  LabMachineControlRules.swift
//
//  The machine window's decisions about the machine controls (docs/specs/lab-machines.md): which actions ask first (and ask
//  again on a recording machine), the words for what `device.info` reports, the tester's screens, and what may be sent as
//  text or as a link. Foundation only; tested in Lab/Tests/LabMachineControlRulesTests.swift.
//
import CoreGraphics
import Foundation

// MARK: Toast

struct LabToast: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var failed = false
    /// A refused permission the toast offers to ask for, on which machine.
    var ask: Ask? = nil

    struct Ask: Equatable {
        var machineID: String
        var machine: String
        var permission: SetupPermission
    }
}

// MARK: Ask first

/// A question asked before a command goes out. `recordingWarning` is the second confirm: its box must be ticked.
struct LabConfirm: Identifiable, Equatable {
    var command: LabCommand
    var title: String
    var message: String
    var button: String
    var recordingWarning: String?
    var recordingBox: String?
    var id: String { title }
}

enum LabConfirmRules {
    /// nil: send at once. `recording` is the take's clock while this machine is being recorded, and `recordedCount` how many
    /// machines that take has (stopping it stops them all).
    static func confirm(_ command: LabCommand, machine: String, appName: String? = nil,
                        recording: String? = nil, recordedCount: Int = 1) -> LabConfirm? {
        let title: String, message: String, button: String, verb: String
        switch command {
        case .sleep:
            (title, button, verb) = ("Put \(machine) to sleep?", "Sleep", "sleep")
            message = "Its picture and sound stop until it wakes."
        case .restart:
            (title, button, verb) = ("Restart \(machine)?", "Restart \(machine)", "restart")
            message = "Unsaved work on it may be lost."
        case .shutDown:
            (title, button, verb) = ("Shut down \(machine)?", "Shut down \(machine)", "shut down")
            message = "Unsaved work on it may be lost. It then cannot be reached from here until somebody turns it on."
        case .logOut:
            (title, button, verb) = ("Log out of \(machine)?", "Log out \(machine)", "log out")
            message = "Apps with unsaved work may hold it up. It then cannot be reached from here until somebody logs in."
        case .forceQuitApp(let bundleID):
            let app = appName ?? bundleID
            return LabConfirm(command: command, title: "Force quit \(app) on \(machine)?", message: "Unsaved work in it is lost.",
                              button: "Force quit")
        default:
            return nil
        }
        var result = LabConfirm(command: command, title: title, message: message, button: button)
        if let recording {
            let others = recordedCount > 1 ? " for all \(recordedCount) machines in it" : ""
            result.recordingWarning = "\(machine) is being recorded (\(recording)). This stops and saves the recording\(others)."
            result.recordingBox = "Stop the recording and \(verb)"
        }
        return result
    }

    /// The same question for one or several machines (the grid). `recorded` are the recorded ones among `machines`,
    /// `recordedCount` how many the take has.
    static func confirm(_ command: LabCommand, machines: [String], recorded: [String], clock: String?, recordedCount: Int,
                        appName: String? = nil) -> LabConfirm? {
        if machines.count == 1 {
            return confirm(command, machine: machines[0], appName: appName,
                           recording: recorded.isEmpty ? nil : clock, recordedCount: recordedCount)
        }
        let who = "\(machines.count) machines"
        guard var result = confirm(command, machine: who, appName: appName) else { return nil }
        result.message = "\(list(machines)). " + result.message.replacingOccurrences(of: "on it", with: "on them")
            .replacingOccurrences(of: "It then cannot", with: "They then cannot")
            .replacingOccurrences(of: "turns it on", with: "turns them on")
        if !recorded.isEmpty, let clock, let one = confirm(command, machine: who, recording: clock) {
            result.recordingWarning = "\(list(recorded)) \(recorded.count == 1 ? "is" : "are") being recorded (\(clock)). "
                + "This stops and saves the recording for all \(recordedCount) \(recordedCount == 1 ? "machine" : "machines") in it."
            result.recordingBox = one.recordingBox
        }
        return result
    }

    /// "Lab-01", "Lab-01 and Lab-02", "Lab-01, Lab-02 and Lab-03".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

// MARK: What the device says

enum LabMachineInfoRules {
    /// Signal strength in words; nil when it was not reported.
    static func wifiWords(rssi: Int?) -> String? {
        guard let rssi else { return nil }
        switch rssi {
        case (-50)...: return "excellent"
        case (-65)...: return "good"
        case (-75)...: return "fair"
        default: return "weak"
        }
    }

    static func wifiLine(_ wifi: WifiDetails?) -> String? {
        guard let wifi else { return nil }
        let parts = [wifi.ssid, wifiWords(rssi: wifi.rssiDBm)].compactMap { $0 }
        return parts.isEmpty ? "Connected" : parts.joined(separator: " \u{00B7} ")
    }

    static func batteryLine(percent: Int?, charging: Bool?, onAC: Bool?) -> String? {
        guard let percent else { return nil }
        let word = charging == true ? "charging" : (onAC == true ? "on power" : (onAC == false ? "on battery" : nil))
        return ["\(percent)%", word].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    static func chipLine(chip: String?, memoryBytes: UInt64?) -> String? {
        let memory = memoryBytes.map { "\(Int((Double($0) / 1_073_741_824).rounded())) GB" }
        let parts = [chip, memory].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// "141 GB of 256 GB", in the decimal gigabytes macOS shows.
    static func diskLine(free: UInt64?, total: UInt64?) -> String? {
        guard let free else { return nil }
        let gb = { (bytes: UInt64) in "\(Int((Double(bytes) / 1_000_000_000).rounded())) GB" }
        return total.map { "\(gb(free)) of \(gb($0))" } ?? gb(free)
    }

    /// The device's screens, the main one first.
    static func displays(_ details: [DisplayDetails]?) -> [LabDisplayInfo] {
        let all = details ?? []
        let ordered = all.filter(\.main) + all.filter { !$0.main }
        var external = 0
        return ordered.map { d in
            let name: String
            if d.builtin { name = "Built-in display" }
            else {
                external += 1
                name = external == 1 ? "External display" : "External display \(external)"
            }
            return LabDisplayInfo(id: d.id, name: name, size: CGSize(width: d.width, height: d.height), scale: CGFloat(d.scale))
        }
    }

    /// What the machine window knows: what the card already had, filled from the last `device.info` and the `busy` holder.
    /// A link is the machine's only one, so while it is up the controller is this Mac.
    static func facts(_ base: LabMachineFacts, info: LabDeviceInfo?, holder: String?) -> LabMachineFacts {
        var facts = base
        facts.model = base.model ?? info?.modelName
        facts.batteryPercent = base.batteryPercent ?? info?.batteryPercent
        facts.charging = base.charging || info?.charging == true
        facts.wifi = base.wifi ?? wifiWords(rssi: info?.wifi?.rssiDBm)
        facts.locked = base.locked || info?.screenLocked == true || info?.atLoginWindow == true
        facts.controlledBy = base.controlledBy ?? holder
        return facts
    }
}

// MARK: What may be sent

enum LabSendRules {
    static let maxTypedCharacters = 4000
    static let maxClipboardBytes = 64 * 1024
    static let maxURLBytes = 2048

    /// Type text on an agent that types characters (any layout, any script); the older key-press path is `LabTypeRules`.
    static func typeBlockReason(_ text: String) -> String? {
        if text.isEmpty { return "Type something first." }
        return text.count > maxTypedCharacters ? "Use \(maxTypedCharacters) characters or fewer." : nil
    }

    static func clipboardBlockReason(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return "Your clipboard has no text to send." }
        return text.utf8.count > maxClipboardBytes ? "Your clipboard is over 64 KB, too large to send." : nil
    }

    /// The link to send: http or https, "https://" added to a bare address. nil: not a link the agent takes.
    static func url(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard text.utf8.count <= maxURLBytes, let parts = URLComponents(string: text),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.isEmpty == false else { return nil }
        return text
    }
}

// MARK: Inspector and hints

enum LabInspectorRules {
    /// A linked machine that cannot even list its apps runs an agent from before the machine controls.
    static func needsUpdate(connected: Bool, linked: Bool, canListApps: Bool) -> Bool { connected && linked && !canListApps }

    static func updateWords(machine: String, canUpdate: Bool) -> String {
        canUpdate ? "Apps, power and display controls on \(machine) need a newer agent."
                  : "Apps, power and display controls are not available on \(machine) yet."
    }
}

/// The one line in a machine window that names its keys: a few seconds in each of the first windows, or until closed.
enum LabWindowHint {
    static let dismissedKey = "labWindowHintDismissed"
    static let seenKey = "labWindowHintSeen"

    static func words(canPoint: Bool) -> String {
        (canPoint ? "Press P to point, D to draw" : "Press D to draw")
            + " (\(LabShortcuts.drawInControl.keys) in Control), \u{2303}\u{2318}F for full screen"
    }
}

// MARK: Drawing while in control

/// Draw stays available in Control: the session is kept, and nothing of the mouse or keyboard goes to the tester while the
/// pen is out.
enum LabDrawControlRules {
    static let pausedWords = "Drawing \u{00B7} control paused"

    /// The observer's mouse and keys go to the tester.
    static func forwardsInput(inControl: Bool, drawing: Bool) -> Bool { inControl && !drawing }

    /// In control with the pen out: the picture says so.
    static func paused(inControl: Bool, drawing: Bool) -> Bool { inControl && drawing }

    /// The pen was just put away: the tester gets the keyboard again at once, but only from a window the observer is in.
    static func resumesCapture(inControl: Bool, windowIsKey: Bool) -> Bool { inControl && windowIsKey }
}
