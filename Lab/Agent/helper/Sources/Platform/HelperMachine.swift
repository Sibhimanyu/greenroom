//
//  HelperMachine.swift
//
//  The seam between the machine controls and this Mac: `RealMachine` (RealMachine.swift) does the things,
//  `SyntheticMachine` only remembers that it was asked, so `--selftest` and the tests never lock, quit, move or
//  change anything.
//
import Foundation

protocol MachineControls: AnyObject {
    /// The command names (PROTOCOL.md 6.14) this Mac can carry out. May take a second.
    func supportedCommands() -> [String]
    /// `device.info`, without `captured_display` (the platform knows that).
    func details() -> SystemDetails

    func lockScreen() -> ControlFailure?
    func sleepDisplay() -> ControlFailure?
    func logOut() -> ControlFailure?
    var keepingAwake: Bool { get }
    func setKeepAwake(_ on: Bool) -> ControlFailure?

    func runningApps() -> [RunningApp]
    func terminate(pid: Int32) -> Bool
    func forceTerminate(pid: Int32) -> Bool
    func isRunning(pid: Int32) -> Bool
    func pause(_ seconds: Double)
    func openApp(bundleID: String) -> ControlFailure?
    func openURL(_ url: String) -> ControlFailure?
    /// Hides every ordinary app but `keeping` (nil: but the one in front).
    func hideOthers(keeping: String?) -> ControlFailure?

    func setNightShift(_ on: Bool) -> ControlFailure?
    func setAppearance(dark: Bool) -> ControlFailure?
    func audioOutputs() -> [AudioOutput]
    func setAudioOutput(_ id: String) -> ControlFailure?
    func inputVolume() -> Double?
    func setInputVolume(_ level: Double) -> ControlFailure?
    func setDoNotDisturb(_ on: Bool) -> ControlFailure?
    func setDesktopIcons(shown: Bool) -> ControlFailure?
    func emptyDownloads() -> Result<Int, ControlFailure>
    func readClipboard() -> Result<String, ControlFailure>
    func writeClipboard(_ text: String) -> ControlFailure?
}

/// A Mac that exists only in memory. Every action is recorded in `log` and printed as a SELFTEST line.
final class SyntheticMachine: MachineControls {
    private let lock = NSLock()
    private var _log: [String] = []
    private var apps: [RunningApp] = [
        RunningApp(bundleID: "com.apple.Safari", name: "Safari", pid: 101, active: true, hidden: false, unsaved: false),
        RunningApp(bundleID: "com.apple.Notes", name: "Notes", pid: 102, active: false, hidden: false, unsaved: true),
    ]
    /// Apps that do not quit when asked.
    var stubborn: Set<Int32> = []
    /// Commands this pretend Mac does not offer.
    var missing: Set<String> = []
    var clipboard = "synthetic clipboard"
    var secureInput = false
    private var awake = false
    private var appearance = "light"
    private var nightShift = false
    private var output = "speakers"
    private var micLevel = 0.6

    var log: [String] { lock.lock(); defer { lock.unlock() }; return _log }
    func script(apps new: [RunningApp]) { lock.lock(); apps = new; lock.unlock() }

    private func did(_ what: String) {
        lock.lock(); _log.append(what); lock.unlock()
        SelftestReport.emit(["event": "machine", "action": what])
    }

    func supportedCommands() -> [String] {
        ["power.lock", "power.display_sleep", "power.log_out", "power.keep_awake", "apps.list", "apps.open", "apps.open_url", "apps.quit", "apps.force_quit",
         "apps.hide_others", "display.night_shift", "display.appearance", "display.select", "audio.list_outputs", "audio.set_output", "audio.set_input_volume",
         "focus.dnd", "input.type_text", "clipboard.set", "clipboard.get", "test.prepare", "test.finish"].filter { !missing.contains($0) }
    }

