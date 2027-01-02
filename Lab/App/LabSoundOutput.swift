//
//  LabSoundOutput.swift
//
//  What CoreAudio says of this Mac's output: whether it is Bluetooth, and how late it plays (CR50).
//
import CoreAudio
import Foundation

enum LabSoundOutput {
    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static var device: AudioObjectID? {
        number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice).flatMap { $0 == 0 ? nil : $0 }
    }

    static func isBluetooth() -> Bool {
        guard let device, let kind = number(device, kAudioDevicePropertyTransportType) else { return false }
        return kind == kAudioDeviceTransportTypeBluetooth || kind == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The device's own delay in milliseconds (its latency, safety offset and one buffer), nil when not said.
    static func latencyMs() -> Double? {
        guard let device else { return nil }
        let out = kAudioDevicePropertyScopeOutput
        guard let latency = number(device, kAudioDevicePropertyLatency, out) else { return nil }
        let frames = Double(latency) + Double(number(device, kAudioDevicePropertySafetyOffset, out) ?? 0)
            + Double(number(device, kAudioDevicePropertyBufferFrameSize) ?? 0)
        return frames / 48
    }
}
