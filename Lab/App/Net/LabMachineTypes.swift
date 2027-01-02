//
//  LabMachineTypes.swift
//
//  The host's side of the machine controls (Lab/Agent/PROTOCOL.md 6.14 to 6.17, agent 0.1.4): what a device can do
//  (`LabCapabilities`), what the host can ask of it (`LabCommand`), what it says about itself (`LabDeviceInfo`).
//  The wire bodies are the helper's own (HelperMessages.swift, compiled in place), under Lab names here. Foundation only.
//
import Foundation

typealias LabCommandResult = CommandOutcome
typealias LabTestProgress = StepProgress
typealias LabPreset = PreparePreset
typealias LabAfterTest = AfterTest
typealias LabAppInfo = RunningApp
typealias LabAudioOutput = AudioOutput

/// Every name an agent may list in `capabilities`.
enum LabCapability: String, CaseIterable {
    case preview
    /// The Mac's own sound as a `sound` stream (PROTOCOL.md 6.3).
    case systemAudio = "system_audio"
    /// The observer's laser pointer (PROTOCOL.md 6.18).
    case pointer
    /// Switching the Bluetooth controller's power (PROTOCOL.md 6.13).
    case bluetooth
    case powerLock = "power.lock"
    case powerDisplaySleep = "power.display_sleep"
    case powerSleep = "power.sleep"
    case powerRestart = "power.restart"
    case powerShutdown = "power.shutdown"
    case powerLogOut = "power.log_out"
    case powerKeepAwake = "power.keep_awake"
    /// Low power, Automatic, High power (PROTOCOL.md 6.28).
    case powerMode = "power.mode"
    case powerDisplayWake = "power.display_wake"
    case appsList = "apps.list"
    case appsOpen = "apps.open"
    case appsOpenURL = "apps.open_url"
    case appsQuit = "apps.quit"
    case appsForceQuit = "apps.force_quit"
    case appsHideOthers = "apps.hide_others"
    case displayNightShift = "display.night_shift"
    case displayAppearance = "display.appearance"
    case displaySelect = "display.select"
    case audioListOutputs = "audio.list_outputs"
    case audioSetOutput = "audio.set_output"
    case audioSetInputVolume = "audio.set_input_volume"
    case focusDND = "focus.dnd"
    case typeText = "input.type_text"
    case clipboardSet = "clipboard.set"
    case clipboardGet = "clipboard.get"
    case testPrepare = "test.prepare"
    case testFinish = "test.finish"
    /// Asking for a missing permission on the tester's Mac (PROTOCOL.md 6.19, agent 0.1.5).
    case permissionsAsk = "permissions.ask"
}

/// What a device can do now (`hello.capabilities`, `status.capabilities`). Empty for an agent older than 0.1.4 and while
/// its helper has not said.
struct LabCapabilities: Equatable, ExpressibleByArrayLiteral {
    var names: Set<String> = []

    init(_ names: [String] = []) { self.names = Set(names) }
    init(arrayLiteral elements: String...) { names = Set(elements) }

    var isEmpty: Bool { names.isEmpty }
    func has(_ capability: LabCapability) -> Bool { names.contains(capability.rawValue) }
    func supports(_ command: LabCommand) -> Bool { has(command.capability) }
}

enum LabAppearance: String, Equatable { case dark, light }

/// One thing to ask of a device. `power.restart`, `.shutdown` and `.logOut` must be confirmed by the person BEFORE `run`:
/// the confirm token the agent wants is made at send time (`LabConfirmToken`).
enum LabCommand: Equatable {
    case lock, displaySleep, sleep, restart, shutDown, logOut
    case keepAwake(Bool)
    /// `low`, `auto` or `high`, one of `LabDeviceInfo.powerModes`.
    case powerMode(String)
    case displayWake
    case listApps
    case openApp(bundleID: String)
    case openURL(String)
    case quitApp(bundleID: String)
    case forceQuitApp(bundleID: String)
    /// nil leaves the app in front.
    case hideOtherApps(keeping: String? = nil)
    case nightShift(Bool)
    case appearance(LabAppearance)
    case selectDisplay(id: UInt32)
    case listAudioOutputs
    case setAudioOutput(id: String)
    case setInputVolume(Double)
    case doNotDisturb(Bool)
    /// Needs take control.
    case typeText(String)
    /// The clipboard needs a real session.
    case setClipboard(String)
    case getClipboard
    case prepare(LabPreset)
    case finish(LabAfterTest)
    /// The tester's Mac shows its prompt or card; the result's `text` is `allowed`, `prompted` or `card`.
    case askPermission(SetupPermission)

