//
//  RealMachine.swift
//
//  The machine controls on the real Mac, in the logged-in user's session. Public APIs where there are any; where
//  there are none (lock screen, Night Shift, dark mode) a private symbol is looked up at run time and the command is
//  simply not offered when it is missing. Nothing here runs in a test or in `--selftest` (SyntheticMachine does).
//
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreAudio
import AudioToolbox
import CoreWLAN
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

final class RealMachine: MachineControls {
    private let lock = NSLock()
    private var assertion: IOPMAssertionID?
    /// The two shortcuts that stand in for Do Not Disturb (there is no public call): the person makes them once.
    static let focusOn = "Greenroom Lab Focus On"
    static let focusOff = "Greenroom Lab Focus Off"

    func supportedCommands() -> [String] {
        var out = ["power.display_sleep", "power.log_out", "power.keep_awake", "apps.list", "apps.open", "apps.open_url", "apps.quit", "apps.force_quit",
                   "apps.hide_others", "display.select", "audio.list_outputs", "audio.set_output", "input.type_text", "clipboard.set",
                   "test.prepare", "test.finish"]
        if LockScreen.call != nil { out.append("power.lock") }
        if NightShift.shared != nil { out.append("display.night_shift") }
        if Appearance.calls != nil { out.append("display.appearance") }
        if inputVolume() != nil { out.append("audio.set_input_volume") }
        if Self.hasFocusShortcuts() { out.append("focus.dnd") }
        // Where macOS would ask the tester at each reading it is not offered at all (6.19).
        if QuestionRules.readClipboard(HelperQuestions.pasteboard) == nil { out.append("clipboard.get") }
        return out
    }

    // MARK: device.info

