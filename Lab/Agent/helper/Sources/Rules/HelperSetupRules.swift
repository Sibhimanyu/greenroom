//
//  HelperSetupRules.swift
//
//  The permissions the tester's set-up window asks for: which there are, in which order, and the words they share with
//  the control room. Foundation only, and compiled into Greenroom Lab too (Lab/project.yml), so the control room says
//  the same names the tester reads. The window's pages and what leads where are `HelperSetupFlow.swift`.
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
        case .camera: "So the people running the test can see you."
        case .microphone: "So the people running the test can hear you."
        case .screen: "So the people running the test can see this screen."
        case .accessibility: "Lets the people running the test help if you get stuck."
        case .inputMonitoring: "Notes your clicks and keys during a test."
        }
    }

    var symbol: String {
        switch self {
        case .camera: "video"
        case .microphone: "mic"
        case .screen: "display"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        }
    }

    /// A tester's laptop needs all five (lab-admin.md LA10). The control-room Mac itself (`--this-mac`) needs these,
    /// and may leave the other two: its person is sitting at it.
    var essential: Bool { self == .camera || self == .microphone || self == .screen }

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

enum SetupRules {
    static let windowTitle = "Greenroom Lab"
    /// The control room pictures the tester's window with these two (Lab/App/LabMachineParts.swift).
    static let allowTitle = "Allow Greenroom Lab on this Mac"
    static let allowAll = "Allow all"
    static let localNetworkHint = "If macOS asks about the local network, click Allow."
    static let switchHint = "Switch on Greenroom Lab Helper in System Settings, then come back."
    static let restarting = "Restarting to finish\u{2026}"
    static let checkAgain = "Check again"

    static func missing(_ p: HelperPermissions) -> [SetupPermission] { SetupPermission.allCases.filter { !$0.allowed(p) } }
    static func requiredMissing(_ p: HelperPermissions, thisMac: Bool = false) -> [SetupPermission] {
        missing(p).filter { !thisMac || $0.essential }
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