    var capability: LabCapability {
        switch self {
        case .lock: return .powerLock
        case .displaySleep: return .powerDisplaySleep
        case .sleep: return .powerSleep
        case .restart: return .powerRestart
        case .shutDown: return .powerShutdown
        case .logOut: return .powerLogOut
        case .keepAwake: return .powerKeepAwake
        case .powerMode: return .powerMode
        case .displayWake: return .powerDisplayWake
        case .listApps: return .appsList
        case .openApp: return .appsOpen
        case .openURL: return .appsOpenURL
        case .quitApp: return .appsQuit
        case .forceQuitApp: return .appsForceQuit
        case .hideOtherApps: return .appsHideOthers
        case .nightShift: return .displayNightShift
        case .appearance: return .displayAppearance
        case .selectDisplay: return .displaySelect
        case .listAudioOutputs: return .audioListOutputs
        case .setAudioOutput: return .audioSetOutput
        case .setInputVolume: return .audioSetInputVolume
        case .doNotDisturb: return .focusDND
        case .typeText: return .typeText
        case .setClipboard: return .clipboardSet
        case .getClipboard: return .clipboardGet
        case .prepare: return .testPrepare
        case .finish: return .testFinish
        case .askPermission: return .permissionsAsk
        }
    }

    var name: String { capability.rawValue }

    var needsConfirm: Bool {
        switch self {
        case .restart, .shutDown, .logOut: return true
        default: return false
        }
    }

    /// Seconds to wait for the result. For the two test runs it counts from the last progress line.
    var timeout: TimeInterval {
        switch self {
        case .prepare, .finish: return 60
        default: return 10
        }
    }

    /// The `command` body. `confirm` goes out only with the commands that need it.
    func request(id: String, confirm: () -> String = LabConfirmToken.make) -> CommandRequest {
        var r = CommandRequest(requestID: id, name: name)
        switch self {
        case .lock, .displaySleep, .displayWake, .sleep, .listApps, .listAudioOutputs, .getClipboard: break
        case .powerMode(let mode): r.mode = mode
        case .restart, .shutDown, .logOut: r.confirm = confirm()
        case .keepAwake(let on), .nightShift(let on), .doNotDisturb(let on): r.on = on
        case .openApp(let b), .quitApp(let b), .forceQuitApp(let b): r.bundleID = b
        case .hideOtherApps(let b): r.bundleID = b
        case .openURL(let u): r.url = u
        case .appearance(let mode): r.mode = mode.rawValue
        case .selectDisplay(let d): r.displayID = d
        case .setAudioOutput(let d): r.device = d
        case .setInputVolume(let level): r.level = min(1, max(0, level))
        case .typeText(let t), .setClipboard(let t): r.text = t
        case .prepare(let preset): r.preset = preset
        case .finish(let after): r.after = after
        case .askPermission(let p): r.permission = p.wireName
        }
        return r
    }
}

/// The `confirm` of a destructive power command: random, a new one every time (the agent refuses one it has seen).
enum LabConfirmToken {
    static func make() -> String { UUID().uuidString }
}

extension CommandOutcome {
    /// A result the host makes itself. Codes beyond the agent's: `not_connected`, `disconnected`, `timeout`.
    static func failure(_ name: String, code: String, reason: String, requestID: String = "") -> CommandOutcome {
        CommandOutcome(requestID: requestID, name: name, ok: false, code: code, reason: reason)
    }
}

/// `device.info`: the whole picture each time, every field optional. The helper's fields are reached straight through
/// (`info.batteryPercent`, `info.wifi?.ssid`, `info.displays`); the rest are the service's.
@dynamicMemberLookup
struct LabDeviceInfo: Equatable, Decodable {
    var system = SystemDetails()
    var mac: String? = nil
    var interface: String? = nil
    var atLoginWindow: Bool? = nil
    /// The host holding the device's control connection.
    var controller: String? = nil
    /// Take control is on.
    var controlActive: Bool? = nil
    /// `low`, `auto` or `high`, and which of them the laptop has; nil where it has no power modes.
    var powerMode: String? = nil
    var powerModes: [String]? = nil

    subscript<T>(dynamicMember path: KeyPath<SystemDetails, T>) -> T { system[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case mac, interface, atLoginWindow = "at_login_window", controller, controlActive = "control_active"
        case powerMode = "power_mode", powerModes = "power_modes"
    }

    init(system: SystemDetails = SystemDetails(), mac: String? = nil, interface: String? = nil, atLoginWindow: Bool? = nil,
         controller: String? = nil, controlActive: Bool? = nil) {
        self.system = system; self.mac = mac; self.interface = interface; self.atLoginWindow = atLoginWindow
        self.controller = controller; self.controlActive = controlActive
    }

    init(from decoder: Decoder) throws {
        system = try SystemDetails(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mac = try c.decodeIfPresent(String.self, forKey: .mac)
        interface = try c.decodeIfPresent(String.self, forKey: .interface)
        atLoginWindow = try c.decodeIfPresent(Bool.self, forKey: .atLoginWindow)
        controller = try c.decodeIfPresent(String.self, forKey: .controller)
        controlActive = try c.decodeIfPresent(Bool.self, forKey: .controlActive)
        powerMode = try c.decodeIfPresent(String.self, forKey: .powerMode)
        powerModes = try c.decodeIfPresent([String].self, forKey: .powerModes)
    }
}
