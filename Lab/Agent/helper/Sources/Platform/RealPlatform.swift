//
//  RealPlatform.swift
//
//  The real machine: ScreenCaptureKit, AVCapture, MicrophoneTap, the overlay panel, the event tap, CGEvent posting
//  and the speaker, behind the protocols of HelperPlatform.swift.
//
import AudioToolbox
import AppKit
import CoreAudio
import Foundation

final class RealPlatform: HelperPlatform {
    let permissionSetup = HelperSetupCoordinator()
    var setup: PermissionSetup { permissionSetup }
    var helperVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.2" }

    var displayFrame: CGRect { CGDisplayBounds(CGMainDisplayID()) }
    var displayPixels: CGSize { CGSize(width: CGDisplayPixelsWide(CGMainDisplayID()), height: CGDisplayPixelsHigh(CGMainDisplayID())) }

    /// What the helper can do at all; whether each permission is granted shows up later, as `capture.state`.
    var capabilities: HelperCapabilities {
        HelperCapabilities(screen: true, camera: true, mic: true, speaker: true, overlay: true, inputLog: true, inputInject: true)
    }

    func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { HelperScreenCapture(excludingWindow: excludingWindow) }
    func makeCamera() -> PictureSource { HelperCameraCapture() }
    func makeMic() -> MicSource { HelperMicCapture() }
    func makeOverlay() -> OverlayPresenting { HelperOverlay() }
    func makeInputLogger() -> InputLogging { HelperInputLogger() }
    func makeInjector() -> InputInjecting { HelperInputInjector() }
    func makeSpeaker() -> TalkPlaying { HelperSpeaker() }

    /// Asks CoreAudio what the default output is: built-in loudspeakers need echo cancellation, a headset does not.
    func needsEchoCancellation() -> Bool {
        guard let device = defaultOutput() else { return true }
        var transport: UInt32 = 0
        var tsize = UInt32(MemoryLayout<UInt32>.size)
        var taddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &taddr, 0, nil, &tsize, &transport) == noErr else { return true }
        var source: UInt32 = 0
        var ssize = UInt32(MemoryLayout<UInt32>.size)
        var saddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSource, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let haveSource = AudioObjectGetPropertyData(device, &saddr, 0, nil, &ssize, &source) == noErr
        return HelperAudioRoute.needsEchoCancellation(transport: transport, dataSource: haveSource ? source : nil)
    }

    func outputIsSilent() -> Bool {
        guard let device = defaultOutput() else { return false }
        var muted: UInt32 = 0
        var msize = UInt32(MemoryLayout<UInt32>.size)
        var maddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let haveMute = AudioObjectGetPropertyData(device, &maddr, 0, nil, &msize, &muted) == noErr
        var volume: Float32 = 1
        var vsize = UInt32(MemoryLayout<Float32>.size)
        var vaddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let haveVolume = AudioObjectGetPropertyData(device, &vaddr, 0, nil, &vsize, &volume) == noErr
        return TalkRules.outputIsSilent(muted: haveMute ? muted != 0 : nil, volume: haveVolume ? volume : nil)
    }

    private func defaultOutput() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

}
