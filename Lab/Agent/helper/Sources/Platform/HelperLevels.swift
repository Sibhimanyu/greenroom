//
//  HelperLevels.swift
//
//  The real volume, brightness and Bluetooth power: CoreAudio on the default output device, and the private DisplayServices framework for
//  the built-in display (there is no public call for it), and IOBluetooth's private preference calls for the Bluetooth
//  controller's power (as `blueutil` does). Anything this Mac does not offer reads as nil and ignores a set.
//
import CoreAudio
import AudioToolbox
import CoreGraphics
import Foundation

enum HelperVolume {
    static func defaultOutput() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func settable(_ device: AudioObjectID, _ a: inout AudioObjectPropertyAddress) -> Bool {
        var yes = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &a) && AudioObjectIsPropertySettable(device, &a, &yes) == noErr && yes.boolValue
    }

    /// The volume of the default output, only when it can also be set.
    static func volume() -> Float32? {
        guard let device = defaultOutput() else { return nil }
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard settable(device, &a) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func muted() -> Bool? {
        guard let device = defaultOutput() else { return nil }
        var a = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &a) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    static func set(volume: Float32, muted: Bool) {
        guard let device = defaultOutput() else { return }
        var va = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        if settable(device, &va) {
            var v = volume
            AudioObjectSetPropertyData(device, &va, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
        var ma = address(kAudioDevicePropertyMute)
        if settable(device, &ma) {
            var m: UInt32 = muted ? 1 : 0
            AudioObjectSetPropertyData(device, &ma, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        }
    }
}

enum HelperBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let calls: (get: Get, set: Set)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let get = dlsym(lib, "DisplayServicesGetBrightness"), let set = dlsym(lib, "DisplayServicesSetBrightness") else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()

    /// The built-in display among the online ones (none on a desktop Mac, or with the lid closed).
    private static func builtIn() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func read() -> Float? {
        guard let calls, let display = builtIn() else { return nil }
        var value: Float = 0
        return calls.get(display, &value) == 0 ? value : nil
    }

    static func set(_ level: Float) {
        guard let calls, let display = builtIn() else { return }
        _ = calls.set(display, level)
    }
}

/// The Bluetooth controller's power. No public API sets it, so IOBluetooth's private preference calls are looked up at
/// run time (nothing links to them). Missing symbols, or no controller, read as nil.
enum HelperBluetooth {
    private typealias Get = @convention(c) () -> Int32
    private typealias Set = @convention(c) (Int32) -> Void

    private static let calls: (available: Get?, get: Get, set: Set)? = {
        guard let lib = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW),
              let get = dlsym(lib, "IOBluetoothPreferenceGetControllerPowerState"),
              let set = dlsym(lib, "IOBluetoothPreferenceSetControllerPowerState") else { return nil }
        let available = dlsym(lib, "IOBluetoothPreferencesAvailable").map { unsafeBitCast($0, to: Get.self) }
        return (available, unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()

    static func read() -> Bool? {
        // Reading it makes macOS ask; the set-up window does that (6.19).
        guard HelperQuestions.bluetoothAllowed, let calls, calls.available?() != 0 else { return nil }
        return calls.get() != 0
    }

    /// The controller takes a moment to follow: the next reading may still say the old state.
    static func set(_ on: Bool) {
        guard HelperQuestions.bluetoothAllowed, let calls, calls.available?() != 0 else { return }
        calls.set(on ? 1 : 0)
    }
}
