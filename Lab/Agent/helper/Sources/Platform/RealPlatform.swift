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
    let permissionSetup: HelperSetupCoordinator
    let thisMac: Bool
    let leftOutPID: Int32?

    init(thisMac launch: ThisMacLaunch? = nil) {
        thisMac = launch != nil
        leftOutPID = launch?.leaveOutPID
        permissionSetup = HelperSetupCoordinator(thisMacArguments: launch?.arguments)
    }
    var setup: PermissionSetup { permissionSetup }
    var helperVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.14" }

    let machine: MachineControls = RealMachine()
    let webBrowser = HelperWebBrowser()
    var web: WebBrowsing { webBrowser }
    func makeActivityProbe() -> ActivityProbe { RealActivityProbe() }
    var selectedDisplayID: UInt32?
    var capturedDisplayID: UInt32 { selectedDisplayID ?? CGMainDisplayID() }
    var displayFrame: CGRect { CGDisplayBounds(capturedDisplayID) }
    var displayPixels: CGSize { CGSize(width: CGDisplayPixelsWide(CGMainDisplayID()), height: CGDisplayPixelsHigh(CGMainDisplayID())) }

    /// What the helper can do at all; whether each permission is granted shows up later, as `capture.state`.
    var capabilities: HelperCapabilities {
        HelperCapabilities(screen: true, camera: true, mic: true, speaker: true, overlay: true, inputLog: true, inputInject: true)
    }

    func makeScreen(excludingWindow: @escaping () -> UInt32?) -> PictureSource { HelperScreenCapture(displayID: selectedDisplayID, leftOut: leftOutPID, excludingWindow: excludingWindow) }
    func makeCamera() -> PictureSource { HelperCameraCapture() }
    func makeMic() -> MicSource { HelperMicCapture() }
    func makeSystemAudio() -> SystemAudioSource { HelperSystemAudioCapture(leftOut: leftOutPID) }
    func makeOverlay() -> OverlayPresenting {
        let overlay = HelperOverlay()
        if selectedDisplayID != nil { overlay.setDisplay(selectedDisplayID) }
        return overlay
    }
    func makeInputLogger() -> InputLogging { HelperInputLogger(leftOut: leftOutPID) }
    func makeInjector() -> InputInjecting { HelperInputInjector() }
    func makeSpeaker() -> TalkPlaying { HelperSpeaker() }

    @MainActor private lazy var statusItem = HelperStatusItem()
    func showIndicator(_ indicator: TesterIndicator?) {
        DispatchQueue.main.async { [self] in statusItem.show(indicator) }
    }
    func isOnIndicator(_ point: CGPoint) -> Bool {
        DispatchQueue.main.sync { statusItem.isOn(point) }
    }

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

    private func defaultOutput() -> AudioObjectID? { HelperVolume.defaultOutput() }

    func readLevels() -> DeviceLevels {
        // Not offered on This Mac, and macOS ends a helper inside Lab that asks for Bluetooth.
        guard !thisMac else { return DeviceLevels() }
        return LevelRules.levels(volume: HelperVolume.volume().map(Double.init), muted: HelperVolume.muted(), brightness: HelperBrightness.read().map(Double.init),
                          bluetooth: HelperBluetooth.read())
    }
    func setVolume(_ level: Double, muted: Bool) { HelperVolume.set(volume: Float32(level), muted: muted) }
    func setBrightness(_ level: Double) { HelperBrightness.set(Float(level)) }
    func setBluetooth(_ on: Bool) { if !thisMac { HelperBluetooth.set(on) } }
}
