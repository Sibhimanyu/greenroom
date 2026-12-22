//
//  RealPlatform.swift
//
//  The real machine: ScreenCaptureKit, AVCapture, MicrophoneTap, the overlay panel, the event tap, CGEvent posting
//  and the speaker, behind the protocols of HelperPlatform.swift.
//
import AppKit
import CoreAudio
import Foundation

final class RealPlatform: HelperPlatform {
    let permissionSetup = HelperSetupCoordinator()
    var setup: PermissionSetup { permissionSetup }
    var helperVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1" }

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
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return true }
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
}
