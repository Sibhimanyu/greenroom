//
//  LabPlatformCopy.swift
//
//  The words and choices that depend on what a tester machine runs (`LabOSFamily`): permissions, "Mac" or "PC", the keys
//  that can be sent, the controls that exist there, and the install command. A Mac reads as it always has; an unknown
//  machine is treated as a Mac where only a Mac could have said it (permissions, controls) and called a computer
//  otherwise. Foundation only; tested in Lab/Tests/LabPlatformCopyTests.swift.
//
import Foundation

/// The two install commands of the Add machine screen.
enum LabInstallSystem: String, CaseIterable, Identifiable {
    case macLinux, windows
    var id: String { rawValue }

    var title: String { self == .windows ? "Windows" : "Mac" }  // Linux joins this tab once there is a Linux agent

    var command: String {
        self == .windows ? "irm https://sibhimanyu.github.io/greenroom/lab/install.ps1 | iex"
                         : "curl -fsSL https://sibhimanyu.github.io/greenroom/lab/install.sh | sudo sh"
    }

    /// The Add machine sheet.
    var intro: String {
        self == .windows ? "Install the agent on the tester PC, then pair it here."
                         : "Install the agent on the tester Mac, allow what it asks for, then pair it here."
    }
    var runTitle: String { self == .windows ? "Run this in PowerShell as administrator" : "Run this on the other Mac" }
    var note: String? {
        self == .windows ? "If its camera or microphone is off in Windows privacy settings, turn them on there." : nil
    }

    /// The setup guide's first two steps.
    var installStep: String {
        self == .windows ? "Open PowerShell as administrator on the PC and run this:"
                         : "Open Terminal on the laptop, run this and type the admin password:"
    }
    var allowTitle: String { self == .windows ? "On that PC, check camera and microphone" : "On that laptop, click Allow all" }
    var allowWords: String {
        self == .windows ? "In Windows privacy settings, camera and microphone access must be on for desktop apps. Nothing else needs allowing."
                         : "A set-up window opens by itself and asks for each permission macOS needs."
    }
}

enum LabPlatformCopy {
    /// Has macOS's five permissions, Shortcuts, Night Shift and the rest. Every agent before Windows was a Mac, so a machine
    /// that has not said is one.
    static func isMacLike(_ family: LabOSFamily) -> Bool { family == .mac || family == .unknown }

    /// "Mac", "PC", or "computer" when it is not known.
    static func noun(_ family: LabOSFamily) -> String {
        switch family {
        case .mac: return "Mac"
        case .windows: return "PC"
        case .linux, .unknown: return "computer"
        }
    }

    // MARK: Permissions

    /// What can be off there. Windows has only the camera and microphone privacy switches.
    static func permissions(_ family: LabOSFamily) -> [SetupPermission] {
        isMacLike(family) ? SetupPermission.allCases : [.camera, .microphone]
    }

    static func missing(_ p: HelperPermissions?, _ family: LabOSFamily) -> [SetupPermission] {
        guard let p else { return [] }
        return SetupRules.missing(p).filter(permissions(family).contains)
    }

    /// The card's line for a machine that lacks something.
    static func needs(_ missing: [SetupPermission], _ family: LabOSFamily) -> String {
        if isMacLike(family) { return "Needs \(missing.map(\.name).formatted(.list(type: .and)))" }
        let names = missing.enumerated().map { $0.offset == 0 ? $0.element.name : $0.element.name.lowercased() }
        let subject = names.joined(separator: " and ")
        let verb = missing.count == 1 ? "is" : "are"
        return family == .windows ? "\(subject) \(verb) blocked in Windows privacy settings" : "\(subject) \(verb) off on this computer"
    }

    /// The notice on a card or over the picture; nil when nothing is missing.
    static func hostNotice(_ p: HelperPermissions?, _ family: LabOSFamily) -> String? {
        if isMacLike(family) { return SetupRules.hostNotice(p) }
        let off = missing(p, family)
        return off.isEmpty ? nil : needs(off, family)
    }

    /// One permission's line in the inspector.
    static func off(_ permission: SetupPermission, _ family: LabOSFamily) -> String {
        family == .windows ? "\(permission.name) is blocked in Windows privacy settings" : "\(permission.name) is off"
    }