    func details() -> SystemDetails {
        lock.lock(); defer { lock.unlock() }
        return SystemDetails(modelName: "Synthetic Mac", modelID: "Synthetic1,1", chip: "Synthetic chip", memoryBytes: 8 << 30, osVersion: "14.0",
                             diskFreeBytes: 100_000_000_000, diskTotalBytes: 500_000_000_000, batteryPercent: 80, charging: false, onAC: false,
                             wifi: WifiDetails(rssiDBm: -50, noiseDBm: -92, txRateMbps: 866),
                             displays: [DisplayDetails(id: 1, width: 1440, height: 900, pixelWidth: 2880, pixelHeight: 1800, scale: 2, main: true, builtin: true),
                                        DisplayDetails(id: 2, width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, scale: 1, main: false, builtin: false)],
                             screenLocked: false, onConsole: true, secureInput: secureInput, appearance: appearance, nightShift: nightShift, keepAwake: awake, inputVolume: micLevel)
    }

    func lockScreen() -> ControlFailure? { did("lock"); return nil }
    func sleepDisplay() -> ControlFailure? { did("display_sleep"); return nil }
    func logOut() -> ControlFailure? { did("log_out"); return nil }
    var keepingAwake: Bool { lock.lock(); defer { lock.unlock() }; return awake }
    func setKeepAwake(_ on: Bool) -> ControlFailure? { lock.lock(); awake = on; lock.unlock(); did("keep_awake \(on)"); return nil }

    func runningApps() -> [RunningApp] { lock.lock(); defer { lock.unlock() }; return apps }
    private func remove(_ pid: Int32) { lock.lock(); apps.removeAll { $0.pid == pid }; lock.unlock() }
    func terminate(pid: Int32) -> Bool { did("terminate \(pid)"); if !stubborn.contains(pid) { remove(pid) }; return true }
    func forceTerminate(pid: Int32) -> Bool { did("force \(pid)"); remove(pid); return true }
    func isRunning(pid: Int32) -> Bool { lock.lock(); defer { lock.unlock() }; return apps.contains { $0.pid == pid } }
    func pause(_ seconds: Double) {}
    func openApp(bundleID: String) -> ControlFailure? {
        if bundleID == "missing.app" { return ControlFailure("not_found", "That app is not installed.") }
        did("open_app \(bundleID)"); return nil
    }
    func openURL(_ url: String) -> ControlFailure? { did("open_url \(url)"); return nil }
    func hideOthers(keeping: String?) -> ControlFailure? { did("hide_others \(keeping ?? "-")"); return nil }

    func setNightShift(_ on: Bool) -> ControlFailure? { lock.lock(); nightShift = on; lock.unlock(); did("night_shift \(on)"); return nil }
    func setAppearance(dark: Bool) -> ControlFailure? { lock.lock(); appearance = dark ? "dark" : "light"; lock.unlock(); did("appearance \(dark ? "dark" : "light")"); return nil }
    func audioOutputs() -> [AudioOutput] {
        lock.lock(); defer { lock.unlock() }
        return [("speakers", "MacBook Speakers"), ("headset", "Headset")].map { AudioOutput(id: $0.0, name: $0.1, current: $0.0 == output) }
    }
    func setAudioOutput(_ id: String) -> ControlFailure? {
        guard ["speakers", "headset"].contains(id) else { return ControlFailure("not_found", "That output is not there any more.") }
        lock.lock(); output = id; lock.unlock(); did("audio_output \(id)"); return nil
    }
    func inputVolume() -> Double? { lock.lock(); defer { lock.unlock() }; return micLevel }
    func setInputVolume(_ level: Double) -> ControlFailure? { lock.lock(); micLevel = level; lock.unlock(); did("input_volume \(level)"); return nil }
    func setDoNotDisturb(_ on: Bool) -> ControlFailure? {
        if missing.contains("focus.dnd") { return ControlFailure("unsupported", "Do Not Disturb cannot be switched on this Mac.") }
        did("dnd \(on)"); return nil
    }
    func setDesktopIcons(shown: Bool) -> ControlFailure? { did("desktop_icons \(shown)"); return nil }
    func emptyDownloads() -> Result<Int, ControlFailure> { did("empty_downloads"); return .success(3) }
    func readClipboard() -> Result<String, ControlFailure> { did("clipboard_get"); return .success(clipboard) }
    func writeClipboard(_ text: String) -> ControlFailure? { lock.lock(); clipboard = text; lock.unlock(); did("clipboard_set"); return nil }
}