    func details() -> SystemDetails {
        var d = SystemDetails()
        d.modelName = Self.productName()
        d.modelID = Self.sysctlString("hw.model")
        d.chip = Self.sysctlString("machdep.cpu.brand_string")
        d.memoryBytes = ProcessInfo.processInfo.physicalMemory
        d.inputVolume = inputVolume()
        let v = ProcessInfo.processInfo.operatingSystemVersion
        d.osVersion = "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        if let r = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            d.diskFreeBytes = r.volumeAvailableCapacityForImportantUsage.map { UInt64(max(0, $0)) }
            d.diskTotalBytes = r.volumeTotalCapacity.map { UInt64(max(0, $0)) }
        }
        readBattery(into: &d)
        if let wifi = CWWiFiClient.shared().interface(), wifi.rssiValue() != 0 {
            // `ssid()` is nil without Location permission, which the helper does not ask for.
            d.wifi = WifiDetails(ssid: wifi.ssid(), rssiDBm: wifi.rssiValue(), noiseDBm: wifi.noiseMeasurement() != 0 ? wifi.noiseMeasurement() : nil,
                                 txRateMbps: wifi.transmitRate() > 0 ? Int(wifi.transmitRate()) : nil)
        }
        d.displays = Self.displays()
        if let s = CGSessionCopyCurrentDictionary() as? [String: Any] {
            d.screenLocked = (s["CGSSessionScreenIsLocked"] as? Bool) ?? false
            d.displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
            d.onConsole = s["kCGSSessionOnConsoleKey"] as? Bool
        }
        d.secureInput = IsSecureEventInputEnabled()
        d.appearance = Appearance.calls.map { $0.get() ? "dark" : "light" }
        d.nightShift = NightShift.shared?.isOn
        d.keepAwake = keepingAwake
        return d
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }

    /// The marketing name ("MacBook Air (13-inch, M3, 2024)") on Apple silicon; nil elsewhere.
    private static func productName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return nil }
        let name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        return name.isEmpty ? nil : name
    }

    private func readBattery(into d: inout SystemDetails) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int, let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            d.batteryPercent = current * 100 / max
            d.charging = info[kIOPSIsChargingKey] as? Bool
            d.onAC = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }
    }

    private static func displays() -> [DisplayDetails] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let bounds = CGDisplayBounds(id)
            let mode = CGDisplayCopyDisplayMode(id)
            let pw = mode?.pixelWidth ?? Int(bounds.width), ph = mode?.pixelHeight ?? Int(bounds.height)
            return DisplayDetails(id: id, width: Int(bounds.width), height: Int(bounds.height), pixelWidth: pw, pixelHeight: ph,
                                  scale: bounds.width > 0 ? (Double(pw) / Double(bounds.width) * 100).rounded() / 100 : 1,
                                  main: id == CGMainDisplayID(), builtin: CGDisplayIsBuiltin(id) != 0)
        }
    }

    // MARK: power

    func lockScreen() -> ControlFailure? {
        guard let call = LockScreen.call else { return ControlFailure("unsupported", "This version of macOS cannot be locked from here.") }
        _ = call()
        return nil
    }

    func sleepDisplay() -> ControlFailure? { Self.run("/usr/bin/pmset", ["displaysleepnow"]) }

    /// The polite log out: apps may hold it up to ask about unsaved work. Never one that would make macOS ask.
    func logOut() -> ControlFailure? {
        if let no = QuestionRules.logOut(HelperQuestions.logOutStatus(asking: false)) { return no }
        return Self.run("/usr/bin/osascript", ["-e", "tell application \"loginwindow\" to \u{AB}event aevtrlgo\u{BB}"])
    }

    var keepingAwake: Bool { lock.lock(); defer { lock.unlock() }; return assertion != nil }

    func setKeepAwake(_ on: Bool) -> ControlFailure? {
        lock.lock(); defer { lock.unlock() }
        if on, assertion == nil {
            var id = IOPMAssertionID(0)
            guard IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                              "Greenroom Lab test session" as CFString, &id) == kIOReturnSuccess else {
                return ControlFailure("failed", "macOS did not allow keeping this Mac awake.")
            }
            assertion = id
        } else if !on, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
        return nil
    }

    // MARK: apps

    private static func ordinaryApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != "com.apple.finder"
                && $0.bundleIdentifier != Bundle.main.bundleIdentifier
        }
    }

    func runningApps() -> [RunningApp] {
        Self.ordinaryApps().map {
            RunningApp(bundleID: $0.bundleIdentifier, name: $0.localizedName ?? $0.bundleIdentifier ?? "App", pid: $0.processIdentifier,
                       active: $0.isActive, hidden: $0.isHidden, unsaved: Self.hasUnsavedChanges($0.processIdentifier))
        }
    }

    /// Through Accessibility: a window (or its close button) says whether it has been edited. Nil when the app says
    /// nothing, or Accessibility is off. A false answer is not a promise: quitting is always the polite kind.
    private static func hasUnsavedChanges(_ pid: pid_t) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
        }
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        var answered = false
        for window in windows {
            var edited = value(window, "AXEdited") as? Bool
            if edited != true, let button = value(window, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID() {
                edited = (value(button as! AXUIElement, "AXEdited") as? Bool) ?? edited
            }
            if edited == true { return true }
            if edited != nil { answered = true }
        }
        return answered ? false : nil
    }

    func terminate(pid: Int32) -> Bool { NSRunningApplication(processIdentifier: pid)?.terminate() ?? false }
    func forceTerminate(pid: Int32) -> Bool { NSRunningApplication(processIdentifier: pid)?.forceTerminate() ?? false }
    func isRunning(pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }
    func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func openApp(bundleID: String) -> ControlFailure? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return ControlFailure("not_found", "That app is not installed.") }
        let done = DispatchSemaphore(value: 0)
        var problem: ControlFailure?
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { problem = ControlFailure("failed", error.localizedDescription) }
            done.signal()
        }
        return done.wait(timeout: .now() + 15) == .success ? problem : ControlFailure("failed", "The app did not open in time.")
    }

    func openURL(_ url: String) -> ControlFailure? {
        guard let u = URL(string: url), NSWorkspace.shared.open(u) else { return ControlFailure("failed", "The address could not be opened.") }
        return nil
    }

    func hideOthers(keeping: String?) -> ControlFailure? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for app in Self.ordinaryApps() where keeping.map({ app.bundleIdentifier != $0 }) ?? (app.processIdentifier != front) {
            app.hide()
        }
        return nil
    }

    // MARK: display and sound

    func setNightShift(_ on: Bool) -> ControlFailure? {
        NightShift.shared?.set(on) == true ? nil : ControlFailure("unsupported", "Night Shift cannot be switched on this Mac.")
    }

    func setAppearance(dark: Bool) -> ControlFailure? {
        guard let calls = Appearance.calls else { return ControlFailure("unsupported", "The appearance cannot be changed on this Mac.") }
        calls.set(dark)
        return nil
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func devices() -> [AudioObjectID] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func string(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func hasOutput(_ device: AudioObjectID) -> Bool {
        var a = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr && size > 0
    }

    func audioOutputs() -> [AudioOutput] {
        let current = HelperVolume.defaultOutput()
        return Self.devices().filter(Self.hasOutput).compactMap { id in
            guard let uid = Self.string(id, kAudioDevicePropertyDeviceUID), let name = Self.string(id, kAudioObjectPropertyName) else { return nil }
            return AudioOutput(id: uid, name: name, current: id == current)
        }
    }

    func setAudioOutput(_ uid: String) -> ControlFailure? {
        guard var device = Self.devices().first(where: { Self.hasOutput($0) && Self.string($0, kAudioDevicePropertyDeviceUID) == uid }) else {
            return ControlFailure("not_found", "That output is not there any more.")
        }
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &device)
        return status == noErr ? nil : ControlFailure("failed", "macOS did not switch the output.")
    }

    /// The default input and the elements of it whose volume can be set (the main one, else the channels).
    private static func inputControls() -> (AudioObjectID, [AudioObjectPropertyElement])? {
        var a = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        func settable(_ element: AudioObjectPropertyElement) -> Bool {
            var v = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element)
            var yes = DarwinBoolean(false)
            return AudioObjectHasProperty(device, &v) && AudioObjectIsPropertySettable(device, &v, &yes) == noErr && yes.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return (device, [kAudioObjectPropertyElementMain]) }
        let channels = [AudioObjectPropertyElement(1), 2].filter(settable)
        return channels.isEmpty ? nil : (device, channels)
    }

    func inputVolume() -> Double? {
        guard let (device, elements) = Self.inputControls() else { return nil }
        var a = Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, elements[0])
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? Double(value) : nil
    }

    func setInputVolume(_ level: Double) -> ControlFailure? {
        guard let (device, elements) = Self.inputControls() else { return ControlFailure("unsupported", "This microphone has no volume control.") }
        for element in elements {
            var a = Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element)
            var value = Float32(level)
            AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        }
        return nil
    }

    // MARK: focus, desktop, files, clipboard

    static func hasFocusShortcuts() -> Bool {
        let (status, out) = output("/usr/bin/shortcuts", ["list"])
        let names = Set(out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        return status == 0 && names.contains(focusOn) && names.contains(focusOff)
    }

    func setDoNotDisturb(_ on: Bool) -> ControlFailure? {
        guard Self.hasFocusShortcuts() else {
            return ControlFailure("unsupported", "Do Not Disturb needs two shortcuts on this Mac: \u{201C}\(Self.focusOn)\u{201D} and \u{201C}\(Self.focusOff)\u{201D}.")
        }
        return Self.run("/usr/bin/shortcuts", ["run", on ? Self.focusOn : Self.focusOff])
    }

    func setDesktopIcons(shown: Bool) -> ControlFailure? {
        let finder = "com.apple.finder" as CFString
        CFPreferencesSetAppValue("CreateDesktop" as CFString, shown ? nil : kCFBooleanFalse, finder)
        guard CFPreferencesAppSynchronize(finder) else { return ControlFailure("failed", "The Finder setting could not be saved.") }
        return Self.run("/usr/bin/killall", ["Finder"])        // it starts again by itself and reads the setting
    }

    func emptyDownloads() -> Result<Int, ControlFailure> {
        if let no = QuestionRules.downloads(asked: HelperQuestions.downloadsAsked) { return .failure(no) }
        let fm = FileManager.default
        guard let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return .failure(ControlFailure("failed", "There is no Downloads folder.")) }
        do {
            let items = try fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil).filter { DownloadsRules.shouldMove($0.lastPathComponent) }
            guard !items.isEmpty else { return .success(0) }
            let folder = downloads.appendingPathComponent(DownloadsRules.folderName(Date()), isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var moved = 0, failed = 0
            for item in items {
                do { try fm.moveItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent)); moved += 1 }
                catch { failed += 1 }
            }
            return failed == 0 ? .success(moved) : .failure(ControlFailure("failed", "Moved \(moved) items; \(failed) could not be moved."))
        } catch {
            return .failure(ControlFailure("permission", "Downloads could not be read. Allow Greenroom Lab Helper to use it in System Settings \u{2192} Privacy & Security \u{2192} Files and Folders."))
        }
    }

    func readClipboard() -> Result<String, ControlFailure> {
        if let no = QuestionRules.readClipboard(HelperQuestions.pasteboard) { return .failure(no) }
        let board = NSPasteboard.general
        // Password managers mark what must not be passed on.
        if board.types?.contains(where: { $0.rawValue == "org.nspasteboard.ConcealedType" }) == true {
            return .failure(ControlFailure("concealed", "The clipboard holds a password, so it was not read."))
        }
        guard let text = board.string(forType: .string) else { return .failure(ControlFailure("not_found", "The clipboard has no text.")) }
        guard text.utf8.count <= ControlRules.maxClipboardBytes else { return .failure(ControlFailure("failed", "The clipboard text is over 64 KB.")) }
        return .success(text)
    }

    func writeClipboard(_ text: String) -> ControlFailure? {
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(text, forType: .string) ? nil : ControlFailure("failed", "The clipboard could not be set.")
    }

    // MARK: processes

    /// Runs a system tool, at most 30 s.
    private static func output(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "") }
        let timeout = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timeout.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static func run(_ path: String, _ args: [String]) -> ControlFailure? {
        output(path, args).0 == 0 ? nil : ControlFailure("failed", "macOS did not carry out the request.")
    }
}