    /// The session window's line while a laptop lacks something.
    static func lacking(_ missing: [SetupPermission], _ family: LabOSFamily, machine: String) -> String {
        if family == .windows { return "\(needs(missing, family)) on \(machine)." }
        return "\(missing.map(\.name).formatted(.list(type: .and))) \(missing.count == 1 ? "is" : "are") off on \(machine)."
    }

    /// The toast when something was refused for a permission.
    static func refused(_ permission: SetupPermission, _ family: LabOSFamily, machine: String) -> String {
        family == .windows ? "\(permission.name) is blocked in Windows privacy settings on \(machine)."
                           : "\(permission.name) is off on \(machine)."
    }

    /// Who puts up the question when the host asks for a permission.
    static func asker(_ family: LabOSFamily) -> String {
        switch family {
        case .mac, .unknown: return "macOS"
        case .windows: return "Windows"
        case .linux: return "The computer"
        }
    }

    // MARK: Sound of the tester machine (the track keeps its stored name; only these labels change)

    static func soundLane(_ family: LabOSFamily) -> String {
        switch family {
        case .mac: return "Mac sound"
        case .windows: return "PC sound"
        case .linux, .unknown: return "Computer sound"
        }
    }

    static func soundToggle(_ family: LabOSFamily) -> String { "Sound from their \(noun(family))" }

    // MARK: Pairing

    static func typeTheCode(_ family: LabOSFamily) -> String {
        family == .unknown ? "Type the 6-digit code shown on its screen." : "Type the 6-digit code shown on that \(noun(family))."
    }

    // MARK: Take control

    /// Said once, the first time a Windows PC is controlled: the agent presses Ctrl for ⌘.
    static func controlHint(_ family: LabOSFamily) -> String? {
        family == .windows ? "\u{2318} works as Ctrl on this PC" : nil
    }
    static let controlHintKey = "labWindowsControlHintShown"
    static let controlHintSeconds: TimeInterval = 8

    // MARK: Controls that exist there

    /// The names a Mac has that no other system does; used while a machine has not said what it can do.
    static let macOnly: Set<LabCapability> = [.focusDND, .displayNightShift]

    /// Left out of the menus altogether. A Mac keeps every item (faded with the reason); another system shows only what its
    /// helper advertises.
    static func hides(_ command: LabCommand, _ family: LabOSFamily, _ capabilities: LabCapabilities) -> Bool {
        guard !isMacLike(family) else { return false }
        return capabilities.isEmpty ? macOnly.contains(command.capability) : !capabilities.supports(command)
    }

    static func nightShiftTitle(_ family: LabOSFamily) -> String { family == .windows ? "Night light" : "Night Shift" }

    /// The Sound button's help.
    static func soundHelp(doNotDisturb: Bool) -> String {
        doNotDisturb ? "volume, output and Do Not Disturb" : "volume and output"
    }

    // MARK: Prepare for test

    /// Do Not Disturb (only where advertised) and hiding desktop icons (a Mac thing) are not asked of anything else.
    static func adapted(_ command: LabCommand, _ family: LabOSFamily, _ capabilities: LabCapabilities) -> LabCommand {
        guard !isMacLike(family) else { return command }
        let dnd = capabilities.has(.focusDND)
        switch command {
        case .prepare(var preset):
            preset.dnd = preset.dnd && dnd
            preset.hideDesktopIcons = false
            return .prepare(preset)
        case .finish(var after):
            after.dndOff = after.dndOff && dnd
            after.showDesktopIcons = false
            return .finish(after)
        default:
            return command
        }
    }

    /// Whether a line of the preset's checklist means anything for any of these machines.
    static func showsPresetLine(_ id: String, for machines: [(family: LabOSFamily, capabilities: LabCapabilities)]) -> Bool {
        switch id {
        case "dnd": return machines.isEmpty || machines.contains { isMacLike($0.family) || $0.capabilities.has(.focusDND) }
        case "hide_desktop_icons": return machines.isEmpty || machines.contains { isMacLike($0.family) }
        default: return true
        }
    }
}
