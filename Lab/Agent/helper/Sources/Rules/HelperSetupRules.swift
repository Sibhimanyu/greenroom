//
//  HelperSetupRules.swift
//
//  The pure half of the tester's set-up window (docs/specs/lab-ux.md "Setting up a tester Mac"): which macOS
//  permissions there are and in which order they are asked, what each row says, which of the three steps the window is
//  on (1 Allow, 2 Pair, 3 Ready), when it opens by itself, and every sentence in it. Foundation only, and compiled into
//  Greenroom Lab too (Lab/project.yml), so the control room says the same words the tester reads.
//
import Foundation

/// In the order they are asked.
enum SetupPermission: String, CaseIterable, Equatable {
    case camera, microphone, screen, accessibility, inputMonitoring

    var name: String {
        switch self {
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .screen: "Screen Recording"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var why: String {
        switch self {
        case .camera: "So your observer can see you."
        case .microphone: "So your observer can hear you."
        case .screen: "So your observer can see this screen."
        case .accessibility: "Lets your observer help if you get stuck."
        case .inputMonitoring: "Notes your clicks and keys during a test."
        }
    }

    var symbol: String {
        switch self {
        case .camera: "camera"
        case .microphone: "mic"
        case .screen: "rectangle.inset.filled.badge.record"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        }
    }

    /// Without these there is no test. The other two only add take control and the click log.
    var required: Bool { self == .camera || self == .microphone || self == .screen }

    /// macOS has no "Allow" prompt that is enough: a switch in System Settings has to be turned on.
    var needsSwitch: Bool { !(self == .camera || self == .microphone) }

    var settingsURL: String {
        let pane = switch self {
        case .camera: "Privacy_Camera"
        case .microphone: "Privacy_Microphone"
        case .screen: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        return "x-apple.systempreferences:com.apple.preference.security?\(pane)"
    }

    func allowed(_ p: HelperPermissions) -> Bool {
        switch self {
        case .camera: p.camera
        case .microphone: p.mic
        case .screen: p.screen
        case .accessibility: p.accessibility
        case .inputMonitoring: p.input
        }
    }
}

enum SetupRowState: Equatable { case allowed, needed, waiting }

enum SetupStep: Int, Equatable, CaseIterable {
    case allow = 1, pair, ready
    var title: String {
        switch self {
        case .allow: "Allow"
        case .pair: "Pair"
        case .ready: "Ready"
        }
    }
}

enum SetupRules {
    static let windowTitle = "Greenroom Lab"
    static let allowTitle = "Allow Greenroom Lab on this Mac"
    static let allowWhy = "So your observer can see this screen, hear you and draw on it during a test."
    static let localNetworkHint = "If macOS asks about the local network, click Allow."
    static let switchHint = "Switch on Greenroom Lab Helper in System Settings, then come back."
    static let allowAll = "Allow all"
    static let skip = "Skip for now"
    static let requiredDone = "Everything needed is allowed. The last two are optional."
    static let restarting = "Restarting to finish\u{2026}"
    static let pairTitle = "Now pair this Mac"
    static let codeTitle = "Tell your observer this code"
    static let expired = "That code expired. Ask your observer to press Pair again."
    static let readyTitle = "This Mac is ready"
    static let readyBody = "You can close this window. Greenroom Lab runs quietly in the background and shows nothing until a test starts."
    static let observerMac = "On your observer\u{2019}s Mac"
    static let waitingForObserver = "Waiting for your observer\u{2026}"
    static let checkAgain = "Check again"
    static let readySeconds: TimeInterval = 5

    /// "Ask your observer to open Greenroom Lab, press + Add machine, then Pair next to “Ana's MacBook”."
    static func pairInstruction(deviceName: String) -> String {
        "Ask your observer to open Greenroom Lab, press + Add machine, then Pair next to \u{201C}\(deviceName)\u{201D}."
    }

    static func missing(_ p: HelperPermissions) -> [SetupPermission] { SetupPermission.allCases.filter { !$0.allowed(p) } }
    static func requiredMissing(_ p: HelperPermissions) -> [SetupPermission] { missing(p).filter(\.required) }

    /// Step 1 while something needed is missing (or an optional one is, and the tester has not skipped it), then
    /// step 2 until paired (`paired` nil: the agent has not said yet), then step 3.
    static func step(_ p: HelperPermissions, paired: Bool?, skippedOptional: Bool) -> SetupStep {
        if !requiredMissing(p).isEmpty || (!missing(p).isEmpty && !skippedOptional) { return .allow }
        return paired == true ? .ready : .pair
    }

    /// When the helper starts: only for something that stops a test from working.
    static func opensAtStart(_ p: HelperPermissions, paired: Bool?) -> Bool { !requiredMissing(p).isEmpty || paired == false }

    /// `grlab setup` and the control room's button: anything still to do.
    static func opensOnRequest(_ p: HelperPermissions, paired: Bool?) -> Bool { !missing(p).isEmpty || paired == false }

    /// The next one "Allow all" asks for: the first not allowed that this walk has not asked yet.
    static func next(_ p: HelperPermissions, asked: Set<SetupPermission>) -> SetupPermission? {
        missing(p).first { !asked.contains($0) }
    }

    static func rowState(_ permission: SetupPermission, _ p: HelperPermissions, waiting: SetupPermission?) -> SetupRowState {
        if permission.allowed(p) { return .allowed }
        return waiting == permission ? .waiting : .needed
    }

    /// A walk moves on from `current` when it is allowed, or when macOS will not ask again (a refused camera or
    /// microphone prompt), so it never waits for something that cannot happen.
    static func walkMovesOn(from current: SetupPermission, _ p: HelperPermissions, refused: Bool) -> Bool {
        current.allowed(p) || (refused && !current.needsSwitch)
    }

    /// The control room's amber line, nil when nothing is missing.
    static func hostNotice(_ p: HelperPermissions?) -> String? {
        guard let p else { return nil }
        let names = missing(p).map(\.name)
        return names.isEmpty ? nil : "Needs permission on this Mac: \(names.joined(separator: ", "))"
    }

    /// The name a tester typed, cleaned; nil when there is nothing to save.
    static func cleanName(_ raw: String, current: String) -> String? {
        let clean = String(raw.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        return clean.isEmpty || clean == current ? nil : clean
    }
}
