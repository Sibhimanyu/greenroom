//
//  LabThisMac.swift
//
//  The rules for the built-in machine "This Mac" (spec R54): the control-room Mac, run by the bundled agent and helper.
//  The one place that says which machine it is, what it does not offer and which words explain that. Every screen asks
//  here (through `LabDeviceHub.offers`), so nothing decides it again. Foundation only; tested in Tests/LabThisMacTests.swift.
//
import Foundation

/// What a screen may offer on a machine and This Mac does not: left out, never faded.
enum LabMachineFeature: CaseIterable {
    case control, talk, listen, pointer, draw, typeText, clipboard, power, wake, wifi, bluetooth, sound, display, focus
    case prepare, quitApps, hideApps, newbie, identify, rename, remove, update
}

/// Where This Mac's two programs are.
enum LabThisMacState: Equatable { case notIncluded, off, starting, running, failed(String) }

enum LabThisMac {
    /// Its own id: a paired device's id is a UUID from its agent, so the two never meet. Never written to `devices.json`.
    static let id = "this-mac"
    static let name = "This Mac"
    /// What its agent says in `hello` and `status`.
    static let capability = "this_mac"

    static let why = "You can\u{2019}t control or talk to This Mac: you are sitting at it."
    static let tryTitle = "Try Lab on this Mac"
    static let askLine = "macOS will ask to allow the screen, camera and microphone."
    static let recordingNote = "While it records, Lab\u{2019}s windows are not in the picture."
    static let notIncluded = "This Mac is not included in this build."
    /// The link to it failed. A laptop's words say to remove it and pair it again, which This Mac cannot.
    static let noAnswer = "This Mac did not answer."

    /// What a machine's failure says.
    static func failure(_ words: String, on machine: String) -> String { machine == id ? noAnswer : words }

    /// The entry in the list: no pairing date, no last seen, no network address.
    static var device: LabPairedDevice { LabPairedDevice(id: id, name: name, pairedAt: 0, os: "macOS") }

    static func isThisMac(_ machine: String, capabilities: LabCapabilities = []) -> Bool {
        machine == id || capabilities.names.contains(capability)
    }

    /// Newbie alone works here: its run takes control itself, the person never does.
    static func offers(_ feature: LabMachineFeature, _ machine: String, capabilities: LabCapabilities = []) -> Bool {
        feature == .newbie || !isThisMac(machine, capabilities: capabilities)
    }

    /// The commands Lab may send it: an allow list, like the agent's, so a new command is left out until it is added.
    static func allows(_ command: LabCommand) -> Bool {
        switch command {
        case .listApps, .openApp, .openURL, .askPermission: return true
        default: return false
        }
    }

    /// Its microphone and system sound, which are never played here (it would echo).
    static func isOwnAudio(_ monitorKey: String) -> Bool { monitorKey == id || monitorKey.hasPrefix(id + "#") }

    /// Record all, and every action on all machines: This Mac only when it was picked itself.
    static func forAll(_ ids: [String]) -> [String] { ids.filter { $0 != id } }

    /// What keeps the two programs running. Nothing of it: they stop.
    struct Use: Equatable {
        var windowOpen = false
        /// The person pressed Start on its card.
        var previewing = false
        var recording = false
        var gaze = false
        var website = false
        /// A Newbie run is on it, its window hidden or not.
        var newbie = false

        var needed: Bool { windowOpen || previewing || recording || gaze || website || newbie }
    }
}
