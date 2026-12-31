//
//  RoomSpeaker.swift
//  Greenroom Rooms
//
//  Which speaker the call, the guests' voices and a presenter's sound play through (day 31). Chosen like the camera
//  and the microphone and kept with the room; "" is the Mac's own, and so is a chosen one that is unplugged, until
//  it is back. The echo work reads it too: `RoomOutputRules.now`.
//

import AudioToolbox
import CoreAudio
import Foundation

enum RoomSpeakerRules {
    /// The one to play through: the chosen one while it is here, else "" (the Mac's own).
    static func inUse(chosen: String, present: [String]) -> String {
        present.contains(chosen) ? chosen : ""
    }

    /// Not the working devices apps make for themselves.
    static func isListed(uid: String, name: String) -> Bool {
        !["CADefaultDeviceAggregate", "VPAUAggregateAudioDevice", "ZoomAudioD"].contains { uid.hasPrefix($0) || name.hasPrefix($0) }
    }

    /// Is any of what plays coming out of loudspeakers? A shared video plays on the Mac's own output and the voices
    /// on the chosen one, so either counts. A wrong "yes" only cleans a voice that did not need it.
    static func loud(macs: Bool, chosen: Bool?) -> Bool { macs || chosen == true }

    enum Call: Equatable {
        /// Nothing was ever chosen: the call is left as it is.
        case leave
        case device(String)
    }

    /// What the call is told. `told` is what it was told before: going back to the Mac's own has to name it.
    static func call(inUse: String, told: String?, macs: String?) -> Call {
        if !inUse.isEmpty { return .device(inUse) }
        guard told != nil, let macs else { return .leave }
        return .device(macs)
    }
}

/// The one in use, for the sound that runs off the main thread.
enum RoomSpeaker {
    private static let lock = NSLock()
    private static var kept = ""
    static var inUse: String {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }

    struct Output: Equatable {
        var uid: String
        var name: String
    }

    /// Every output here, the Mac's own speakers among them.
    static func outputs() -> [Output] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.compactMap { device in
            var streams = self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &bytes) == noErr, bytes > 0,
                  let uid = text(device, kAudioDevicePropertyDeviceUID),
                  let name = text(device, kAudioObjectPropertyName) else { return nil }
            return Output(uid: uid, name: name)
        }
    }

    /// The Mac's default output.
    static func macs() -> String? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return text(device, kAudioDevicePropertyDeviceUID)
    }

    static func device(_ uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var wanted = uid as CFString
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let found = withUnsafeMutablePointer(to: &wanted) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return found == noErr && device != 0 ? device : nil
    }

    /// Sends this output unit to the one in use. False: nothing chosen, or it would not take it.
    @discardableResult
    static func route(_ unit: AudioUnit?) -> Bool {
        guard let unit, var device = device(inUse) else { return false }
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }

    /// Calls back on the main thread when a device comes or goes, or the Mac's default output changes.
    static func watch(_ changed: @escaping () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in changed() }
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func text(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }
}