/// `SACLockScreenImmediate` in the private login framework: what the menu's Lock Screen does.
private enum LockScreen {
    typealias Call = @convention(c) () -> Int32
    static let call: Call? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(lib, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: Call.self)
    }()
}

/// Light or dark, through SkyLight (no permission needed, unlike driving System Events).
private enum Appearance {
    typealias Get = @convention(c) () -> Bool
    typealias Set = @convention(c) (Bool) -> Void
    static let calls: (get: Get, set: Set)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let get = dlsym(lib, "SLSGetAppearanceThemeLegacy"), let set = dlsym(lib, "SLSSetAppearanceThemeLegacy") else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()
}

/// Night Shift through CoreBrightness's `CBBlueLightClient` (private).
private final class NightShift {
    private typealias Supports = @convention(c) (AnyClass, Selector) -> Bool
    private typealias SetEnabled = @convention(c) (AnyObject, Selector, Bool) -> Bool
    private typealias Status = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool

    static let shared: NightShift? = NightShift()

    private let client: NSObject
    private let setEnabled: SetEnabled
    private let status: Status
    private let setSelector = NSSelectorFromString("setEnabled:")
    private let statusSelector = NSSelectorFromString("getBlueLightStatus:")

    private init?() {
        let supportsSelector = NSSelectorFromString("supportsBlueLightReduction")
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type,
              let supports = class_getClassMethod(type, supportsSelector),
              unsafeBitCast(method_getImplementation(supports), to: Supports.self)(type, supportsSelector),
              let set = class_getInstanceMethod(type, setSelector), let get = class_getInstanceMethod(type, statusSelector) else { return nil }
        client = type.init()
        setEnabled = unsafeBitCast(method_getImplementation(set), to: SetEnabled.self)
        status = unsafeBitCast(method_getImplementation(get), to: Status.self)
    }

    /// The status struct starts {BOOL active; BOOL enabled; ...}; the buffer is far larger than it.
    var isOn: Bool? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let ok = buffer.withUnsafeMutableBytes { status(client, statusSelector, $0.baseAddress!) }
        return ok ? buffer[1] != 0 : nil
    }

    func set(_ on: Bool) -> Bool { setEnabled(client, setSelector, on) }
}
