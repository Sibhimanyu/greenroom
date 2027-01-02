//
//  LabMachineNoticeRules.swift
//
//  Which one-line notices a machine window shows over its picture (docs/specs/lab-machines.md, "Edge cases"), and when the
//  lost-link "Reconnecting" cover takes over instead. Pure values; tested in Lab/Tests/LabMachineNoticeRulesTests.swift.
//
import Foundation

/// What the device says that only the notices use. Locked and "controlled by" are `LabMachineFacts.locked` / `.controlledBy`.
/// TODO(protocol): no agent reports the tester's own mouse during control (`localInputDuringControl`).
struct LabMachineSignals: Equatable {
    var secureInputActive = false
    var localInputDuringControl = false
}

enum LabMachineNotice: Equatable, Identifiable {
    case screenLocked(machine: String)
    case controlledByOtherHost(String)
    case secureInput(machine: String)
    case localInput(machine: String)
    /// Clicks and pointer are not reaching this Mac while it matters: in a recording, or with a heatmap on.
    case noInput(machine: String, mac: Bool, recording: Bool, canAsk: Bool)
    /// Permissions this laptop lacks. Nothing asks for one by itself: the crew presses Ask.
    case needsPermission(machine: String, missing: [SetupPermission], family: LabOSFamily, canAsk: Bool)

    enum Tone: Equatable { case amber, quiet }
    enum Action: Equatable { case wake, stopControl, askInput, askPermission }

    var id: String {
        switch self {
        case .screenLocked: return "locked"
        case .controlledByOtherHost: return "otherHost"
        case .secureInput: return "secureInput"
        case .localInput: return "localInput"
        case .noInput: return "noInput"
        case .needsPermission: return "permission"
        }
    }

    var text: String {
        switch self {
        case .screenLocked(let m): return "\(m) locked its screen"
        case .controlledByOtherHost(let host): return "Controlled by \(host). You can watch."
        case .secureInput(let m): return "Typing is blocked: a password field is active on \(m)."
        case .localInput(let m): return "\(m)\u{2019}s tester is also using the mouse."
        case let .noInput(m, mac, recording, _): return LabInputRules.liveWords(machine: m, mac: mac, recording: recording)
        case let .needsPermission(m, missing, family, _): return LabPlatformCopy.lacking(missing, family, machine: m)
        }
    }

    var symbol: String {
        switch self {
        case .screenLocked: return "lock"
        case .controlledByOtherHost: return "eye"
        case .secureInput: return "keyboard"
        case .localInput: return "computermouse"
        case .noInput: return "cursorarrow.slash"
        case .needsPermission: return "exclamationmark.triangle"
        }
    }

    /// Amber when the observer's input does not get through; quiet when it is only worth knowing.
    var tone: Tone {
        switch self {
        case .screenLocked, .secureInput, .noInput, .needsPermission: return .amber
        case .controlledByOtherHost, .localInput: return .quiet
        }
    }

    var actions: [Action] {
        if case .screenLocked = self { return [.wake, .stopControl] }
        if case .noInput(_, _, _, true) = self { return [.askInput] }
        if case .needsPermission(_, _, _, true) = self { return [.askPermission] }
        return []
    }
}

enum LabMachineNoticeRules {
    struct Input: Equatable {
        var machine: String
        var secureInputActive = false
        var localInputDuringControl = false
        var screenLocked = false
        var controlledByOtherHost: String?
        var linkLost = false
        var inputUnavailable = false
        var recording = false
        var inputHeatmap = false
        var mac = true
        var missing: [SetupPermission] = []
        var family: LabOSFamily = .mac
        /// This laptop's agent can show the prompt.
        var canAsk = false
    }

    struct Result: Equatable {
        /// The window's "Reconnecting" cover, instead of any notice.
        var reconnecting = false
        var notices: [LabMachineNotice] = []
    }

    static func resolve(_ i: Input) -> Result {
        // Without a link everything else the machine said is out of date.
        if i.linkLost { return Result(reconnecting: true) }
        let other = i.controlledByOtherHost.flatMap { $0.isEmpty ? nil : $0 }
        var notices: [LabMachineNotice] = []
        if i.screenLocked { notices.append(.screenLocked(machine: i.machine)) }
        if let other { notices.append(.controlledByOtherHost(other)) }
        // These are about typing and pointing, which a locked screen or another host's control already rules out.
        if !i.screenLocked && other == nil {
            if i.secureInputActive { notices.append(.secureInput(machine: i.machine)) }
            if i.localInputDuringControl { notices.append(.localInput(machine: i.machine)) }
        }
        if i.inputUnavailable, i.recording || i.inputHeatmap {
            notices.append(.noInput(machine: i.machine, mac: i.mac, recording: i.recording, canAsk: i.mac))
        }
        // Input Monitoring has its own line while it matters, so it is not said twice.
        let saidAsInput = notices.contains { if case .noInput = $0 { return true }; return false }
        let missing = i.missing.filter { !(saidAsInput && $0 == .inputMonitoring) }
        if !missing.isEmpty { notices.append(.needsPermission(machine: i.machine, missing: missing, family: i.family, canAsk: i.canAsk)) }
        return Result(notices: notices)
    }

    /// Why Control is not offered: one controller at a time.
    static func controlBlockReason(controlledByOtherHost: String?) -> String? {
        guard let host = controlledByOtherHost, !host.isEmpty else { return nil }
        return "Controlled by \(host). You can watch."
    }
}
